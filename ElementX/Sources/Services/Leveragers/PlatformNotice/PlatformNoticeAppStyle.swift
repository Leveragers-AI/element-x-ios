//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Leveragers: the colour and the drawing of an app's icon, the same as on Element Web and in Mission Control.
nonisolated enum PlatformNoticeAppStyle {
    private static let hues = [255, 285, 320, 350, 180, 210]
    
    // The order matters, the first family with a matching word wins.
    private static let families: [(words: String, icon: String)] = [
        ("tableau de bord|dashboard|kpi|objectif|statisti|usage|indicateur|mission control", "app-dashboard"),
        ("courbe|tresorerie|prevision|vente|chiffre d.affaires|satisfaction|evolution", "app-chart"),
        ("planning|agenda|calendrier|conge|reservation|rendez|horaire|semaine", "app-calendar"),
        ("lecture|livre|bibliotheque", "app-book"),
        ("carte|tournee|itineraire|adresse|magasin|agence", "app-map"),
        ("formulaire|inscription|devis|questionnaire|demande|sondage|calculat", "app-form"),
        ("recrutement|candidat|pipeline|ticket|onboarding|prospect|kanban|projet", "app-board"),
        ("facture|stock|inventaire|annuaire|liste|tableau|frais|catalogue|contrat", "app-table"),
        ("discussion|chat|messag|conversation", "app-chat"),
        ("veille|presse|note|page|documentation|connaissance|guide|blog|article", "app-page")
    ]
    
    /// The hue of an app, from its technical name.
    static func hue(for app: String) -> Int {
        // The web's hash: 32 bits, overflowing, over UTF-16 units.
        let hash = app.utf16.reduce(Int32(0)) { $0 &* 31 &+ Int32($1) }
        return hues[Int(hash.magnitude % UInt32(hues.count))]
    }
    
    /// The icon of an app, guessed from its title, then from its description.
    static func icon(title: String, description: String?) -> String {
        for text in [title, description ?? ""] {
            let plainText = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            if let family = families.first(where: { plainText.range(of: $0.words, options: .regularExpression) != nil }) {
                return family.icon
            }
        }
        return "app-window"
    }
}
