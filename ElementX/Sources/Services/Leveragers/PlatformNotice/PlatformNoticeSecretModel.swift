//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI
import UniformTypeIdentifiers

/// Leveragers: what the card of a secret shows. Its value is hidden each time the card opens, and gone once its time is over.
@MainActor @Observable
final class PlatformNoticeSecretModel {
    let secret: PlatformNotice.Secret
    
    private(set) var isShown = false
    private(set) var isExpired: Bool
    
    init(secret: PlatformNotice.Secret) {
        self.secret = secret
        isExpired = secret.expiresAt <= .now
    }
    
    func toggle() {
        isShown.toggle()
    }
    
    /// Returns once the secret has expired, or when the task is cancelled.
    func waitForExpiry() async {
        while secret.expiresAt > .now {
            // By the hour at most: the clock can change meanwhile, and a date can be absurdly far.
            try? await Task.sleep(for: .seconds(min(secret.expiresAt.timeIntervalSinceNow, 3600)))
            if Task.isCancelled {
                return
            }
        }
        isExpired = true
    }
    
    /// Puts the value on the clipboard for a short while, like inline code, but also on the person's other devices:
    /// a secret is often pasted on the Mac.
    func copy(pasteboard: LeveragersPasteboard = UIPasteboard.general) {
        pasteboard.setItems([[UTType.utf8PlainText.identifier: secret.value]],
                            options: [.expirationDate: Date.now.addingTimeInterval(InlineCodeCopier.clipboardLifetime)])
    }
}
