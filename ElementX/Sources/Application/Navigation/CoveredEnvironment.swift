//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

extension EnvironmentValues {
    /// Whether the navigation shows something over the view: a screen pushed on top, a sheet, a call…
    @Entry var isCovered = false
}

extension View {
    /// Tells the view, and what it contains, when it's covered. Each navigation coordinator adds what it presents.
    func covered(when isCovered: @escaping () -> Bool) -> some View {
        modifier(CoveredModifier(isCoveredHere: isCovered))
    }
}

private struct CoveredModifier: ViewModifier {
    @Environment(\.isCovered) private var isCovered
    /// Read from the body, so that it's observed even in the destination of a navigation stack.
    let isCoveredHere: () -> Bool
    
    func body(content: Content) -> some View {
        content.environment(\.isCovered, isCovered || isCoveredHere())
    }
}
