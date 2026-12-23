//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// The layout of the identity confirmation screens, as on Element Web: brand on top, one centred column, a footer.
struct LeveragersIdentityPage<Content: View, Footer: View>: View {
    /// Hidden in a sheet over the app, as in the web's window.
    var showsBrand = true
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer
    
    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    if showsBrand {
                        lockup
                            .padding(.top, 20)
                    }
                    
                    Spacer(minLength: 40)
                    
                    VStack(spacing: 0) { content }
                        .frame(maxWidth: 440)
                    
                    Spacer(minLength: 40)
                    
                    footer
                        .padding(.bottom, geometry.safeAreaInsets.bottom > 0 ? 4 : 16)
                }
                .padding(.horizontal, 24)
                .frame(minHeight: geometry.size.height)
                .readableFrame()
            }
            .scrollBounceBehavior(.basedOnSize)
            // The scroll view clipped the round ends of the full-width buttons.
            .scrollClipDisabled()
        }
        .background(Color.compound.bgCanvasDefault.ignoresSafeArea())
    }
    
    private var lockup: some View {
        HStack(spacing: 10) {
            Image(asset: Asset.Images.appLogo)
                .resizable()
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            
            VStack(alignment: .leading, spacing: 1) {
                Text(InfoPlistReader.main.bundleDisplayName)
                    .font(.custom("Sora", size: 15, relativeTo: .subheadline).weight(.semibold))
                    .foregroundStyle(.compound.textPrimary)
                Text(UntranslatedL10n.screenRoomlistBrandTagline)
                    .font(.custom("Sora", size: 11, relativeTo: .caption2))
                    .foregroundStyle(.compound.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension LeveragersIdentityPage where Footer == EmptyView {
    init(showsBrand: Bool = true, @ViewBuilder content: () -> Content) {
        self.init(showsBrand: showsBrand, content: content) { EmptyView() }
    }
}

/// The icon, title and subtitle at the top of an identity confirmation screen.
struct LeveragersIdentityHeader: View {
    enum Style {
        /// A rounded square in a subtle colour.
        case neutral
        /// A green circle, once the device is confirmed.
        case success
    }
    
    let icon: KeyPath<CompoundIcons, Image>
    var style = Style.neutral
    let title: String
    let subtitle: String
    var titleAccessibilityIdentifier = ""
    
    var body: some View {
        VStack(spacing: 0) {
            iconTile
                .accessibilityHidden(true)
            
            Text(title)
                .font(.leveragersDisplay(size: 22, relativeTo: .title2))
                .tracking(-0.2)
                .multilineTextAlignment(.center)
                .foregroundStyle(.compound.textPrimary)
                .padding(.top, 24)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(titleAccessibilityIdentifier)
            
            Text(subtitle)
                .font(.compound.bodyMD)
                .multilineTextAlignment(.center)
                .foregroundStyle(.compound.textSecondary)
                .padding(.top, 12)
        }
    }
    
    @ViewBuilder
    private var iconTile: some View {
        switch style {
        case .neutral:
            CompoundIcon(icon, size: .custom(26), relativeTo: .compound.headingMD)
                .foregroundStyle(.compound.iconPrimary)
                .frame(width: 56, height: 56)
                .background(.compound.bgSubtlePrimary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        case .success:
            CompoundIcon(icon, size: .custom(30), relativeTo: .compound.headingMD)
                .foregroundStyle(Self.successIcon)
                .frame(width: 64, height: 64)
                .background(Self.successBackground, in: Circle())
        }
    }
    
    // The web's emerald: the theme turns Compound's success colours navy.
    private static let successIcon = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.20, green: 0.83, blue: 0.60, alpha: 1) : UIColor(red: 0.02, green: 0.59, blue: 0.41, alpha: 1) })
    private static let successBackground = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.02, green: 0.59, blue: 0.41, alpha: 0.2) : UIColor(red: 0.93, green: 0.99, blue: 0.96, alpha: 1) })
}

/// The filled navy button of the Leveragers screens, as on the sign-in screen.
struct LeveragersPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.compound.bodyLGSemibold)
            .foregroundStyle(.compound.textOnSolidPrimary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .frame(minHeight: 56)
            .background(.compound.bgActionPrimaryRest, in: Capsule())
            .opacity(isEnabled ? 1 : 0.55)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == LeveragersPrimaryButtonStyle {
    static var leveragersPrimary: LeveragersPrimaryButtonStyle {
        .init()
    }
}

/// The outlined button of the Leveragers screens, for the second choice under a filled one.
struct LeveragersSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.compound.bodyLGSemibold)
            .foregroundStyle(.compound.textPrimary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .frame(minHeight: 56)
            .background(configuration.isPressed ? .compound.bgSubtlePrimary : .clear, in: Capsule())
            .overlay { Capsule().inset(by: 0.5).stroke(.compound.borderInteractiveSecondary, lineWidth: 1) }
            .opacity(isEnabled ? 1 : 0.55)
            .contentShape(Capsule())
    }
}

extension ButtonStyle where Self == LeveragersSecondaryButtonStyle {
    static var leveragersSecondary: LeveragersSecondaryButtonStyle {
        .init()
    }
}
