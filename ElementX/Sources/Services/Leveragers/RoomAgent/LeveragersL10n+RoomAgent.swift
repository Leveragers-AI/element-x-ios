//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

nonisolated extension LeveragersL10n {
    static var roomAgentRoomName: String {
        L10n.tr("Leveragers", "room_agent_room_name")
    }
    
    static var roomAgentRoomNamePlaceholder: String {
        L10n.tr("Leveragers", "room_agent_room_name_placeholder")
    }
    
    static var roomAgentLegend: String {
        L10n.tr("Leveragers", "room_agent_legend")
    }
    
    static var roomAgentMainAgent: String {
        L10n.tr("Leveragers", "room_agent_main_agent")
    }
    
    static var roomAgentSearch: String {
        L10n.tr("Leveragers", "room_agent_search")
    }
    
    static var roomAgentNoMatch: String {
        L10n.tr("Leveragers", "room_agent_no_match")
    }
    
    static var roomAgentCreate: String {
        L10n.tr("Leveragers", "room_agent_create")
    }
    
    static func roomAgentCreateDetail(_ agent: String) -> String {
        L10n.tr("Leveragers", "room_agent_create_detail", agent)
    }
    
    static var roomAgentCreateInstead: String {
        L10n.tr("Leveragers", "room_agent_create_instead")
    }
    
    static var roomAgentNameOptional: String {
        L10n.tr("Leveragers", "room_agent_name_optional")
    }
    
    static var roomAgentUnnamedRoom: String {
        L10n.tr("Leveragers", "room_agent_unnamed_room")
    }
    
    static func roomAgentArriving(_ agent: String) -> String {
        L10n.tr("Leveragers", "room_agent_arriving", agent)
    }
    
    static func roomAgentArrivingBar(_ agent: String) -> String {
        L10n.tr("Leveragers", "room_agent_arriving_bar", agent)
    }
    
    static func roomAgentNothingSent(_ agent: String) -> String {
        L10n.tr("Leveragers", "room_agent_nothing_sent", agent)
    }
    
    static func roomAgentAnswersHere(_ agent: String) -> String {
        L10n.tr("Leveragers", "room_agent_answers_here", agent)
    }
    
    static func roomAgentCreatingHere(_ agent: String) -> String {
        L10n.tr("Leveragers", "room_agent_creating_here", agent)
    }
    
    static func roomAgentMissingTitle(_ agent: String) -> String {
        L10n.tr("Leveragers", "room_agent_missing_title", agent)
    }
    
    static var roomAgentMissingDetail: String {
        L10n.tr("Leveragers", "room_agent_missing_detail")
    }
    
    static func roomAgentContinueWith(_ agent: String) -> String {
        L10n.tr("Leveragers", "room_agent_continue_with", agent)
    }
    
    static var roomAgentMissingBar: String {
        L10n.tr("Leveragers", "room_agent_missing_bar")
    }
    
    static var roomAgentMissingBarMain: String {
        L10n.tr("Leveragers", "room_agent_missing_bar_main")
    }
}
