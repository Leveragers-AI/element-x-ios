//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import AgentVoiceActivity
import AppIntents
import SwiftUI
import WidgetKit

/// Leveragers: the extension that draws the call's Live Activity (lock screen and Dynamic Island). The card itself
/// lives in the `AgentVoiceActivity` package, shared with the app.
@main
struct CallActivityBundle: WidgetBundle {
    var body: some Widget {
        CallActivityWidget()
    }
}

/// The card's buttons (`Button(intent:)`) name the package's intents: the extension must know them. They run in
/// the app's process (`LiveActivityIntent`), whose own `AppIntentsPackage` lists the same package.
struct CallActivityAppIntents: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] {
        [AgentVoiceActivityIntents.self]
    }
}
