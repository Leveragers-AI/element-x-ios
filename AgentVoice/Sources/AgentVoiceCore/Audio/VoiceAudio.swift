import AVFoundation
import os
import QuartzCore

private let log = Logger(subsystem: "com.leveragers.agentvoice", category: "audio")

final class VoiceAudio: @unchecked Sendable {
    struct Config: Sendable {
        var pushToTalk: Bool
        var threshold: Double
        var silenceTimeout: Double
        var minUtterance: Double
        var maxUtterance: Double
        var soundKept = 30.0
        var bargeIn: Bool
        var bargeInOnset: Double
        var bargeInGrace = 0.4
        var bargeInThreshold = 0.06
        var endOfTurnThreshold = 0.5
    }
    
    var onUtterance: (@Sendable (Data) -> Void)?
    /// Sans texte : la transcription a marché, et n'a trouvé aucun mot.
    var onUtteranceText: (@Sendable (String?, Data) -> Void)?
    var onPartialTranscript: (@Sendable (String?) -> Void)?
    var onLevel: (@Sendable (Float) -> Void)?
    
    var onAudioChunk: (@Sendable (Data) -> Void)?
    var onStreamFlush: (@Sendable () -> Void)?
    var onStreamDiscard: (@Sendable () -> Void)?
    
    var onOutputLevel: (@Sendable (Float) -> Void)?
    
    var onBargeInArmed: (@Sendable (Bool) -> Void)?
    var onBargeIn: (@Sendable () -> Void)?
    /// Une voix a croisé celle de l'agent : ce que le micro et le haut-parleur en savent, pour régler les seuils.
    var onCrossTalk: (@Sendable (CrossTalk) -> Void)?
    
    /// Répété tant que la personne parle : sans nouvelles, le serveur finit par croire qu'elle s'est tue.
    var onUserSpeaking: (@Sendable (Bool) -> Void)?
    var onPlaybackFinished: (@Sendable () -> Void)?
    
    var onAudioInterrupted: (@Sendable () -> Void)?
    var onAudioReset: (@Sendable () -> Void)?
    
    var onAudioResumable: (@Sendable () -> Void)?
    
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let micFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    private let playFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!
    private var converter: AVAudioConverter?
    private let sr = 16000.0
    
    private var config: Config
    private var running = false
    private var playLeftover = Data()
    
    private var playCursor: Double = 0
    
    private var playGeneration: UInt64 = 0
    
    private var _muted = false
    private var muteApplied = false
    
    private let transcriber: SpeechTranscribing?
    private var segmentActive = false
    
    private let streamASR: Bool
    private var streamActive = false
    private var preRollPCM: [[Int16]] = []
    
    /// La probabilité que la phrase soit finie ; `nil` s'il n'a pas pu juger.
    typealias EndOfTurn = @Sendable (_ int16: [Int16]) async -> Float?
    private let endOfTurn: EndOfTurn?
    private var endOfTurnEvaluating = false
    private var _eouFailures = 0
    private let eouFailuresBeforeDegraded = 2
    private let degradedSilenceTimeout = 1.5
    private var endOfTurnHealthy: Bool {
        lock.withLock { _eouFailures < eouFailuresBeforeDegraded }
    }
    
    private enum TurnDecision { case flush, continueListening }
    private var _pendingTurnDecision: TurnDecision?
    /// Jugée finie : elle part quand le silence a duré `TurnPatience`.
    private var turnFinished = false
    private var _evalGen = 0
    private var samplesSinceLastEval = 0
    private var firstEval = true
    private let firstEvalAfter = 0.4
    private let reevalAfter = 0.5
    
    private var preRoll: [AVAudioPCMBuffer] = []
    private let preRollMax = 8
    private var buffersSinceVoice = 0
    private var configObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var resetObserver: NSObjectProtocol?
    private var interrupted = false
    private var acceptingAudio = false
    
    private var isSpeaking = false
    private var utterance: RecentSound
    private var utteranceLength = 0
    private var silenceCount = 0
    private var speechCount = 0
    private var speechSinceRealPause = 0
    private let realPauseMin = 0.15
    private let longSpeechMin = 5.0
    private var loudCount = 0
    /// Dans la phrase en cours, quelqu'un a parlé plus fort que l'écho de l'agent.
    private var heardAVoice = false
    private var candidateCount = 0
    private let onsetMin = 0.12
    private var speechBeforeAssistant: Int?
    static let preexistingSpeechMin = 0.4
    private var userSpeakingNotified = false
    private var samplesSinceReminder = 0
    private let speakingReminder = 10.0
    
    private let lock = NSLock()
    private var _assistantSpeaking = false
    private var _bargeInFired = false
    private var _pttActive = false
    private var _pendingPlayback = 0
    private var _streamEnded = false
    private var _playedFrames: AVAudioFramePosition = 0
    private var _countingPlayback = false
    private var _clock = PlaybackClock()
    /// Une lecture arrêtée rend encore ses tampons, après coup : ils ne comptent pas dans la suivante.
    private var _playback = 0
    private var _finished = false
    private var _bargeInReadyAt: Double?
    private var _bargeInArmedNotified = false
    private var _awaitingFirstSound = false
    private var _assistantHeard = false
    private var _forgetsGreeting = false
    private var _greetingFadesUntil = 0.0
    private var _echoSettled = false
    private var _cut: AgentCut
    private var _voice = Voice(rank: 1)
    private var _closed: [(voice: Voice, endedAt: Double)] = []
    private var delivery: Task<Void, Never>?
    private var convInFmt: AVAudioFormat?
    private let now: @Sendable () -> Double
    
    init(config: Config, asrLocale: Locale, localASR: Bool, streamASR: Bool = false,
         endOfTurn: EndOfTurn?, transcriber: SpeechTranscribing? = nil, now: @escaping @Sendable () -> Double = CACurrentMediaTime) {
        self.config = config
        self.now = now
        utterance = RecentSound(limit: Int(config.soundKept * sr))
        _cut = AgentCut(unmeasured: config.bargeInThreshold)
        self.transcriber = transcriber ?? (localASR ? TranscriberFactory.make(locale: asrLocale) : nil)
        self.streamASR = streamASR
        if !localASR {
            log.info("ASR on-device DÉSACTIVÉE par réglage → transcription distante\(streamASR ? " (streaming)" : " (batch)")")
        }
        self.endOfTurn = endOfTurn
        self.transcriber?.onPartial = { [weak self] text in
            guard let self, self.segmentActive else { return }
            self.onPartialTranscript?(text)
        }
    }
    
    /// `echoSettled` : l'annulation d'écho a eu le temps de faire ses preuves, l'agent peut être coupé sans mesure.
    func setAssistantSpeaking(_ v: Bool, echoSettled: Bool = false) {
        lock.withLock {
            _assistantSpeaking = v
            _echoSettled = echoSettled
            if v {
                _bargeInFired = false
                _bargeInReadyAt = nil
                _awaitingFirstSound = true
            } else {
                _bargeInReadyAt = nil
                _awaitingFirstSound = false
            }
        }
    }
    
    /// L'accueil vient de finir de jouer : son écho n'est pas une phrase, ce que la personne dit en est une.
    func greetingEnded() {
        lock.withLock {
            _forgetsGreeting = true
            _greetingFadesUntil = now() + AgentCut.echoTail
        }
    }
    
    private func markFirstSoundPlayed() {
        lock.withLock {
            guard _awaitingFirstSound else { return }
            _awaitingFirstSound = false
            _bargeInReadyAt = now() + config.bargeInGrace
        }
    }
    
    private func refreshBargeInArmed() {
        let armed = assistantSpeaking && config.bargeIn && bargeInReady
        let changed = lock.withLock { () -> Bool in
            guard armed != _bargeInArmedNotified else { return false }
            _bargeInArmedNotified = armed
            return true
        }
        if changed {
            onBargeInArmed?(armed)
        }
    }
    
    private func setUserSpeaking(_ v: Bool) {
        guard v != userSpeakingNotified else { return }
        userSpeakingNotified = v
        samplesSinceReminder = 0
        onUserSpeaking?(v)
    }
    
    // MARK: - Voix de la personne et voix de l'agent
    
    /// La phrase en cours, telle que le fil principal peut la lire ; sans parole entre deux phrases.
    struct Voice: Sendable, Equatable {
        /// Son rang dans l'appel.
        var rank = 0
        /// Parole entendue, en secondes.
        var speech = 0.0
        /// L'instant où elle a le plus dépassé (ou approché) le seuil de coupure.
        var loudest = CrossLevels()
        /// Une phrase d'avant est close, et ce qu'elle disait n'est pas encore connu.
        var awaitsText = false
        /// Le temps écoulé depuis son dernier mot quand elle est prise pour partir, en secondes.
        var quiet: Double?
        
        var hasTheFloor: Bool {
            speech > 0 || awaitsText
        }
        
        mutating func hears(_ levels: CrossLevels, speech: Double) {
            self.speech = speech
            if levels.mic * loudest.threshold >= loudest.mic * levels.threshold {
                loudest = levels
            }
        }
    }
    
    var voice: Voice {
        lock.withLock {
            var voice = _voice
            voice.awaitsText = !_closed.isEmpty
            return voice
        }
    }
    
    /// Le modèle tient ce que disait la plus ancienne phrase close, dans l'ordre où elles ont été dites.
    func takeClosedSentence() -> Voice {
        lock.withLock {
            guard !_closed.isEmpty else { return Voice() }
            var (voice, endedAt) = _closed.removeFirst()
            voice.quiet = now() - endedAt
            return voice
        }
    }
    
    /// Ce que ce moteur sait de l'écho, réponse en cours comprise : le suivant le reçoit si l'appel reprend.
    func finishMeasures() -> [AudioRoute: AgentCut.Measure] {
        lock.withLock {
            _cut.agentStops()
            return _cut.measures
        }
    }
    
    func resume(measures: [AudioRoute: AgentCut.Measure]) {
        lock.withLock { _cut.measures = measures }
    }
    
    /// Sait-on déjà distinguer une voix de l'écho, sans attendre que l'annulation d'écho ait fait ses preuves ?
    var knowsLoudspeaker: Bool {
        lock.withLock { _cut.isKnown }
    }
    
    func setRoute(_ route: AudioRoute) {
        lock.withLock { _cut.route = route }
    }
    
    func crossTalk(_ event: CrossTalk.Event, levels: CrossLevels? = nil) -> CrossTalk {
        lock.withLock {
            let voice = _voice.speech > 0 ? _voice : _closed.last?.voice ?? _voice
            return CrossTalk(event: event, levels: levels ?? voice.loudest, ms: Int((voice.speech * 1000).rounded()), route: _cut.route)
        }
    }
    
    private var bargeInReady: Bool {
        lock.withLock {
            guard let at = _bargeInReadyAt else { return false }
            return now() >= at
        }
    }
    
    // MARK: - Micro coupé (mute)
    
    var isMuted: Bool {
        lock.withLock { _muted }
    }
    
    func setMuted(_ v: Bool) {
        lock.withLock {
            _muted = v
            _bargeInArmedNotified = false
        }
    }
    
    private func discardMutedFrame() {
        guard !muteApplied else { return }
        muteApplied = true
        let speechEnded = isSpeaking && silenceCount > 0
        let tapNoise = isSpeaking && silenceCount == 0
            && Double(speechSinceRealPause) / sr <= 0.4
        let enough = Double(speechCount) / sr >= config.minUtterance
        // Après tant de parole, c'est la personne qui parlait, pas quelqu'un à côté : rien ne se perd.
        let long = isSpeaking && Double(speechCount) / sr >= longSpeechMin
        if speechEnded || tapNoise || long, enough {
            if tapNoise {
                log.info("micro coupé sur le bruit du tap (\(String(format: "%.0f", Double(self.speechSinceRealPause) / self.sr * 1000), privacy: .public)ms de « parole » depuis la dernière vraie pause) → phrase considérée finie")
            }
            log.info("micro coupé après une phrase terminée → clôture et envoi (\(String(format: "%.0f", Double(self.speechCount) / self.sr * 1000), privacy: .public)ms de parole, \(String(format: "%.0f", Double(self.silenceCount) / self.sr * 1000), privacy: .public)ms de silence)")
            flush()
        } else {
            if isSpeaking {
                log.info("micro coupé pendant la parole → utterance jetée")
            }
            cancelTranscriptionSegment()
            resetUtterance()
        }
        preRoll.removeAll()
        onLevel?(0)
        log.info("micro coupé — frames jetées avant la VAD (le moteur continue de tourner)")
    }
    
    private func resumeFromMuteIfNeeded() {
        guard muteApplied else { return }
        muteApplied = false
        preRoll.removeAll()
        log.info("micro rouvert")
    }
    
    func pttBegin() {
        guard !isMuted else { log.info("PTT ignoré (micro coupé)"); return }
        lock.withLock { _pttActive = true }
        resetUtterance()
        beginTranscriptionSegment()
        beginStreamSegment()
    }
    
    func pttEnd() {
        lock.withLock { _pttActive = false }; flush()
    }
    
    private var assistantSpeaking: Bool {
        lock.withLock { _assistantSpeaking && (_echoSettled || _cut.isKnown) }
    }
    
    private var pttActive: Bool {
        lock.withLock { _pttActive }
    }
    
    var playbackPending: Bool {
        lock.withLock { _pendingPlayback > 0 }
    }
    
    private var assistantHeard: Bool {
        lock.withLock { _assistantHeard }
    }
    
    private func claimBargeIn() -> Bool {
        lock.withLock {
            if _bargeInFired {
                return false
            }; _bargeInFired = true; return true
        }
    }
    
    // MARK: - Cycle de vie
    
    func start() throws {
        if running {
            guard interrupted else { return }
            try resumeAfterInterruption()
            return
        }
        let input = engine.inputNode
        do { try input.setVoiceProcessingEnabled(true) }
        catch { log.error("VPIO/AEC: activation impossible — \(error.localizedDescription, privacy: .public)") }
        
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: playFormat)
        try installTap()
        engine.prepare()
        try engine.start()
        player.play()
        running = true
        log.info("moteur démarré — VPIO/AEC=\(input.isVoiceProcessingEnabled) inFmt=\(input.outputFormat(forBus: 0).sampleRate, privacy: .public)Hz")
        
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self, self.running, !self.interrupted else { return }
            let input = self.engine.inputNode
            do {
                try self.installTap()
                if !self.engine.isRunning {
                    try self.engine.start()
                }
            } catch {
                log.error("config audio changée → moteur non redémarré (code \((error as NSError).code))")
                self.interrupt()
                return
            }
            self.outputChanged()
            self.player.play()
            log.info("config audio changée → tap ré-installé (VPIO/AEC=\(input.isVoiceProcessingEnabled) inFmt=\(input.outputFormat(forBus: 0).sampleRate, privacy: .public)Hz)")
        }
        
        setRoute(.current)
        routeObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification,
                                                               object: nil, queue: .main) { [weak self] _ in
            self?.setRoute(.current)
        }
        
        interruptionObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                                      object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] note in
            self?.handleInterruption(note)
        }
        
        resetObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                                               object: nil, queue: .main) { [weak self] _ in
            log.error("service audio du système redémarré → moteur à refaire")
            self?.onAudioReset?()
        }
    }
    
    private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            guard running, !interrupted else { return }
            log.info("audio réquisitionné par le système (moteur arrêté, session désactivée)")
            interrupt()
        case .ended:
            let opts = AVAudioSession.InterruptionOptions(rawValue: info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            guard opts.contains(.shouldResume) else {
                log.info("interruption terminée SANS reprise autorisée — micro laissé fermé")
                return
            }
            onAudioResumable?()
        @unknown default:
            break
        }
    }
    
    /// Plus de son ni de micro jusqu'à `resumeAfterInterruption`.
    private func interrupt() {
        interrupted = true
        engine.inputNode.removeTap(onBus: 0)
        acceptingAudio = false
        lock.withLock { _countingPlayback = false }
        forgetPlayback()
        player.stop()
        playLeftover.removeAll()
        cancelTranscriptionSegment()
        resetUtterance()
        preRoll.removeAll()
        onLevel?(0); resetPlaybackLevel()
        onAudioInterrupted?()
    }
    
    private func resumeAfterInterruption() throws {
        try installTap()
        if !engine.isRunning {
            try engine.start()
        }
        player.play()
        interrupted = false
        log.info("moteur repris après interruption — inFmt=\(self.engine.inputNode.outputFormat(forBus: 0).sampleRate, privacy: .public)Hz")
    }
    
    /// Sans micro disponible, le format est vide et `installTap` lèverait une exception.
    private func installTap() throws {
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        preRoll.removeAll()
        let fmt = input.outputFormat(forBus: 0)
        guard fmt.sampleRate > 0, fmt.channelCount > 0 else { throw CocoaError(.featureUnsupported) }
        input.installTap(onBus: 0, bufferSize: 2048, format: fmt) { [weak self] buf, _ in self?.hear(buf) }
    }
    
    func hear(_ buf: AVAudioPCMBuffer) {
        if isMuted {
            discardMutedFrame(); return
        }
        resumeFromMuteIfNeeded()
        let pcm = convert(buf)
        process(pcm)
        if segmentActive {
            transcriber?.append(buf)
        }
        if streamActive, !pcm.isEmpty {
            onAudioChunk?(Self.data(fromInt16: pcm))
        }
        pushPreRoll(buf)
        pushPreRollPCM(pcm)
    }
    
    func stop() {
        guard running else { return }
        if let o = configObserver {
            NotificationCenter.default.removeObserver(o); configObserver = nil
        }
        if let o = interruptionObserver {
            NotificationCenter.default.removeObserver(o); interruptionObserver = nil
        }
        if let o = routeObserver {
            NotificationCenter.default.removeObserver(o); routeObserver = nil
        }
        if let o = resetObserver {
            NotificationCenter.default.removeObserver(o); resetObserver = nil
        }
        interrupted = false
        engine.inputNode.removeTap(onBus: 0)
        resetPlaybackLevel()
        player.stop()
        engine.stop()
        try? engine.inputNode.setVoiceProcessingEnabled(false)
        running = false
        cancelTranscriptionSegment()
        resetUtterance()
        preRoll.removeAll()
        playLeftover.removeAll()
        muteApplied = false
    }
    
    // MARK: - Lecture (PCM s16le 24 kHz streamé)
    
    func enqueue(_ chunk: Data) {
        guard running, acceptingAudio, startPlayer() else {
            lock.withLock { _clock.skip(Double(chunk.count) / 48) }
            return
        }
        var data = playLeftover
        data.append(chunk)
        let usable = data.count - (data.count % 2)
        guard usable > 0 else { playLeftover = data; return }
        let pcm = Data(data.prefix(usable))
        playLeftover = Data(data.dropFirst(usable))
        
        let frames = usable / 2
        guard let buf = AVAudioPCMBuffer(pcmFormat: playFormat, frameCapacity: AVAudioFrameCount(frames)),
              let dst = buf.floatChannelData?[0] else { return }
        buf.frameLength = AVAudioFrameCount(frames)
        
        let outSR = playFormat.sampleRate
        let hop = max(1, Int(outSR / 25))
        var levels: [(offset: Double, rms: Float)] = []
        levels.reserveCapacity(frames / hop + 1)
        pcm.withUnsafeBytes { raw in
            var sum: Float = 0
            var n = 0
            for i in 0..<frames {
                let s = raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self)
                let v = Float(Int16(littleEndian: s)) / 32768.0
                dst[i] = v
                sum += v * v
                n += 1
                if n == hop {
                    levels.append((Double(i + 1 - hop) / outSR, (sum / Float(hop)).squareRoot()))
                    sum = 0; n = 0
                }
            }
            if n > 0 {
                levels.append((Double(frames - n) / outSR, (sum / Float(n)).squareRoot()))
            }
        }
        
        let now = now()
        let start = max(now, playCursor)
        playCursor = start + Double(frames) / outSR
        let gen = playGeneration
        for l in levels {
            notifyOutputLevel(l.rms, audibleAt: start + l.offset, now: now, gen: gen)
        }
        notifyOutputLevel(0, audibleAt: playCursor, now: now, gen: gen, onlyIfLastAt: playCursor)
        
        let playback = lock.withLock {
            _pendingPlayback += 1
            _clock.schedule(Double(frames) / outSR * 1000, at: start)
            return _playback
        }
        agentPlays(levels, from: start)
        player.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            guard let self else { return }
            let finished = self.lock.withLock { () -> Bool in
                guard playback == self._playback else { return false }
                self._clock.firstEnded(at: self.now())
                if self._pendingPlayback > 0 {
                    self._pendingPlayback -= 1
                }
                if self._countingPlayback {
                    self._playedFrames += AVAudioFramePosition(frames)
                }
                let done = self._pendingPlayback == 0 && self._streamEnded
                if done {
                    self._streamEnded = false
                    self._finished = true
                }
                return done
            }
            if finished {
                self.onPlaybackFinished?()
            }
        }
    }
    
    /// Du son de l'agent est programmé : ses niveaux, datés de l'instant où ils s'entendront.
    func agentPlays(_ levels: [(offset: Double, rms: Float)], from start: Double) {
        lock.withLock {
            _assistantHeard = true
            for level in levels {
                _cut.agentPlays(Double(level.rms), at: start + level.offset)
            }
        }
        markFirstSoundPlayed()
    }
    
    var playedMs: Double {
        lock.withLock { Double(_playedFrames) / playFormat.sampleRate * 1000 }
    }
    
    /// Ce qui s'est entendu de l'agent depuis le début de sa réponse, tampon en cours compris.
    var heardMs: Double {
        lock.withLock { _clock.heard(at: now()) }
    }
    
    private func notifyOutputLevel(_ level: Float, audibleAt when: Double,
                                   now: Double, gen: UInt64, onlyIfLastAt tail: Double? = nil) {
        guard let notify = onOutputLevel else { return }
        let delay = when - now
        guard delay > 0.005 else {
            if tail == nil {
                notify(level)
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.playGeneration == gen else { return }
            if let tail, self.playCursor > tail {
                return
            }
            notify(level)
        }
    }
    
    /// Ce qui reste à jouer continue, à une heure qu'on ne connaît plus.
    func outputChanged() {
        resetPlaybackLevel()
        lock.withLock { _cut.loseTrackOfTime() }
    }
    
    private func resetPlaybackLevel() {
        playGeneration &+= 1
        playCursor = 0
        onOutputLevel?(0)
    }
    
    /// À appeler avant d'arrêter le lecteur : il rend alors ses tampons, qui passeraient pour la fin de la suite.
    private func forgetPlayback() {
        lock.withLock {
            _pendingPlayback = 0; _clock = PlaybackClock(); _playback += 1; _streamEnded = false; _finished = false
            _assistantHeard = false; _cut.agentStops()
        }
    }
    
    /// `onPlaybackFinished` arrive un peu après coup. Vrai si, depuis, rien d'autre n'a commencé à se jouer.
    func takePlaybackFinished() -> Bool {
        lock.withLock {
            defer { _finished = false }
            return _finished
        }
    }
    
    /// Une autre réponse se met derrière celle qui joue : la fin de la première n'est plus la fin.
    func expectMoreSound() {
        lock.withLock { _streamEnded = false; _finished = false }
    }
    
    func beginPlayback() {
        acceptingAudio = true
        resetPlaybackLevel()
        forgetPlayback()
        player.stop()
        lock.withLock { _playedFrames = 0; _countingPlayback = true }
        playLeftover.removeAll()
        guard running else { return }
        startPlayer()
    }
    
    /// Faux si le moteur ne tourne pas : `play()` lèverait alors une exception.
    @discardableResult
    private func startPlayer() -> Bool {
        guard !interrupted else { return false }
        if !engine.isRunning {
            try? engine.start()
        }
        guard engine.isRunning else { return false }
        if !player.isPlaying {
            player.play()
        }
        return true
    }
    
    func stopPlayback() {
        acceptingAudio = false
        lock.withLock { _countingPlayback = false }
        resetPlaybackLevel()
        forgetPlayback()
        player.stop()
        playLeftover.removeAll()
    }
    
    func endOfStream() {
        let finished = lock.withLock { () -> Bool in
            _streamEnded = true
            let done = _pendingPlayback == 0
            if done {
                _streamEnded = false
                _finished = true
            }
            return done
        }
        if finished {
            onPlaybackFinished?()
        }
    }
    
    // MARK: - Conversion 16 kHz mono Int16
    
    private func convert(_ buffer: AVAudioPCMBuffer) -> [Int16] {
        if converter == nil || convInFmt != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: micFormat)
            convInFmt = buffer.format
        }
        guard let converter else { return [] }
        let ratio = micFormat.sampleRate / buffer.format.sampleRate
        let cap = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: micFormat, frameCapacity: cap) else { return [] }
        var fed = false
        var err: NSError?
        converter.convert(to: out, error: &err) { _, status in
            if fed {
                status.pointee = .noDataNow; return nil
            }
            fed = true; status.pointee = .haveData; return buffer
        }
        guard err == nil, let ch = out.int16ChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: ch[0], count: Int(out.frameLength)))
    }
    
    // MARK: - VAD + barge-in (thread audio)
    
    // swiftlint:disable:next cyclomatic_complexity function_body_length
    private func process(_ samples: [Int16]) {
        guard !samples.isEmpty else { return }
        var sum = 0.0
        for s in samples {
            let f = Double(s) / 32768.0; sum += f * f
        }
        let rms = sqrt(sum / Double(samples.count))
        let levels = lock.withLock { _cut.hears(rms, for: Double(samples.count) / sr, at: now()) }
        onLevel?(Float(rms))
        refreshBargeInArmed()
        
        let greeting = lock.withLock {
            defer { _forgetsGreeting = false }
            return (isOver: _forgetsGreeting, fades: now() < _greetingFadesUntil)
        }
        if greeting.isOver, !heardAVoice {
            cancelTranscriptionSegment()
            resetUtterance()
        }
        // Tant que la pièce résonne de l'accueil, il faut une voix pour commencer une phrase.
        let speaking = rms >= (greeting.fades && !isSpeaking ? max(config.threshold, levels.threshold) : config.threshold)
        
        if assistantHeard {
            if speechBeforeAssistant == nil {
                speechBeforeAssistant = isSpeaking ? speechCount : 0
            }
        } else {
            speechBeforeAssistant = nil
        }
        
        if config.pushToTalk {
            if pttActive {
                append(samples)
            }
            return
        }
        
        if speaking {
            if endOfTurnEvaluating || pendingDecisionExists {
                invalidateEvals()
                endOfTurnEvaluating = false
            }
            samplesSinceLastEval = 0
            firstEval = true
            turnFinished = false
            transcribeVoice(starting: !isSpeaking && candidateCount == 0)
            if !isSpeaking {
                candidateCount += samples.count
                guard Double(candidateCount) / sr >= onsetMin else { return }
                isSpeaking = true
                setUserSpeaking(true)
                utterance.removeAll(); utteranceLength = 0
                speechCount = 0; loudCount = 0
            }
            append(samples)
            let before = Int(Double(speechCount) / sr / 6)
            if Double(silenceCount) / sr >= realPauseMin {
                speechSinceRealPause = 0
            }
            speechSinceRealPause += samples.count
            silenceCount = 0
            speechCount += samples.count
            let after = Int(Double(speechCount) / sr / 6)
            if after > before, after > 0 {
                log.info("TURN parole continue depuis \(after * 6, privacy: .public)s SANS aucun silence — rms=\(String(format: "%.4f", rms), privacy: .public) vs seuil=\(String(format: "%.4f", self.config.threshold), privacy: .public) · plancher de bruit probablement au-dessus du seuil")
            }
            lock.withLock { _voice.hears(levels, speech: Double(speechCount) / sr) }
            if rms >= levels.threshold {
                loudCount += samples.count
                if knowsLoudspeaker, Double(loudCount) / sr >= config.bargeInOnset {
                    heardAVoice = true
                }
            } else {
                loudCount = 0
            }
            if assistantSpeaking, bargeInReady, config.bargeIn,
               Double(loudCount) / sr >= config.bargeInOnset, claimBargeIn() {
                log.info("⚡️ BARGE-IN VAD déclenché (rms=\(String(format: "%.3f", rms), privacy: .public) ≥ seuil=\(String(format: "%.3f", levels.threshold), privacy: .public), paroleForte=\(String(format: "%.0f", Double(self.loudCount) / self.sr * 1000), privacy: .public)ms) — l'assistant va être coupé")
                onCrossTalk?(crossTalk(.cut, levels: levels))
                onBargeIn?()
            }
        } else {
            if candidateCount > 0, !isSpeaking {
                cancelTranscriptionSegment()
            }
            candidateCount = 0
            buffersSinceVoice += 1
            // Rester au-dessus du seuil : un trou recommence le compte. Sans mesure, la règle d'avant ne le faisait pas.
            if knowsLoudspeaker {
                loudCount = 0
            }
            if isSpeaking {
                append(samples)
                silenceCount += samples.count
                samplesSinceLastEval += samples.count
                let ceiling = endOfTurnHealthy ? config.silenceTimeout : degradedSilenceTimeout
                if Double(silenceCount) / sr >= ceiling {
                    log.info("TURN flush par PLAFOND \(self.endOfTurnHealthy ? "DUR" : "DÉGRADÉ", privacy: .public) (\(String(format: "%.1f", ceiling), privacy: .public)s de silence) — fin de tour n'a pas tranché")
                    flush(); return
                }
                if let d = consumePendingTurnDecision() {
                    if d == .flush {
                        turnFinished = true
                    } else {
                        samplesSinceLastEval = 0
                    }
                } else if !turnFinished, !endOfTurnEvaluating, let endOfTurn {
                    let threshold = firstEval ? firstEvalAfter : reevalAfter
                    if Double(samplesSinceLastEval) / sr >= threshold {
                        endOfTurnEvaluating = true
                        firstEval = false
                        let snapshot = utterance.samples
                        let probThr = Float(config.endOfTurnThreshold)
                        let gen = evalGen
                        log.info("⏳ fin de tour : éval lancée (utterance=\(snapshot.count) samples, silence cumul=\(self.silenceCount))")
                        Task { [weak self] in
                            let p = await endOfTurn(snapshot)
                            guard let self else { return }
                            guard let p else {
                                self.noteEOUFailure()
                                self.publishTurnDecision(.continueListening, prob: -1, gen: gen)
                                return
                            }
                            self.noteEOUSuccess()
                            self.publishTurnDecision(p >= probThr ? .flush : .continueListening,
                                                     prob: p, gen: gen)
                        }
                    }
                }
                if turnFinished, Double(silenceCount) / sr >= TurnPatience.silence(afterSpeaking: Double(speechCount) / sr) {
                    log.info("TURN flush par FIN DE TOUR (silence=\(String(format: "%.2f", Double(self.silenceCount) / self.sr), privacy: .public)s)")
                    flush(); return
                }
            }
        }
        if Double(utteranceLength) / sr >= config.maxUtterance {
            flush()
        }
    }
    
    // MARK: - Fin de tour
    
    private func noteEOUFailure() {
        let justDegraded: Bool = lock.withLock {
            let wasHealthy = _eouFailures < eouFailuresBeforeDegraded
            _eouFailures += 1
            return wasHealthy && _eouFailures >= eouFailuresBeforeDegraded
        }
        if justDegraded {
            log.error("TURN fin de tour en panne → plafond de silence ramené à \(self.degradedSilenceTimeout, privacy: .public)s")
        }
    }
    
    private func noteEOUSuccess() {
        let wasDegraded: Bool = lock.withLock {
            let degraded = _eouFailures >= eouFailuresBeforeDegraded
            _eouFailures = 0
            return degraded
        }
        if wasDegraded {
            log.info("TURN fin de tour rétabli → plafond de silence restauré")
        }
    }
    
    private func publishTurnDecision(_ d: TurnDecision, prob: Float, gen: Int) {
        let applied: Bool = lock.withLock {
            guard gen == _evalGen else { return false }
            _pendingTurnDecision = d
            return true
        }
        if applied {
            log.debug("fin de tour → \(d == .flush ? "FIN" : "SUITE", privacy: .public) (p=\(prob, privacy: .public))")
        } else {
            log.debug("fin de tour → décision PÉRIMÉE ignorée (p=\(prob, privacy: .public)) — la parole a repris entre-temps")
        }
    }
    
    private var pendingDecisionExists: Bool {
        lock.withLock { _pendingTurnDecision != nil }
    }
    
    private func invalidateEvals() {
        lock.withLock { _evalGen &+= 1; _pendingTurnDecision = nil }
    }
    
    private var evalGen: Int {
        lock.withLock { _evalGen }
    }
    
    private func consumePendingTurnDecision() -> TurnDecision? {
        let d: TurnDecision? = lock.withLock {
            let x = _pendingTurnDecision
            _pendingTurnDecision = nil
            return x
        }
        if d != nil {
            endOfTurnEvaluating = false
        }
        return d
    }
    
    private func append(_ samples: [Int16]) {
        utterance.append(samples)
        utteranceLength += samples.count
        samplesSinceReminder += samples.count
        if userSpeakingNotified, Double(samplesSinceReminder) / sr >= speakingReminder {
            samplesSinceReminder = 0
            onUserSpeaking?(true)
        }
    }
    
    /// `closing` : la phrase est complète, ce qu'elle disait va suivre.
    private func resetUtterance(closing: Bool = false) {
        let endedAt = now() - Double(silenceCount) / sr
        isSpeaking = false; silenceCount = 0; speechCount = 0
        loudCount = 0
        heardAVoice = false
        candidateCount = 0
        speechSinceRealPause = 0
        speechBeforeAssistant = nil
        setUserSpeaking(false)
        utterance.removeAll(); utteranceLength = 0
        lock.withLock {
            if closing {
                _closed.append((_voice, endedAt))
            }
            _voice = Voice(rank: _voice.rank + 1)
        }
        turnFinished = false
        endOfTurnEvaluating = false
        samplesSinceLastEval = 0
        firstEval = true
        invalidateEvals()
    }
    
    private func flush() {
        let count = config.pushToTalk ? utteranceLength : speechCount
        let enough = Double(count) / sr >= config.minUtterance
        let preexisting = Double(speechBeforeAssistant ?? 0) / sr >= Self.preexistingSpeechMin
        let overAgent = !config.pushToTalk && (assistantSpeaking || playbackPending) && assistantHeard
        let isEcho = overAgent && !preexisting
        if isEcho {
            log.debug("flush ignoré: écho de l'assistant (lecture en cours)")
        }
        if !isEcho, assistantSpeaking || playbackPending {
            let why = assistantHeard
                ? "je parlais déjà (\(Int(Double(speechBeforeAssistant ?? 0) / sr * 1000)) ms avant son 1er son)"
                : "aucun son encore joué de son côté"
            log.info("flush GARDÉ alors que l'assistant a la parole — \(why, privacy: .public)")
        }
        // Trop court pour une phrase, sauf si des mots y sont reconnus.
        let data = ((enough || segmentActive) && !isEcho) ? WavEncoder.wav(fromInt16: utterance.samples) : nil
        let hadSegment = segmentActive
        let hadStream = streamActive
        let dropped = data == nil && overAgent ? crossTalk(.dropped) : nil
        log.info("PIPE 1/5 flush — durée=\(String(format: "%.2f", Double(count) / self.sr), privacy: .public)s assez=\(enough, privacy: .public) écho=\(isEcho, privacy: .public) segmentASR=\(hadSegment, privacy: .public) → \(data == nil ? "ABANDON" : "on continue", privacy: .public)")
        // Une phrase part après celles d'avant, même quand leur texte tarde.
        let previous = voice.awaitsText ? delivery : nil
        resetUtterance(closing: data != nil)
        
        guard let data else {
            cancelTranscriptionSegment()
            if let dropped {
                onCrossTalk?(dropped)
            }
            return
        }
        
        if hadStream {
            log.info("PIPE 2/5 flush streaming")
            endStreamSegment(envoyer: true)
            return
        }
        
        if hadSegment, let transcriber, let onUtteranceText {
            segmentActive = false
            delivery = Task { [onUtterance] in
                let transcription = await transcriber.finishSegment()
                await previous?.value
                switch transcription {
                case .words(let text):
                    log.info("PIPE 2/5 finishSegment — texte=\(text.count, privacy: .public) car.")
                    onUtteranceText(text, data)
                case .nothing:
                    log.info("PIPE 2/5 finishSegment — aucun mot")
                    onUtteranceText(nil, enough ? data : Data())
                case .failed where !enough:
                    onUtteranceText(nil, Data())
                case .failed:
                    // Comme sans transcription sur l'appareil : personne ne sait si c'était une phrase.
                    log.info("PIPE 2/5 finishSegment — échec → audio brut")
                    onUtterance?(data)
                }
            }
        } else if let previous {
            delivery = Task { [onUtterance] in
                await previous.value
                onUtterance?(data)
            }
        } else {
            onUtterance?(data)
        }
    }
    
    // MARK: - Segment de transcription on-device
    
    private func transcribeVoice(starting: Bool) {
        if starting {
            buffersSinceVoice = 0
            beginTranscriptionSegment()
            beginStreamSegment()
        } else if !segmentActive, buffersSinceVoice < preRollMax, transcriber?.isAvailable == true {
            // Refusé au début de la voix, le temps que la phrase d'avant se finalise : rien n'est perdu tant que le
            // pré-roll garde ce début.
            beginTranscriptionSegment()
        }
        buffersSinceVoice += 1
    }
    
    private func beginTranscriptionSegment() {
        guard let transcriber, transcriber.isAvailable, !segmentActive else {
            log.info("PIPE 0/5 beginSegment SAUTÉ — transcriber=\(self.transcriber != nil, privacy: .public) dispo=\(self.transcriber?.isAvailable ?? false, privacy: .public) déjàActif=\(self.segmentActive, privacy: .public)")
            return
        }
        guard transcriber.beginSegment() else {
            log.info("PIPE 0/5 beginSegment REFUSÉ (segment précédent pas libéré) → l'utterance partira en audio brut")
            return
        }
        segmentActive = true
        for buf in preRoll {
            transcriber.append(buf)
        }
    }
    
    // MARK: - Segment de streaming
    
    private func beginStreamSegment() {
        guard streamASR, !streamActive else { return }
        streamActive = true
        for chunk in preRollPCM where !chunk.isEmpty {
            onAudioChunk?(Self.data(fromInt16: chunk))
        }
    }
    
    private func endStreamSegment(envoyer: Bool) {
        guard streamActive else { return }
        streamActive = false
        if envoyer {
            onStreamFlush?(); return
        }
        onStreamDiscard?()
        onPartialTranscript?(nil)
    }
    
    private func pushPreRollPCM(_ pcm: [Int16]) {
        guard streamASR, !pcm.isEmpty else { return }
        preRollPCM.append(pcm)
        if preRollPCM.count > preRollMax {
            preRollPCM.removeFirst(preRollPCM.count - preRollMax)
        }
    }
    
    private func cancelTranscriptionSegment() {
        endStreamSegment(envoyer: false)
        guard segmentActive else { return }
        segmentActive = false
        transcriber?.cancelSegment()
        onPartialTranscript?(nil)
    }
    
    // MARK: - Pré-roll (ring buffer de buffers bruts copiés)
    
    private func pushPreRoll(_ buf: AVAudioPCMBuffer) {
        guard let copy = Self.copyBuffer(buf) else { return }
        preRoll.append(copy)
        if preRoll.count > preRollMax {
            preRoll.removeFirst(preRoll.count - preRollMax)
        }
    }
}

// MARK: - Copies du son

private extension VoiceAudio {
    static func data(fromInt16 samples: [Int16]) -> Data {
        samples.withUnsafeBufferPointer { Data(buffer: $0) }
    }
    
    static func copyBuffer(_ src: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let dst = AVAudioPCMBuffer(pcmFormat: src.format, frameCapacity: src.frameCapacity)
        else { return nil }
        dst.frameLength = src.frameLength
        let frames = Int(src.frameLength)
        let channels = Int(src.format.channelCount)
        if let s = src.floatChannelData, let d = dst.floatChannelData {
            for ch in 0..<channels {
                d[ch].update(from: s[ch], count: frames)
            }
        } else if let s = src.int16ChannelData, let d = dst.int16ChannelData {
            for ch in 0..<channels {
                d[ch].update(from: s[ch], count: frames)
            }
        } else if let s = src.int32ChannelData, let d = dst.int32ChannelData {
            for ch in 0..<channels {
                d[ch].update(from: s[ch], count: frames)
            }
        } else {
            return nil
        }
        return dst
    }
}
