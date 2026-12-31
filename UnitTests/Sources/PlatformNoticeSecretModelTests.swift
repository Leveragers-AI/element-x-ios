//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing
import UIKit
import UniformTypeIdentifiers

@MainActor
struct PlatformNoticeSecretModelTests {
    private static let value = " example \n  value\n"
    
    @Test("A secret is hidden when its card opens, then shown and hidden on demand")
    func showing() {
        let model = model(expiresIn: 900)
        #expect(!model.isShown)
        #expect(!model.isExpired)
        model.toggle()
        #expect(model.isShown)
        model.toggle()
        #expect(!model.isShown)
    }
    
    @Test("A card opened after the end of its secret has nothing to show")
    func expired() {
        #expect(model(expiresIn: -1).isExpired)
        #expect(model(expiresIn: 0).isExpired)
    }
    
    @Test("A secret ends by itself while its card is on screen", .timeLimit(.minutes(1)))
    func expiresOnScreen() async {
        let model = model(expiresIn: 0.3)
        model.toggle()
        #expect(!model.isExpired)
        await model.waitForExpiry()
        #expect(model.isExpired)
        #expect(model.secret.expiresAt <= .now)
    }
    
    @Test("A card that leaves the screen stops waiting, even for a date absurdly far")
    func leavesScreen() async {
        let model = PlatformNoticeSecretModel(secret: .init(title: "Key", value: Self.value, expiresAt: Date(timeIntervalSince1970: Double(Int.max) / 1000)))
        let task = Task { await model.waitForExpiry() }
        await Task.yield()
        task.cancel()
        await task.value
        #expect(!model.isExpired)
    }
    
    @Test("The value is copied as it is without being shown, for a short while, and reaches the person's other devices")
    func copy() throws {
        let model = model(expiresIn: 900)
        let pasteboard = PasteboardSpy()
        model.copy(pasteboard: pasteboard)
        
        #expect(pasteboard.items.count == 1)
        #expect(pasteboard.items.first?[UTType.utf8PlainText.identifier] as? String == Self.value)
        #expect(!model.isShown)
        #expect(pasteboard.options[.localOnly] == nil)
        let expirationDate = try #require(pasteboard.options[.expirationDate] as? Date)
        #expect(abs(expirationDate.timeIntervalSinceNow - InlineCodeCopier.clipboardLifetime) < 10)
    }
    
    // MARK: - Helpers
    
    private func model(expiresIn delay: TimeInterval) -> PlatformNoticeSecretModel {
        .init(secret: .init(title: "Key", value: Self.value, expiresAt: .now.addingTimeInterval(delay)))
    }
}

private final class PasteboardSpy: LeveragersPasteboard {
    private(set) var items: [[String: Any]] = []
    private(set) var options: [UIPasteboard.OptionsKey: Any] = [:]
    
    func setItems(_ items: [[String: Any]], options: [UIPasteboard.OptionsKey: Any]) {
        self.items = items
        self.options = options
    }
}
