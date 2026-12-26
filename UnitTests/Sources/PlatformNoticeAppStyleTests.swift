//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Testing

struct PlatformNoticeAppStyleTests {
    @Test("An app has the hue it has on the web and in Mission Control", arguments: [("lectures", 210),
                                                                                     ("ventes", 350),
                                                                                     ("planning", 285),
                                                                                     ("suivi-tresorerie", 210),
                                                                                     ("planning-equipe", 285)])
    func hue(app: String, hue: Int) {
        #expect(PlatformNoticeAppStyle.hue(for: app) == hue)
    }
    
    @Test("An app's icon is guessed from its title, then from its description")
    func icon() {
        #expect(PlatformNoticeAppStyle.icon(title: "Trésorerie", description: "Planning") == "app-chart")
        #expect(PlatformNoticeAppStyle.icon(title: "Zoé", description: "Les LIVRES en cours") == "app-book")
        #expect(PlatformNoticeAppStyle.icon(title: "Zoé", description: nil) == "app-window")
    }
}
