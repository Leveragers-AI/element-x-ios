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
        var bargeIn: Bool
        var bargeInOnset: Double
        var bargeInGrace = 0.4
        var bargeInThreshold = 0.06
        var endOfTurnThreshold = 0.5
    }
    
    var onUtterance: (@Sendable (Data) -> Void)?
    var onUtteranceText: (@Sendable (String?, Data) -> Void)?
    var onPartialTranscript: (@Sendable (String?) -> Void)?
    var onLevel: (@Sendable (Float) -> Void)?
    
    var onAudioChunk: (@Sendable (Data) -> Void)?
    var onStreamFlush: (@Sendable () -> Void)?
    var onStreamDiscard: (@Sendable () -> Void)?
    
    var onOutputLevel: (@Sendable (Float) -> Void)?
    
    var onBargeInArmed: (@Sendable (Bool) -> Void)?
    var onBargeIn: (@Sendable () -> Void)?
    
    var onUserSpeaking: (@Sendable (Bool) -> Void)?
    var onPlaybackFinished: (@Sendable () -> Void)?
    
    var onAudioInterrupted: (@Sendable () -> Void)?
    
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
    
    private let endOfTurn: EndOfTurnDetector?
    private var endOfTurnEvaluating = false
    private var _eouFailures = 0
    private let eouFailuresBeforeDegraded = 2
    private let degradedSilenceTimeout = 1.5
    private var endOfTurnHealthy: Bool {
        lock.withLock { _eouFailures < eouFailuresBeforeDegraded }
    }
    
    private enum TurnDecision { case flush, continueListening }
    private var _pendingTurnDecision: TurnDecision?
    private var _evalGen = 0
    private var samplesSinceLastEval = 0
    private var firstEval = true
    private let firstEvalAfter = 0.4
    private let reevalAfter = 0.5
    
    private var preRoll: [AVAudioPCMBuffer] = []
    private let preRollMax = 8
    private var configObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var interrupted = false
    private var acceptingAudio = false
    
    private var isSpeaking = false
    private var utterance: [Int16] = []
    private var silenceCount = 0
    private var speechCount = 0
    private var onsetCount = 0
    private var speechSinceRealPause = 0
    private let realPauseMin = 0.15
    private var loudCount = 0
    private var candidateCount = 0
    private let onsetMin = 0.12
    private var speechBeforeAssistant: Int?
    private let preexistingSpeechMin = 0.4
    private var userSpeakingNotified = false
    
    private let lock = NSLock()
    private var _assistantSpeaking = false
    private var _bargeInFired = false
    private var _pttActive = false
    private var _pendingPlayback = 0
    private var _streamEnded = false
    private var _playedFrames: AVAudioFramePosition = 0
    private var _countingPlayback = false
    private var _bargeInReadyAt: ContinuousClock.Instant?
    private var _bargeInArmedNotified = false
    private var _awaitingFirstSound = false
    private var _assistantHeard = false
    private var convInFmt: AVAudioFormat?
    private let clock = ContinuousClock()
    
    init(config: Config, asrLocale: Locale, localASR: Bool, streamASR: Bool = false,
         eouURL: URL?, token: @escaping @Sendable () async -> String?) {
        self.config = config
        transcriber = localASR ? TranscriberFactory.make(locale: asrLocale) : nil
        self.streamASR = streamASR
        if !localASR {
            log.info("ASR on-device DÉSACTIVÉE par réglage → transcription distante\(streamASR ? " (streaming)" : " (batch)")")
        }
        if let eouURL {
            endOfTurn = EndOfTurnDetector(url: eouURL, token: token)
            log.info("TURN fin de tour ACTIF (\(eouURL.path, privacy: .public))")
        } else {
            endOfTurn = nil
            log.info("TURN fin de tour INDISPONIBLE (pas d'URL /eou) → seul le plafond dur de \(self.config.silenceTimeout, privacy: .public)s clôturera les tours")
        }
        transcriber?.onPartial = { [weak self] text in
            guard let self, self.segmentActive else { return }
            self.onPartialTranscript?(text)
        }
    }
    
    func update(config: Config) {
        self.config = config
    }
    
    func setAssistantSpeaking(_ v: Bool) {
        lock.withLock {
            _assistantSpeaking = v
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
    
    private func markFirstSoundPlayed() {
        lock.withLock {
            guard _awaitingFirstSound else { return }
            _awaitingFirstSound = false
            _bargeInReadyAt = clock.now.advanced(by: .seconds(config.bargeInGrace))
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
        onUserSpeaking?(v)
    }
    
    private var bargeInReady: Bool {
        lock.withLock {
            guard let at = _bargeInReadyAt else { return false }
            return clock.now >= at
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
        if speechEnded || tapNoise, enough {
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
    
    // MARK: - Mode réunion (flux continu)
    
    private var assistantSpeaking: Bool {
        lock.withLock { _assistantSpeaking }
    }
    
    private var pttActive: Bool {
        lock.withLock { _pttActive }
    }
    
    private var playbackPending: Bool {
        lock.withLock { _pendingPlayback > 0 }
    }
    
    private var assistantHeard: Bool {
        lock.withLock { _assistantHeard }
    }
    
    func markAssistantHeard() {
        lock.withLock { _assistantHeard = true }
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
        installTap()
        engine.prepare()
        try engine.start()
        player.play()
        running = true
        log.info("moteur démarré — VPIO/AEC=\(input.isVoiceProcessingEnabled) inFmt=\(input.outputFormat(forBus: 0).sampleRate, privacy: .public)Hz")
        
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self, self.running else { return }
            let input = self.engine.inputNode
            self.installTap()
            if !self.engine.isRunning {
                try? self.engine.start()
            }
            self.resetPlaybackLevel()
            self.player.play()
            log.info("config audio changée → tap ré-installé (VPIO/AEC=\(input.isVoiceProcessingEnabled) inFmt=\(input.outputFormat(forBus: 0).sampleRate, privacy: .public)Hz)")
        }
        
        interruptionObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                                      object: AVAudioSession.sharedInstance(), queue: .main) { [weak self] note in
            self?.handleInterruption(note)
        }
    }
    
    private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            guard running, !interrupted else { return }
            interrupted = true
            log.info("audio réquisitionné par le système (moteur arrêté, session désactivée)")
            engine.inputNode.removeTap(onBus: 0)
            acceptingAudio = false
            lock.withLock { _countingPlayback = false }
            player.stop()
            lock.withLock { _pendingPlayback = 0; _streamEnded = false; _assistantHeard = false }
            playLeftover.removeAll()
            cancelTranscriptionSegment()
            resetUtterance()
            preRoll.removeAll()
            onLevel?(0); resetPlaybackLevel()
            onAudioInterrupted?()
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
    
    private func resumeAfterInterruption() throws {
        installTap()
        if !engine.isRunning {
            try engine.start()
        }
        player.play()
        interrupted = false
        log.info("moteur repris après interruption — inFmt=\(self.engine.inputNode.outputFormat(forBus: 0).sampleRate, privacy: .public)Hz")
    }
    
    private func installTap() {
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        preRoll.removeAll()
        let fmt = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: fmt) { [weak self] buf, _ in
            guard let self else { return }
            if self.isMuted {
                self.discardMutedFrame(); return
            }
            self.resumeFromMuteIfNeeded()
            let pcm = self.convert(buf)
            self.process(pcm)
            if self.segmentActive {
                self.transcriber?.append(buf)
            }
            if self.streamActive, !pcm.isEmpty {
                self.onAudioChunk?(Self.data(fromInt16: pcm))
            }
            self.pushPreRoll(buf)
            self.pushPreRollPCM(pcm)
        }
    }
    
    func stop() {
        guard running else { return }
        if let o = configObserver {
            NotificationCenter.default.removeObserver(o); configObserver = nil
        }
        if let o = interruptionObserver {
            NotificationCenter.default.removeObserver(o); interruptionObserver = nil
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
        guard running, acceptingAudio else { return }
        if !engine.isRunning {
            try? engine.start()
        }
        if !player.isPlaying {
            player.play()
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
        
        let now = CACurrentMediaTime()
        let start = max(now, playCursor)
        playCursor = start + Double(frames) / outSR
        let gen = playGeneration
        for l in levels {
            notifyOutputLevel(l.rms, audibleAt: start + l.offset, now: now, gen: gen)
        }
        notifyOutputLevel(0, audibleAt: playCursor, now: now, gen: gen, onlyIfLastAt: playCursor)
        
        lock.withLock { _pendingPlayback += 1; _assistantHeard = true }
        markFirstSoundPlayed()
        player.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            guard let self else { return }
            let finished = self.lock.withLock { () -> Bool in
                if self._pendingPlayback > 0 {
                    self._pendingPlayback -= 1
                }
                if self._countingPlayback {
                    self._playedFrames += AVAudioFramePosition(frames)
                }
                let done = self._pendingPlayback == 0 && self._streamEnded
                if done {
                    self._streamEnded = false
                }
                return done
            }
            if finished {
                self.onPlaybackFinished?()
            }
        }
    }
    
    var playedMs: Double {
        lock.withLock { Double(_playedFrames) / playFormat.sampleRate * 1000 }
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
    
    private func resetPlaybackLevel() {
        playGeneration &+= 1
        playCursor = 0
        onOutputLevel?(0)
    }
    
    func beginPlayback() {
        acceptingAudio = true
        resetPlaybackLevel()
        player.stop()
        lock.withLock { _pendingPlayback = 0; _streamEnded = false; _playedFrames = 0; _countingPlayback = true; _assistantHeard = false }
        playLeftover.removeAll()
        guard running else { return }
        if !engine.isRunning {
            try? engine.start()
        }
        player.play()
    }
    
    func stopPlayback() {
        acceptingAudio = false
        lock.withLock { _countingPlayback = false }
        resetPlaybackLevel()
        player.stop()
        lock.withLock { _pendingPlayback = 0; _streamEnded = false; _assistantHeard = false }
        playLeftover.removeAll()
    }
    
    func endOfStream() {
        let finished = lock.withLock { () -> Bool in
            _streamEnded = true
            let done = _pendingPlayback == 0
            if done {
                _streamEnded = false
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
    
    private func process(_ samples: [Int16]) {
        guard !samples.isEmpty else { return }
        var sum = 0.0
        for s in samples {
            let f = Double(s) / 32768.0; sum += f * f
        }
        let rms = sqrt(sum / Double(samples.count))
        onLevel?(Float(rms))
        refreshBargeInArmed()
        
        let speaking = rms >= config.threshold
        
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
        
        guard speaking ? processSpeech(samples, rms: rms) : processSilence(samples) else { return }
        if Double(utterance.count) / sr >= config.maxUtterance {
            flush()
        }
    }
    
    /// Un bloc avec de la voix. `false` : pas encore d'énoncé, rien d'autre à faire.
    private func processSpeech(_ samples: [Int16], rms: Double) -> Bool {
        if endOfTurnEvaluating || pendingDecisionExists {
            invalidateEvals()
            endOfTurnEvaluating = false
        }
        samplesSinceLastEval = 0
        firstEval = true
        if !isSpeaking {
            if candidateCount == 0 {
                beginTranscriptionSegment(); beginStreamSegment()
            }
            candidateCount += samples.count
            guard Double(candidateCount) / sr >= onsetMin else { return false }
            isSpeaking = true
            setUserSpeaking(true)
            utterance.removeAll(keepingCapacity: true)
            speechCount = 0; onsetCount = 0; loudCount = 0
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
        onsetCount += samples.count
        if rms >= config.bargeInThreshold {
            loudCount += samples.count
        } else {
            loudCount = 0
        }
        if assistantSpeaking, bargeInReady, config.bargeIn,
           Double(loudCount) / sr >= config.bargeInOnset, claimBargeIn() {
            log.info("⚡️ BARGE-IN VAD déclenché (rms=\(String(format: "%.3f", rms), privacy: .public) ≥ seuilFort=\(self.config.bargeInThreshold, privacy: .public), paroleForte=\(String(format: "%.0f", Double(self.loudCount) / self.sr * 1000), privacy: .public)ms) — l'assistant va être coupé")
            onBargeIn?()
        }
        return true
    }
    
    /// Un bloc sans voix. `false` : l'énoncé vient d'être envoyé.
    private func processSilence(_ samples: [Int16]) -> Bool {
        if candidateCount > 0, !isSpeaking {
            cancelTranscriptionSegment()
        }
        candidateCount = 0
        if isSpeaking {
            append(samples)
            silenceCount += samples.count
            samplesSinceLastEval += samples.count
            let ceiling = endOfTurnHealthy ? config.silenceTimeout : degradedSilenceTimeout
            if Double(silenceCount) / sr >= ceiling {
                log.info("TURN flush par PLAFOND \(self.endOfTurnHealthy ? "DUR" : "DÉGRADÉ", privacy: .public) (\(String(format: "%.1f", ceiling), privacy: .public)s de silence) — fin de tour n'a pas tranché")
                flush(); return false
            }
            if let d = consumePendingTurnDecision() {
                switch d {
                case .flush:
                    log.info("TURN flush par FIN DE TOUR (silence=\(String(format: "%.2f", Double(self.silenceCount) / self.sr), privacy: .public)s)")
                    flush(); return false
                case .continueListening:
                    samplesSinceLastEval = 0
                }
            } else if !endOfTurnEvaluating, let st = endOfTurn {
                let threshold = firstEval ? firstEvalAfter : reevalAfter
                if Double(samplesSinceLastEval) / sr >= threshold {
                    endOfTurnEvaluating = true
                    firstEval = false
                    let snapshot = utterance
                    let probThr = Float(config.endOfTurnThreshold)
                    let gen = evalGen
                    log.info("⏳ fin de tour : éval lancée (utterance=\(snapshot.count) samples, silence cumul=\(self.silenceCount))")
                    Task { [weak self] in
                        let p = await st.endOfTurnProbability(int16: snapshot)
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
            } else if endOfTurn == nil { }
        }
        return true
    }
    
    // MARK: - Fin de tour
    
    private func noteEOUFailure() {
        let justDegraded: Bool = lock.withLock {
            let wasHealthy = _eouFailures < eouFailuresBeforeDegraded
            _eouFailures += 1
            return wasHealthy && _eouFailures >= eouFailuresBeforeDegraded
        }
        if justDegraded {
            log.error("TURN fin de tour en panne (/eou) → plafond de silence ramené à \(self.degradedSilenceTimeout, privacy: .public)s")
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
        let maxSamples = Int(config.maxUtterance * sr)
        if utterance.count + samples.count <= maxSamples {
            utterance.append(contentsOf: samples)
        }
    }
    
    private func resetUtterance() {
        isSpeaking = false; silenceCount = 0; speechCount = 0; onsetCount = 0
        loudCount = 0
        candidateCount = 0
        speechSinceRealPause = 0
        speechBeforeAssistant = nil
        setUserSpeaking(false)
        utterance.removeAll(keepingCapacity: true)
        endOfTurnEvaluating = false
        samplesSinceLastEval = 0
        firstEval = true
        invalidateEvals()
    }
    
    private func flush() {
        let count = config.pushToTalk ? utterance.count : speechCount
        let enough = Double(count) / sr >= config.minUtterance
        let preexisting = Double(speechBeforeAssistant ?? 0) / sr >= preexistingSpeechMin
        let isEcho = !config.pushToTalk && (assistantSpeaking || playbackPending)
            && assistantHeard && !preexisting
        if isEcho {
            log.debug("flush ignoré: écho de l'assistant (lecture en cours)")
        }
        if !isEcho, assistantSpeaking || playbackPending {
            let why = assistantHeard
                ? "je parlais déjà (\(Int(Double(speechBeforeAssistant ?? 0) / sr * 1000)) ms avant son 1er son)"
                : "aucun son encore joué de son côté"
            log.info("flush GARDÉ alors que l'assistant a la parole — \(why, privacy: .public)")
        }
        let data = (enough && !isEcho) ? WavEncoder.wav(fromInt16: utterance) : nil
        let hadSegment = segmentActive
        let hadStream = streamActive
        log.info("PIPE 1/5 flush — durée=\(String(format: "%.2f", Double(count) / self.sr), privacy: .public)s assez=\(enough, privacy: .public) écho=\(isEcho, privacy: .public) segmentASR=\(hadSegment, privacy: .public) → \(data == nil ? "ABANDON" : "on continue", privacy: .public)")
        resetUtterance()
        
        guard let data else {
            cancelTranscriptionSegment()
            return
        }
        
        if hadStream {
            log.info("PIPE 2/5 flush streaming")
            endStreamSegment(envoyer: true)
            return
        }
        
        if hadSegment, let transcriber, let onUtteranceText {
            segmentActive = false
            Task {
                let text = await transcriber.finishSegment()
                log.info("PIPE 2/5 finishSegment — texte=\(text.map { "\($0.count) car." } ?? "nil", privacy: .public)")
                if text == nil {
                    log.info("ASR local vide/échec → fallback audio brut")
                }
                onUtteranceText(text, data)
            }
        } else {
            onUtterance?(data)
        }
    }
    
    // MARK: - Segment de transcription on-device
    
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
    
    private static func data(fromInt16 samples: [Int16]) -> Data {
        samples.withUnsafeBufferPointer { Data(buffer: $0) }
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
    
    private static func copyBuffer(_ src: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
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
