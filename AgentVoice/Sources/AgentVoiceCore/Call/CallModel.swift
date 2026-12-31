import CryptoKit
import Foundation
import Observation
import os
import UIKit

private let log = Logger(subsystem: "com.leveragers.agentvoice", category: "call")
private let perf = Logger(subsystem: "com.leveragers.agentvoice", category: "latency")

private func ms(_ d: Duration) -> Double {
    Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1_000_000_000_000_000
}

struct CallAudioEnvironment {
    var requestMicPermission: () async -> Bool
    var configureSession: () throws -> Void
    var deactivateSession: () -> Void
    var makeEngine: (_ config: VoiceAudio.Config, _ locale: Locale, _ localASR: Bool, _ streamASR: Bool) -> VoiceAudio?
    /// Whether the phone transcribes this call itself; asks for the permission the first time.
    var transcribesOnDevice: (_ locale: Locale) async -> Bool = { _ in true }
    
    static let live = CallAudioEnvironment(requestMicPermission: { await AudioSession.requestMicPermission() },
                                           configureSession: { try AudioSession.configure() },
                                           deactivateSession: { AudioSession.deactivate() },
                                           makeEngine: { config, locale, localASR, streamASR in
                                               let detector = EndOfTurnDetector()
                                               return VoiceAudio(config: config, asrLocale: locale, localASR: localASR, streamASR: streamASR,
                                                                 endOfTurn: { await detector.endOfTurnProbability(int16: $0) })
                                           },
                                           transcribesOnDevice: { await TranscriberFactory.isReady(locale: $0) })
}

@MainActor
@Observable
// swiftlint:disable:next type_body_length
public final class CallModel {
    // MARK: - Dépendances
    
    @ObservationIgnored private let configuration: VoiceServerConfiguration
    @ObservationIgnored private let tokens: VoiceAccessTokenProviding
    @ObservationIgnored private let fetch: VoiceFetch
    @ObservationIgnored private let client: VoiceCallTransport
    @ObservationIgnored private let audioEnvironment: CallAudioEnvironment
    
    /// With a link, the call and its requests go through it rather than to the address of the server.
    public convenience init(configuration: VoiceServerConfiguration, tokens: VoiceAccessTokenProviding,
                            fetch: @escaping VoiceFetch = VoiceHTTP.urlSessionFetch, link: MatrixVoiceLink? = nil) {
        self.init(configuration: configuration, tokens: tokens, fetch: link?.fetch ?? fetch,
                  transport: link?.makeTransport() ?? VoiceClient(), audio: .live)
    }
    
    init(configuration: VoiceServerConfiguration, tokens: VoiceAccessTokenProviding,
         fetch: @escaping VoiceFetch, transport: VoiceCallTransport, audio: CallAudioEnvironment) {
        self.configuration = configuration
        self.tokens = tokens
        self.fetch = fetch
        client = transport
        audioEnvironment = audio
    }
    
    // MARK: - État exposé à l'UI
    
    public private(set) var messages: [ChatMessage] = []
    public private(set) var connection: Connection = .disconnected
    public private(set) var listening = false
    public private(set) var micMuted = false
    public private(set) var assistantSpeaking = false
    public private(set) var assistantAudible = false
    public private(set) var activity: AgentActivity = .idle
    public private(set) var micLevel: Float = 0
    public private(set) var bargeInArmed = false
    public private(set) var outputLevel: Float = 0
    public private(set) var lastLatencyMs: Int?
    
    public var pushToTalk: Bool {
        false
    }
    
    public var bargeIn: Bool {
        true
    }
    
    public var isConnected: Bool {
        connection == .connected
    }
    
    // MARK: - L'appel
    
    public private(set) var callPresented = false
    public private(set) var roomID: String?
    public private(set) var agentName = ""
    
    @ObservationIgnored public var onCallEnded: ((CallEnded) -> Void)?
    
    public private(set) var callStartedAt: Date?
    @ObservationIgnored private var endReason: CallEnded.Reason = .user
    @ObservationIgnored private var terminalNotice: CallNotice?
    private var serverClosing = false
    
    public func startCall(roomID: String, agentName: String, voice: SpokenVoice = .female) {
        guard !callPresented, connection == .disconnected, !roomID.isEmpty else { return }
        callPresented = true
        self.roomID = roomID
        self.agentName = agentName
        self.voice = voice
        Self.clearAttachments()
        callStartedAt = nil
        endReason = .user
        connect()
    }
    
    public func endCall() {
        guard callPresented else { return }
        if connection == .connected, !serverClosing {
            Task { try? await client.send(.resync) }
            notice = .ending
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                guard self.callPresented else { return }
                self.disconnect()
                self.leaveCall()
            }
        } else {
            disconnect()
            leaveCall()
        }
    }
    
    /// Calls the same agent again after a call that failed or was lost, without leaving the call.
    public func redial() {
        guard callPresented, connection == .disconnected, notice?.allowsRedial == true || micFailure == .unavailable else { return }
        Self.clearAttachments()
        callStartedAt = nil
        endReason = .user
        connect()
    }
    
    private func leaveCall() {
        guard callPresented else { return }
        callPresented = false
        let ended = CallEnded(roomID: roomID ?? "",
                              duration: callStartedAt.map { Date.now.timeIntervalSince($0) },
                              reason: endReason,
                              notice: notice == .ending ? nil : notice)
        callStartedAt = nil
        previewURL = nil
        Self.clearAttachments()
        onCallEnded?(ended)
    }
    
    // MARK: - Connexion WS (moteur de l'appel)
    
    /// Set when the call starts: the agent keeps its voice through a reconnection.
    @ObservationIgnored private var voice = SpokenVoice.female
    @ObservationIgnored private var audio: VoiceAudio?
    @ObservationIgnored private var connectionTask: Task<Void, Never>?
    @ObservationIgnored private var keepaliveTask: Task<Void, Never>?
    
    @ObservationIgnored private var turnStarted = false
    @ObservationIgnored private var liveUserMessageID: UUID?
    /// Tout ce qui est reconnu de la phrase en cours ; sa bulle attend, elle, que le dernier mot soit sûr.
    @ObservationIgnored private var heardWords: String?
    @ObservationIgnored private var lastWordTask: Task<Void, Never>?
    /// Les mots arrivent par paquets, un par seconde environ : un dernier mot sans suite après ce délai ne changera plus.
    @ObservationIgnored var lastWordWait = Duration.milliseconds(1200)
    @ObservationIgnored private var captions = Captions()
    /// La bulle que l'agent est en train de dire.
    @ObservationIgnored private var spokenBubble: (block: Captions.Block, id: UUID)?
    /// Le dernier message du tour d'avant.
    @ObservationIgnored private var closedAt: UUID?
    @ObservationIgnored private var captionTask: Task<Void, Never>?
    /// Le son de l'agent reçu depuis que le haut-parleur est reparti de zéro, en ms.
    @ObservationIgnored private var receivedMs = 0.0
    
    @ObservationIgnored private var toolingShownAt: ContinuousClock.Instant?
    @ObservationIgnored private var deferredResponding: Task<Void, Never>?
    private let toolingMinDisplay = Duration.milliseconds(700)
    
    @ObservationIgnored private var replyCount = 0
    private let bargeInWarmupTurns = 2
    
    @ObservationIgnored private var heldReply: HeldReply?
    @ObservationIgnored private var holdTask: Task<Void, Never>?
    @ObservationIgnored private var lastWordAt: ContinuousClock.Instant?
    /// La voix qui retenait une réponse et n'était qu'un bruit : sa fin ne coupera pas l'agent.
    @ObservationIgnored private var noiseRank: Int?
    /// Le serveur répond aux pings dans l'ordre : ce qu'il envoie d'une réponse jetée précède le pong demandé avec elle.
    @ObservationIgnored private var pings = (sent: 0, answered: 0, afterDroppedReply: 0)
    /// Les pings sans réponse, et le temps qu'a pris le dernier.
    @ObservationIgnored private var pingsUnderway: [ContinuousClock.Instant] = []
    @ObservationIgnored private var roundTrip: Duration?
    @ObservationIgnored private(set) var decoder = ReplyDecoder(.pcm)
    /// La mesure de l'écho survit au moteur, pas à l'appel.
    @ObservationIgnored private var measures: [AudioRoute: AgentCut.Measure] = [:]
    @ObservationIgnored private var crossTalkSentAt: ContinuousClock.Instant?
    
    private let clock = ContinuousClock()
    @ObservationIgnored private var tSend: ContinuousClock.Instant?
    @ObservationIgnored private var tReplyStart: ContinuousClock.Instant?
    /// Du dernier mot de la phrase envoyée à son envoi, en secondes ; `nil` une fois l'échange mesuré.
    @ObservationIgnored private var quietBeforeSending: Double?
    @ObservationIgnored private var gotFirstAudio = false
    
    @ObservationIgnored private var streamASR = false
    
    /// Whether the server just refused a token: refused again before the line opens, the account has no access.
    @ObservationIgnored private var tokenRefused = false
    @ObservationIgnored private var permissionsAsked = false
    
    func connect() {
        guard connection == .disconnected else { return }
        connection = .connecting
        notice = nil
        micFailure = nil
        terminalNotice = nil
        serverClosing = false
        tokenRefused = false
        permissionsAsked = false
        endReconnect()
        replyCount = 0
        measures = [:]
        // Un appel perdu en pleine réponse ne laisse rien au suivant : ni son texte, ni sa phrase à mesurer.
        resetTurnState()
        tSend = nil
        quietBeforeSending = nil
        messages.removeAll()
        liveUserMessageID = nil
        forgetHeardWords()
        socketEverOpen = false
        sessionEverReady = false
        beginLinkAttempt()
        connectionTask = Task { await run(resume: false) }
    }
    
    // MARK: - Mot d'accueil (l'agent parle le premier)
    
    public private(set) var introWaiting = false
    
    public private(set) var sessionReady = false
    
    public private(set) var awaitingReply = false {
        didSet {
            // Chaque phrase envoyée relance l'attente, même si la précédente attend encore sa réponse.
            if awaitingReply {
                beginReplyWait()
            } else if oldValue {
                endReplyWait()
            }
        }
    }
    
    @ObservationIgnored private var replyTimeoutTask: Task<Void, Never>?
    @ObservationIgnored var replyMaxWait = Duration.seconds(35)
    
    private func beginReplyWait() {
        replyTimeoutTask?.cancel()
        replyTimeoutTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.replyMaxWait)
            guard !Task.isCancelled, self.awaitingReply, self.connection == .connected else { return }
            // Un outil long n'est pas un silence.
            guard self.activity != .tooling else {
                self.beginReplyWait()
                return
            }
            log.error("aucune réponse après \(self.replyMaxWait, privacy: .public) — la parole est rendue")
            self.notice = .agentSilent
            self.awaitingReply = false
        }
    }
    
    private func endReplyWait() {
        replyTimeoutTask?.cancel(); replyTimeoutTask = nil
    }
    
    @ObservationIgnored private var introTimeoutTask: Task<Void, Never>?
    private let introMaxWait = Duration.seconds(15)
    
    private func beginIntroWait() {
        introWaiting = true
        introTimeoutTask?.cancel()
        introTimeoutTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.introMaxWait)
            guard !Task.isCancelled, self.introWaiting else { return }
            log.info("intro: pas de mot d'accueil après \(self.introMaxWait) — micro rouvert")
            self.endIntroWait()
        }
    }
    
    private func endIntroWait() {
        introTimeoutTask?.cancel(); introTimeoutTask = nil
        guard introWaiting else { return }
        introWaiting = false
    }
    
    // MARK: - Établissement de la liaison (première connexion ET reprise)
    
    @ObservationIgnored var reconnectWindow = Duration.seconds(15)
    static let reconnectInterval: Duration = .seconds(2)
    
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var linkDeadlineTask: Task<Void, Never>?
    
    private var linkRetrying = false
    @ObservationIgnored private var socketEverOpen = false
    private var sessionEverReady = false
    
    public var reconnecting: Bool {
        linkRetrying && sessionEverReady
    }
    
    private func beginLinkAttempt() {
        guard !linkRetrying else { return }
        linkRetrying = true
        armLinkDeadline()
    }
    
    private func handleLinkAttemptEnded(retryingIn delay: Duration) {
        beginLinkAttempt()
        stayAwake()
        if assistantSpeaking {
            endAssistantTurn()
        }
        // Un outil en cours à la coupure : sa fin ne viendra plus, et l'agent resterait sourd.
        setActivity(.idle)
        notice = nil
        introTimeoutTask?.cancel(); introTimeoutTask = nil
        introWaiting = false
        sessionReady = false
        awaitingReply = false
        connection = .connecting
        reconnectTask?.cancel()
        reconnectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, self.linkRetrying, self.callPresented else { return }
            self.attemptReconnect()
        }
    }
    
    private func armLinkDeadline() {
        linkDeadlineTask?.cancel()
        linkDeadlineTask = Task { @MainActor [weak self] in
            guard let window = self?.reconnectWindow else { return }
            try? await Task.sleep(for: window)
            guard let self, !Task.isCancelled, self.linkRetrying else { return }
            log.error("liaison abandonnée après \(self.reconnectWindow, privacy: .public)")
            let verdict = self.linkFailureNotice()
            self.disconnect()
            self.notice = verdict
        }
    }
    
    private func linkFailureNotice() -> CallNotice {
        if sessionEverReady {
            return .lost
        }
        if socketEverOpen {
            return .noSession
        }
        return .unreachable
    }
    
    private func attemptReconnect() {
        log.info("liaison: nouvelle tentative (\(self.sessionEverReady ? "reprise" : "1re connexion", privacy: .public))")
        replyCount = 0
        let resume = sessionEverReady
        connectionTask = Task { await run(resume: resume) }
    }
    
    private func endReconnect() {
        reconnectTask?.cancel(); reconnectTask = nil
        linkDeadlineTask?.cancel(); linkDeadlineTask = nil
        linkRetrying = false
        letSleep()
    }
    
    @ObservationIgnored private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    
    /// Sans son ni micro entre deux essais, iOS suspendrait l'app d'un téléphone verrouillé.
    private func stayAwake() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Voice reconnection") { [weak self] in
            self?.letSleep()
        }
    }
    
    private func letSleep() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
    
    @ObservationIgnored var keepaliveInterval = Duration.seconds(20)
    
    private func startKeepalive() {
        keepaliveTask?.cancel()
        keepaliveTask = Task { [weak self] in
            var expected = (last: 0, before: 0)
            while !Task.isCancelled {
                guard let interval = self?.keepaliveInterval else { return }
                try? await Task.sleep(for: interval)
                guard let self, !Task.isCancelled, self.connection == .connected, !self.serverClosing else { return }
                // Deux intervalles sans pong : la ligne est morte sans l'avoir dit, on la reprend.
                guard self.client.watchesSilence || self.pings.answered >= expected.before else {
                    log.error("aucun pong depuis deux intervalles → liaison reprise")
                    self.client.close()
                    return
                }
                self.pings.sent += 1
                expected = (self.pings.sent, expected.last)
                try? await self.sendPing()
            }
        }
    }
    
    func disconnect() {
        endReconnect()
        connectionTask?.cancel()
        keepaliveTask?.cancel(); keepaliveTask = nil
        introTimeoutTask?.cancel(); introTimeoutTask = nil
        introWaiting = false
        sessionReady = false
        awaitingReply = false
        client.close()
        teardownAudio()
        connection = .disconnected
        listening = false
        micMuted = false
        assistantSpeaking = false
        assistantAudible = false
        deferredResponding?.cancel(); deferredResponding = nil
        toolingShownAt = nil
        activity = .idle
        serverClosing = false
        // Le modèle sert à l'appel suivant : rien de l'accueil ni de la réponse coupés ne doit y passer.
        introShieldReleaseTask?.cancel(); introShieldReleaseTask = nil
        introShield = false
        resetTurnState()
        cancelPendingHangup()
    }
    
    private func stopForTerminal(_ verdict: CallNotice) {
        disconnect()
        notice = verdict
    }
    
    // MARK: - Fil de conversation
    
    private func appendUserMessage(_ text: String) {
        guard !text.isEmpty else { return }
        messages.append(ChatMessage(role: .user, text: text))
    }
    
    private func applyPartialTranscript(_ text: String?) {
        guard !introInProgress, let text, !text.isEmpty, callPresented, !serverClosing else { removeLiveUserBubble(); return }
        guard text != heardWords else { return }
        heardWords = text
        lastWordAt = clock.now
        showLiveWords(SpokenText.settled(text))
        lastWordTask?.cancel()
        lastWordTask = Task { [weak self, lastWordWait] in
            try? await Task.sleep(for: lastWordWait)
            guard !Task.isCancelled else { return }
            self?.showLiveWords(text)
        }
    }
    
    private func showLiveWords(_ text: String) {
        guard !text.isEmpty else { return }
        if let id = liveUserMessageID, let idx = messages.firstIndex(where: { $0.id == id }) {
            messages[idx].text = text
        } else {
            let msg = ChatMessage(role: .user, text: text)
            liveUserMessageID = msg.id
            messages.append(msg)
        }
    }
    
    private func commitUserMessage(_ text: String) {
        guard !text.isEmpty else { return }
        forgetHeardWords()
        if let id = liveUserMessageID, let idx = messages.firstIndex(where: { $0.id == id }) {
            messages[idx].text = text
            liveUserMessageID = nil
        } else {
            appendUserMessage(text)
        }
    }
    
    private func forgetHeardWords() {
        lastWordTask?.cancel(); lastWordTask = nil
        heardWords = nil
        lastWordAt = nil
    }
    
    private func removeLiveUserBubble() {
        forgetHeardWords()
        guard let id = liveUserMessageID else { return }
        liveUserMessageID = nil
        messages.removeAll { $0.id == id }
    }
    
    // MARK: - Le texte de l'agent, au rythme de sa voix
    
    private func show(_ said: [Captions.Caption]) {
        for caption in said {
            if let spokenBubble, spokenBubble.block == caption.block, let idx = messages.firstIndex(where: { $0.id == spokenBubble.id }) {
                messages[idx].text += caption.text
            } else {
                let bubble = ChatMessage(role: .assistant, text: caption.text)
                messages.insert(bubble, at: place(of: caption.block))
                spokenBubble = (caption.block, bubble.id)
            }
        }
    }
    
    /// Un outil se montre dès qu'il part, souvent avant que l'agent ait dit la phrase qui l'annonce : elle passe devant.
    private func place(of block: Captions.Block) -> Int {
        if let tool = block.after, let idx = messages.lastIndex(where: { $0.role == .tool && $0.toolID == tool }) {
            return idx + 1
        }
        // Ce que la personne est en train de dire reste en bas.
        let last = messages.lastIndex { $0.id != liveUserMessageID && (block.after != nil || $0.role != .tool || $0.id == closedAt) }
        return last.map { $0 + 1 } ?? 0
    }
    
    /// Un tour est fini : le suivant s'écrit dessous, même derrière un outil.
    private func closeThread() {
        closedAt = messages.last { $0.id != liveUserMessageID }?.id
    }
    
    /// Tant que du texte attend, il suit ce que le haut-parleur a vraiment joué. Une réponse retenue n'a rien joué.
    private func followTheVoice() {
        guard captionTask == nil, !captions.isEmpty else { return }
        captionTask = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self, !self.captions.isEmpty {
                self.showCaptions(heard: self.audio?.heardMs ?? 0)
                try? await Task.sleep(for: .milliseconds(40))
            }
            self?.captionTask = nil
        }
    }
    
    func showCaptions(heard: Double) {
        show(captions.take(heard: heard))
    }
    
    private static let isoParsers: [ISO8601DateFormatter] = {
        let withMs = ISO8601DateFormatter()
        withMs.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return [withMs, plain]
    }()
    
    static func parseTimestamp(_ s: String) -> Date? {
        for p in isoParsers {
            if let d = p.date(from: s) {
                return d
            }
        }
        return nil
    }
    
    private func appendTopicActivity(_ entries: [JournalEntry]) {
        guard !entries.isEmpty else { return }
        let bubbles: [ChatMessage] = entries.map { e in
            let time = e.ts.flatMap { Self.parseTimestamp($0) } ?? Date()
            if e.kind == "file" {
                return ChatMessage(role: .file, text: e.fileName ?? e.text, time: time,
                                   fileName: e.fileName ?? e.text, filePath: e.filePath,
                                   fileSender: e.role == "assistant" ? .assistant : .user,
                                   source: e.source, sender: e.sender)
            }
            if e.role == "assistant" {
                return ChatMessage(role: .topicReply, text: e.text, time: time)
            }
            return ChatMessage(role: .user, text: e.text, time: time, source: e.source, sender: e.sender)
        }
        // Ce que la personne est en train de dire reste en bas.
        let end = messages.firstIndex { $0.id == liveUserMessageID } ?? messages.endIndex
        messages.insert(contentsOf: bubbles, at: end)
    }
    
    private func handleToolEvent(id: String, name: String?, phase: String?, summary: String?, durationMs: Int?) {
        if phase == "start" {
            messages.append(ChatMessage(role: .tool, text: "", toolID: id, toolName: name ?? "", toolRunning: true))
            return
        }
        guard let idx = messages.lastIndex(where: { $0.role == .tool && $0.toolID == id }) else { return }
        if let summary, !summary.isEmpty {
            messages[idx].toolSummary = summary
        }
        if phase == "end" {
            messages[idx].toolRunning = false
            messages[idx].toolDurationMs = durationMs
        }
    }
    
    private func run(resume: Bool) async {
        let token: String
        do {
            token = try await tokens.accessToken()
        } catch {
            guard !Task.isCancelled, callPresented, connection != .disconnected else { return }
            handleLinkAttemptEnded(retryingIn: Self.reconnectInterval)
            return
        }
        guard !Task.isCancelled, callPresented, connection != .disconnected else { return }
        
        let micAllowed = await answer(to: audioEnvironment.requestMicPermission)
        guard !Task.isCancelled, callPresented, connection != .disconnected else { return }
        guard micAllowed else {
            endReconnect(); micFailure = .denied; connection = .disconnected; return
        }
        // Sans transcription prête sur l'appareil, le serveur transcrit au fil de l'eau : une phrase envoyée d'un bloc ne
        // garderait que sa fin (`soundKept`).
        streamASR = await !answer(to: { await audioEnvironment.transcribesOnDevice(AppLocale.shared.language.locale) })
        guard !Task.isCancelled, callPresented, connection != .disconnected else { return }
        permissionsAsked = true
        do { try audioEnvironment.configureSession() } catch {
            // Pendant une reprise, l'audio peut être refusé un moment (app en arrière-plan) : le délai de reprise tranche.
            guard !resume else {
                handleLinkAttemptEnded(retryingIn: Self.reconnectInterval)
                return
            }
            endReconnect(); micFailure = .unavailable; connection = .disconnected; return
        }
        setupAudio()
        
        let url = configuration.webSocketURL(roomID: roomID ?? "", language: AppLocale.shared.language,
                                             voice: voice, streamASR: streamASR, resume: resume)
        var retryDelay = Self.reconnectInterval
        for await event in client.connect(webSocketRequest(url: url, token: token)) {
            if event == .rejected(httpStatus: 401) {
                tokens.tokenRejected(token)
                retryDelay = .zero
            }
            handle(event)
        }
        let deliberate = (connection == .disconnected)
        if let verdict = terminalNotice, !deliberate {
            terminalNotice = nil
            serverClosing = true
            let deadline = clock.now + .seconds(8)
            while assistantSpeaking, callPresented, !Task.isCancelled, clock.now < deadline {
                try? await Task.sleep(for: .milliseconds(150))
            }
            guard callPresented, !Task.isCancelled else { return }
            stopForTerminal(verdict)
            return
        }
        // La session audio reste active d'un essai à l'autre : en arrière-plan, iOS refuserait de la rouvrir.
        let retries = !deliberate && callPresented
        teardownAudio(keepingSession: retries)
        guard retries else {
            endReconnect()
            connection = .disconnected
            return
        }
        handleLinkAttemptEnded(retryingIn: retryDelay)
    }
    
    /// La première demande attend une personne : le délai de liaison ne court pas pendant qu'elle lit.
    private func answer(to question: () async -> Bool) async -> Bool {
        guard !permissionsAsked else { return await question() }
        linkDeadlineTask?.cancel()
        let allowed = await question()
        if !Task.isCancelled, linkRetrying {
            armLinkDeadline()
        }
        return allowed
    }
    
    func handle(_ event: VoiceTransportEvent) {
        switch event {
        case .connected:
            connection = .connected
            currentTurn = 0
            pings = (0, 0, 0)
            pingsUnderway = []; roundTrip = nil
            tokenRefused = false
            socketEverOpen = true
            startKeepalive()
            startListening()
        case .disconnected(let why):
            log.info("appel coupé: \(why ?? "raison inconnue", privacy: .public)")
        case .rejected(let status):
            switch status {
            case 401 where !tokenRefused:
                tokenRefused = true
            case 401, 403:
                terminalNotice = .noAccess
            default:
                log.error("WS refusé (HTTP \(status, privacy: .public)), nouvelle tentative")
            }
        case .audio(let frame):
            guard !isFromDroppedReply else { return }
            let pcm = decoder.decode(frame)
            receivedMs += Double(pcm.count) / 48
            if !holds(pcm) {
                play(pcm)
            }
        case .message(let msg):
            // Même d'une réponse qu'on n'écoute pas : le son qui suit se lit comme elle le dit.
            if case .replyStart(_, let audio, _) = msg {
                decoder = ReplyDecoder(audio)
            }
            guard !isFromDroppedReply || !msg.isReply else { return }
            handle(msg)
        }
    }
    
    @ObservationIgnored private var currentTurn = 0
    
    private func isCurrentTurn(_ turn: Int?) -> Bool {
        guard let turn else { return true }
        guard turn >= currentTurn else {
            log.info("trame du tour \(turn, privacy: .public) ignorée (tour courant \(self.currentTurn, privacy: .public))")
            return false
        }
        currentTurn = turn
        return true
    }
    
    private func handle(_ msg: ServerMessage) {
        switch msg {
        case .ready(_, let intro):
            log.info("← ready (intro=\(intro, privacy: .public))")
            sessionReady = true
            if !sessionEverReady {
                callStartedAt = callStartedAt ?? Date.now
            }
            sessionEverReady = true
            endReconnect()
            if intro {
                beginIntroWait()
            }
        case .intro(let state):
            if state == "done" {
                endIntroWait()
            }
        case .hangup:
            log.info("← hangup (demandé par l'agent)")
            handleHangupRequest()
        case .transcriptPartial(let text):
            applyPartialTranscript(text.isEmpty ? nil : text)
        case .transcript(let text):
            let now = clock.now
            if let t = tSend {
                perf.info("⏱️ ASR envoi→transcript: \(String(format: "%.0f", ms(t.duration(to: now))), privacy: .public) ms")
            }
            // Le serveur passe à cette phrase : ce qu'il avait écrit pour répondre à la précédente ne se dira pas.
            if awaitingReply {
                resetTurnState()
            }
            commitUserMessage(text)
        case .state(let s):
            handleAgentState(s)
        case .replyStart(_, _, let turn):
            guard isCurrentTurn(turn) else { return }
            if !turnStarted {
                beginAssistantTurn()
            } else {
                heldReply?.complete = false
                audio?.expectMoreSound()
            }
            captions.begin(turn: turn, after: receivedMs)
        case .captions(let pieces, let turn):
            show(captions.receive(pieces, turn: turn))
            followTheVoice()
        case .replyEnd(_, let turn):
            let now = clock.now
            guard isCurrentTurn(turn) else { return }
            if let s = tSend {
                perf.info("⏱️ TOTAL envoi→reply_end: \(String(format: "%.0f", ms(s.duration(to: now))), privacy: .public) ms")
            }
            if heldReply != nil {
                heldReply?.complete = true
            } else {
                audio?.endOfStream()
            }
        case .replyInterrupted(let turn):
            guard !awaitingReply else {
                log.info("reply_interrupted ignoré — j'attends la réponse d'un tour PLUS RÉCENT")
                return
            }
            guard isCurrentTurn(turn) else { return }
            replyCutShort()
        case .tool(let id, let name, let phase, let summary, let durationMs):
            handleToolEvent(id: id, name: name, phase: phase, summary: summary, durationMs: durationMs)
        case .resync(let ok, _, let error):
            log.info("← resync ok=\(ok, privacy: .public) err=\(error ?? "-", privacy: .public)")
        case .topicActivity(let entries):
            log.info("← topic_activity: \(entries.count) entrée(s)")
            appendTopicActivity(entries)
        case .error(let code, let turn):
            log.error("← error: \(code, privacy: .public)")
            guard isCurrentTurn(turn) else { return }
            let verdict = CallNotice(serverError: code)
            notice = verdict
            if verdict.endsCall {
                terminalNotice = verdict
                serverClosing = true
                closeIfServerDoesNot()
                removeLiveUserBubble()
                if code == "access_revoked" {
                    audio?.stopPlayback()
                    endAssistantTurn()
                }
            } else {
                replyCutShort()
            }
        case .pong:
            pings.answered += 1
            if !pingsUnderway.isEmpty {
                roundTrip = pingsUnderway.removeFirst().duration(to: clock.now)
            }
        case .unknown:
            break
        }
    }
    
    /// Le serveur ferme lui-même après une erreur qui met fin à l'appel ; sinon, le micro resterait ouvert.
    private func closeIfServerDoesNot() {
        Task { [weak self] in
            guard let wait = self?.serverCloseMaxWait else { return }
            try? await Task.sleep(for: wait)
            guard let self, self.serverClosing, self.connection == .connected else { return }
            self.client.close()
        }
    }
    
    @ObservationIgnored var serverCloseMaxWait = Duration.seconds(10)
    
    private func beginAssistantTurn() {
        turnStarted = true
        awaitingReply = false
        notice = nil
        introShieldReleaseTask?.cancel(); introShieldReleaseTask = nil
        introShield = introWaiting
        endIntroWait()
        tReplyStart = clock.now
        gotFirstAudio = false
        assistantAudible = false
        assistantSpeaking = true
        replyCount += 1
        // La réponse d'avant n'ira pas au bout de son son, sans que la personne l'ait coupée : elle se lit.
        show(captions.finish())
        receivedMs = 0
        audio?.beginPlayback()
        if !echoSettled, audio?.knowsLoudspeaker != true {
            log.info("barge-in désarmé (chauffe AEC sans mesure de l'écho, réponse \(self.replyCount)/\(self.bargeInWarmupTurns))")
        }
        audio?.setAssistantSpeaking(!introShield, echoSettled: echoSettled)
    }
    
    private func endAssistantTurn() {
        closeThread()
        assistantSpeaking = false
        assistantAudible = false
        if introShield {
            introShieldReleaseTask?.cancel()
            // L'accueil joué en entier a mesuré l'écho : le micro sait qui parle. Sinon, on laisse la pièce se taire.
            if let audio, audio.knowsLoudspeaker, !audio.playbackPending {
                firstRank = audio.voice.rank
                audio.greetingEnded()
                introShield = false
            } else {
                introShieldReleaseTask = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(1500))
                    guard let self, !Task.isCancelled else { return }
                    self.introShield = false
                }
            }
        }
        awaitingReply = false
        forgetHeldReply()
        audio?.setAssistantSpeaking(false)
        turnStarted = false
        setActivity(.idle)
        // Un au revoir qui n'ira pas au bout : l'appel se termine quand même.
        if hangupPending {
            armHangupWatchdog()
        }
    }
    
    private func resetTurnState() {
        turnStarted = false
        captions.drop()
    }
    
    // MARK: - Activité de l'agent (state: tooling / responding)
    
    private func handleAgentState(_ raw: String) {
        switch raw {
        case "tooling": setActivity(.tooling)
        case "responding": setActivity(.responding)
        default:
            log.error("state inconnu: \(raw, privacy: .public) → responding")
            setActivity(.responding)
        }
    }
    
    private func setActivity(_ next: AgentActivity) {
        if next == .responding, activity == .tooling, let shown = toolingShownAt {
            let elapsed = shown.duration(to: clock.now)
            if elapsed < toolingMinDisplay {
                let remaining = toolingMinDisplay - elapsed
                deferredResponding?.cancel()
                deferredResponding = Task { [weak self] in
                    try? await Task.sleep(for: remaining)
                    guard let self, !Task.isCancelled else { return }
                    if self.activity == .tooling {
                        self.applyActivity(.responding)
                    }
                }
                return
            }
        }
        deferredResponding?.cancel(); deferredResponding = nil
        applyActivity(next)
    }
    
    private func applyActivity(_ next: AgentActivity) {
        guard activity != next else { return }
        activity = next
        switch next {
        case .tooling:
            toolingShownAt = clock.now
            audio?.setAssistantSpeaking(false)
        case .responding:
            if assistantSpeaking {
                audio?.setAssistantSpeaking(!introShield, echoSettled: echoSettled)
            }
        case .idle:
            toolingShownAt = nil
        }
    }
    
    private var echoSettled: Bool {
        replyCount > bargeInWarmupTurns
    }
    
    func handlePlaybackFinished() {
        show(captions.finish())
        guard assistantSpeaking else { return }
        endAssistantTurn()
        if hangupPending {
            performPendingHangup()
        }
    }
    
    // MARK: - Raccrochage demandé par l'agent
    
    @ObservationIgnored private var hangupPending = false
    @ObservationIgnored private var hangupWatchdog: Task<Void, Never>?
    @ObservationIgnored var hangupMaxWait = Duration.seconds(8)
    
    private func handleHangupRequest() {
        guard callPresented, !hangupPending else { return }
        hangupPending = true
        armHangupWatchdog()
        if !assistantSpeaking {
            performPendingHangup()
        }
    }
    
    private func armHangupWatchdog() {
        hangupWatchdog?.cancel()
        hangupWatchdog = Task { @MainActor [weak self] in
            guard let wait = self?.hangupMaxWait else { return }
            try? await Task.sleep(for: wait)
            // Un au revoir retenu : la personne parle encore, on ne raccroche pas sur elle.
            guard let self, !Task.isCancelled, self.hangupPending, self.heldReply == nil else { return }
            log.info("raccrochage : la fin de lecture n'est pas venue → on coupe quand même")
            self.performPendingHangup()
        }
    }
    
    private func cancelPendingHangup() {
        guard hangupPending else { return }
        hangupPending = false
        hangupWatchdog?.cancel(); hangupWatchdog = nil
        log.info("raccrochage annulé — tu as repris la parole")
    }
    
    private func performPendingHangup() {
        guard hangupPending else { return }
        hangupPending = false
        hangupWatchdog?.cancel(); hangupWatchdog = nil
        guard callPresented else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, self.callPresented else { return }
            log.info("raccrochage demandé par l'agent → fin d'appel")
            self.endReason = .agent
            self.endCall()
        }
    }
    
    // MARK: - Barge-in
    
    private var introShield = false
    /// La première phrase qui puisse partir : celles d'avant se sont closes pendant l'accueil.
    @ObservationIgnored private var firstRank = 0
    @ObservationIgnored private var introShieldReleaseTask: Task<Void, Never>?
    
    /// Sans rang, la phrase ne vient pas du micro.
    private func isFromGreeting(_ voice: VoiceAudio.Voice) -> Bool {
        voice.rank > 0 && voice.rank < firstRank
    }
    
    public var introInProgress: Bool {
        introWaiting || introShield
    }
    
    private func handleBargeIn() {
        guard assistantSpeaking else { return }
        cancelPendingHangup()
        guard !introShield, !micMuted, activity != .tooling else { return }
        // Seul un tampon joué en entier compte ; or zéro dit au serveur que rien ne s'est entendu.
        let playedMs = audio.map { max($0.playedMs, 1) }
        silenceAssistant()
        Task { try? await client.send(.interrupt(playedMs: playedMs)) }
    }
    
    private func silenceAssistant() {
        forgetHeldReply()
        captions.drop()
        closeThread()
        assistantSpeaking = false
        assistantAudible = false
        setActivity(.idle)
        audio?.setAssistantSpeaking(false)
        turnStarted = false
        audio?.stopPlayback()
        notice = nil
    }
    
    // MARK: - Audio
    
    private func setupAudio() {
        firstRank = 0
        guard let a = audioEnvironment.makeEngine(audioConfig(), AppLocale.shared.language.locale,
                                                  !streamASR, streamASR) else {
            audio = nil
            return
        }
        log.info("ASR \(self.streamASR ? "distante" : "appareil", privacy: .public)")
        a.resume(measures: measures)
        // La phrase close cesse d'être attendue au moment, et sur le fil, où son sort se décide.
        a.onUtterance = { [weak self, weak a] data in
            Task { @MainActor in
                guard let self else { return }
                let said = a?.takeClosedSentence() ?? .init()
                guard !self.isFromGreeting(said) else { return }
                await self.sendUtterance(data, quiet: said.quiet)
            }
        }
        a.onUtteranceText = { [weak self, weak a] text, audioFallback in
            Task { @MainActor in await self?.sendUtterance(text: text, audioFallback: audioFallback, saidBy: a?.takeClosedSentence() ?? .init()) }
        }
        a.onPartialTranscript = { [weak self] text in
            Task { @MainActor [weak self] in self?.applyPartialTranscript(text) }
        }
        let live = sendInOrder(from: a)
        a.onAudioChunk = { live.yield(.chunk($0)) }
        a.onStreamFlush = { live.yield(.flush) }
        a.onStreamDiscard = { live.yield(.discard) }
        a.onLevel = { [weak self] level in
            Task { @MainActor [weak self] in self?.applyMicLevel(level) }
        }
        a.onOutputLevel = { [weak self] level in
            Task { @MainActor [weak self] in self?.applyOutputLevel(level) }
        }
        a.onBargeInArmed = { [weak self] armed in
            Task { @MainActor [weak self] in self?.bargeInArmed = armed }
        }
        a.onBargeIn = { [weak self] in
            Task { @MainActor [weak self] in self?.handleBargeIn() }
        }
        a.onCrossTalk = { [weak self] talk in
            Task { @MainActor [weak self] in self?.report(talk) }
        }
        a.onUserSpeaking = { [weak self] on in
            Task { @MainActor [weak self] in self?.reportUserSpeaking(on) }
        }
        a.onPlaybackFinished = { [weak self, weak a] in
            Task { @MainActor [weak self, weak a] in
                guard a?.takePlaybackFinished() == true else { return }
                self?.handlePlaybackFinished()
            }
        }
        a.onAudioInterrupted = { [weak self] in
            Task { @MainActor [weak self] in self?.handleAudioInterrupted() }
        }
        a.onAudioReset = { [weak self] in
            Task { @MainActor [weak self] in self?.handleAudioReset() }
        }
        a.onAudioResumable = { [weak self] in
            Task { @MainActor [weak self] in self?.handleAudioResumable() }
        }
        audio = a
    }
    
    private enum LiveSound {
        case chunk(Data)
        case flush
        case discard
    }
    
    @ObservationIgnored private var liveSound: AsyncStream<LiveSound>.Continuation?
    
    /// Le son transcrit par le serveur part morceau par morceau, dans l'ordre où il a été dit : une tâche par morceau
    /// les mélangerait.
    private func sendInOrder(from audio: VoiceAudio) -> AsyncStream<LiveSound>.Continuation {
        liveSound?.finish()
        let (sounds, live) = AsyncStream<LiveSound>.makeStream()
        liveSound = live
        Task { [weak self, weak audio] in
            for await sound in sounds {
                guard let self else { return }
                switch sound {
                case .chunk(let data):
                    guard !self.serverClosing else { continue }
                    try? await self.client.send(.audioChunk(data))
                case .flush:
                    let said = audio?.takeClosedSentence()
                    await self.sendStreamFlush(quiet: said?.quiet)
                case .discard:
                    try? await self.client.send(.discard)
                }
            }
        }
        return live
    }
    
    private func applyOutputLevel(_ raw: Float) {
        outputLevel = min(raw * 4, 1)
    }
    
    private func applyMicLevel(_ raw: Float) {
        let scaled = min(raw * 6, 1)
        let k: Float = scaled > micLevel ? 0.5 : 0.12
        micLevel += (scaled - micLevel) * k
    }
    
    private func handleAudioInterrupted() {
        log.info("audio réquisitionné par le système → micro fermé")
        listening = false
        micFailure = .interrupted
        micLevel = 0; outputLevel = 0; bargeInArmed = false
        // Le son qui restait est perdu : son texte se lit.
        show(captions.finish())
        if assistantSpeaking {
            endAssistantTurn()
        }
    }
    
    /// Le service audio d'iOS a redémarré : l'ancien moteur ne sert plus à rien.
    private func handleAudioReset() {
        guard connection == .connected else { return }
        show(captions.finish())
        if assistantSpeaking {
            endAssistantTurn()
        }
        teardownAudio()
        setupAudio()
        startListening()
    }
    
    private func handleAudioResumable() {
        guard connection != .disconnected else { return }
        startListening()
    }
    
    private func audioConfig() -> VoiceAudio.Config {
        .init(pushToTalk: false, threshold: 0.018, silenceTimeout: 4.0, minUtterance: 0.3,
              maxUtterance: 480.0, bargeIn: true, bargeInOnset: 0.18,
              bargeInThreshold: 0.06, endOfTurnThreshold: 0.5)
    }
    
    public private(set) var notice: CallNotice?
    
    public var acceptsSpeech: Bool {
        connection == .connected && !serverClosing && sessionReady && !introInProgress && activity != .tooling
    }
    
    private var speechBlockedReason: String {
        if connection != .connected {
            return "hors connexion"
        }
        if serverClosing {
            return "appel fermé par le serveur"
        }
        if !sessionReady {
            return "session pas confirmée"
        }
        if introWaiting {
            return "mot d'accueil en préparation"
        }
        if introShield {
            return "mot d'accueil en cours (étalonnage AEC)"
        }
        if activity == .tooling {
            return "agent en tooling"
        }
        return "-"
    }
    
    public private(set) var micFailure: MicFailure?
    @ObservationIgnored private var micRetried = false
    
    public func startListening() {
        guard let audio else { return }
        // Avant le démarrage : pas un son ne doit partir d'un micro coupé.
        audio.setMuted(micMuted)
        do {
            try audioEnvironment.configureSession()
            try audio.start()
            listening = true
            micFailure = nil
        } catch {
            listening = false
            micFailure = MicFailure(error)
            log.error("Moteur audio: démarrage impossible — code \((error as NSError).code)")
            scheduleMicRetry()
        }
    }
    
    private func scheduleMicRetry() {
        guard !micRetried else { return }
        micRetried = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard let self, !self.listening, self.connection == .connected else { return }
            self.startListening()
        }
    }
    
    // MARK: - Micro coupé (mute)
    
    public func setMicMuted(_ v: Bool) {
        guard micMuted != v else { return }
        micMuted = v
        audio?.setMuted(v)
        if v {
            micLevel = 0; outputLevel = 0; bargeInArmed = false
        }
    }
    
    public func toggleMicMuted() {
        setMicMuted(!micMuted)
    }
    
    private func reportUserSpeaking(_ on: Bool) {
        guard connection == .connected, !serverClosing else { return }
        let previous = speakingChain
        speakingChain = Task { [weak self] in
            await previous?.value
            try? await self?.client.send(.speaking(on))
        }
    }
    
    @ObservationIgnored private var speakingChain: Task<Void, Never>?
    
    private func sendStreamFlush(quiet: Double?) async {
        guard acceptsSpeech else {
            log.info("flush ignoré (\(self.speechBlockedReason, privacy: .public))")
            removeLiveUserBubble()
            try? await client.send(.discard)
            return
        }
        let dropped = takeTheFloor(words: heardWords != nil)
        awaitingReply = true
        notice = nil
        tSend = clock.now
        quietBeforeSending = quiet
        tReplyStart = nil; gotFirstAudio = false
        assistantAudible = false; lastLatencyMs = nil
        resetTurnState()
        do {
            try await send(.flush, droppingReply: dropped)
        } catch {
            log.error("Flush streaming échoué")
            notice = .sendFailed
            awaitingReply = false
        }
    }
    
    func sendUtterance(text: String?, audioFallback: Data, saidBy voice: VoiceAudio.Voice = .init()) async {
        guard acceptsSpeech, !isFromGreeting(voice) else {
            log.info("utterance ignorée (\(self.speechBlockedReason, privacy: .public))")
            removeLiveUserBubble()
            return
        }
        guard let text, !text.isEmpty else {
            removeLiveUserBubble()
            // Aucun mot reconnu : un bruit, s'il est trop court pour une phrase (sans son à envoyer) ou s'il couvrait une réponse que personne n'avait encore entendue.
            // Peut-être un bruit : l'échange en cours ne se mesure plus, il compterait depuis lui.
            if !audioFallback.isEmpty, !replyUnheard, voice.rank != noiseRank {
                await sendUtterance(audioFallback)
            }
            return
        }
        let dropped = takeTheFloor(words: true)
        commitUserMessage(text)
        awaitingReply = true
        notice = nil
        tSend = clock.now
        quietBeforeSending = voice.quiet
        tReplyStart = nil; gotFirstAudio = false; assistantAudible = false; lastLatencyMs = nil
        resetTurnState()
        do {
            try await send(.utterance(text), droppingReply: dropped)
        } catch {
            log.error("Envoi texte échoué → fallback audio")
            await sendUtterance(audioFallback, quiet: voice.quiet)
        }
    }
    
    /// `quiet` : depuis son dernier mot, en secondes.
    func sendUtterance(_ data: Data, quiet: Double? = nil) async {
        guard acceptsSpeech else {
            log.info("utterance audio ignorée (\(self.speechBlockedReason, privacy: .public))")
            return
        }
        let dropped = takeTheFloor(words: false)
        awaitingReply = true
        notice = nil
        tSend = clock.now
        quietBeforeSending = quiet
        tReplyStart = nil; gotFirstAudio = false; assistantAudible = false; lastLatencyMs = nil
        resetTurnState()
        do {
            try await send(.audio(data), droppingReply: dropped)
        } catch {
            log.error("Envoi audio échoué")
            notice = .sendFailed
            awaitingReply = false
        }
    }
    
    public func pttBegin() {
        if assistantSpeaking {
            handleBargeIn()
        }
        audio?.pttBegin()
    }
    
    public func pttEnd() {
        audio?.pttEnd()
    }
    
    private func teardownAudio(keepingSession: Bool = false) {
        forgetHeldReply()
        captions.drop()
        // Les tours repartent de zéro avec la connexion : le prochain n'est pas la suite de cette bulle.
        spokenBubble = nil
        noiseRank = nil
        if let audio {
            measures = audio.finishMeasures()
        }
        audio?.stop(); audio = nil
        liveSound?.finish(); liveSound = nil
        turnStarted = false
        if !keepingSession {
            audioEnvironment.deactivateSession()
        }
        listening = false
        micLevel = 0; outputLevel = 0; bargeInArmed = false
        micFailure = nil; micRetried = false
    }
    
    // MARK: - Pièces jointes de l'appel (`topic_activity`)
    
    public var previewURL: URL?
    public private(set) var downloadingFilePath: String?
    public var downloadError: String?
}

// MARK: - Fichiers de l'appel, affichage

public extension CallModel {
    var visualInput: VisualInput {
        VisualInput(connection: connection, micMuted: micMuted, assistantSpeaking: assistantSpeaking,
                    tooling: activity == .tooling, introWaiting: introWaiting, listening: listening,
                    pushToTalk: pushToTalk, bargeIn: bargeIn, bargeInArmed: bargeInArmed,
                    micFailure: micFailure, sessionReady: sessionReady, awaitingReply: awaitingReply,
                    assistantAudible: assistantAudible, notice: notice, reconnecting: reconnecting)
    }
    
    internal static var attachmentsDirectory: URL {
        FileManager.default.temporaryDirectory.appending(path: "voice-attachments", directoryHint: .isDirectory)
    }
    
    internal static func clearAttachments() {
        try? FileManager.default.removeItem(at: attachmentsDirectory)
    }
    
    internal static func attachmentFile(roomID: String, path: String, name: String) -> URL {
        let key = SHA256.hash(data: Data("\(roomID)\n\(path)".utf8))
            .prefix(12).map { String(format: "%02x", $0) }.joined()
        let safeName = name.replacingOccurrences(of: "/", with: "_")
        return attachmentsDirectory.appending(path: key, directoryHint: .isDirectory)
            .appending(path: safeName.isEmpty ? "fichier" : safeName)
    }
    
    func openAttachment(_ message: ChatMessage) {
        guard let path = message.filePath, !path.isEmpty, let roomID, downloadingFilePath == nil else { return }
        let tmp = Self.attachmentFile(roomID: roomID, path: path, name: message.fileName ?? message.text)
        let dir = tmp.deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: tmp.path) {
            previewURL = tmp
            return
        }
        downloadingFilePath = path
        let url = configuration.attachmentURL(roomID: roomID, path: path)
        let fetch = fetch
        Task {
            do {
                let data = try await VoiceHTTP.load(VoiceHTTP.request(url, timeout: 60), with: tokens, fetch: fetch)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try data.write(to: tmp, options: .atomic)
                downloadingFilePath = nil
                previewURL = tmp
            } catch {
                downloadingFilePath = nil
                switch error {
                case VoiceRequestError.server(status: 404):
                    downloadError = tr("Fichier introuvable sur le serveur (il a peut-être été supprimé).", "File not found on the server (it may have been deleted).", "Archivo no encontrado en el servidor (puede que se haya eliminado).")
                case let e as VoiceRequestError:
                    downloadError = e.message
                default:
                    downloadError = tr("Échec du téléchargement.", "Download failed.", "Error en la descarga.")
                }
            }
        }
    }
}

// MARK: - Réponse retenue

extension CallModel {
    /// L'agent a commencé à répondre et rien ne s'est encore entendu.
    private var replyUnheard: Bool {
        assistantSpeaking && !assistantAudible
    }
    
    /// La personne a la parole quand la réponse arrive : son son attend. L'accueil, lui, joue toujours.
    private func holds(_ pcm: Data) -> Bool {
        if heldReply == nil {
            guard replyUnheard, !introShield, let audio, audio.voice.hasTheFloor else { return false }
            log.info("réponse retenue : la personne a la parole")
            heldReply = HeldReply(since: clock.now)
            report(audio.crossTalk(.held))
            holdTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(50))
                    guard let self, let voice = self.audio?.voice, !Task.isCancelled else { return }
                    guard self.heldReply?.canPlay(over: voice, lastWordAt: self.lastWordAt, now: self.clock.now) == true else { continue }
                    if voice.speech > 0 {
                        self.noiseRank = voice.rank
                    }
                    self.playHeldReply()
                }
            }
        }
        heldReply?.sound.append(pcm)
        return true
    }
    
    private func forgetHeldReply() {
        holdTask?.cancel(); holdTask = nil
        heldReply = nil
    }
    
    private func playHeldReply() {
        guard let held = heldReply else { return }
        log.info("réponse retenue : aucune phrase ne vient, elle se joue")
        // Ce délai-là est le nôtre, pas celui du trajet.
        quietBeforeSending = nil
        forgetHeldReply()
        for pcm in held.sound {
            play(pcm)
        }
        if held.complete {
            audio?.endOfStream()
        }
        if hangupPending {
            armHangupWatchdog()
        }
    }
    
    /// Le serveur ne dira plus rien de cette réponse. Retenue, ce qui en est arrivé attend encore son tour.
    private func replyCutShort() {
        guard heldReply != nil else {
            // Une fois joué ce qui en est arrivé, le reste se lit : sa voix a pu lâcher.
            audio?.endOfStream()
            endAssistantTurn()
            return
        }
        heldReply?.complete = true
        setActivity(.idle)
    }
    
    /// Une phrase part : l'agent se tait. Vrai si rien ne s'est entendu de sa réponse.
    /// `words` : des mots ont été reconnus. Sans eux, une réponse encore attendue peut n'avoir été couverte que d'un
    /// bruit : au serveur de le dire.
    private func takeTheFloor(words: Bool) -> Bool {
        let dropped = replyUnheard || (words && awaitingReply)
        if dropped {
            pings.sent += 1
            pings.afterDroppedReply = pings.sent
        }
        if assistantSpeaking {
            silenceAssistant()
        }
        cancelPendingHangup()
        return dropped
    }
    
    private func send(_ sentence: ClientFrame, droppingReply: Bool) async throws {
        // Avant la phrase : le serveur apprend que rien ne s'est entendu de sa réponse, pour la joindre à la précédente.
        // Même si rien n'en est arrivé ici : ses premiers mots sont peut-être en route.
        if droppingReply {
            try await client.send(.interrupt(playedMs: 0))
        }
        try await client.send(sentence)
        // Après elle : au pong, il a tourné la page.
        if droppingReply {
            try await sendPing()
        }
    }
    
    private var isFromDroppedReply: Bool {
        pings.answered < pings.afterDroppedReply
    }
    
    /// Une fois par seconde au plus.
    private func report(_ talk: CrossTalk) {
        guard connection == .connected, !serverClosing else { return }
        let now = clock.now
        if let last = crossTalkSentAt, last.duration(to: now) < .seconds(1) {
            return
        }
        crossTalkSentAt = now
        let reply = replyCount
        Task { try? await client.send(.crossTalk(talk, reply: reply)) }
    }
}

// MARK: - Le temps que prend un échange

extension CallModel {
    private func play(_ pcm: Data) {
        if !gotFirstAudio, let t = tReplyStart {
            gotFirstAudio = true
            assistantAudible = true
            let now = clock.now
            perf.info("⏱️ TTS reply→1er son: \(String(format: "%.0f", ms(t.duration(to: now))), privacy: .public) ms")
            if let s = tSend {
                let latency = ms(s.duration(to: now))
                perf.info("⏱️ LATENCE fin de parole → 1er son: \(String(format: "%.0f", latency), privacy: .public) ms")
                lastLatencyMs = Int(latency.rounded())
                reportDelay(start: ms(s.duration(to: t)), sound: latency)
            }
        }
        audio?.enqueue(pcm)
    }
    
    /// Une fois par phrase envoyée. Une annonce, qui ne répond à personne, ne compte pas.
    private func reportDelay(start: Double, sound: Double) {
        guard let quiet = quietBeforeSending else { return }
        quietBeforeSending = nil
        let delay = ExchangeDelay(turn: currentTurn, quiet: Int((quiet * 1000).rounded()), start: Int(start.rounded()),
                                  sound: Int(sound.rounded()), ping: roundTrip.map { Int(ms($0).rounded()) })
        Task { try? await client.send(.delay(delay)) }
    }
    
    private func sendPing() async throws {
        pingsUnderway.append(clock.now)
        try await client.send(.ping)
    }
}
