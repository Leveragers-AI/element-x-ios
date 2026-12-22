//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// The identity confirmation of a new device, as on Element Web: another device first, the recovery key second,
/// and no reset of the identity. Without either, the Leveragers team helps confirm the device.
struct LeveragersIdentityConfirmationView: View {
    @Bindable var context: IdentityConfirmationScreenViewModel.Context
    
    var shouldShowSkipButton: Bool {
        #if DEBUG
        !ProcessInfo.isRunningTests
        #else
        false
        #endif
    }
    
    var body: some View {
        if context.viewState.isUnverified, let availableActions = context.viewState.availableActions {
            LeveragersIdentityPage {
                choice(hasDevice: availableActions.contains(.interactiveVerification),
                       hasKey: availableActions.contains(.recovery))
            } footer: {
                footer
            }
        } else {
            LeveragersIdentityPage {
                ProgressView()
            } footer: {
                footer
            }
        }
    }
    
    // MARK: - Private
    
    private func choice(hasDevice: Bool, hasKey: Bool) -> some View {
        VStack(spacing: 0) {
            LeveragersIdentityHeader(icon: \.shield,
                                     title: LeveragersL10n.identityConfirmationTitle,
                                     subtitle: hasDevice ? LeveragersL10n.identityConfirmationSubtitle : LeveragersL10n.identityConfirmationSubtitleAlone)
            
            deviceOption(hasDevice: hasDevice)
                .padding(.top, 28)
            
            if !hasDevice {
                Text(hasKey ? LeveragersL10n.identityConfirmationAloneTip : LeveragersL10n.identityConfirmationContact)
                    .font(.compound.bodySM)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.compound.textSecondary)
                    .padding(.top, 16)
            }
            
            if hasKey {
                recoveryKeyButton(isPrimary: !hasDevice)
                    .padding(.top, hasDevice ? 16 : 28)
            }
        }
    }
    
    private func deviceOption(hasDevice: Bool) -> some View {
        Button { context.send(viewAction: .otherDevice) } label: {
            HStack(spacing: 14) {
                CompoundIcon(\.devices, size: .custom(22), relativeTo: .compound.bodyLG)
                    .foregroundStyle(hasDevice ? .compound.iconPrimary : .compound.iconTertiary)
                    .frame(width: 40, height: 40)
                    .background(.compound.bgSubtlePrimary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(LeveragersL10n.identityConfirmationDeviceTitle)
                        .font(.compound.bodyMDSemibold)
                        .foregroundStyle(.compound.textPrimary)
                    Text(hasDevice ? LeveragersL10n.identityConfirmationDeviceDescription : LeveragersL10n.identityConfirmationDeviceNone)
                        .font(.compound.bodySM)
                        .foregroundStyle(.compound.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
                
                if hasDevice {
                    CompoundIcon(\.chevronRight, size: .small, relativeTo: .compound.bodyMD)
                        .foregroundStyle(.compound.iconTertiary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(Self.cardBackground, in: cardShape)
            .overlay {
                cardShape.strokeBorder(hasDevice ? .compound.textPrimary : .compound.borderInteractiveSecondary,
                                       lineWidth: hasDevice ? 1.5 : 1)
            }
            .contentShape(cardShape)
        }
        .buttonStyle(.plain)
        .disabled(!hasDevice)
    }
    
    @ViewBuilder
    private func recoveryKeyButton(isPrimary: Bool) -> some View {
        if isPrimary {
            Button(LeveragersL10n.identityConfirmationUseRecoveryKey) {
                context.send(viewAction: .recoveryKey)
            }
            .buttonStyle(.leveragersPrimary)
        } else {
            Button {
                context.send(viewAction: .recoveryKey)
            } label: {
                Text(LeveragersL10n.identityConfirmationUseRecoveryKey)
                    .font(.compound.bodyMDSemibold)
                    .foregroundStyle(.compound.textPrimary)
                    .underline(color: .compound.borderInteractivePrimary)
                    .frame(minHeight: 44)
            }
        }
    }
    
    private var footer: some View {
        VStack(spacing: 4) {
            if shouldShowSkipButton {
                Button("\(L10n.actionSkip) 🙉") {
                    context.send(viewAction: .skip)
                }
                .buttonStyle(.compound(.tertiary, size: .small))
            }
            
            Button(L10n.screenIdentityConfirmationSignOut) {
                context.send(viewAction: .logout)
            }
            .font(.compound.bodySM)
            .foregroundStyle(.compound.textSecondary)
            .frame(minHeight: 44)
        }
    }
    
    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
    }
    
    // White on the cream canvas, Element's raised surface in dark appearance.
    private static let cardBackground = Color(UIColor { $0.userInterfaceStyle == .dark ? .compound.bgSubtleSecondary : .white })
}
