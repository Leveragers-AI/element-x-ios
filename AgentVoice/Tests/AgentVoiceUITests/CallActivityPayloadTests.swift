import AgentVoiceActivity
import UIKit
import XCTest

final class CallActivityPayloadTests: XCTestCase {
    private func photoLikeImage(side: CGFloat = 2048) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { ctx in
            let colors = [UIColor.systemTeal.cgColor, UIColor.systemIndigo.cgColor, UIColor.systemOrange.cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil)!
            ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: side, y: side), options: [])
            for i in 0..<40 {
                let f = CGFloat(i) / 40
                UIColor(hue: f, saturation: 0.7, brightness: 0.9, alpha: 0.5).setFill()
                ctx.cgContext.fillEllipse(in: CGRect(x: side * f * 0.8, y: side * (1 - f) * 0.7,
                                                     width: side * 0.25, height: side * 0.3))
            }
        }
    }
    
    private func noiseImage(side: Int = 1024) -> UIImage {
        var generator = SystemRandomNumberGenerator()
        var bytes = [UInt8](repeating: 255, count: side * side * 4)
        for i in stride(from: 0, to: bytes.count, by: 4) {
            bytes[i] = UInt8.random(in: 0...255, using: &generator)
            bytes[i + 1] = UInt8.random(in: 0...255, using: &generator)
            bytes[i + 2] = UInt8.random(in: 0...255, using: &generator)
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let cgImage = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                              provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return UIImage(cgImage: cgImage)
    }
    
    private func payloadSize(portrait: Data?, name: String) throws -> Int {
        let attributes = CallActivityAttributes(agentName: name, portrait: portrait, language: .es)
        let state = CallActivityAttributes.ContentState(status: "Reconexión… un momento, por favor", tone: .dormant, micMuted: true,
                                                        startedAt: Date())
        return try JSONEncoder().encode(attributes).count + JSONEncoder().encode(state).count
    }
    
    func testLargePortraitIsShrunkUnderTheBudget() throws {
        let data = try XCTUnwrap(CallActivityAttributes.encodePortrait(photoLikeImage()))
        XCTAssertLessThanOrEqual(data.count, CallActivityAttributes.portraitBudget)
        let image = try XCTUnwrap(UIImage(data: data))
        XCTAssertLessThanOrEqual(image.size.width * image.scale, CallActivityAttributes.portraitSide)
    }
    
    func testPayloadWithLargePortraitAndLongNameStaysUnderTheLimit() throws {
        let portrait = CallActivityAttributes.encodePortrait(photoLikeImage())
        XCTAssertNotNil(portrait)
        let name = String(repeating: "Agent de démonstration ", count: 3)
        let size = try payloadSize(portrait: portrait, name: name)
        XCTAssertLessThanOrEqual(size, CallActivityAttributes.payloadLimit, "payload is \(size) bytes")
    }
    
    func testIncompressiblePortraitNeverBreaksTheLimit() throws {
        let portrait = CallActivityAttributes.encodePortrait(noiseImage())
        if let portrait {
            XCTAssertLessThanOrEqual(portrait.count, CallActivityAttributes.portraitBudget)
        }
        let size = try payloadSize(portrait: portrait, name: "Atlas")
        XCTAssertLessThanOrEqual(size, CallActivityAttributes.payloadLimit, "payload is \(size) bytes")
    }
    
    func testPortraitFromEncodedData() throws {
        let png = try XCTUnwrap(photoLikeImage(side: 600).pngData())
        XCTAssertNotNil(CallActivityAttributes.encodePortrait(data: png))
        XCTAssertNil(CallActivityAttributes.encodePortrait(data: Data([1, 2, 3])))
        XCTAssertNil(CallActivityAttributes.encodePortrait(nil))
    }
    
    func testInitialFallsBackFromTheName() {
        XCTAssertEqual(CallActivityAttributes(agentName: " atlas", portrait: nil).initial, "A")
        XCTAssertEqual(CallActivityAttributes(agentName: "Nova", portrait: nil).initial, "N")
        XCTAssertEqual(CallActivityAttributes(agentName: "", portrait: nil).initial, "A")
    }
    
    func testCardLabelsFollowTheGivenLanguage() throws {
        let attributes = CallActivityAttributes(agentName: "Atlas", portrait: nil, language: .en)
        let decoded = try JSONDecoder().decode(CallActivityAttributes.self, from: JSONEncoder().encode(attributes))
        XCTAssertEqual(decoded.language, .en)
        XCTAssertEqual(decoded.agentName, "Atlas")
    }
}

@MainActor
final class CallActivityActionsTests: XCTestCase {
    func testSecondMicTapWithinTheGraceIsIgnored() async {
        var toggles = 0
        CallActivityActions.shared.toggleMic = { toggles += 1 }
        defer { CallActivityActions.shared.toggleMic = nil }
        _ = try? await ToggleMicIntent().perform()
        _ = try? await ToggleMicIntent().perform()
        XCTAssertEqual(toggles, 1)
    }
    
    func testHangUpReachesTheRegisteredHandler() async {
        var hungUp = false
        CallActivityActions.shared.hangUp = { hungUp = true }
        defer { CallActivityActions.shared.hangUp = nil }
        _ = try? await EndCallIntent().perform()
        XCTAssertTrue(hungUp)
    }
}
