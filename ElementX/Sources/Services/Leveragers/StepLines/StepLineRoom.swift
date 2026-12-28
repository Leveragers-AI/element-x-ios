//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import CryptoKit
import SwiftUI

/// Leveragers: what the agent of an ordinary room is doing, one short sentence shown in place of the typing dots while the
/// room is on screen. In memory only, one for each room of the account: it outlives the screen, for a reader who comes back.
@Observable final class StepLineRoom {
    /// The sentence on screen.
    private(set) var line: String?
    /// The agent it is about: the one told that this device looks at the room.
    private(set) var agentID: String?
    /// Whether the agent is working, kept for a reader who comes back: the timeline opened again knows nobody who types until the
    /// next typing signal, up to 20 s later.
    private(set) var isAgentWorking = false
    /// When the agent began the work of the moment, `nil` once it is over.
    private(set) var workingSince: Date?
    /// Whether the agent has just written: nothing says yet if it goes on.
    private(set) var mayBeDone = false
    
    @ObservationIgnored private let roomID: String
    @ObservationIgnored private let userID: String
    @ObservationIgnored private let link: StepLineLinkProtocol
    /// The main agent of the person when our server shows them the steps of their agents.
    @ObservationIgnored private let mainAgent: () async -> AgentAccount?
    /// Off the screen, the agent is still followed for that long.
    @ObservationIgnored private let awayInterval: Duration
    @ObservationIgnored private let backInterval: Duration
    @ObservationIgnored private let key = SymmetricKey(size: .bits256)
    
    @ObservationIgnored private var memberIDs: Set<String> = []
    /// The screens that show the room.
    @ObservationIgnored private var screens: Set<UUID> = []
    @ObservationIgnored private var isInForeground = true
    /// The last number received.
    @ObservationIgnored private var lastNumber = -1
    /// The last number the agent's own message has replaced: only a later step comes back below it.
    @ObservationIgnored private var answeredNumber = -1
    @ObservationIgnored private var shownAt = ContinuousClock.now
    
    /// The agent is told that this device looks for as long as it lives.
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var leaving: Task<Void, Never>?
    @ObservationIgnored private var listening: Task<Void, Never>?
    /// One at a time, in order: "no longer looks" must not overtake "looks".
    @ObservationIgnored private var sending: Task<Void, Never>?
    /// The next sentence waits until the one on screen has been read.
    @ObservationIgnored private var nextLine: Task<Void, Never>?
    @ObservationIgnored private var lease: Task<Void, Never>?
    @ObservationIgnored private var workingLease: Task<Void, Never>?
    @ObservationIgnored private var comingBack: Task<Void, Never>?
    @ObservationIgnored private var membersObservation: AnyCancellable?
    @ObservationIgnored private var cancellables: Set<AnyCancellable> = []
    
    /// The room of a timeline; `nil` for one that isn't the conversation itself, and in a room that isn't encrypted.
    static func shared(for roomProxy: JoinedRoomProxyProtocol, timelineKind: TimelineKind, userSession: UserSessionProtocol) -> StepLineRoom? {
        guard [.live, .detached].contains(timelineKind), roomProxy.infoPublisher.value.isEncrypted else { return nil }
        let stepLineSwitch = StepLineSwitch.shared(for: userSession)
        let room = stepLineSwitch.rooms[roomProxy.id] ?? StepLineRoom(roomID: roomProxy.id,
                                                                      userID: roomProxy.ownUserID,
                                                                      link: userSession.clientProxy.makeStepLineLink()) { [weak stepLineSwitch] in
            await stepLineSwitch?.mainAgent()
        }
        stepLineSwitch.rooms[roomProxy.id] = room
        room.observeMembers(roomProxy.membersPublisher
            .map { Set($0.filter { $0.membership == .join }.map(\.userID)) }
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher())
        return room
    }
    
    init(roomID: String,
         userID: String,
         link: StepLineLinkProtocol,
         awayInterval: Duration = .seconds(300),
         backInterval: Duration = StepLineContract.backInterval,
         notificationCenter: NotificationCenter = .default,
         mainAgent: @escaping () async -> AgentAccount?) {
        self.roomID = roomID
        self.userID = userID
        self.link = link
        self.awayInterval = awayInterval
        self.backInterval = backInterval
        self.mainAgent = mainAgent
        
        notificationCenter.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.setInForeground(false) }
            .store(in: &cancellables)
        
        notificationCenter.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in self?.setInForeground(true) }
            .store(in: &cancellables)
    }
    
    /// Whoever opens the room again reads its members again: they are empty for a moment, and the ones known are kept.
    func observeMembers(_ memberIDsPublisher: AnyPublisher<Set<String>, Never>) {
        membersObservation = memberIDsPublisher
            .filter { !$0.isEmpty }
            .removeDuplicates()
            .sink { [weak self] in
                guard let self, $0 != memberIDs else { return }
                memberIDs = $0
                if !screens.isEmpty {
                    follow()
                }
            }
    }
    
    func setOnScreen(_ isOnScreen: Bool, screen: UUID) {
        if isOnScreen {
            screens.insert(screen)
        } else {
            screens.remove(screen)
        }
        follow()
    }
    
    /// Nobody else is in the room: there, the dots of the agent take the place of the sentence to come.
    var isWithAgentOnly: Bool {
        agentID != nil && memberIDs.count { AgentAccount(userID: $0)?.holdsOldMessages != true } == 2
    }
    
    /// Our server says that the sentence is over after it has sent the message: it would stay a moment below it.
    func agentHasWritten() {
        answeredNumber = lastNumber
        say(nil)
        mayBeDone = true
        comingBack?.cancel()
        comingBack = Task { [weak self, backInterval] in
            try? await Task.sleep(for: backInterval)
            guard !Task.isCancelled else { return }
            self?.mayBeDone = false
        }
    }
    
    /// Said by the typing signal while the room is open, and by our server each time this device says that it looks.
    func setAgentWorking(_ isWorking: Bool) {
        workingLease?.cancel()
        if isWorking, !isAgentWorking {
            mayBeDone = false
            workingSince = workingSince ?? .now
        }
        isAgentWorking = isWorking
        guard isWorking else {
            forgetFinishedJob()
            return
        }
        workingLease = Task { [weak self] in
            try? await Task.sleep(for: StepLineContract.leaseInterval)
            guard !Task.isCancelled else { return }
            self?.setAgentWorking(false)
        }
    }
    
    /// How long a sentence stays before the next one takes its place.
    static func readingTime(of line: String) -> Duration {
        .milliseconds(max(2200, 900 + 45 * line.count))
    }
    
    // MARK: - Private
    
    private func setInForeground(_ isInForeground: Bool) {
        self.isInForeground = isInForeground
        follow()
    }
    
    /// Tells the agent when this device starts or stops looking, and again while it does. Off the screen it goes on a moment more:
    /// who comes back finds the sentence of the moment.
    private func follow() {
        leaving?.cancel()
        guard isInForeground else {
            pause()
            return
        }
        guard !screens.isEmpty else {
            guard following != nil else { return }
            leaving = Task { [weak self, awayInterval] in
                try? await Task.sleep(for: awayInterval)
                guard !Task.isCancelled, let self else { return }
                pause()
                setAgent(nil)
            }
            return
        }
        following?.cancel()
        following = Task { [weak self] in
            while !Task.isCancelled {
                await self?.look()
                try? await Task.sleep(for: StepLineContract.renewInterval)
            }
        }
    }
    
    /// The app is about to be stopped, and can't receive any more. The sentence stays until its lease ends: our server says the
    /// one of the moment, or that there is none, as soon as the app is back.
    private func pause() {
        guard following != nil else { return }
        following?.cancel()
        following = nil
        if let agentID {
            tell(agentID, isOn: false)
        }
    }
    
    private func look() async {
        let mainAgent = await mainAgent()
        guard !Task.isCancelled else { return }
        setAgent(mainAgent.flatMap(agentID(of:)))
        if let agentID {
            tell(agentID, isOn: true)
        }
    }
    
    /// The only member of the room named as an agent of the person. An agent leaves a room it no longer answers in; with two of
    /// them there, nothing tells which one answers. The account that holds the messages of another app stays, and never answers.
    private func agentID(of mainAgent: AgentAccount) -> String? {
        let agentIDs = memberIDs.filter {
            guard $0 != userID, let account = AgentAccount(userID: $0) else { return false }
            return account.hasSamePerson(as: mainAgent) && !account.holdsOldMessages
        }
        return agentIDs.count == 1 ? agentIDs.first : nil
    }
    
    private func setAgent(_ newAgentID: String?) {
        guard newAgentID != agentID else { return }
        if let agentID, following != nil {
            tell(agentID, isOn: false)
        }
        listening?.cancel()
        listening = nil
        say(nil)
        // Unknown until now, it may already be typing.
        if agentID != nil {
            setAgentWorking(false)
        }
        agentID = newAgentID
        guard newAgentID != nil else { return }
        let messages = link.messages()
        listening = Task { [weak self] in
            for await message in messages {
                self?.receive(message)
            }
        }
    }
    
    private func tell(_ agentID: String, isOn: Bool) {
        let previous = sending
        sending = Task { [link, roomID, key] in
            await previous?.value
            do {
                try await link.watch(isOn, key: key, roomID: roomID, agentID: agentID)
            } catch {
                // The next renewal tries again.
                MXLog.warning("Failed telling whether the steps of the agent are watched with error: \(error)")
            }
        }
    }
    
    private func receive(_ message: StepLineMessage) {
        guard message.senderID == agentID,
              let update = StepLineUpdate(contentJSON: message.contentJSON, roomID: roomID, key: key),
              update.n >= lastNumber else { return }
        lastNumber = update.n
        if let working = update.working {
            setAgentWorking(working)
        }
        say(update.n > answeredNumber ? update.text : nil)
    }
    
    /// A sentence waits until the current one has been read, and only the latest waits; no sentence at all takes effect at once.
    private func say(_ text: String?) {
        nextLine?.cancel()
        lease?.cancel()
        guard let text else {
            line = nil
            forgetFinishedJob()
            return
        }
        lease = Task { [weak self] in
            try? await Task.sleep(for: StepLineContract.leaseInterval)
            guard !Task.isCancelled else { return }
            self?.say(nil)
        }
        guard let line else {
            show(text)
            return
        }
        guard text != line else { return }
        let readAt = shownAt + Self.readingTime(of: line)
        nextLine = Task { [weak self] in
            try? await Task.sleep(until: readAt)
            guard !Task.isCancelled else { return }
            self?.show(text)
        }
    }
    
    private func show(_ text: String) {
        line = text
        shownAt = .now
        workingSince = workingSince ?? .now
    }
    
    /// The typing signal may stop before the end of a long job: with a sentence on screen, it is still the same one.
    private func forgetFinishedJob() {
        if !isAgentWorking, line == nil {
            workingSince = nil
        }
    }
}

extension View {
    /// Leveragers: the agent of the room says what it is doing while this screen shows the room.
    func stepLines(_ room: StepLineRoom?) -> some View {
        modifier(StepLinesModifier(room: room))
    }
}

private struct StepLinesModifier: ViewModifier {
    let room: StepLineRoom?
    @State private var screen = UUID()
    
    func body(content: Content) -> some View {
        content
            .onAppear { room?.setOnScreen(true, screen: screen) }
            .onDisappear { room?.setOnScreen(false, screen: screen) }
    }
}
