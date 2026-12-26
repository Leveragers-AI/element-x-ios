//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// Typing the recovery key to confirm this device, as on Element Web: the key in clear in groups of 4, the error
/// under the field, and the Leveragers team to ask when the key is lost.
struct LeveragersRecoveryKeyConfirmationView: View {
    @Bindable var context: SecureBackupRecoveryKeyScreenViewModel.Context
    @FocusState private var isFocused: Bool
    
    var body: some View {
        LeveragersIdentityPage(showsBrand: !context.viewState.isModallyPresented) {
            content
        }
        .toolbar { toolbar }
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .presentationDetents([.large])
        .interactiveDismissDisabled()
        .alert(item: $context.alertInfo)
    }
    
    // MARK: - Private
    
    private var isWrong: Bool {
        context.viewState.keyValidity == .invalid
    }
    
    private var content: some View {
        VStack(spacing: 0) {
            LeveragersIdentityHeader(icon: \.key,
                                     title: LeveragersL10n.recoveryKeyConfirmTitle,
                                     subtitle: LeveragersL10n.recoveryKeyConfirmSubtitle)
            
            field
                .padding(.top, 24)
            
            Button(L10n.actionConfirm) {
                context.send(viewAction: .confirmKey)
            }
            .buttonStyle(.leveragersPrimary)
            .disabled(context.confirmationRecoveryKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier(A11yIdentifiers.secureBackupRecoveryKeyScreen.confirm)
            .padding(.top, 28)
            
            Text(LeveragersL10n.recoveryKeyConfirmHelp)
                .font(.compound.bodySM)
                .multilineTextAlignment(.center)
                .foregroundStyle(.compound.textSecondary)
                .padding(.top, 16)
        }
    }
    
    private var field: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(LeveragersL10n.recoveryKeyConfirmLabel)
                .font(.compound.bodySMSemibold)
                .foregroundStyle(.compound.textPrimary)
            
            TextField(LeveragersL10n.recoveryKeyConfirmLabel,
                      text: $context.confirmationRecoveryKey,
                      prompt: Text(verbatim: "EsTx 1234 …").foregroundStyle(.compound.textSecondary),
                      axis: .vertical)
                .labelsHidden()
                .font(.system(.body, design: .monospaced).weight(.medium))
                .tracking(0.6)
                .lineLimit(2...4)
                .foregroundStyle(.compound.textPrimary)
                .tint(.compound.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.password)
                .submitLabel(.done)
                .focused($isFocused)
                .onChange(of: context.confirmationRecoveryKey) { oldValue, newValue in
                    // The vertical axis turns return into a new line: confirm instead.
                    if newValue.hasSuffix("\n"), !oldValue.hasSuffix("\n") {
                        context.confirmationRecoveryKey = oldValue
                        context.send(viewAction: .confirmKey)
                    } else {
                        context.send(viewAction: .checkedKeyChanged)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(Self.fieldBackground, in: fieldShape)
                .overlay {
                    fieldShape.strokeBorder(fieldBorderColor, lineWidth: isFocused || isWrong ? 1.5 : 1)
                }
                .accessibilityIdentifier(A11yIdentifiers.secureBackupRecoveryKeyScreen.recoveryKeyField)
                .onAppear { isFocused = true }
            
            if isWrong {
                Text(LeveragersL10n.recoveryKeyConfirmWrong)
                    .font(.compound.bodySM)
                    .foregroundStyle(.compound.textCriticalPrimary)
            }
        }
    }
    
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if context.viewState.isModallyPresented {
            ToolbarItem(placement: .cancellationAction) {
                Button(L10n.actionCancel) {
                    context.send(viewAction: .cancel)
                }
            }
        }
    }
    
    private var fieldShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
    }
    
    private var fieldBorderColor: Color {
        if isWrong {
            .compound.borderCriticalPrimary
        } else if isFocused {
            .compound.textPrimary
        } else {
            .compound.borderInteractiveSecondary
        }
    }
    
    // White on the cream canvas, Element's raised surface in dark appearance.
    private static let fieldBackground = Color(UIColor { $0.userInterfaceStyle == .dark ? .compound.bgSubtleSecondary : .white })
}
