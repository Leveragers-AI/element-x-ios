import AgentVoiceActivity
import AgentVoiceCore
@testable import AgentVoiceUI
import Metal
import SwiftUI
import XCTest

final class ShaderLibraryTests: XCTestCase {
    func testMetalLibraryIsInTheModuleBundleWithBothShaders() throws {
        let bundle = VoiceShaders.bundle
        XCTAssertNotNil(bundle.url(forResource: "default", withExtension: "metallib"),
                        "no default.metallib in \(bundle.bundlePath)")
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let library = try device.makeDefaultLibrary(bundle: bundle)
        XCTAssertTrue(library.functionNames.contains("cloudField"), "\(library.functionNames)")
        XCTAssertTrue(library.functionNames.contains("smokeAura"), "\(library.functionNames)")
    }
    
    @MainActor
    func testCloudShaderRendersThroughSwiftUI() throws {
        let side: CGFloat = 120
        let view = Circle()
            .fill(Color.white)
            .colorEffect(VoiceShaders.library.cloudField(.float2(side, side), .float(12.5), .float(0.4),
                                                         .float(0.5), .float(0.4), .float(0)))
            .frame(width: side, height: side)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage)
        let alphas = try alphaSamples(image)
        let inside = alphas.filter { $0 > 0 }
        XCTAssertFalse(inside.isEmpty, "the shader drew nothing")
        let mean = inside.reduce(0, +) / Double(inside.count)
        let variance = inside.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(inside.count)
        XCTAssertGreaterThan(variance.squareRoot(), 0.02, "uniform disc: the cloud shader did not run")
    }
    
    private func alphaSamples(_ image: CGImage) throws -> [Double] {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return stride(from: 3, to: pixels.count, by: 4).map { Double(pixels[$0]) / 255 }
    }
}

final class CallVisualStateTests: XCTestCase {
    override func setUp() {
        AppLocale.shared.language = .fr
    }
    
    private func visual(_ input: CallModel.VisualInput) -> CallVisualState { CallVisualState(input) }
    
    func testListening() {
        let v = visual(.init())
        XCTAssertEqual(v.orbMode, .listening)
        XCTAssertEqual(v.orbTone, .open)
        XCTAssertEqual(v.status, "À l'écoute")
        XCTAssertNil(v.hint)
        XCTAssertTrue(v.canSpeakNow)
    }
    
    func testMutedKeepsTheTurnButSaysItInTheStatus() {
        let v = visual(.init(micMuted: true))
        XCTAssertEqual(v.orbTone, .open, "muting does not change whose turn it is")
        XCTAssertEqual(v.status, "Micro coupé")
        XCTAssertTrue(v.showsMuted)
        XCTAssertFalse(v.canSpeakNow)
        XCTAssertEqual(v.hint, "Rouvre le micro pour me parler")
    }
    
    func testSpeakingNeedsToBeHeard() {
        let silent = visual(.init(assistantSpeaking: true))
        XCTAssertEqual(silent.orbMode, .thinking)
        XCTAssertEqual(silent.status, "Je réfléchis…")
        let audible = visual(.init(assistantSpeaking: true, bargeInArmed: true, assistantAudible: true))
        XCTAssertEqual(audible.orbMode, .speaking)
        XCTAssertEqual(audible.orbTone, .blocked, "while it speaks the colour is the agent's, even when barge-in is armed")
        XCTAssertEqual(audible.status, "Réponse…")
        XCTAssertEqual(audible.hint, "Tu peux parler pour m'interrompre")
    }
    
    func testConnectingAndReconnecting() {
        XCTAssertEqual(visual(.init(connection: .connecting)).status, "Connexion…")
        XCTAssertEqual(visual(.init(connection: .connecting, reconnecting: true)).status, "Reconnexion…")
        XCTAssertEqual(visual(.init(connection: .connecting)).orbMode, .connecting)
        XCTAssertEqual(visual(.init(sessionReady: false)).orbTone, .dormant)
    }
    
    func testMicFailureComesFirst() {
        let v = visual(.init(micMuted: true, listening: false, micFailure: .denied, notice: .agentSilent))
        XCTAssertEqual(v.status, CallModel.MicFailure.denied.status)
        XCTAssertEqual(v.hint, CallModel.MicFailure.denied.hint)
    }
    
    func testAccessNotices() {
        let v = visual(.init(connection: .disconnected, notice: .noAccess))
        XCTAssertEqual(v.status, "Accès refusé")
        XCTAssertEqual(v.hint, "Ce compte n'a pas accès aux agents.")
        XCTAssertEqual(v.orbTone, .dormant)
        XCTAssertFalse(v.showsMuted)
    }
    
    func testLiveActivityStateCopiesTheDerivedState() {
        let muted = CallActivityAttributes.ContentState(visual(.init(micMuted: true, assistantSpeaking: true, assistantAudible: true)))
        XCTAssertEqual(muted.status, "Micro coupé")
        XCTAssertEqual(muted.tone, .blocked)
        XCTAssertTrue(muted.micMuted)
        let lost = CallActivityAttributes.ContentState(visual(.init(connection: .disconnected, micMuted: true, notice: .lost)))
        XCTAssertEqual(lost.tone, .dormant)
        XCTAssertFalse(lost.micMuted, "a lost link is not a muted microphone")
    }
    
    func testCardLanguageFollowsTheApp() {
        XCTAssertEqual(CallActivityLanguage(AppLanguage.es), .es)
        XCTAssertEqual(CallActivityLanguage(AppLanguage.en), .en)
    }
}

@MainActor
final class GallerySnapshotTests: XCTestCase {
    private let size = CGSize(width: 402, height: 874)
    
    private var outputDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".voice-shots", isDirectory: true)
    }
    
    func testRenderGalleryStates() throws {
        AppLocale.shared.language = .fr
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let portrait = Self.demoPortrait()
        var rendered = 0
        for (index, scenario) in GalleryScenario.all.enumerated() {
            let surfaces: [CallUIGallery.Surface] = index < 8 ? [.call, .pill, .liveActivity] : [.call, .liveActivity]
            for surface in surfaces {
                let model = PreviewCallModel()
                scenario.apply(to: model)
                let stage = GalleryStage(surface: surface, scenario: scenario, model: model,
                                         agentName: "Atlas", agentAvatar: index.isMultiple(of: 2) ? portrait : nil,
                                         animatesVoice: false)
                    .frame(width: size.width, height: size.height)
                    .background(VoiceBrand.canvas)
                let renderer = ImageRenderer(content: stage)
                renderer.scale = 2
                renderer.proposedSize = ProposedViewSize(size)
                let image = try XCTUnwrap(renderer.uiImage, "\(scenario.title) \(surface)")
                let data = try XCTUnwrap(image.pngData())
                let name = String(format: "%02d-%@-%@.png", index, surface.rawValue, Self.slug(scenario.title))
                try data.write(to: outputDirectory.appendingPathComponent(name))
                rendered += 1
            }
        }
        XCTAssertGreaterThan(rendered, 40)
    }
    
    private static func slug(_ s: String) -> String {
        s.folding(options: .diacriticInsensitive, locale: nil).lowercased()
            .map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
    }
    
    static func demoPortrait() -> UIImage {
        let side: CGFloat = 400
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { ctx in
            let colors = [UIColor(red: 0.98, green: 0.80, blue: 0.62, alpha: 1).cgColor,
                          UIColor(red: 0.45, green: 0.30, blue: 0.62, alpha: 1).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil)!
            ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: side, y: side), options: [])
            UIColor(white: 1, alpha: 0.9).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: side * 0.32, y: side * 0.18, width: side * 0.36, height: side * 0.40))
            ctx.cgContext.fillEllipse(in: CGRect(x: side * 0.16, y: side * 0.62, width: side * 0.68, height: side * 0.60))
        }
    }
}
