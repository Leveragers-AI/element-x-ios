//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// Leveragers: the title of a home screen section, which collapses or expands it like on Element Web.
///
/// A collapsed section shows its unread messages next to its title.
struct HomeScreenSectionHeader: View {
    @Environment(\.isInSidePanel) private var isInSidePanel
    
    let section: HomeScreenRoomSection
    let isCollapsed: Bool
    let action: () -> Void
    
    private var unreadRooms: [HomeScreenRoom] {
        section.rooms.filter(\.isHighlighted)
    }
    
    private var notificationCount: UInt {
        unreadRooms.map(\.badges.notificationCount).reduce(0, +)
    }
    
    private var showsUnread: Bool {
        isCollapsed && !unreadRooms.isEmpty
    }
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(section.title)
                    .font(.compound.bodySMSemibold)
                    .foregroundStyle(showsUnread ? .compound.textPrimary : .compound.iconTertiary)
                
                Spacer()
                
                if showsUnread {
                    unreadBadge
                }
                
                CompoundIcon(\.chevronRight, size: .xSmall, relativeTo: .compound.bodySMSemibold)
                    .foregroundStyle(.compound.iconTertiary)
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
            }
            .padding(.horizontal, isInSidePanel ? 20 : 16)
            .padding(.top, isInSidePanel ? 20 : 28)
            .padding(.bottom, isInSidePanel ? 6 : 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.elementDefault, value: isCollapsed)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(isCollapsed ? L10n.a11yStateCollapsed : L10n.a11yStateExpanded)
    }
    
    @ViewBuilder
    private var unreadBadge: some View {
        if notificationCount > 0 {
            NotificationCountBadge(count: Int(notificationCount))
                .accessibilityLabel(L10n.a11yNotificationsNewMessages)
        } else {
            Circle()
                .frame(width: 9, height: 9)
                .foregroundStyle(.compound.iconAccentPrimary)
                .accessibilityLabel(L10n.a11yNotificationsNewMessages)
        }
    }
}
