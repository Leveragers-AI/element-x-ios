//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import UIKit

enum MediaUploadPreviewScreenViewModelAction {
    /// The screen is done, with how many rooms got at least one of the files, or `nil` when nothing was sent.
    case dismiss(sentRoomCount: Int?)
}

/// Leveragers: lets more pictures be taken from the preview. Only given when the first one came from the camera.
struct MediaUploadPreviewCamera {
    /// How many files can be sent at once.
    let mediaLimit: Int
    let orientationManager: OrientationManagerProtocol
}

/// Leveragers: the file the preview has to show. The version changes with each request, even for the same file.
struct MediaUploadPreviewFocus: Equatable {
    var index = 0
    var version = 0
}

struct MediaUploadPreviewScreenViewState: BindableState {
    var mediaURLs: [URL]
    var title: String?
    let shouldShowCaptionWarning: Bool
    /// The indices of the pictures that can be drawn on. Empty when drawing is disabled.
    var drawableMediaIndices: Set<Int>
    var shouldDisableInteraction = false
    
    /// Leveragers: how many files can be sent at once, or `nil` when the files can't be added to or removed.
    var mediaLimit: Int?
    var focus = MediaUploadPreviewFocus()
    /// Leveragers: whether the last file that was removed can still be put back.
    var canUndoRemoval = false
    
    var canAddMedia: Bool {
        guard let mediaLimit else { return false }
        return mediaURLs.count < mediaLimit
    }
    
    var mediaEditVersion = 0
    
    var bindings: MediaUploadPreviewScreenBindings
}

struct MediaUploadPreviewScreenBindings: BindableState {
    var caption: NSAttributedString
    var presendCallback: (() -> Void)?
    var selectedRange = NSRange(location: 0, length: 0)
    
    var isPresentingMediaCaptionWarning = false
    var presentedEditor: MediaUploadPreviewEditor?
    var isPresentingCamera = false
    var alertInfo: AlertInfo<MediaUploadPreviewAlertType>?
}

enum MediaUploadPreviewEditor: Hashable, Identifiable {
    case crop(index: Int)
    case draw(index: Int)
    
    var id: Self {
        self
    }
}

enum MediaUploadPreviewAlertType: Hashable {
    case maxUploadSizeUnknown
    case maxUploadSizeExceeded(limit: UInt)
    case discardMedia
}

enum MediaUploadPreviewScreenViewAction {
    case send
    case cancel
    case editedMedia(image: UIImage, index: Int)
    case savingDrawing
    case savedDrawing(index: Int, didDraw: Bool)
    case openCamera
    case tookMedia(URL)
    case cancelledCamera
    case failedTakingMedia(CameraPickerError)
    case showMedia(index: Int)
    case removeMedia(index: Int)
    case undoRemoval
}
