//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import SwiftUI

enum CreateRoomScreenErrorType: Error {
    case failedCreatingRoom
    case failedAddingRoomToSpace
    case failedProcessingMedia
    case failedUploadingMedia
    case fileTooLarge
    case mediaFileError
    case unknown
}

enum CreateRoomScreenViewModelAction {
    case createdRoom(JoinedRoomProxyProtocol, SpaceRoomListProxyProtocol?)
    /// Leveragers: the agent chosen for this room only joins it while the person is alone there, so nobody is invited.
    case createdRoomWithAgent(roomID: String)
    case displayMediaPicker
    case displayCameraPicker
    case displayFilePicker
    case dismiss
}

struct CreateRoomScreenViewState: BindableState {
    let isSpace: Bool
    let shouldShowCancelButton: Bool
    var roomName: String
    let serverName: String
    let isKnockingFeatureEnabled: Bool
    var isPublicAccessAllowed = true
    let canSelectSpace: Bool
    /// Whether the access options (and the address of a public room) are offered.
    let showsAccessOptions: Bool
    /// Whether the room can be created outside of any space. Leveragers: every room belongs to a space.
    let allowsNoSpace: Bool
    var aliasLocalPart: String
    var editableSpaces: [SpaceServiceRoom] = []
    /// Whether the editable spaces are still loading. Leveragers: a room can't be created until a space is chosen.
    var isLoadingEditableSpaces = false
    var bindings: CreateRoomScreenViewStateBindings
    var avatarMediaInfo: MediaInfo? {
        didSet {
            switch avatarMediaInfo {
            case .image(_, let thumbnailURL, _):
                avatarImage = UIImage(contentsOfFile: thumbnailURL.path(percentEncoded: false))
            default:
                avatarImage = nil
            }
        }
    }
    
    var avatarImage: UIImage?
    
    var canCreateRoom: Bool {
        (!roomName.isBlank || isNameOptional) && aliasErrors.isEmpty && hasSpaceIfRequired
    }
    
    /// Leveragers: the agents to choose from in the selected space, `nil` without a list from our server.
    var agentOffer: AgentOffer?
    
    /// Leveragers: the room of a new agent can go without a name, it then takes the agent's.
    var isNameOptional: Bool {
        agentOffer != nil && bindings.agentChoice == .new
    }
    
    /// Leveragers: whether a space is chosen when the room can't be created outside of one.
    var hasSpaceIfRequired: Bool {
        allowsNoSpace || bindings.selectedSpace != nil
    }
    
    /// Leveragers: the user can't add a room to any space, so no room can be created.
    var hasNoSpaceToCreateIn: Bool {
        !allowsNoSpace && !isLoadingEditableSpaces && bindings.selectedSpace == nil && editableSpaces.isEmpty
    }
    
    var aliasErrors: Set<CreateRoomScreenAliasErrorState> = []
    var availableAccessTypes: [CreateRoomScreenAccessType] {
        var availableAccessTypes: [CreateRoomScreenAccessType] = []
        if isSpace {
            availableAccessTypes = [.public]
        } else if let selectedSpace = bindings.selectedSpace, selectedSpace.joinRule != .public {
            availableAccessTypes = [.spaceMembers]
            if isKnockingFeatureEnabled {
                availableAccessTypes.append(.askToJoinWithSpaceMembers)
            }
        } else {
            availableAccessTypes = [.public]
            if isKnockingFeatureEnabled {
                availableAccessTypes.append(.askToJoin)
            }
        }
        availableAccessTypes.append(.private)
        
        if !isPublicAccessAllowed {
            availableAccessTypes.removeAll { $0 == .public }
        }
        
        return availableAccessTypes
    }
    
    var roomAccessType: CreateRoomAccessType {
        switch bindings.selectedAccessType {
        case .public:
            return .public
        case .spaceMembers:
            return .spaceMembers(spaceID: bindings.selectedSpace?.id ?? "")
        case .askToJoinWithSpaceMembers:
            return .askToJoinWithSpaceMembers(spaceID: bindings.selectedSpace?.id ?? "")
        case .askToJoin:
            return .askToJoin
        case .private:
            return .private
        }
    }
}

struct CreateRoomScreenViewStateBindings {
    var roomTopic: String
    var selectedAccessType: CreateRoomScreenAccessType
    var selectedSpace: SpaceServiceRoom?
    /// Leveragers: who answers in the room, when there is a list of agents.
    var agentChoice: AgentChoice?
    
    var showAttachmentConfirmationDialog = false
    var showSpaceSelectionSheet = false
    
    /// Information describing the currently displayed alert.
    var alertInfo: AlertInfo<CreateRoomScreenErrorType>?
}

enum CreateRoomScreenViewAction {
    case dismiss
    case createRoom
    /// Leveragers: with a single agent there is no list, the room of a new agent is created at once.
    case createRoomWithNewAgent
    case displayCameraPicker
    case displayMediaPicker
    case displayFilePicker
    case removeImage
    case updateRoomName(String)
    case updateAliasLocalPart(String)
}

enum CreateRoomScreenAliasErrorState {
    case alreadyExists
    case invalidSymbols
}

extension Set<CreateRoomScreenAliasErrorState> {
    var errorDescription: String? {
        if contains(.alreadyExists) {
            return L10n.errorRoomAddressAlreadyExists
        } else if contains(.invalidSymbols) {
            return L10n.errorRoomAddressInvalidSymbols
        }
        return nil
    }
}

enum CreateRoomScreenAccessType {
    case `public`
    case spaceMembers
    case askToJoinWithSpaceMembers
    case askToJoin
    case `private`
}

enum CreateRoomScreenSpaceSelectionMode {
    case editableSpacesList(preSelectedSpace: SpaceServiceRoom?)
    case none
}
