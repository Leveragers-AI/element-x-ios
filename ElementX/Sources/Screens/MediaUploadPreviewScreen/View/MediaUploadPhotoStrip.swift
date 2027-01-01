//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AVFoundation
import Compound
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

enum MediaUploadPhotoStripAction {
    case add
    case show(index: Int)
    case remove(index: Int)
}

/// Leveragers: the pictures taken one after the other, above the caption of the upload preview. Tapping one shows it,
/// tapping the one that is shown removes it.
struct MediaUploadPhotoStrip: View {
    let mediaURLs: [URL]
    let mediaEditVersion: Int
    let currentIndex: Int
    let mediaLimit: Int
    let onAction: (MediaUploadPhotoStripAction) -> Void
    
    private static let addButtonID = "add"
    
    var body: some View {
        if mediaURLs.count > 1 {
            thumbnails
        } else {
            addFirstButton
        }
    }
    
    private var addFirstButton: some View {
        Button { onAction(.add) } label: {
            Label {
                Text(LeveragersL10n.mediaPreviewAddPhoto)
                    .font(.compound.bodyMDSemibold)
            } icon: {
                CompoundIcon(\.plus, size: .small, relativeTo: .compound.bodyMDSemibold)
            }
            .foregroundStyle(.compound.textPrimary)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(.compound.bgSubtleSecondary, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
    }
    
    private var thumbnails: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(Array(mediaURLs.enumerated()), id: \.element) { index, url in
                        thumbnail(for: url, at: index)
                    }
                    
                    if mediaURLs.count < mediaLimit {
                        addButton
                    } else {
                        Text(LeveragersL10n.mediaPreviewLimitReached(mediaLimit))
                            .font(.compound.bodySM)
                            .foregroundStyle(.compound.textSecondary)
                            .padding(.leading, 4)
                            .id(Self.addButtonID)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 3) // For the ring around the selected picture.
            }
            .scrollIndicators(.hidden)
            .onAppear { proxy.scrollTo(Self.addButtonID, anchor: .trailing) }
            .onChange(of: mediaURLs.count) { oldValue, newValue in
                guard newValue > oldValue else { return }
                proxy.scrollTo(Self.addButtonID, anchor: .trailing)
            }
        }
    }
    
    private func thumbnail(for url: URL, at index: Int) -> some View {
        let isSelected = index == currentIndex
        
        return Button {
            onAction(isSelected ? .remove(index: index) : .show(index: index))
        } label: {
            MediaUploadThumbnail(url: url, mediaEditVersion: mediaEditVersion)
                .overlay {
                    if isSelected {
                        ZStack {
                            Color.black.opacity(0.45)
                            CompoundIcon(\.delete, size: .small, relativeTo: .compound.bodyLG)
                                .foregroundStyle(.white)
                        }
                    }
                }
                .clipShape(.rect(cornerRadius: 12))
                .overlay {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 14)
                            .inset(by: -2)
                            .stroke(.compound.iconPrimary, lineWidth: 2)
                    }
                }
                .opacity(isSelected ? 1 : 0.7)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.screenMediaUploadPreviewItemCount(index + 1, mediaURLs.count))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(isSelected ? L10n.actionRemove : "")
    }
    
    private var addButton: some View {
        Button { onAction(.add) } label: {
            CompoundIcon(\.plus)
                .foregroundStyle(.compound.iconPrimary)
                .frame(width: MediaUploadThumbnail.size, height: MediaUploadThumbnail.size)
                .background(.compound.bgSubtleSecondary, in: .rect(cornerRadius: 12))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(LeveragersL10n.mediaPreviewAddPhoto)
        .id(Self.addButtonID)
    }
}

/// Leveragers: tells that a picture was removed from the ones to send, for as long as it can be put back.
struct MediaUploadRemovalBanner: View {
    let onUndo: () -> Void
    
    var body: some View {
        HStack(spacing: 4) {
            Text(LeveragersL10n.mediaPreviewRemoved)
                .font(.compound.bodyMD)
                .foregroundStyle(.compound.textPrimary)
            
            Button(action: onUndo) {
                Text(L10n.actionUndo)
                    .font(.compound.bodyMDSemibold)
                    .foregroundStyle(.compound.textPrimary)
                    .underline()
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .background(.compound.bgSubtleSecondary, in: .capsule)
        .onAppear {
            AccessibilityNotification.Announcement(LeveragersL10n.mediaPreviewRemoved).post()
        }
    }
}

private struct MediaUploadThumbnail: View {
    static let size: CGFloat = 56
    
    let url: URL
    let mediaEditVersion: Int
    
    @State private var image: UIImage?
    
    private nonisolated struct LoadID: Hashable {
        let url: URL
        let mediaEditVersion: Int
    }
    
    var body: some View {
        Color.compound.bgSubtleSecondary
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .frame(width: Self.size, height: Self.size)
            .clipped()
            .task(id: LoadID(url: url, mediaEditVersion: mediaEditVersion)) {
                let thumbnail = await MediaUploadThumbnailLoader.thumbnail(for: url)
                guard !Task.isCancelled else { return }
                image = thumbnail
            }
    }
}

private nonisolated enum MediaUploadThumbnailLoader {
    /// Enough for the short side of a picture to fill the thumbnail on a 3x screen.
    private static let maxPixelSize = 320
    
    @concurrent
    static func thumbnail(for url: URL) async -> UIImage? {
        if UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) == true {
            return await videoThumbnail(for: url)
        }
        
        let options: [NSString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, // Otherwise pictures taken in portrait are rotated.
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        
        guard let imageSource = CGImageSourceCreateWithURL(url as NSURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as NSDictionary) else {
            return nil
        }
        return UIImage(cgImage: image)
    }
    
    private static func videoThumbnail(for url: URL) async -> UIImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
        
        guard let image = try? await generator.image(at: .zero).image else { return nil }
        return UIImage(cgImage: image)
    }
}

// MARK: - Previews

struct MediaUploadPhotoStrip_Previews: PreviewProvider { // Not Testable – the thumbnails are loaded asynchronously.
    static let urls = (1...10).map { URL.temporaryDirectory.appending(component: "\($0).jpg") }
    
    static var previews: some View {
        VStack(spacing: 32) {
            MediaUploadPhotoStrip(mediaURLs: Array(urls.prefix(1)), mediaEditVersion: 0, currentIndex: 0, mediaLimit: 10) { _ in }
            MediaUploadPhotoStrip(mediaURLs: Array(urls.prefix(3)), mediaEditVersion: 0, currentIndex: 2, mediaLimit: 10) { _ in }
            MediaUploadPhotoStrip(mediaURLs: urls, mediaEditVersion: 0, currentIndex: 9, mediaLimit: 10) { _ in }
            MediaUploadRemovalBanner { }
        }
        .preferredColorScheme(.dark)
    }
}
