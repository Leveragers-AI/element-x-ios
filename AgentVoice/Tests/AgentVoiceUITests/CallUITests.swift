import AgentVoiceActivity
import AgentVoiceCore
@testable import AgentVoiceUI
import Metal
import SwiftUI
import Testing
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

struct CallVisualStateTests {
    init() {
        AppLocale.shared.language = .fr
    }
    
    @Test("An open microphone gives me the floor and says so")
    func listening() {
        let v = makeVisual(.init())
        #expect(v.orbMode == .listening)
        #expect(v.orbTone == .open)
        #expect(v.status == "À l'écoute")
        #expect(v.phrase == "Je t'écoute")
        #expect(v.canSpeakNow)
        #expect(!v.canRedial)
    }
    
    @Test("Muting on my turn turns the orb grey, and the phrase says the microphone is off")
    func muted() {
        let v = makeVisual(.init(micMuted: true))
        #expect(v.orbTone == .dormant)
        #expect(v.status == "Micro coupé")
        #expect(v.showsMuted)
        #expect(!v.canSpeakNow)
        #expect(v.phrase == "Micro coupé, je ne t'entends plus")
    }
    
    @Test("A reply that failed is told even with the microphone muted")
    func failureWhileMuted() {
        let v = makeVisual(.init(micMuted: true, notice: .agentFailed))
        #expect(v.showsMuted)
        #expect(v.phrase == CallModel.CallNotice.agentFailed.hint ?? CallModel.CallNotice.agentFailed.status)
    }
    
    @Test("A short pull expands the call, a long one moves the pill to the other edge")
    func pillRelease() {
        #expect(PillRelease(edge: .top, travel: 10, height: 800) == .stay)
        #expect(PillRelease(edge: .top, travel: -80, height: 800) == .stay)
        #expect(PillRelease(edge: .top, travel: 80, height: 800) == .expand)
        #expect(PillRelease(edge: .top, travel: 400, height: 800) == .move(to: .bottom))
        #expect(PillRelease(edge: .bottom, travel: -80, height: 800) == .expand)
        #expect(PillRelease(edge: .bottom, travel: -400, height: 800) == .move(to: .top))
    }
    
    @Test("At the bottom, the pill stays above the composer, however tall, and below the room's title")
    func pillAboveComposer() {
        let container = CGRect(x: 0, y: 60, width: 400, height: 760)
        #expect(PillClearance.bottom(composerTop: nil, container: container) == 68)
        #expect(PillClearance.bottom(composerTop: 790, container: container) == 68)
        #expect(PillClearance.bottom(composerTop: 700, container: container) == 128)
        #expect(PillClearance.bottom(composerTop: 100, container: container) == 628)
    }
    
    @Test("The microphone button waits until the agent can listen")
    func microphoneButton() {
        #expect(makeVisual(.init()).canToggleMic)
        #expect(makeVisual(.init(micMuted: true, assistantSpeaking: true)).canToggleMic)
        #expect(!makeVisual(.init(introWaiting: true)).canToggleMic)
        #expect(!makeVisual(.init(sessionReady: false)).canToggleMic)
        #expect(!makeVisual(.init(connection: .connecting)).canToggleMic)
    }
    
    @Test("A reply not heard yet is still thinking")
    func inaudibleReply() {
        let v = makeVisual(.init(assistantSpeaking: true))
        #expect(v.orbMode == .thinking)
        #expect(v.status == "Je réfléchis…")
        #expect(v.phrase == "Je réfléchis…")
    }
    
    @Test("An audible reply has the agent's colour, and only promises the interruption once it works", arguments: [true, false])
    func audibleReply(bargeInArmed: Bool) {
        let v = makeVisual(.init(assistantSpeaking: true, bargeInArmed: bargeInArmed, assistantAudible: true))
        #expect(v.orbMode == .speaking)
        #expect(v.orbTone == .blocked)
        #expect(v.status == "Réponse…")
        #expect(v.phrase == (bargeInArmed ? "Tu peux m'interrompre" : "Je te réponds…"))
    }
    
    @Test("A first connection and a reconnection read differently")
    func connecting() {
        #expect(makeVisual(.init(connection: .connecting)).phrase == "Connexion…")
        #expect(makeVisual(.init(connection: .connecting, reconnecting: true)).phrase == "Reconnexion…")
        #expect(makeVisual(.init(connection: .connecting)).orbMode == .connecting)
        #expect(makeVisual(.init(sessionReady: false)).orbTone == .dormant)
    }
    
    @Test("A microphone failure comes before everything else")
    func microphoneFailure() {
        let v = makeVisual(.init(micMuted: true, listening: false, micFailure: .denied, notice: .agentSilent))
        #expect(v.status == CallModel.MicFailure.denied.status)
        #expect(v.phrase == CallModel.MicFailure.denied.hint)
    }
    
    @Test("A refused microphone ends the call, and only the Settings can help")
    func microphoneDenied() {
        let v = makeVisual(.init(connection: .disconnected, listening: false, micFailure: .denied, sessionReady: false))
        #expect(v.isOver)
        #expect(v.needsMicPermission)
        #expect(!v.canRedial)
        #expect(!v.canRestartMic)
    }
    
    @Test("Audio that could not start can be called again")
    func audioUnavailable() {
        let v = makeVisual(.init(connection: .disconnected, listening: false, micFailure: .unavailable, sessionReady: false))
        #expect(v.isOver)
        #expect(v.canRedial)
        #expect(!v.needsMicPermission)
    }
    
    @Test("A microphone taken during the call can be restarted, and the orb does not claim the agent is busy")
    func microphoneTaken() {
        let v = makeVisual(.init(listening: false, micFailure: .busy))
        #expect(v.canRestartMic)
        #expect(!v.isOver)
        #expect(v.orbTone == .dormant)
    }
    
    @Test("Hanging up does not swap the buttons while the call leaves the screen")
    func hangingUp() {
        #expect(!makeVisual(.init(connection: .disconnected, notice: .ending)).isOver)
        #expect(!makeVisual(.init(connection: .disconnected)).isOver)
    }
    
    @Test("Calling again is offered only when it can help", arguments: [(CallModel.CallNotice.lost, true), (.unreachable, true), (.noSession, true),
                                                                        (.callUnavailable, true), (.noAccess, false)])
    func failedCall(notice: CallModel.CallNotice, canRedial: Bool) {
        let v = makeVisual(.init(connection: .disconnected, micMuted: true, notice: notice))
        #expect(v.status == notice.status)
        #expect(v.phrase == notice.hint)
        #expect(v.orbTone == .dormant)
        #expect(!v.showsMuted)
        #expect(v.isOver)
        #expect(v.canRedial == canRedial)
        #expect(!makeVisual(.init(connection: .connecting, notice: notice)).canRedial)
    }
    
    @Test("The lock screen card copies the derived state")
    func liveActivityState() {
        let muted = CallActivityAttributes.ContentState(makeVisual(.init(micMuted: true, assistantSpeaking: true, assistantAudible: true)))
        #expect(muted.status == "Micro coupé")
        #expect(muted.tone == .blocked)
        #expect(muted.micMuted)
        let lost = CallActivityAttributes.ContentState(makeVisual(.init(connection: .disconnected, micMuted: true, notice: .lost)))
        #expect(lost.tone == .dormant)
        #expect(!lost.micMuted)
        #expect(lost.isOver)
    }
    
    @Test("The timer stops with the call, on the card too")
    func liveActivityTimer() {
        let start = Date()
        #expect(CallActivityAttributes.ContentState(makeVisual(.init()), startedAt: start).startedAt == start)
        let lost = makeVisual(.init(connection: .disconnected, notice: .lost))
        #expect(CallActivityAttributes.ContentState(lost, startedAt: start).startedAt == nil)
    }
    
    @Test("The lock screen card speaks the app's language")
    func cardLanguage() {
        #expect(CallActivityLanguage(AppLanguage.es) == .es)
        #expect(CallActivityLanguage(AppLanguage.en) == .en)
    }
    
    private func makeVisual(_ input: CallModel.VisualInput) -> CallVisualState {
        CallVisualState(input)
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

@MainActor
struct CallPresenceTests {
    @Test("The portrait shrinks, then moves up into the header, as the conversation needs room")
    func growingThread() {
        let empty = presence(threadHeight: nil)
        #expect(!empty.isHeader)
        #expect(empty.diameter == AgentOrb.coreDiameter)
        #expect(presence(threadHeight: 100) == empty, "there is room for both")
        
        let shrunk = presence(threadHeight: 420)
        #expect(!shrunk.isHeader)
        #expect(shrunk.diameter < empty.diameter)
        
        let header = presence(threadHeight: 470)
        #expect(header.isHeader)
        #expect(header.diameter == 32, "the same as the room's header")
        #expect(presence(threadHeight: 5000) == header)
    }
    
    @Test("On a small screen, the portrait stays in the middle until the first words")
    func smallScreen() {
        #expect(!CallPresence(height: 480, threadHeight: nil, reservedHeight: 200).isHeader)
        #expect(!CallPresence(height: 480, threadHeight: 60, reservedHeight: 200).isHeader)
        #expect(CallPresence(height: 480, threadHeight: 200, reservedHeight: 200).isHeader)
    }
    
    private func presence(threadHeight: CGFloat?) -> CallPresence {
        CallPresence(height: 800, threadHeight: threadHeight, reservedHeight: 200)
    }
}

struct ThreadFollowingTests {
    @Test("The thread keeps up with the reply being written")
    func replyGrows() {
        var following = ThreadFollowing()
        following.positionChanged(from: position(offset: 600, contentHeight: 1000), to: position(offset: 600, contentHeight: 1100), byPerson: false)
        #expect(following.isFollowing)
        #expect(!following.offersReturn)
    }
    
    @Test("Moving up to read stops it, even by a little, and what follows does not take the person back down")
    func scrollUp() {
        var following = ThreadFollowing()
        #expect(following.isFollowing)
        
        following.positionChanged(from: position(offset: 600), to: position(offset: 590), byPerson: true)
        #expect(!following.isFollowing)
        #expect(!following.offersReturn, "the end is still in sight")
        
        following.positionChanged(from: position(offset: 590), to: position(offset: 590, contentHeight: 1100), byPerson: false)
        #expect(!following.isFollowing)
        #expect(following.offersReturn)
    }
    
    @Test("Back at the end, by hand or with the button, it keeps up again")
    func returnToEnd() {
        var following = ThreadFollowing()
        following.positionChanged(from: position(offset: 600), to: position(offset: 200), byPerson: true)
        #expect(following.offersReturn)
        following.positionChanged(from: position(offset: 200), to: position(offset: 400), byPerson: true)
        #expect(!following.isFollowing, "not there yet")
        following.positionChanged(from: position(offset: 400), to: position(offset: 580), byPerson: true)
        #expect(following.isFollowing)
        #expect(!following.offersReturn)
        
        following.positionChanged(from: position(offset: 580), to: position(offset: 200), byPerson: true)
        #expect(!following.isFollowing)
        following.returnToEnd()
        #expect(following.isFollowing)
        #expect(!following.offersReturn)
    }
    
    @Test("The bounce at the end and a thread moving by itself are not someone moving up")
    func notTheirMove() {
        var following = ThreadFollowing()
        following.positionChanged(from: position(offset: 640), to: position(offset: 600), byPerson: true)
        #expect(following.isFollowing)
        following.positionChanged(from: position(offset: 600), to: ThreadPosition(offset: 500, contentHeight: 1000, visibleHeight: 450), byPerson: false)
        #expect(following.isFollowing)
    }
    
    private func position(offset: CGFloat, contentHeight: CGFloat = 1000) -> ThreadPosition {
        ThreadPosition(offset: offset, contentHeight: contentHeight, visibleHeight: 400)
    }
}
