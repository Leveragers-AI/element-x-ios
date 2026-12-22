//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AgentVoiceActivity
import AgentVoiceUI
import Compound
import SwiftUI

struct VoiceSignInScreen: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var context: VoiceSignInScreenViewModel.Context
    
    @FocusState private var isEmailFocused: Bool
    @State private var isShown = false
    @State private var contentHeight: CGFloat = 460
    
    private static let fieldBackground = Color(UIColor { $0.userInterfaceStyle == .dark ? .compound.bgSubtleSecondary : .white })
    
    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                orb
                    .padding(.top, 8)
                
                Text(context.viewState.title)
                    .font(.leveragersDisplay(size: 26, relativeTo: .title))
                    .tracking(-0.4)
                    .foregroundStyle(.compound.textPrimary)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                
                Text(context.viewState.message)
                    .font(.compound.bodyMD)
                    .foregroundStyle(.compound.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 10)
                
                form
                    .padding(.top, 28)
                
                hint
                    .padding(.top, 18)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
            .animation(.easeOut(duration: 0.2), value: context.viewState.errorMessage)
            .animation(.easeOut(duration: 0.2), value: context.viewState.isEnteringEmail)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .opacity(isShown ? 1 : 0)
            .offset(y: isShown ? 0 : 8)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .overlay(alignment: .topTrailing) { closeButton }
        .background(Color.compound.bgCanvasDefault.ignoresSafeArea())
        // As tall as its content: nothing is cut, with a long error or a larger text.
        .presentationDetents([.height(contentHeight)])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(context.viewState.isSigningIn)
        .onAppear {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.45)) {
                isShown = true
            }
        }
    }
    
    private var orb: some View {
        AgentOrb(mode: .listening, tone: .open, avatar: context.viewState.agentAvatar, diameter: 84)
            .background {
                Circle()
                    .fill(VoiceBrand.turquoise.opacity(0.18))
                    .frame(width: 170, height: 170)
                    .blur(radius: 40)
            }
            .accessibilityHidden(true)
    }
    
    private var form: some View {
        VStack(spacing: 12) {
            if context.viewState.isEnteringEmail {
                emailField
            } else if let email = context.viewState.knownEmail {
                knownEmailCard(email)
            }
            
            if let errorMessage = context.viewState.errorMessage {
                Text(errorMessage)
                    .font(.compound.bodySM)
                    .foregroundStyle(.compound.textCriticalPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .transition(.opacity)
            }
            
            continueButton
                .padding(.top, 4)
        }
    }
    
    private func knownEmailCard(_ email: String) -> some View {
        HStack(spacing: 12) {
            CompoundIcon(\.email, size: .small, relativeTo: .compound.bodyLG)
                .foregroundStyle(.compound.iconSecondary)
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    Text(email)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    editEmailButton
                }
                
                // A long address or a larger text.
                VStack(alignment: .leading, spacing: 0) {
                    Text(email)
                        .padding(.top, 6)
                    editEmailButton
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.compound.bodyLG)
            .foregroundStyle(.compound.textPrimary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
        .frame(minHeight: 56)
        .background(Self.fieldBackground, in: fieldShape)
        .overlay { fieldShape.strokeBorder(Color.compound.borderInteractiveSecondary, lineWidth: 1) }
    }
    
    private var editEmailButton: some View {
        Button {
            context.send(viewAction: .useAnotherEmail)
            isEmailFocused = true
        } label: {
            Text(L10n.actionEdit)
                .font(.compound.bodyMDSemibold)
                .foregroundStyle(.compound.textSecondary)
                .lineLimit(1)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(context.viewState.isSigningIn)
        .accessibilityLabel(LeveragersL10n.voiceSignInOtherEmail)
    }
    
    private var emailField: some View {
        HStack(spacing: 12) {
            CompoundIcon(\.email, size: .small, relativeTo: .compound.bodyLG)
                .foregroundStyle(isEmailFocused ? .compound.iconPrimary : .compound.iconTertiary)
                .accessibilityHidden(true)
            
            TextField(LeveragersL10n.voiceSignInEmailLabel,
                      text: $context.email,
                      prompt: Text(context.viewState.emailPlaceholder).foregroundStyle(.compound.textSecondary))
                .font(.compound.bodyLG)
                .foregroundStyle(.compound.textPrimary)
                .tint(.compound.textPrimary)
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.continue)
                .focused($isEmailFocused)
                .onSubmit { context.send(viewAction: .signIn) }
                .onChange(of: context.email) { context.send(viewAction: .emailChanged) }
                .disabled(context.viewState.isSigningIn)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(minHeight: 56)
        .background(Self.fieldBackground, in: fieldShape)
        .overlay {
            fieldShape.strokeBorder(fieldBorderColor, lineWidth: isEmailFocused || context.viewState.errorMessage != nil ? 1.5 : 1)
        }
        .contentShape(fieldShape)
        .onTapGesture { isEmailFocused = true }
        .animation(.easeOut(duration: 0.15), value: isEmailFocused)
    }
    
    private var fieldShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
    }
    
    private var fieldBorderColor: Color {
        if context.viewState.errorMessage != nil {
            .compound.borderCriticalPrimary
        } else if isEmailFocused {
            .compound.textPrimary
        } else {
            .compound.borderInteractiveSecondary
        }
    }
    
    private var continueButton: some View {
        let canContinue = context.viewState.canContinue
        return Button {
            isEmailFocused = false
            context.send(viewAction: .signIn)
        } label: {
            ZStack {
                Text(LeveragersL10n.voiceSignInContinue)
                    .opacity(context.viewState.isSigningIn ? 0 : 1)
                if context.viewState.isSigningIn {
                    ProgressView()
                        .tint(.compound.textOnSolidPrimary)
                }
            }
            .font(.compound.bodyLGSemibold)
            .foregroundStyle(canContinue || context.viewState.isSigningIn ? .compound.textOnSolidPrimary : .compound.textPrimary.opacity(0.35))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .frame(minHeight: 56)
            .background(canContinue || context.viewState.isSigningIn ? .compound.bgActionPrimaryRest : .compound.textPrimary.opacity(0.06),
                        in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!canContinue)
        .animation(.easeOut(duration: 0.2), value: canContinue)
    }
    
    private var hint: some View {
        Label {
            Text(LeveragersL10n.voiceSignInHint)
        } icon: {
            CompoundIcon(\.lock, size: .xSmall, relativeTo: .compound.bodyXS)
        }
        .font(.compound.bodyXS)
        .foregroundStyle(.compound.textSecondary)
        .multilineTextAlignment(.center)
    }
    
    private var closeButton: some View {
        Button { context.send(viewAction: .close) } label: {
            CompoundIcon(\.close, size: .small, relativeTo: .compound.bodyLG)
                .foregroundStyle(.compound.iconSecondary)
                .frame(width: 30, height: 30)
                .background(Color.compound.bgSubtleSecondary, in: Circle())
        }
        .padding(16)
        .accessibilityLabel(L10n.actionClose)
        .disabled(context.viewState.isSigningIn)
    }
}

// MARK: - Previews

struct VoiceSignInScreen_Previews: PreviewProvider {
    static let knownEmailViewModel = VoiceSignInScreenViewModel(reason: .call(agentName: "Atlas"),
                                                                accountDomain: "leveragers.com",
                                                                knownEmail: "marie@leveragers.com") { _ in .signedIn }
    static let typingViewModel = VoiceSignInScreenViewModel(reason: .settings,
                                                            accountDomain: "leveragers.com",
                                                            knownEmail: nil) { _ in .signedIn }
    
    static let resumeViewModel = VoiceSignInScreenViewModel(reason: .resumeCall(agentName: "Atlas"),
                                                            accountDomain: "leveragers.com",
                                                            knownEmail: "marie@leveragers.com") { _ in .signedIn }
    
    static var previews: some View {
        VoiceSignInScreen(context: knownEmailViewModel.context)
            .previewDisplayName("Known email")
        VoiceSignInScreen(context: typingViewModel.context)
            .previewDisplayName("Typing the email")
        VoiceSignInScreen(context: resumeViewModel.context)
            .previewDisplayName("Resuming a call")
    }
}
