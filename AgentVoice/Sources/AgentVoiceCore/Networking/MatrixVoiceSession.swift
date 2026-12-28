import CryptoKit
import Foundation
import os

private let log = Logger(subsystem: "com.leveragers.agentvoice", category: "matrix")

/// A numbered exchange of messages with Voice, sealed with its own key. It is over when a message is lost for good, or
/// when Voice does not know it: everything in it then fails, and the link opens another one.
@MainActor
final class MatrixVoiceSession {
    let name = UUID().uuidString
    private(set) var isOver = false
    
    private let account: String
    private let deviceID: String
    private let channel: MatrixVoiceChannel
    private let timing: MatrixVoiceLink.Timing
    private let key = SymmetricKey(size: .bits256)
    
    private var lastID = 0
    private var exchanges: [Int: MatrixVoiceExchange] = [:]
    
    private var waiting: [(frame: MatrixVoiceMessages.OutgoingFrame, size: Int)] = []
    private var nextSent = 0
    private var sending = 0
    /// Whether the message that carries the key has left.
    private var isOpened = false
    /// The requests nobody waits for any more.
    private var givenUp: Set<Int> = []
    
    private var isOnline: Bool
    private var networkChanges = 0
    /// The messages that wait before they are sent again.
    private var pauses: [UUID: Task<Void, Never>] = [:]
    
    private var nextRead = 0
    /// The messages that came before the one that is due.
    private var early: [Int: [MatrixVoiceMessages.OpenedFrame]] = [:]
    private var gap: Task<Void, Never>?
    
    /// Since when Voice has said nothing, though it was told something it answers.
    private var silentSince: ContinuousClock.Instant?
    private var silence: Task<Void, Never>?
    
    /// A sentence of 8 s is ten messages: fewer at once would make the end of each sentence wait.
    private static let maximumSending = 8
    
    init(account: String, deviceID: String, channel: MatrixVoiceChannel, isOnline: Bool, timing: MatrixVoiceLink.Timing) {
        self.account = account
        self.deviceID = deviceID
        self.channel = channel
        self.isOnline = isOnline
        self.timing = timing
    }
    
    // MARK: - Requests and calls
    
    func makeID() -> Int {
        lastID += 1
        return lastID
    }
    
    func start(_ exchange: MatrixVoiceExchange, id: Int) {
        exchanges[id] = exchange
    }
    
    func isOpen(_ id: Int) -> Bool {
        exchanges[id] != nil
    }
    
    func expire(_ id: Int, after seconds: TimeInterval) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            self?.giveUp(id, URLError(.timedOut))
        }
    }
    
    func giveUp(_ id: Int, _ error: URLError) {
        guard let exchange = exchanges.removeValue(forKey: id) else { return }
        waiting.removeAll { $0.frame.id == id }
        if exchange is MatrixVoiceRequest {
            givenUp.insert(id)
        }
        send([.init(t: .close, id: id)])
        exchange.fail(error)
        // The last one: nothing is lost in a new session, which asks for the devices of Voice again.
        if exchanges.isEmpty, !isOver, let silentSince, silentSince.duration(to: .now) >= timing.doubt {
            leave("no answer")
        }
    }
    
    /// Ends it from here: Voice is told to close what was open.
    private func leave(_ reason: String) {
        log.error("session left: \(reason, privacy: .public)")
        isOver = true
        gap?.cancel()
        silence?.cancel()
        for id in exchanges.keys {
            giveUp(id, URLError(.networkConnectionLost))
        }
    }
    
    /// Voice can't be told anything any more.
    private func end(_ reason: String) {
        log.error("session lost: \(reason, privacy: .public)")
        isOver = true
        gap?.cancel()
        silence?.cancel()
        waiting.removeAll()
        let lost = exchanges.values
        exchanges.removeAll()
        lost.forEach { $0.fail(URLError(.networkConnectionLost)) }
    }
    
    // MARK: - To Voice
    
    func send(_ frames: [MatrixVoiceMessages.OutgoingFrame]) {
        let room = MatrixVoiceMessages.maximumSize - MatrixVoiceMessages.encoded(message(number: 0)).count
        for frame in frames {
            let size = MatrixVoiceMessages.encoded(frame).count
            guard size <= room else {
                giveUp(frame.id, URLError(.dataLengthExceedsMaximum))
                return
            }
            waiting.append((frame, size))
        }
        sendWaiting()
    }
    
    /// The first message leaves alone: a later one that arrived before it would be of a session Voice doesn't know.
    private func sendWaiting() {
        while !waiting.isEmpty, sending < (isOpened ? Self.maximumSending : 1) {
            let isFirst = nextSent == 0
            let message = nextMessage()
            if message.f.contains(where: { $0.t != .close }) {
                watchSilence()
            }
            sending += 1
            Task {
                let sent = await deliver(message, isFirst: isFirst)
                sending -= 1
                if sent {
                    isOpened = true
                    sendWaiting()
                } else {
                    end("message not sent")
                }
            }
        }
    }
    
    private func message(number: Int) -> MatrixVoiceMessages.Outgoing {
        .init(s: name, n: number, key: number == 0 ? key.withUnsafeBytes { Data($0) } : nil, device: deviceID)
    }
    
    /// As many of the waiting frames as a message can hold.
    private func nextMessage() -> MatrixVoiceMessages.Outgoing {
        var message = message(number: nextSent)
        var size = MatrixVoiceMessages.encoded(message).count
        while let next = waiting.first, message.f.count < MatrixVoiceMessages.maximumFrames {
            size += next.size + (message.f.isEmpty ? 0 : 1) // The comma
            guard size <= MatrixVoiceMessages.maximumSize else { break }
            message.f.append(next.frame)
            waiting.removeFirst()
        }
        nextSent += 1
        return message
    }
    
    private func deliver(_ message: MatrixVoiceMessages.Outgoing, isFirst: Bool) async -> Bool {
        var message = message
        var retries = timing.retries[...]
        var refreshingKeys = isFirst
        while true {
            let change = networkChanges
            do {
                let content = String(decoding: MatrixVoiceMessages.encoded(message), as: UTF8.self)
                try await channel.send(content, to: account, refreshingKeys: refreshingKeys)
                return true
            } catch {
                if !isOnline, !exchanges.isEmpty {
                    // Only the network is missing: this counts for nothing, and the devices of Voice are the same.
                    retries = timing.retries[...]
                    await pause(timing.offlineRetry)
                } else if networkChanges != change {
                    retries = timing.retries[...]
                } else {
                    guard let delay = retries.popFirst() else { return false }
                    refreshingKeys = true
                    await pause(delay)
                }
            }
            // The sound of a request nobody waits for would hold back the sentence behind it. The message still leaves:
            // Voice waits for its number.
            message.f.removeAll { $0.t != .close && givenUp.contains($0.id) }
        }
    }
    
    /// Shorter when the network comes back.
    private func pause(_ delay: Duration) async {
        let id = UUID()
        let pause = Task { _ = try? await Task.sleep(for: delay) }
        pauses[id] = pause
        await pause.value
        pauses[id] = nil
    }
    
    func networkChanged(isOnline: Bool) {
        self.isOnline = isOnline
        networkChanges += 1
        if isOnline {
            pauses.values.forEach { $0.cancel() }
        }
        if silentSince != nil, !isOver {
            waitForAnswer()
        }
    }
    
    // MARK: - From Voice
    
    func receive(_ content: MatrixVoiceMessages.Incoming) {
        guard !isOver else { return }
        if content.gone == true {
            end("unknown to Voice")
            return
        }
        guard let number = content.n, number >= nextRead, early[number] == nil, let sealed = content.x else { return }
        do {
            early[number] = try MatrixVoiceMessages.open(sealed, key: key, session: name, number: number)
        } catch {
            log.error("message \(number, privacy: .public) unreadable")
            return
        }
        
        silence?.cancel()
        silentSince = nil
        
        let due = nextRead
        while let frames = early.removeValue(forKey: nextRead) {
            nextRead += 1
            frames.forEach(read)
        }
        watchGap(moved: nextRead > due)
    }
    
    private func read(_ opened: MatrixVoiceMessages.OpenedFrame) {
        guard let exchange = exchanges[opened.frame.id] else { return }
        if !exchange.receive(opened.frame, opened.bytes) {
            exchanges[opened.frame.id] = nil
        }
    }
    
    /// A missing message holds back all those that follow. Lost for good, it would do so forever.
    private func watchGap(moved: Bool) {
        if moved {
            gap?.cancel()
            gap = nil
        }
        guard !early.isEmpty, gap == nil else { return }
        gap = Task { [weak self, timing] in
            try? await Task.sleep(for: timing.gap)
            guard !Task.isCancelled else { return }
            self?.leave("a message is missing")
        }
    }
    
    /// Voice answers every request, and every ping of a call. A message for a device it no longer has is lost without a
    /// failure: silent for this long, the call must end here, and the next one asks for its devices again.
    private func watchSilence() {
        guard !isOver, silentSince == nil else { return }
        waitForAnswer()
    }
    
    /// Counted again from here when the network changes: Voice could not be heard without one.
    private func waitForAnswer() {
        silentSince = .now
        silence?.cancel()
        let limit = isOnline ? timing.silence : timing.absence
        silence = Task { [weak self] in
            try? await Task.sleep(for: limit)
            guard !Task.isCancelled else { return }
            self?.leave("no answer")
        }
    }
}
