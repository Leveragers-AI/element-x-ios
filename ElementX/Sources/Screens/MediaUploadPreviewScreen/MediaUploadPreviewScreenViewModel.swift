//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

typealias MediaUploadPreviewScreenViewModelType = StateStoreViewModelV2<MediaUploadPreviewScreenViewState, MediaUploadPreviewScreenViewAction>

class MediaUploadPreviewScreenViewModel: MediaUploadPreviewScreenViewModelType, MediaUploadPreviewScreenViewModelProtocol {
    private let mediaSenders: [MediaSenderProtocol]
    private let userIndicatorController: UserIndicatorControllerProtocol
    
    private let mediaUploadingPreprocessor: MediaUploadingPreprocessor
    private var mediaURLs: [URL]
    
    private var processingTask: Task<Result<[MediaInfo], MediaUploadingPreprocessorError>, Never>
    private let clientProxy: ClientProxyProtocol
    private let galleryEnabled: Bool
    
    private let camera: MediaUploadPreviewCamera?
    private var removedMedia: (url: URL, index: Int)?
    private var removalExpiryTask: Task<Void, Never>?
    
    private var actionsSubject: PassthroughSubject<MediaUploadPreviewScreenViewModelAction, Never> = .init()
    
    var actions: AnyPublisher<MediaUploadPreviewScreenViewModelAction, Never> {
        actionsSubject.eraseToAnyPublisher()
    }
    
    init(mediaURLs: [URL],
         caption: NSAttributedString?,
         title: String?,
         shouldShowCaptionWarning: Bool,
         galleryEnabled: Bool,
         mediaUploadingPreprocessor: MediaUploadingPreprocessor,
         mediaSenders: [MediaSenderProtocol],
         clientProxy: ClientProxyProtocol,
         userIndicatorController: UserIndicatorControllerProtocol,
         camera: MediaUploadPreviewCamera? = nil) {
        self.mediaURLs = mediaURLs
        self.mediaUploadingPreprocessor = mediaUploadingPreprocessor
        self.mediaSenders = mediaSenders
        self.clientProxy = clientProxy
        self.userIndicatorController = userIndicatorController
        self.galleryEnabled = galleryEnabled
        self.camera = camera
        
        // Start processing the media whilst the user is reviewing it/adding a caption.
        processingTask = Self.processMedia(at: mediaURLs, preprocessor: mediaUploadingPreprocessor, clientProxy: clientProxy)
        
        super.init(initialViewState: MediaUploadPreviewScreenViewState(mediaURLs: mediaURLs,
                                                                       title: title,
                                                                       shouldShowCaptionWarning: shouldShowCaptionWarning,
                                                                       drawableMediaIndices: Self.drawableIndices(in: mediaURLs),
                                                                       mediaLimit: camera?.mediaLimit,
                                                                       bindings: .init(caption: caption ?? NSAttributedString())))
    }
    
    override func process(viewAction: MediaUploadPreviewScreenViewAction) {
        // Get the current caption before all the processing starts.
        let caption = state.bindings.caption.nonBlankString
        
        switch viewAction {
        case .send:
            guard !state.shouldDisableInteraction else { return }
            
            forgetRemovedMedia()
            startLoading()
            
            Task { [processingTask] in
                defer { stopLoading() }
                
                let result = await processingTask.value
                guard !processingTask.isCancelled else { return }
                switch result {
                case .success(let mediaInfos):
                    let sentRoomCount = await sendMedia(mediaInfos, caption: caption)
                    actionsSubject.send(.dismiss(sentRoomCount: sentRoomCount))
                case .failure(.maxUploadSizeUnknown):
                    showAlert(.maxUploadSizeUnknown)
                case .failure(.maxUploadSizeExceeded(let limit)):
                    showAlert(.maxUploadSizeExceeded(limit: limit))
                case .failure(let error):
                    MXLog.error("Failed processing media to upload with error: \(error)")
                    showError(label: L10n.screenMediaUploadPreviewErrorFailedProcessing)
                }
            }
        case .cancel:
            // Leveragers: pictures taken one after the other exist nowhere else, a single one is dismissed as before.
            if camera != nil, mediaURLs.count > 1 {
                showAlert(.discardMedia)
            } else {
                actionsSubject.send(.dismiss(sentRoomCount: nil))
            }
        case .editedMedia(let image, let index):
            guard mediaURLs.indices.contains(index),
                  let data = image.jpegData(compressionQuality: 1.0) else {
                return
            }
            
            do {
                try data.write(to: mediaURLs[index], options: .atomic)
                reloadEditedMedia()
            } catch {
                MXLog.error("Failed writing cropped image with error: \(error)")
            }
        case .savingDrawing:
            state.shouldDisableInteraction = true
        case .savedDrawing(let index, let didDraw):
            state.shouldDisableInteraction = false
            guard didDraw, mediaURLs.indices.contains(index) else { return }
            reloadEditedMedia()
        case .openCamera:
            openCamera()
        case .tookMedia(let url):
            closeCamera()
            guard state.canAddMedia else { return }
            forgetRemovedMedia()
            updateMedia(mediaURLs + [url], showing: mediaURLs.count)
        case .cancelledCamera:
            closeCamera()
        case .failedTakingMedia(let error):
            MXLog.error("Failed taking another picture with error: \(error)")
            closeCamera()
            showError(label: L10n.screenMediaPickerErrorFailedSelection)
        case .showMedia(let index):
            guard mediaURLs.indices.contains(index) else { return }
            showMedia(at: index)
        case .removeMedia(let index):
            removeMedia(at: index)
        case .undoRemoval:
            undoRemoval()
        }
    }
    
    func stopProcessing() {
        processingTask.cancel()
        removalExpiryTask?.cancel()
        closeCamera()
    }
    
    // MARK: - Private
    
    private func openCamera() {
        guard let camera, state.canAddMedia, !state.shouldDisableInteraction else { return }
        
        // As in the MediaPickerScreenCoordinator, the camera only works in portrait.
        camera.orientationManager.setOrientation(.portrait)
        camera.orientationManager.lockOrientation(.portrait)
        state.bindings.isPresentingCamera = true
    }
    
    private func closeCamera() {
        guard state.bindings.isPresentingCamera else { return }
        state.bindings.isPresentingCamera = false
        camera?.orientationManager.lockOrientation(.all)
    }
    
    private func showMedia(at index: Int) {
        state.focus = .init(index: index, version: state.focus.version + 1)
    }
    
    private func removeMedia(at index: Int) {
        // There's always something left to send: the last picture goes away by cancelling the screen.
        guard camera != nil, mediaURLs.count > 1, mediaURLs.indices.contains(index) else { return }
        
        var urls = mediaURLs
        removedMedia = (url: urls.remove(at: index), index: index)
        state.canUndoRemoval = true
        updateMedia(urls, showing: min(index, urls.count - 1))
        
        removalExpiryTask?.cancel()
        removalExpiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self?.forgetRemovedMedia()
        }
    }
    
    private func undoRemoval() {
        guard let removedMedia, state.canAddMedia else { return }
        forgetRemovedMedia()
        
        var urls = mediaURLs
        urls.insert(removedMedia.url, at: removedMedia.index)
        updateMedia(urls, showing: removedMedia.index)
    }
    
    private func forgetRemovedMedia() {
        removalExpiryTask?.cancel()
        removalExpiryTask = nil
        removedMedia = nil
        state.canUndoRemoval = false
    }
    
    /// Replaces the files to send and prepares them again.
    private func updateMedia(_ urls: [URL], showing index: Int) {
        mediaURLs = urls
        
        // The view rebuilds the preview when the files change, so the file to show has to be known first.
        showMedia(at: index)
        state.title = urls.count == 1 ? urls.first?.lastPathComponent : nil
        state.drawableMediaIndices = Self.drawableIndices(in: urls)
        state.mediaURLs = urls
        
        restartProcessing()
    }
    
    /// Reloads the preview and prepares the media again after a picture was changed on disk.
    private func reloadEditedMedia() {
        state.mediaEditVersion += 1
        restartProcessing()
    }
    
    private func restartProcessing() {
        processingTask.cancel()
        processingTask = Self.processMedia(at: mediaURLs, preprocessor: mediaUploadingPreprocessor, clientProxy: clientProxy)
    }
    
    private static func drawableIndices(in mediaURLs: [URL]) -> Set<Int> {
        // Leveragers: no drawing, as before Element X 26.12 (AppSettings.allowsDrawingOnMedia).
        guard AppSettings.allowsDrawingOnMedia, !ProcessInfo.processInfo.isiOSAppOnMac else { return [] }
        return Set(mediaURLs.indices.filter { canDraw(onMediaAt: mediaURLs[$0]) })
    }
    
    /// Whether the media is a still picture. Markup would flatten an animated image to a single frame.
    private static func canDraw(onMediaAt url: URL) -> Bool {
        guard UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return false
        }
        return CGImageSourceGetCount(source) == 1
    }
    
    private static func processMedia(at urls: [URL],
                                     preprocessor: MediaUploadingPreprocessor,
                                     clientProxy: ClientProxyProtocol) -> Task<Result<[MediaInfo], MediaUploadingPreprocessorError>, Never> {
        Task {
            guard case let .success(maxUploadSize) = await clientProxy.maxMediaUploadSize else { return .failure(.maxUploadSizeUnknown) }
            return await preprocessor.processMedia(at: urls, maxUploadSize: maxUploadSize)
        }
    }
    
    /// Sends the media with each sender in turn, showing one error when any of them didn't send every file.
    /// - Returns: How many senders sent at least one of the files.
    private func sendMedia(_ mediaInfos: [MediaInfo], caption: String?) async -> Int {
        var sentRoomCount = 0
        var hasFailure = false
        
        for mediaSender in mediaSenders {
            switch await mediaSender.sendMedia(mediaInfos, caption: caption, galleryEnabled: galleryEnabled) {
            case .success(let sentCount) where sentCount < mediaInfos.count:
                MXLog.error("Failed sending \(mediaInfos.count - sentCount) of \(mediaInfos.count) files.")
                hasFailure = true
                sentRoomCount += 1
            case .success:
                sentRoomCount += 1
            case .failure(let error):
                MXLog.error("Failed sending media with error: \(error)")
                hasFailure = true
            }
        }
        
        if hasFailure {
            showError(label: L10n.screenMediaUploadPreviewErrorFailedSending)
        }
        return sentRoomCount
    }
    
    private static let loadingIndicatorIdentifier = "\(MediaUploadPreviewScreenViewModel.self)-Loading"
    
    private func startLoading() {
        userIndicatorController.submitIndicator(UserIndicator(id: Self.loadingIndicatorIdentifier,
                                                              type: .modal(progress: .indeterminate, interactiveDismissDisabled: false, allowsInteraction: true),
                                                              title: L10n.commonPreparing,
                                                              persistent: true),
                                                delay: .milliseconds(100))
        
        state.shouldDisableInteraction = true
    }
    
    private func stopLoading() {
        userIndicatorController.retractIndicatorWithId(Self.loadingIndicatorIdentifier)
        state.shouldDisableInteraction = false
    }
    
    private func showError(label: String) {
        userIndicatorController.submitIndicator(UserIndicator(title: label))
    }
    
    private func showAlert(_ alertType: MediaUploadPreviewAlertType) {
        switch alertType {
        case .maxUploadSizeUnknown:
            state.bindings.alertInfo = .init(id: alertType,
                                             title: L10n.commonSomethingWentWrong,
                                             message: L10n.screenMediaUploadPreviewErrorCouldNotBeUploaded,
                                             primaryButton: .init(title: L10n.actionTryAgain) { [weak self] in
                                                 guard let self else { return }
                                                 processingTask = Self.processMedia(at: mediaURLs, preprocessor: mediaUploadingPreprocessor, clientProxy: clientProxy)
                                                 process(viewAction: .send)
                                             },
                                             secondaryButton: .init(title: L10n.actionCancel, role: .cancel) { })
        case .maxUploadSizeExceeded(let limit):
            state.bindings.alertInfo = .init(id: alertType,
                                             title: L10n.screenMediaUploadPreviewErrorTooLargeTitle,
                                             message: L10n.screenMediaUploadPreviewErrorTooLargeMessage(limit.formatted(.byteCount(style: .file))),
                                             primaryButton: .init(title: L10n.actionCancel, role: .cancel) { })
        case .discardMedia:
            state.bindings.alertInfo = .init(id: alertType,
                                             title: LeveragersL10n.mediaPreviewDiscardTitle,
                                             message: LeveragersL10n.mediaPreviewDiscardMessage,
                                             primaryButton: .init(title: LeveragersL10n.mediaPreviewDiscardConfirm, role: .destructive) { [weak self] in
                                                 self?.actionsSubject.send(.dismiss(sentRoomCount: nil))
                                             },
                                             secondaryButton: .init(title: LeveragersL10n.mediaPreviewDiscardKeep, role: .cancel) { })
        }
    }
}

extension NSAttributedString {
    var nonBlankString: String? {
        guard !string.isBlank else { return nil }
        return string
    }
}
