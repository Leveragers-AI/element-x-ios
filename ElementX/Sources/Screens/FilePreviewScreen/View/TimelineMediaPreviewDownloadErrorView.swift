//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// Shown in place of a media or a document that couldn't be downloaded.
struct TimelineMediaPreviewDownloadErrorView: View {
    let isDocument: Bool
    let retry: () -> Void
    /// Called with the frame of the button in this view, then `nil` when it goes away.
    var onButtonFrameChange: (CGRect?) -> Void = { _ in }
    
    private static let coordinateSpace = "downloadError"
    
    var body: some View {
        VStack(spacing: 24) {
            CompoundIcon(\.errorSolid, size: .custom(48), relativeTo: .compound.headingLG)
                .foregroundStyle(.compound.iconCriticalPrimary)
                .padding(.vertical, 24.5)
                .padding(.horizontal, 28.5)
            
            VStack(spacing: 2) {
                Text(L10n.commonDownloadFailed)
                    .font(.compound.headingMDBold)
                    .foregroundStyle(.compound.textPrimary)
                    .multilineTextAlignment(.center)
                Text(isDocument ? LeveragersL10n.documentCannotOpen : L10n.screenMediaBrowserDownloadErrorMessage)
                    .font(.compound.bodyMD)
                    .foregroundStyle(.compound.textPrimary)
                    .multilineTextAlignment(.center)
            }
            // The preview sizes this view by its ideal width: without one the text stays on a single line, wider than the screen.
            .frame(idealWidth: 280, maxWidth: 280)
            
            // Leveragers: the preview had to be closed and opened again.
            Button(L10n.actionRetry, action: retry)
                .buttonStyle(.compound(.primary, size: .medium))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.coordinateSpace)) } action: {
                    onButtonFrameChange($0)
                }
                .onDisappear { onButtonFrameChange(nil) }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 40)
        .background(.compound.bgSubtlePrimary, in: RoundedRectangle(cornerRadius: 14))
        .coordinateSpace(.named(Self.coordinateSpace))
    }
}

// MARK: - Previews

struct TimelineMediaPreviewDownloadErrorView_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        VStack(spacing: 24) {
            TimelineMediaPreviewDownloadErrorView(isDocument: true) { }
            TimelineMediaPreviewDownloadErrorView(isDocument: false) { }
        }
        .padding()
        .previewLayout(.sizeThatFits)
    }
}
