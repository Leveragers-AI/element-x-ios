//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// Leveragers: the sign-in screen, the brand lockup of the home screen centred above an email field.
///
/// The developer options open with a long press on the version, in local builds only.
struct LeveragersSignInView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    
    @Bindable var context: AuthenticationStartScreenViewModel.Context
    
    @FocusState private var isEmailFocused: Bool
    @State private var isLockupShown = false
    
    // The logo's cyan, for the halo behind it.
    private static let logoGlow = Color(red: 46 / 255, green: 245 / 255, blue: 226 / 255)
    // White on the cream canvas, Element's raised surface in dark appearance.
    private static let fieldBackground = Color(UIColor { $0.userInterfaceStyle == .dark ? .compound.bgSubtleSecondary : .white })
    
    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 48)
                    
                    lockup
                    
                    // On iPad, the form stays near the logo rather than at the far bottom of the screen.
                    Spacer(minLength: 48)
                        .frame(maxHeight: horizontalSizeClass == .regular ? 96 : nil)
                    
                    form
                        .frame(maxWidth: 440)
                    
                    version
                        .padding(.top, 28)
                        .padding(.bottom, geometry.safeAreaInsets.bottom > 0 ? 4 : 16)
                    
                    if horizontalSizeClass == .regular {
                        Spacer(minLength: 48)
                    }
                }
                .padding(.horizontal, 24)
                .frame(minHeight: geometry.size.height)
                .readableFrame()
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color.compound.bgCanvasDefault.ignoresSafeArea())
        .onAppear {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.6)) {
                isLockupShown = true
            }
        }
    }
    
    /// The logo on a faint halo of its own cyan, the app's name below it.
    private var lockup: some View {
        VStack(spacing: 0) {
            Image(asset: Asset.Images.appLogo)
                .resizable()
                .frame(width: 92, height: 92)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .shadow(color: .compound.textPrimary.opacity(0.12), radius: 22, y: 12)
                .background {
                    Circle()
                        .fill(Self.logoGlow.opacity(0.22))
                        .frame(width: 220, height: 220)
                        .blur(radius: 50)
                }
                .accessibilityHidden(true)
            
            Text(InfoPlistReader.main.bundleDisplayName)
                .font(.custom("Sora", size: 38, relativeTo: .largeTitle).weight(.bold))
                .tracking(-0.6)
                .foregroundStyle(.compound.textPrimary)
                .padding(.top, 28)
                .accessibilityAddTraits(.isHeader)
            
            Text(UntranslatedL10n.screenRoomlistBrandTagline)
                .font(.custom("Sora", size: 15, relativeTo: .subheadline))
                .foregroundStyle(.compound.textSecondary)
                .padding(.top, 4)
        }
        .opacity(isLockupShown ? 1 : 0)
        .offset(y: isLockupShown ? 0 : 10)
    }
    
    private var form: some View {
        VStack(spacing: 12) {
            Text(LeveragersL10n.signInMessage)
                .font(.compound.bodyMD)
                .foregroundStyle(.compound.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.bottom, 8)
            
            emailField
            
            if let footer = context.viewState.emailFooterText {
                Text(footer)
                    .font(.compound.bodySM)
                    .foregroundStyle(.compound.textCriticalPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            
            continueButton
                .padding(.top, 4)
        }
    }
    
    private var emailField: some View {
        HStack(spacing: 12) {
            CompoundIcon(\.email, size: .small, relativeTo: .compound.bodyLG)
                .foregroundStyle(isEmailFocused ? .compound.iconPrimary : .compound.iconTertiary)
                .accessibilityHidden(true)
            
            TextField(LeveragersL10n.signInEmailLabel,
                      text: $context.email,
                      prompt: Text(LeveragersL10n.signInEmailPlaceholder).foregroundStyle(.compound.textSecondary))
                .font(.compound.bodyLG)
                .foregroundStyle(.compound.textPrimary)
                .tint(.compound.textPrimary)
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.continue)
                .focused($isEmailFocused)
                .onSubmit { context.send(viewAction: .login) }
                .onChange(of: context.email) { context.send(viewAction: .clearEmailError) }
        }
        .padding(.horizontal, 18)
        // 56 pt at the default text size, taller with larger Dynamic Type sizes.
        .padding(.vertical, 12)
        .frame(minHeight: 56)
        .background(Self.fieldBackground, in: fieldShape)
        .overlay {
            fieldShape.strokeBorder(fieldBorderColor, lineWidth: isEmailFocused || context.viewState.emailError != nil ? 1.5 : 1)
        }
        .contentShape(fieldShape)
        .onTapGesture { isEmailFocused = true }
        .animation(.easeOut(duration: 0.15), value: isEmailFocused)
    }
    
    private var fieldShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
    }
    
    private var fieldBorderColor: Color {
        if context.viewState.emailError != nil {
            .compound.borderCriticalPrimary
        } else if isEmailFocused {
            .compound.textPrimary
        } else {
            .compound.borderInteractiveSecondary
        }
    }
    
    private var continueButton: some View {
        let canContinue = context.viewState.canContinue
        return Button { context.send(viewAction: .login) } label: {
            Text(context.viewState.loginButtonTitle)
                .font(.compound.bodyLGSemibold)
                // Until an address is typed, a faint outline of the button rather than a greyed one.
                .foregroundStyle(canContinue ? .compound.textOnSolidPrimary : .compound.textPrimary.opacity(0.35))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .frame(minHeight: 56)
                .background(canContinue ? .compound.bgActionPrimaryRest : .compound.textPrimary.opacity(0.06), in: Capsule())
        }
        .buttonStyle(PressedScaleButtonStyle())
        .disabled(!canContinue)
        .animation(.easeOut(duration: 0.2), value: canContinue)
        .accessibilityIdentifier(A11yIdentifiers.authenticationStartScreen.signIn)
    }
    
    private var version: some View {
        // Let's not deal with snapshotting a changing version string.
        let shortVersionString = ProcessInfo.isRunningTests ? "0.0.0" : InfoPlistReader.main.bundleShortVersionString
        return Text(L10n.screenOnboardingAppVersion(shortVersionString))
            .font(.compound.bodyXS)
            .foregroundStyle(.compound.iconTertiary)
            .onTapGesture(count: 7) {
                context.send(viewAction: .reportProblem)
            }
            .onLongPressGesture {
                guard AppSettings.appBuildType != .release else { return }
                context.send(viewAction: .developerOptions)
            }
            .accessibilityIdentifier(A11yIdentifiers.authenticationStartScreen.appVersion)
    }
}

/// Shrinks the button slightly while it's pressed.
private struct PressedScaleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
