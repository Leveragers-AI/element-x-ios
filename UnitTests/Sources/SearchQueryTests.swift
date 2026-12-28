//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct SearchQueryTests {
    @Test("Every word is looked for, and what the SDK's syntax would refuse or read otherwise is escaped",
          arguments: [("devis", "+devis"),
                      ("  devis   Dupont ", "+devis +dupont"),
                      ("10:30", #"+10\:30"#),
                      ("https://leveragers.com", #"+https\://leveragers.com"#),
                      ("Re: devis", "+re +devis"),
                      ("l'offre", #"+l\'offre"#),
                      ("l’offre", "+l’offre"),
                      ("\"offre spéciale", "+offre +spéciale"),
                      ("(devis)", "+devis"),
                      ("Réunion - client", "+réunion +client"),
                      ("rendez-vous", #"+rendez\-vous"#),
                      ("contrat OR devis", "+contrat +or +devis"),
                      ("/skill", "+skill"),
                      ("-devis +prix", "+devis +prix"),
                      ("🎉 ...", "")] as [(String, String)])
    func sdkQuery(text: String, expectedQuery: String) {
        #expect(SearchQuery.sdkQuery(for: text) == expectedQuery)
    }
}
