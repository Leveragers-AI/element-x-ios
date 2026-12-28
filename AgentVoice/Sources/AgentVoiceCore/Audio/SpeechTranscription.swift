import AVFoundation
import os
import Speech

private let log = Logger(subsystem: "com.leveragers.agentvoice", category: "asr")

protocol SpeechTranscribing: AnyObject {
    var isAvailable: Bool { get }
    var onPartial: ((String) -> Void)? { get set }
    @discardableResult
    func beginSegment() -> Bool
    func append(_ buffer: AVAudioPCMBuffer)
    func finishSegment() async -> Transcription
    func cancelSegment()
}

enum TranscriberFactory {
    static func make(locale: Locale) -> SpeechTranscribing? {
        if #available(iOS 26, *) {
            return AnalyzerTranscriber(locale: locale)
        }
        return nil
    }
    
    static var isSupported: Bool {
        if #available(iOS 26, *) {
            return DeviceChip.aUnASROnDeviceFiable
        }
        return false
    }
    
    /// Whether the phone can transcribe right now: allowed, and its model already there. Otherwise the model downloads for
    /// a later call.
    static func isReady(locale: Locale) async -> Bool {
        guard #available(iOS 26, *), isSupported, await requestAuthorization() else { return false }
        let check = Task { await AnalyzerTranscriber.isModelInstalled(for: locale) }
        // Un système qui ne répond pas ne retient pas l'appel.
        guard await waitForEnd(of: Task { _ = await check.value }, atMost: .seconds(2)) else { return false }
        if await check.value {
            return true
        }
        await AnalyzerTranscriber.downloadModel(for: locale)
        return false
    }
    
    static func requestAuthorization() async -> Bool {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
    }
}

/// Attend la fin d'une tâche, `limit` au plus ; faux si elle n'est pas venue. Un `withTaskGroup` attendrait toutes les
/// siennes, même annulées.
func waitForEnd(of task: Task<Void, Never>, atMost limit: Duration) async -> Bool {
    let (ends, end) = AsyncStream<Bool>.makeStream()
    Task { await task.value; end.yield(true) }
    let timer = Task { try? await Task.sleep(for: limit); end.yield(false) }
    defer { timer.cancel() }
    for await ended in ends {
        return ended
    }
    return false
}

// MARK: - SpeechAnalyzer / SpeechTranscriber (iOS 26+)

@available(iOS 26, *)
final class AnalyzerTranscriber: SpeechTranscribing {
    private let locale: Locale
    private var analyzer: SpeechAnalyzer?
    private var analyzerFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var convInFmt: AVAudioFormat?
    
    private let lock = NSLock()
    private var rawAudioContinuation: AsyncStream<AVAudioPCMBuffer>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var feederTask: Task<Void, Never>?
    private var text = SpokenText()
    private let finalTextWait = Duration.seconds(2)
    var onPartial: ((String) -> Void)?
    private var active = false
    private var next: PreparedPipeline?
    private struct PreparedPipeline {
        let transcriber: SpeechTranscriber
        let analyzer: SpeechAnalyzer
        let input: AsyncStream<AnalyzerInput>.Continuation
    }
    
    private var modelReady = false
    private var authorized = false
    
    var isAvailable: Bool {
        authorized && modelReady
    }
    
    init(locale: Locale) {
        self.locale = locale
        Task { await self.prepare() }
    }
    
    private func prepare() async {
        authorized = await TranscriberFactory.requestAuthorization()
        guard authorized else { log.error("ASR: autorisation refusée"); return }
        let probe = Self.makeTranscriber(locale: locale)
        do {
            try await Self.ensureModel(for: probe, locale: locale)
            try await reserveLocale()
            analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [probe])
            modelReady = analyzerFormat != nil
            log.info("ASR SpeechAnalyzer prêt (locale=\(self.locale.identifier, privacy: .public))")
            prepareNextPipeline()
        } catch {
            log.error("ASR: préparation impossible — \(error.localizedDescription, privacy: .public)")
            modelReady = false
        }
    }
    
    static func isModelInstalled(for locale: Locale) async -> Bool {
        let want = locale.identifier(.bcp47)
        return await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == want }
    }
    
    @MainActor private static var download: Task<Void, Never>?
    
    /// Downloads the model without waiting for it, one download at a time.
    @MainActor static func downloadModel(for locale: Locale) {
        guard download == nil else { return }
        download = Task {
            do { try await ensureModel(for: makeTranscriber(locale: locale), locale: locale) }
            catch { log.error("ASR: téléchargement impossible — \(error.localizedDescription, privacy: .public)") }
            download = nil
        }
    }
    
    private static func makeTranscriber(locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale,
                          transcriptionOptions: [],
                          reportingOptions: [.volatileResults, .fastResults],
                          attributeOptions: [])
    }
    
    private static func ensureModel(for transcriber: SpeechTranscriber, locale: Locale) async throws {
        let want = locale.identifier(.bcp47)
        let supported = await SpeechTranscriber.supportedLocales
        guard supported.contains(where: { $0.identifier(.bcp47) == want }) else {
            log.error("ASR: locale \(locale.identifier, privacy: .public) non supportée")
            return
        }
        guard await !isModelInstalled(for: locale) else { return }
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            log.info("ASR: téléchargement du modèle \(locale.identifier, privacy: .public)…")
            try await req.downloadAndInstall()
        }
    }
    
    private func reserveLocale() async throws {
        let want = locale.identifier(.bcp47)
        let reserved = await AssetInventory.reservedLocales
        if reserved.contains(where: { $0.identifier(.bcp47) == want }) {
            return
        }
        try await AssetInventory.reserve(locale: locale)
    }
    
    private func prepareNextPipeline() {
        let should: Bool = lock.withLock { modelReady && next == nil && !active }
        guard should else { return }
        let transcriber = Self.makeTranscriber(locale: locale)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        Task {
            do { try await analyzer.start(inputSequence: stream) }
            catch { log.error("ASR pré-démarrage: \(error.localizedDescription, privacy: .public)") }
        }
        let kept: Bool = lock.withLock {
            guard next == nil else { return false }
            next = PreparedPipeline(transcriber: transcriber, analyzer: analyzer, input: continuation)
            return true
        }
        if kept {
            log.info("ASR: pipeline pré-démarré (prochaine utterance à chaud)")
        } else {
            continuation.finish()
        }
    }
    
    deinit {
        next?.input.finish()
    }
    
    @discardableResult
    func beginSegment() -> Bool {
        let started: Int? = lock.withLock {
            guard modelReady, !active else { return nil }
            active = true
            return text.restart()
        }
        guard let segment = started else {
            log.info("ASR: segment refusé (précédent pas encore libéré) → cette utterance partira en audio brut")
            return false
        }
        
        let transcriber: SpeechTranscriber
        let analyzer: SpeechAnalyzer
        let continuation: AsyncStream<AnalyzerInput>.Continuation
        if let prepared = lock.withLock({ let p = next; next = nil; return p }) {
            (transcriber, analyzer, continuation) = (prepared.transcriber, prepared.analyzer, prepared.input)
        } else {
            log.info("ASR: pas de pipeline pré-démarré → création à chaud pour ce segment")
            transcriber = Self.makeTranscriber(locale: locale)
            analyzer = SpeechAnalyzer(modules: [transcriber])
            let (stream, cont) = AsyncStream<AnalyzerInput>.makeStream()
            continuation = cont
            Task { [weak self] in
                do { try await analyzer.start(inputSequence: stream) }
                catch { log.error("ASR start: \(error.localizedDescription, privacy: .public)"); self?.teardown() }
            }
        }
        
        let (rawAudio, rawContinuation) = AsyncStream<AVAudioPCMBuffer>.makeStream(bufferingPolicy: .unbounded)
        
        let results = Task { [weak self] in
            guard let self else { return }
            do {
                for try await result in transcriber.results {
                    let chunk = String(result.text.characters)
                    let display: String = self.lock.withLock {
                        self.text.receive(chunk, isFinal: result.isFinal, of: segment)
                        return self.text.shown
                    }
                    log.debug("ASR résultat \(result.isFinal ? "FINAL" : "volatil", privacy: .public): \(chunk.count, privacy: .public) car → affichage \(display.count, privacy: .public) car")
                    if !display.isEmpty {
                        self.onPartial?(display)
                    }
                }
            } catch {
                log.error("ASR results: \(error.localizedDescription, privacy: .public)")
                self.lock.withLock { self.text.fail(of: segment) }
            }
        }
        
        let feeder = Task { [weak self] in
            guard let self else { return }
            for await buffer in rawAudio {
                guard let fmt = self.analyzerFormat,
                      let converted = self.convert(buffer, to: fmt) else {
                    self.lock.withLock { self.text.fail(of: segment) }
                    continue
                }
                continuation.yield(AnalyzerInput(buffer: converted))
            }
            continuation.finish()
        }
        
        lock.withLock {
            self.analyzer = analyzer
            self.rawAudioContinuation = rawContinuation
            self.resultsTask = results
            self.feederTask = feeder
        }
        return true
    }
    
    func append(_ buffer: AVAudioPCMBuffer) {
        let cont = lock.withLock { rawAudioContinuation }
        cont?.yield(buffer)
    }
    
    func finishSegment() async -> Transcription {
        let (raw, analyzer, feeder, results):
            // swiftlint:disable:next large_tuple
            (AsyncStream<AVAudioPCMBuffer>.Continuation?, SpeechAnalyzer?, Task<Void, Never>?, Task<Void, Never>?) =
            lock.withLock { (rawAudioContinuation, self.analyzer, self.feederTask, self.resultsTask) }
        guard raw != nil else { return .failed }
        let segment = lock.withLock { text.segment }
        raw?.finish()
        let finishing = Task {
            await feeder?.value
            do { try await analyzer?.finalizeAndFinishThroughEndOfInput() }
            catch {
                log.error("ASR finalize: \(error.localizedDescription, privacy: .public)")
                self.lock.withLock { self.text.fail(of: segment) }
            }
            await results?.value
        }
        // En retard, le texte définitif ne retient pas la phrase : les mots déjà montrés partent.
        let ended = await waitForEnd(of: finishing, atMost: finalTextWait)
        let outcome = lock.withLock {
            if !ended {
                text.fail(of: segment)
            }
            return text.outcome
        }
        teardown()
        return outcome
    }
    
    func cancelSegment() {
        teardown()
    }
    
    private func teardown() {
        lock.withLock {
            rawAudioContinuation?.finish(); rawAudioContinuation = nil
            feederTask?.cancel(); feederTask = nil
            resultsTask?.cancel(); resultsTask = nil
            analyzer = nil
            text.restart()
            active = false
        }
        Task { [weak self] in self?.prepareNextPipeline() }
    }
    
    private func convert(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if buffer.format == format {
            return buffer
        }
        if converter == nil || convInFmt != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            convInFmt = buffer.format
        }
        guard let converter else { return nil }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let cap = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: cap) else { return nil }
        var fed = false
        var err: NSError?
        converter.convert(to: out, error: &err) { _, status in
            if fed {
                status.pointee = .noDataNow; return nil
            }
            fed = true; status.pointee = .haveData; return buffer
        }
        return err == nil ? out : nil
    }
}
