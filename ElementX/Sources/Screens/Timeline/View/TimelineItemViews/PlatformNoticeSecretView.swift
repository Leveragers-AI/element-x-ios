//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// Leveragers: the value of a secret in the platform's card, hidden until the person shows it, with its buttons.
struct PlatformNoticeSecretView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    
    let model: PlatformNoticeSecretModel
    
    @State private var isCopied = false
    @ScaledMetric(relativeTo: .subheadline) private var fontSize: CGFloat = 14
    
    var body: some View {
        if model.isExpired {
            Text(LeveragersL10n.platformNoticeSecretExpired)
                .font(.system(size: fontSize))
                .foregroundStyle(LeveragersTheme.platformNoticeSecondaryText)
        } else {
            VStack(alignment: .leading, spacing: 13) {
                value
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(.compound.bgSubtleSecondary, in: .rect(cornerRadius: 12))
                
                buttons
                
                Text(LeveragersL10n.platformNoticeSecretDisappears(time: model.secret.expiresAt.formattedTime()))
                    .font(.system(size: fontSize))
                    .foregroundStyle(LeveragersTheme.platformNoticeSecondaryText)
            }
        }
    }
    
    @ViewBuilder
    private var value: some View {
        if model.isShown {
            PlatformNoticeSecretText(value: model.secret.value)
        } else {
            // Always as many dots, the length says something of the secret.
            Text(String(repeating: "•", count: 12))
                .font(.system(size: fontSize, design: .monospaced))
                .foregroundStyle(.compound.textPrimary)
                .accessibilityHidden(true)
        }
    }
    
    private var buttons: some View {
        // The largest text sizes leave no room for two buttons side by side.
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        
        return layout {
            Button { model.toggle() } label: {
                label(model.isShown ? LeveragersL10n.platformNoticeSecretHide : LeveragersL10n.platformNoticeSecretShow)
                    .foregroundStyle(.compound.textPrimary)
                    .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(LeveragersTheme.noticeCardBorder) }
            }
            
            Button {
                model.copy()
                isCopied = true
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    isCopied = false
                }
            } label: {
                label(isCopied ? LeveragersL10n.platformNoticeSecretCopied : LeveragersL10n.platformNoticeSecretCopy)
                    .foregroundStyle(.compound.textOnSolidPrimary)
                    .background(.compound.bgActionPrimaryRest, in: .rect(cornerRadius: 22))
            }
        }
        .buttonStyle(PlatformNoticeButtonStyle())
    }
    
    private func label(_ title: String) -> some View {
        Text(title)
            .font(.system(size: fontSize, weight: .medium))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect(cornerRadius: 22))
    }
}

/// The value as it is: its lines wrap anywhere without a hyphen, and any part of it can be selected, unlike in a `Text`.
private struct PlatformNoticeSecretText: UIViewRepresentable {
    let value: String
    
    func makeUIView(context: Context) -> UITextView {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byCharWrapping
        
        let textView = PlatformNoticeSecretTextView()
        textView.isEditable = false
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.adjustsFontForContentSizeCategory = true
        textView.attributedText = NSAttributedString(string: value, attributes: [
            .font: UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .monospacedSystemFont(ofSize: 14, weight: .regular)),
            .foregroundColor: UIColor.compound.textPrimary,
            .paragraphStyle: paragraphStyle
        ])
        return textView
    }
    
    func updateUIView(_ textView: UITextView, context: Context) { }
    
    func sizeThatFits(_ proposal: ProposedViewSize, uiView textView: UITextView, context: Context) -> CGSize? {
        let width = proposal.replacingUnspecifiedDimensions().width
        return CGSize(width: width, height: textView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
    }
}

private final class PlatformNoticeSecretTextView: UITextView, UIGestureRecognizerDelegate {
    override func addGestureRecognizer(_ gestureRecognizer: UIGestureRecognizer) {
        if gestureRecognizer is UILongPressGestureRecognizer {
            gestureRecognizer.delegate = self
        }
        super.addGestureRecognizer(gestureRecognizer)
    }
    
    /// A long press on the value selects it rather than opening the message's menu.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer is UILongPressGestureRecognizer && otherGestureRecognizer.view !== self
    }
}

struct PlatformNoticeSecretView_Previews: PreviewProvider {
    static var previews: some View {
        VStack(alignment: .leading, spacing: 16) {
            card(expiresAt: .now.addingTimeInterval(900))
            card(expiresAt: .now.addingTimeInterval(900), isShown: true)
            card(expiresAt: .mock)
        }
        .padding()
        .previewLayout(.sizeThatFits)
    }
    
    static func card(expiresAt: Date, isShown: Bool = false) -> some View {
        let secret = PlatformNotice.Secret(title: "Example recovery key",
                                           value: "EsTx AbCd eFgH iJkL mNoP qRsT uVwX yZ12 3456 7890\n  second-line-without-any-space-to-wrap-at-0123456789",
                                           expiresAt: expiresAt)
        let notice = PlatformNotice(kind: .secret(secret))
        let model = PlatformNoticeSecretModel(secret: secret)
        if isShown {
            model.toggle()
        }
        return PlatformNoticeCard(notice: notice,
                                  wording: .init(notice: notice, agentName: "Kimi", sentAt: .mock, reader: .personConcerned),
                                  secret: model)
    }
}
