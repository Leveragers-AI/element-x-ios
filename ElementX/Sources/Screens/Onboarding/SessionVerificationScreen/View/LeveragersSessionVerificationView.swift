//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// The confirmation of this device by another one, as on Element Web: the request is sent at once, then the
/// person accepts it on the other device (step 1) and compares the symbols (step 2).
struct LeveragersSessionVerificationView: View {
    @ObservedObject var context: SessionVerificationScreenViewModel.Context
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    
    // Fewer columns at accessibility sizes, so the symbol names stay whole.
    private var emojiColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8), count: dynamicTypeSize.isAccessibilitySize ? 2 : 4)
    }
    
    var body: some View {
        LeveragersIdentityPage {
            content
        }
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(context.viewState.verificationState == .verified)
        .interactiveDismissDisabled()
    }
    
    // MARK: - Private
    
    @ViewBuilder
    private var content: some View {
        switch context.viewState.verificationState {
        case _ where context.viewState.isResendingRequest:
            waiting
        case .showingChallenge(let emojis), .acceptingChallenge(let emojis), .decliningChallenge(let emojis):
            challenge(emojis: emojis)
        case _ where context.viewState.hasRequestFailed:
            retry(title: LeveragersL10n.sessionVerificationFailedTitle,
                  subtitle: LeveragersL10n.sessionVerificationFailedSubtitle)
        case .cancelled:
            retry(title: LeveragersL10n.sessionVerificationCancelledTitle,
                  subtitle: LeveragersL10n.sessionVerificationCancelledSubtitle)
        case .verified:
            // The same as the confirmed screen that the flow shows next.
            LeveragersIdentityHeader(icon: \.check,
                                     style: .success,
                                     title: LeveragersL10n.identityConfirmedTitle,
                                     subtitle: LeveragersL10n.identityConfirmedSubtitle,
                                     titleAccessibilityIdentifier: A11yIdentifiers.sessionVerificationScreen.verificationComplete)
        case _ where context.viewState.isRequestUnanswered:
            retry(title: LeveragersL10n.sessionVerificationSilentTitle,
                  subtitle: LeveragersL10n.sessionVerificationSilentSubtitle)
        default:
            waiting
        }
    }
    
    private var waiting: some View {
        VStack(spacing: 0) {
            LeveragersVerificationDevicesArt()
                .accessibilityHidden(true)
            
            step(1)
            title(LeveragersL10n.sessionVerificationWaitingTitle,
                  subtitle: LeveragersL10n.sessionVerificationWaitingSubtitle)
            
            HStack(spacing: 10) {
                LeveragersPulsingDot()
                Text(LeveragersL10n.sessionVerificationWaitingStatus)
                    .font(.compound.bodySM)
                    .foregroundStyle(.compound.textSecondary)
            }
            .padding(.top, 20)
            .accessibilityElement(children: .combine)
        }
    }
    
    private func challenge(emojis: [SessionVerificationEmoji]) -> some View {
        let isWaiting = context.viewState.isWaiting
        let isUnanswered = context.viewState.isConfirmationUnanswered
        return VStack(spacing: 0) {
            step(2)
            title(isUnanswered ? LeveragersL10n.sessionVerificationUnconfirmedTitle : LeveragersL10n.sessionVerificationCompareTitle,
                  subtitle: isUnanswered ? LeveragersL10n.sessionVerificationUnconfirmedSubtitle : LeveragersL10n.sessionVerificationCompareSubtitle)
            
            LazyVGrid(columns: emojiColumns, spacing: 8) {
                // By position: the same symbol can come twice.
                ForEach(Array(emojis.enumerated()), id: \.offset) { _, emoji in
                    LeveragersEmojiTile(emoji: emoji)
                }
            }
            .padding(.top, 24)
            .accessibilityIdentifier(A11yIdentifiers.sessionVerificationScreen.emojiWrapper)
            
            if isUnanswered {
                Button(LeveragersL10n.sessionVerificationResend) {
                    context.send(viewAction: .resendRequest)
                }
                .buttonStyle(.leveragersPrimary)
                .padding(.top, 28)
            } else {
                challengeButtons(isWaiting: isWaiting)
            }
        }
    }
    
    private func challengeButtons(isWaiting: Bool) -> some View {
        VStack(spacing: 10) {
            Button {
                context.send(viewAction: .accept)
            } label: {
                Text(isWaiting ? LeveragersL10n.sessionVerificationWaitingStatus : LeveragersL10n.sessionVerificationMatch)
            }
            .buttonStyle(.leveragersPrimary)
            .accessibilityIdentifier(A11yIdentifiers.sessionVerificationScreen.acceptChallenge)
            
            Button(LeveragersL10n.sessionVerificationNoMatch) {
                context.send(viewAction: .decline)
            }
            .buttonStyle(.leveragersSecondary)
            .accessibilityIdentifier(A11yIdentifiers.sessionVerificationScreen.declineChallenge)
        }
        .disabled(isWaiting)
        .padding(.top, 28)
    }
    
    private func retry(title: String, subtitle: String) -> some View {
        VStack(spacing: 0) {
            LeveragersIdentityHeader(icon: \.devices, title: title, subtitle: subtitle)
            
            Button(LeveragersL10n.sessionVerificationResend) {
                context.send(viewAction: .resendRequest)
            }
            .buttonStyle(.leveragersPrimary)
            .disabled(context.viewState.verificationState == .cancelling)
            .padding(.top, 28)
        }
    }
    
    private func step(_ number: Int) -> some View {
        Text(LeveragersL10n.sessionVerificationStep(number))
            .font(.compound.bodySM)
            .foregroundStyle(.compound.textSecondary)
            .padding(.top, 24)
    }
    
    private func title(_ title: String, subtitle: String) -> some View {
        VStack(spacing: 12) {
            Text(title)
                .font(.leveragersDisplay(size: 22, relativeTo: .title2))
                .tracking(-0.2)
                .foregroundStyle(.compound.textPrimary)
                .accessibilityAddTraits(.isHeader)
            
            Text(subtitle)
                .font(.compound.bodyMD)
                .foregroundStyle(.compound.textSecondary)
        }
        .multilineTextAlignment(.center)
        .padding(.top, 6)
    }
}

/// One symbol to compare, on a small card.
private struct LeveragersEmojiTile: View {
    let emoji: SessionVerificationEmoji
    
    var body: some View {
        VStack(spacing: 6) {
            Text(emoji.symbol)
                .font(.system(size: 30))
                .accessibilityHidden(true)
            Text(emoji.localizedDescription.capitalized)
                .font(.compound.bodyXS)
                .foregroundStyle(.compound.textSecondary)
                .multilineTextAlignment(.center)
                // One line, shrunk rather than cut mid-word, so every tile has the same height.
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .padding(.horizontal, 2)
        .background(.compound.bgSubtleSecondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.compound.borderInteractiveSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A green dot with a halo that grows and fades, saying that the screen is waiting.
private struct LeveragersPulsingDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPulsing = false
    
    private static let green = Color(red: 0.02, green: 0.59, blue: 0.41)
    
    var body: some View {
        Circle()
            .fill(Self.green)
            .frame(width: 8, height: 8)
            .background {
                Circle()
                    .fill(Self.green.opacity(isPulsing ? 0 : 0.35))
                    .frame(width: 18, height: 18)
                    .scaleEffect(isPulsing ? 1.4 : 0.6)
            }
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) {
                    isPulsing = true
                }
            }
    }
}

/// A computer and a phone, each receiving the request: shows the person where to look. Thin lines, as on the web.
private struct LeveragersVerificationDevicesArt: View {
    private static let line = Color.compound.borderInteractiveHovered
    private static let surface = Color(UIColor { $0.userInterfaceStyle == .dark ? .compound.bgSubtleSecondary : .white })
    
    var body: some View {
        HStack(alignment: .bottom, spacing: -30) {
            laptop
            phone
        }
        .frame(height: 164, alignment: .bottom)
    }
    
    private var laptop: some View {
        VStack(spacing: 0) {
            UnevenRoundedRectangle(topLeadingRadius: 11, topTrailingRadius: 11)
                .fill(Self.surface)
                .overlay {
                    UnevenRoundedRectangle(topLeadingRadius: 11, topTrailingRadius: 11)
                        .stroke(Self.line, lineWidth: 1.5)
                }
                .overlay { app.padding(5) }
                .overlay(alignment: .topLeading) {
                    notification(isSmall: false)
                        .frame(width: 128)
                        .padding(.leading, 62)
                        .padding(.top, 14)
                }
                .frame(width: 236, height: 142)
            
            UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9)
                .fill(.compound.bgSubtleSecondary)
                .overlay {
                    UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9)
                        .stroke(Self.line, lineWidth: 1.5)
                }
                .frame(width: 272, height: 7)
        }
    }
    
    /// The app on the computer's screen: a sidebar and a few messages, in faint lines.
    private var app: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach([0.8, 0.6, 0.7, 0.45], id: \.self) { width in
                    Capsule().fill(.compound.borderInteractiveSecondary).frame(width: 60 * width, height: 4)
                }
                Spacer()
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .frame(width: 68, alignment: .leading)
            .frame(maxHeight: .infinity)
            .background(Self.surface)
            
            VStack(alignment: .leading, spacing: 6) {
                Spacer()
                Capsule().fill(.compound.borderInteractiveSecondary).frame(width: 90, height: 4)
                Capsule().fill(.compound.bgDecorative4).frame(width: 68, height: 4)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                Capsule().fill(.compound.borderInteractiveSecondary).frame(width: 120, height: 4)
            }
            .padding(10)
        }
        .background(.compound.bgSubtleSecondary)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
    
    private var phone: some View {
        RoundedRectangle(cornerRadius: 17, style: .continuous)
            .fill(Self.surface)
            .overlay {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .stroke(Self.line, lineWidth: 1.5)
            }
            .overlay(alignment: .top) {
                VStack(spacing: 8) {
                    Capsule()
                        .fill(Self.line)
                        .frame(width: 22, height: 5)
                    Text(verbatim: "9:41")
                        .font(.custom("Sora", size: 17))
                        .foregroundStyle(.compound.textSecondary)
                    notification(isSmall: true)
                }
                .padding(.top, 5)
                .padding(.horizontal, 5)
            }
            .frame(width: 90, height: 146)
            .background {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.compound.bgCanvasDefault)
                    .padding(-5)
            }
    }
    
    private func notification(isSmall: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(asset: Asset.Images.appLogo)
                    .resizable()
                    .frame(width: isSmall ? 9 : 11, height: isSmall ? 9 : 11)
                    .clipShape(RoundedRectangle(cornerRadius: 2))
                Text(InfoPlistReader.main.bundleDisplayName)
                    .font(.system(size: isSmall ? 6 : 7, weight: .medium))
                    .foregroundStyle(.compound.textSecondary)
            }
            
            Text(LeveragersL10n.sessionVerificationNotificationTitle)
                .font(.system(size: isSmall ? 6.5 : 8, weight: .medium))
                .foregroundStyle(.compound.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            
            HStack(spacing: isSmall ? 3 : 4) {
                pill(LeveragersL10n.sessionVerificationNotificationDecline, isSmall: isSmall, isAccept: false)
                pill(LeveragersL10n.sessionVerificationNotificationAccept, isSmall: isSmall, isAccept: true)
            }
            .padding(.top, isSmall ? 2 : 4)
        }
        .padding(isSmall ? 5 : 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Self.surface, in: RoundedRectangle(cornerRadius: isSmall ? 8 : 9, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 9, y: 6)
    }
    
    private func pill(_ title: String, isSmall: Bool, isAccept: Bool) -> some View {
        Text(title)
            .font(.system(size: isSmall ? 6 : 7, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(isAccept ? .compound.textOnSolidPrimary : .compound.textSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, isSmall ? 2 : 3)
            .background(isAccept ? .compound.bgActionPrimaryRest : .compound.bgSubtlePrimary,
                        in: RoundedRectangle(cornerRadius: isSmall ? 4 : 5, style: .continuous))
    }
}
