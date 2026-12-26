//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// Leveragers: who answers in the room about to be created.
struct AgentChoiceSection: View {
    let offer: AgentOffer
    @Binding var choice: AgentChoice?
    let mediaProvider: MediaProviderProtocol?
    let onCreateAgent: () -> Void
    
    @State private var query = ""
    
    private let shape = RoundedRectangle(cornerRadius: 14)
    
    var body: some View {
        if offer.agents.count > 1 {
            Section {
                EmptyView()
            } header: {
                // Like the name of the room, in the header: a row would cut the corners of the frame.
                VStack(alignment: .leading, spacing: 8) {
                    Text(LeveragersL10n.roomAgentLegend)
                        .padding(.leading, ListRowPadding.horizontal)
                        .compoundListSectionHeader()
                    
                    VStack(spacing: 12) {
                        if offer.isSearchable {
                            searchField
                        }
                        list
                    }
                    .textCase(nil)
                }
                .listRowInsets(.init())
                .accessibilityRemoveTraits(.isHeader)
            }
        } else if offer.canCreate {
            Section {
                Button(LeveragersL10n.roomAgentCreateInstead, action: onCreateAgent)
                    .buttonStyle(.compound(.textLink, size: .medium))
                    .accessibilityIdentifier(A11yIdentifiers.createRoomScreen.createAgentInstead)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
    }
    
    private var searchField: some View {
        HStack(spacing: 8) {
            CompoundIcon(\.search, size: .small, relativeTo: .compound.bodyLG)
                .foregroundStyle(.compound.iconSecondary)
                .accessibilityHidden(true)
            TextField(LeveragersL10n.roomAgentSearch,
                      text: $query,
                      prompt: Text(LeveragersL10n.roomAgentSearch).foregroundColor(.compound.textSecondary))
                .font(.compound.bodyLG)
                .foregroundStyle(.compound.textPrimary)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier(A11yIdentifiers.createRoomScreen.agentSearch)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
        .background(.compound.bgCanvasDefaultLevel1, in: shape)
        .overlay(shape.strokeBorder(.compound.borderInteractiveSecondary, lineWidth: 1))
    }
    
    private var list: some View {
        let (matches, chosen) = offer.agents(matching: query, choice: choice)
        
        return VStack(spacing: 0) {
            if matches.isEmpty {
                Text(LeveragersL10n.roomAgentNoMatch)
                    .font(.compound.bodyMD)
                    .foregroundStyle(.compound.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .padding(.horizontal, 14)
            }
            
            let agents = matches + (chosen.map { [$0] } ?? [])
            ForEach(agents) { agent in
                if agent != agents.first || matches.isEmpty {
                    divider
                }
                AgentChoiceRow(title: agent.label,
                               detail: agent.description ?? (agent.isMain ? LeveragersL10n.roomAgentMainAgent : nil),
                               isSelected: choice == .agent(name: agent.name)) {
                    AgentAvatar(agent: agent, size: 40, mediaProvider: mediaProvider)
                } action: {
                    choice = .agent(name: agent.name)
                }
            }
            
            if offer.canCreate {
                divider
                AgentChoiceRow(title: LeveragersL10n.roomAgentCreate,
                               detail: LeveragersL10n.roomAgentCreateDetail(offer.main.label),
                               isSelected: choice == .new) {
                    CompoundIcon(\.plus, size: .medium, relativeTo: .compound.bodyLG)
                        .foregroundStyle(.compound.iconSecondary)
                        .scaledFrame(size: 40, relativeTo: .compound.bodyLG)
                        .overlay {
                            Circle().strokeBorder(.compound.iconTertiary, style: .init(lineWidth: 1, dash: [4, 3]))
                        }
                } action: {
                    choice = .new
                }
                .accessibilityIdentifier(A11yIdentifiers.createRoomScreen.createAgent)
            }
        }
        .background(.compound.bgCanvasDefaultLevel1)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.compound.borderInteractiveSecondary, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(LeveragersL10n.roomAgentLegend)
    }
    
    private var divider: some View {
        Rectangle()
            .fill(.compound.borderInteractiveSecondary)
            .frame(height: 1)
    }
}

private struct AgentChoiceRow<Picture: View>: View {
    let title: String
    let detail: String?
    let isSelected: Bool
    @ViewBuilder let picture: Picture
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                picture
                    .accessibilityHidden(true)
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.compound.bodyLGSemibold)
                        .foregroundStyle(.compound.textPrimary)
                    if let detail {
                        Text(detail)
                            .font(.compound.bodySM)
                            .foregroundStyle(.compound.textSecondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                
                checkmark
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 60)
            .background(isSelected ? .compound.bgSubtleSecondary : .clear)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
    
    @ViewBuilder
    private var checkmark: some View {
        if isSelected {
            CompoundIcon(\.check, size: .xSmall, relativeTo: .compound.bodyLG)
                .foregroundStyle(.compound.iconOnSolidPrimary)
                .scaledFrame(size: 22, relativeTo: .compound.bodyLG)
                .background(.compound.bgAccentRest, in: .circle)
        } else {
            Circle()
                .strokeBorder(.compound.borderInteractivePrimary, lineWidth: 1)
                .scaledFrame(size: 22, relativeTo: .compound.bodyLG)
        }
    }
}

/// Leveragers: the picture of an agent. The portraits are cut out, so nothing is drawn behind them.
struct AgentAvatar: View {
    let agent: SpaceAgent
    let size: CGFloat
    let mediaProvider: MediaProviderProtocol?
    
    var body: some View {
        picture
            .scaledFrame(size: size, relativeTo: .compound.bodyLG)
            .clipShape(.circle)
            .environment(\.shouldAutomaticallyLoadImages, true) // We always load avatars.
            .accessibilityHidden(true)
    }
    
    @ViewBuilder
    private var picture: some View {
        if let url = agent.avatarURL {
            LoadableImage(url: url,
                          mediaType: .avatar,
                          size: Avatars.Size.custom(size).scaledSize,
                          mediaProvider: mediaProvider) { image in
                image.scaledToFill()
            } placeholder: {
                placeholder
            }
        } else {
            placeholder
        }
    }
    
    private var placeholder: some View {
        PlaceholderAvatarImage(name: agent.label, contentID: agent.mxid)
    }
}

// MARK: - Previews

struct AgentChoiceSection_Previews: PreviewProvider, TestablePreview {
    static var previews: some View {
        preview(.mock(labels: []), choice: .agent(name: "main"))
            .previewDisplayName("Single agent")
        preview(.mock(labels: ["Hibiki", "Dev", "Finance", "Veille"]), choice: .agent(name: "main"))
            .previewDisplayName("Five agents")
        preview(.mock(labels: ["Hibiki", "Dev"], canCreate: true), choice: .new)
            .previewDisplayName("New agent")
        preview(.mock(labels: ["Suivi des campagnes publicitaires et des partenariats", "Dev"]), choice: .agent(name: "agent0"))
            .previewDisplayName("Long name")
        preview(.mock(labels: (1...14).map { "Agent \($0)" }), choice: .agent(name: "main"))
            .previewDisplayName("Fifteen agents")
    }
    
    static func preview(_ offer: AgentOffer, choice: AgentChoice) -> some View {
        Form {
            AgentChoiceSection(offer: offer, choice: .constant(choice), mediaProvider: MediaProviderMock(.init())) { }
        }
        .compoundList()
    }
}

struct CreateRoomScreenAgents_Previews: PreviewProvider, TestablePreview {
    static let viewModel = CreateRoom_Previews.makeViewModel(agentLabels: ["Hibiki", "Dev", "Finance"])
    static let singleAgentViewModel = CreateRoom_Previews.makeViewModel(agentLabels: [])
    static let newAgentViewModel = CreateRoom_Previews.makeViewModel(agentLabels: ["Hibiki", "Dev"])
    
    static var previews: some View {
        ElementNavigationStack {
            CreateRoomScreen(context: viewModel.context)
        }
        .previewDisplayName("Agents")
        .snapshotPreferences(expect: viewModel.context.$viewState.map { $0.agentOffer != nil })
        
        ElementNavigationStack {
            CreateRoomScreen(context: viewModel.context)
        }
        .dynamicTypeSize(.accessibility3)
        .previewDisplayName("Large text")
        .snapshotPreferences(expect: viewModel.context.$viewState.map { $0.agentOffer != nil })
        
        ElementNavigationStack {
            CreateRoomScreen(context: singleAgentViewModel.context)
        }
        .previewDisplayName("Single agent")
        .snapshotPreferences(expect: singleAgentViewModel.context.$viewState.map { $0.agentOffer != nil })
        
        ElementNavigationStack {
            CreateRoomScreen(context: newAgentViewModel.context)
        }
        .previewDisplayName("New agent")
        .snapshotPreferences(expect: newAgentViewModel.context.$viewState.map { viewState in
            if viewState.agentOffer != nil, viewState.bindings.agentChoice != .new {
                newAgentViewModel.context.agentChoice = .new
            }
            return viewState.isNameOptional
        })
    }
}

extension AgentOffer {
    /// The main agent Nagomi (`main`), and one agent for each label (`agent0`, `agent1`…).
    static func mock(labels: [String], canCreate: Bool = true, userID: String = "@me:matrix.org") -> AgentOffer {
        guard let offer = AgentOffer(eventJSON: Data(mockEventJSON(labels: labels, canCreate: canCreate, userID: userID).utf8), userID: userID) else {
            fatalError("The mock offer should be valid.")
        }
        return offer
    }
    
    static func mockEventJSON(labels: [String], canCreate: Bool = true, userID: String = "@me:matrix.org") -> String {
        let parts = userID.split(separator: ":", maxSplits: 1)
        let entries = labels.enumerated().map { index, label in
            #"{"name":"agent\#(index)","label":"\#(label)","mxid":"\#(parts[0]).agent\#(index):\#(parts[1])"}"#
        } + [#"{"name":"main","label":"Nagomi","mxid":"\#(parts[0]).main:\#(parts[1])"}"#]
        return #"{"sender":"\#(parts[0]).main:\#(parts[1])","content":{"v":1,"users":["\#(userID)"],"create":\#(canCreate),"agents":[\#(entries.joined(separator: ","))]}}"#
    }
}
