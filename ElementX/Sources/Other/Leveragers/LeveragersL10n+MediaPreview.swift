//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Leveragers: the texts of the upload preview when several pictures are taken one after the other.
nonisolated extension LeveragersL10n {
    /// Add a photo
    static var mediaPreviewAddPhoto: String {
        L10n.tr("Leveragers", "media_preview_add_photo")
    }
    
    /// %1$d at most
    static func mediaPreviewLimitReached(_ limit: Int) -> String {
        L10n.tr("Leveragers", "media_preview_limit_reached", limit)
    }
    
    /// Removed
    static var mediaPreviewRemoved: String {
        L10n.tr("Leveragers", "media_preview_removed")
    }
    
    /// Discard everything?
    static var mediaPreviewDiscardTitle: String {
        L10n.tr("Leveragers", "media_preview_discard_title")
    }
    
    /// These photos and videos aren't saved on your device.
    static var mediaPreviewDiscardMessage: String {
        L10n.tr("Leveragers", "media_preview_discard_message")
    }
    
    /// Discard
    static var mediaPreviewDiscardConfirm: String {
        L10n.tr("Leveragers", "media_preview_discard_confirm")
    }
    
    /// Keep
    static var mediaPreviewDiscardKeep: String {
        L10n.tr("Leveragers", "media_preview_discard_keep")
    }
}
