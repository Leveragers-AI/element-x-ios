//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import Testing

final class PlatformNoticeWordingTests {
    private static let url: URL = "https://app.leveragers.com/x"
    private static let kinds: [PlatformNotice.Kind] = [
        .appShared(by: "Ashad", app: "lectures", title: "Lectures", description: "Books of the team", url: url),
        .skillShared(by: "Ashad", title: "relances", url: url),
        .keyRequest(service: "Axonaut", minutes: nil, url: url),
        .connectRequest(service: "Gmail", minutes: 15, url: url),
        .integrationBroken(service: "Gmail", account: "lea@example.org", url: url),
        .claudeLogin(url: url),
        .claudeRestored,
        .usageLimit(resetsAt: nil, willResume: true),
        .usageRestored,
        .messageHeld(reason: .limit, url: url),
        .messageHeld(reason: .claudeLogin, url: url),
        .messageUnread,
        .messageFailed
    ]
    
    init() {
        Bundle.overrideLocalizations = ["en"]
    }
    
    isolated deinit {
        Bundle.overrideLocalizations = nil
    }
    
    @Test("The person concerned reads what happened to them and what to do, in English")
    func personConcerned() {
        #expect(Self.kinds.map { text($0, reader: .personConcerned) } == [
            "**Ashad** just shared an app with you | Lectures | Books of the team | [Open]",
            "**Ashad** just shared a skill with you | relances | Choose which agents will use it | [View skill]",
            "To connect **Axonaut**, Kimi needs your key | Axonaut key | Secure page | [Add my key]",
            "To use **Gmail**, Kimi needs you to connect your account | Gmail account | Link valid for 15 minutes | [Connect]",
            "Gmail has stopped working | lea@example.org | Reconnect your account so your agents can use it. | [Reconnect]",
            "Your Claude account is disconnected | Your messages are saved and will be processed once you reconnect. | [Reconnect]",
            "Your Claude account is reconnected | You can carry on, your messages on hold are being processed.",
            "You've reached your usage limit | Kimi will then pick up your last request.",
            "Kimi can reply to you again | Your usage limit has reset.",
            "Your message is on hold | It will be processed as soon as your usage limit resets.",
            "Your message is on hold | It will be processed as soon as your Claude account is reconnected. | [Reconnect]",
            "Kimi couldn't read your message | Send it again to get an answer.",
            "Your message wasn't processed | Try again in a few moments."
        ])
    }
    
    @Test("The person concerned reads the brief's texts in French")
    func personConcernedInFrench() {
        Bundle.overrideLocalizations = ["fr"]
        #expect(Self.kinds.map { text($0, reader: .personConcerned) } == [
            "**Ashad** vient de te partager une application | Lectures | Books of the team | [Ouvrir]",
            "**Ashad** vient de te partager un skill | relances | Choisis les agents qui vont l'utiliser | [Voir le skill]",
            "Pour connecter **Axonaut**, Kimi a besoin de ta clé | Clé Axonaut | Page sécurisée | [Ajouter ma clé]",
            "Pour utiliser **Gmail**, Kimi a besoin que tu connectes ton compte | Compte Gmail | Lien valable 15 minutes | [Connecter]",
            "Gmail ne fonctionne plus | lea@example.org | Reconnecte ton compte pour que tes agents puissent s'en servir. | [Reconnecter]",
            "Ton compte Claude est déconnecté | Tes messages sont gardés et seront traités dès la reconnexion. | [Reconnecter]",
            "Ton compte Claude est reconnecté | Tu peux reprendre, tes messages en attente sont en cours de traitement.",
            "Tu as atteint ta limite d'utilisation | Kimi reprendra ta dernière demande à ce moment-là.",
            "Kimi peut de nouveau te répondre | Ta limite d'utilisation a été réinitialisée.",
            "Ton message est en attente | Il sera traité dès que ta limite d'utilisation sera réinitialisée.",
            "Ton message est en attente | Il sera traité dès que ton compte Claude sera reconnecté. | [Reconnecter]",
            "Kimi n'a pas pu lire ton message | Envoie-le à nouveau pour avoir une réponse.",
            "Ton message n'a pas été traité | Réessaie dans quelques instants."
        ])
    }
    
    @Test("The others read whom it happened to, without a button nor the account's address")
    func otherMember() {
        Bundle.overrideLocalizations = ["fr"]
        #expect(Self.kinds.map { text($0, reader: .other(name: "Léa")) } == [
            "**Ashad** vient de partager une application avec Léa | Lectures | Books of the team",
            "**Ashad** vient de partager un skill avec Léa | relances",
            "Kimi a besoin de la clé Axonaut de Léa",
            "Kimi a besoin du compte Gmail de Léa",
            "Le compte Gmail de Léa ne fonctionne plus | Ses agents ne peuvent plus s'en servir.",
            "Le compte Claude de Léa est déconnecté | Ses messages sont gardés et seront traités dès la reconnexion.",
            "Le compte Claude de Léa est reconnecté | Ses messages en attente sont en cours de traitement.",
            "Léa a atteint sa limite d'utilisation | Kimi reprendra sa dernière demande à ce moment-là.",
            "Kimi peut de nouveau répondre à Léa | Sa limite d'utilisation a été réinitialisée.",
            "Le message de Léa est en attente | Il sera traité dès que sa limite d'utilisation sera réinitialisée.",
            "Le message de Léa est en attente | Il sera traité dès que son compte Claude sera reconnecté.",
            "Kimi n'a pas pu lire le message de Léa",
            "Le message de Léa n'a pas été traité"
        ])
    }
    
    @Test("The texts of a secret's card", arguments: [("fr", ["Afficher", "Masquer", "Copier", "Copié", "Disparaît à 13:24", "Ce secret n'est plus affiché."]),
                                                      ("en", ["Show", "Hide", "Copy", "Copied", "Disappears at 13:24", "This secret is no longer shown."]),
                                                      ("es", ["Mostrar", "Ocultar", "Copiar", "Copiado", "Desaparece a las 13:24", "Este secreto ya no se muestra."])])
    func secret(language: String, texts: [String]) {
        Bundle.overrideLocalizations = [language]
        #expect([LeveragersL10n.platformNoticeSecretShow, LeveragersL10n.platformNoticeSecretHide,
                 LeveragersL10n.platformNoticeSecretCopy, LeveragersL10n.platformNoticeSecretCopied,
                 LeveragersL10n.platformNoticeSecretDisappears(time: "13:24"), LeveragersL10n.platformNoticeSecretExpired] == texts)
        #expect(text(.secret(.init(title: "Example key", value: "example", expiresAt: .mock)), reader: .personConcerned) == "Example key")
    }
    
    @Test("Someone who isn't in the room is a member, with a capital at the start of a title")
    func unknownMember() {
        #expect(text(.messageFailed, reader: .other(name: nil)) == "A member's message wasn't processed")
        #expect(text(.messageUnread, reader: .other(name: nil)) == "Kimi couldn't read a member's message")
        Bundle.overrideLocalizations = ["fr"]
        #expect(text(.usageLimit(resetsAt: nil, willResume: false), reader: .other(name: nil)) == "Un membre a atteint sa limite d'utilisation")
        #expect(text(.messageFailed, reader: .other(name: nil)) == "Le message d'un membre n'a pas été traité")
    }
    
    @Test("« de » is elided before a vowel or a mute h", arguments: [("Léa", "de Léa"), ("Arnaud", "d'Arnaud"), ("Éliot", "d'Éliot"),
                                                                     ("Hélène", "d'Hélène"), ("Yves", "d'Yves"), ("Yann", "de Yann"),
                                                                     ("Léa (@lea)", "de Léa (@lea)"),
                                                                     ("Arnaud (@arnaud)", "d'Arnaud (@arnaud)")])
    func elision(name: String, expected: String) {
        Bundle.overrideLocalizations = ["fr"]
        #expect(text(.messageFailed, reader: .other(name: name)) == "Le message \(expected) n'a pas été traité")
    }
    
    @Test("A limit gives the time it resets, and the day when it's another one")
    func usageLimitReset() {
        let sameDay = Date.mock.addingTimeInterval(3600)
        #expect(text(.usageLimit(resetsAt: sameDay, willResume: true), reader: .personConcerned)
            == "You've reached your usage limit | It resets at \(sameDay.formattedTime()). Kimi will then pick up your last request.")
        let otherDay = Date.mock.addingTimeInterval(48 * 3600)
        let day = otherDay.formatted(date: .numeric, time: .omitted)
        #expect(text(.usageLimit(resetsAt: otherDay, willResume: false), reader: .personConcerned)
            == "You've reached your usage limit | It resets on \(day) at \(otherDay.formattedTime()).")
        #expect(text(.usageLimit(resetsAt: nil, willResume: false), reader: .personConcerned) == "You've reached your usage limit")
    }
    
    @Test("An agent without a name is « your agent »")
    func agentWithoutName() {
        let wording = PlatformNoticeWording(notice: .init(kind: .usageRestored), agentName: nil, sentAt: .mock, reader: .personConcerned)
        #expect(wording.title == "Your agent can reply to you again")
    }
    
    @Test("The reader is the person concerned, or knows them by the name they have while in the room, with their username if others have it")
    func reader() {
        let leaID = "@lea:example.org"
        func reader(_ personID: String?, _ members: [String: RoomMemberState] = [:], ownUserID: String = "@me:example.org") -> PlatformNoticeWording.Reader {
            .init(personID: personID, ownUserID: ownUserID, members: members)
        }
        func member(_ name: String?, isInRoom: Bool = true, isNameAmbiguous: Bool = false) -> [String: RoomMemberState] {
            [leaID: .init(displayName: name,
                          avatarURL: nil,
                          status: .init(),
                          isInRoom: isInRoom,
                          disambiguatedDisplayName: name.map { isNameAmbiguous ? "\($0) (\(leaID))" : $0 })]
        }
        
        #expect(reader(nil) == .personConcerned)
        #expect(reader("@me:example.org") == .personConcerned)
        #expect(reader(leaID) == .other(name: nil))
        #expect(reader(leaID, member("Léa")) == .other(name: "Léa"))
        #expect(reader(leaID, member("Léa", isNameAmbiguous: true)) == .other(name: "Léa (@lea)"))
        // The same username may exist on another server, a port makes it another one.
        for ownUserID in ["@me:example.com", "@me:example.org:8448"] {
            #expect(reader(leaID, member("Léa", isNameAmbiguous: true), ownUserID: ownUserID) == .other(name: "Léa (@lea:example.org)"))
            #expect(reader(leaID, member("Léa"), ownUserID: ownUserID) == .other(name: "Léa"))
        }
        for isNameAmbiguous in [false, true] {
            #expect(reader(leaID, member("Léa", isInRoom: false, isNameAmbiguous: isNameAmbiguous)) == .other(name: nil))
            #expect(reader(leaID, member(leaID, isNameAmbiguous: isNameAmbiguous)) == .other(name: nil))
            #expect(reader(leaID, member("", isNameAmbiguous: isNameAmbiguous)) == .other(name: nil))
            #expect(reader(leaID, member(nil, isNameAmbiguous: isNameAmbiguous)) == .other(name: nil))
        }
    }
    
    @Test("The name shows up when the members load after the messages, then gets the username when a namesake joins")
    func membersUpdate() async throws {
        let membersSubject = CurrentValueSubject<[RoomMemberProxyProtocol], Never>([])
        let roomProxy = JoinedRoomProxyMock(.init(members: [], ownUserID: "@me:example.org"))
        roomProxy.membersPublisher = membersSubject.asCurrentValuePublisher()
        let viewModel = TimelineViewModel(roomProxy: roomProxy,
                                          timelineController: TimelineControllerMock(.init()),
                                          userSession: UserSessionMock(.init()),
                                          mediaPlayerProvider: MediaPlayerProviderMock(),
                                          userIndicatorController: UserIndicatorControllerMock(),
                                          appMediator: AppMediatorMock(.init()),
                                          analyticsService: AnalyticsServiceMock(.init()),
                                          emojiProvider: EmojiProvider(userSettings: .mock()),
                                          linkMetadataProvider: LinkMetadataProvider(userSession: UserSessionMock(.init())),
                                          timelineControllerFactory: TimelineControllerFactoryMock(.init()))
        let context = viewModel.context
        func reader(_ viewState: TimelineViewState) -> PlatformNoticeWording.Reader {
            .init(personID: "@lea:example.org", ownUserID: viewState.ownUserID, members: viewState.members)
        }
        #expect(reader(context.viewState) == .other(name: nil))
        
        let lea = RoomMemberProxyMock(with: .init(userID: "@lea:example.org", displayName: "Léa", membership: .join))
        // The mock's names are all ambiguous.
        lea.disambiguatedDisplayName = "Léa"
        var deferred = deferFulfillment(context.$viewState) { reader($0) == .other(name: "Léa") }
        membersSubject.send([lea])
        try await deferred.fulfill()
        
        let ambiguousLea = RoomMemberProxyMock(with: .init(userID: "@lea:example.org", displayName: "Léa", membership: .join))
        let namesake = RoomMemberProxyMock(with: .init(userID: "@lea2:example.org", displayName: "Léa", membership: .join))
        deferred = deferFulfillment(context.$viewState) { reader($0) == .other(name: "Léa (@lea)") }
        membersSubject.send([ambiguousLea, namesake])
        try await deferred.fulfill()
    }
    
    // MARK: - Helpers
    
    private func text(_ kind: PlatformNotice.Kind, reader: PlatformNoticeWording.Reader) -> String {
        let wording = PlatformNoticeWording(notice: .init(kind: kind), agentName: "Kimi", sentAt: .mock, reader: reader)
        let context = wording.context.map { context in
            context.runs.map { run in
                let text = String(context[run.range].characters)
                return run.inlinePresentationIntent == .stronglyEmphasized ? "**\(text)**" : text
            }.joined()
        }
        return [context, wording.title, wording.account, wording.detail, wording.action.map { "[\($0.label)]" }]
            .compactMap(\.self)
            .joined(separator: " | ")
    }
}
