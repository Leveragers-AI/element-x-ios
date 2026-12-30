//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Leveragers: what a platform card says, to the person it's about or to the other people of the room.
nonisolated struct PlatformNoticeWording: Equatable {
    struct Action: Equatable {
        let label: String
        let url: URL
    }
    
    enum Reader: Equatable {
        /// The reader is the person the message is about.
        case personConcerned
        /// The message is about someone else, without a name when they aren't in the room.
        /// The name comes with their username when several members have it, or their whole user ID from another server.
        case other(name: String?)
        
        init(personID: String?, ownUserID: String, members: [String: RoomMemberState]) {
            guard let personID, personID != ownUserID else {
                self = .personConcerned
                return
            }
            guard let member = members[personID], member.isInRoom, let name = member.displayName, !name.isEmpty, name != personID else {
                self = .other(name: nil)
                return
            }
            let isNameAmbiguous = member.disambiguatedDisplayName.map { $0 != name } ?? false
            self = .other(name: isNameAmbiguous ? "\(name) (\(Self.shortID(personID, for: ownUserID)))" : name)
        }
        
        /// "@lea" for someone on the reader's server, "@lea:example.org" otherwise as "@lea" may exist on both.
        private static func shortID(_ userID: String, for ownUserID: String) -> String {
            let parts = userID.split(separator: ":", maxSplits: 1)
            let ownParts = ownUserID.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, ownParts.count == 2, parts[1] == ownParts[1] else { return userID }
            return String(parts[0])
        }
    }
    
    /// Where the message comes from, above what it's about. The names are strongly emphasized.
    var context: AttributedString?
    let title: String
    /// The address of the account the message is about, on its own line.
    var account: String?
    var detail: String?
    var action: Action?
    
    init(notice: PlatformNotice, agentName: String?, sentAt: Date, reader: Reader) {
        let agent = agentName ?? LeveragersL10n.platformNoticeYourAgent
        self = switch reader {
        case .personConcerned: Self.forPersonConcerned(notice.kind, agent: agent, sentAt: sentAt)
        case .other(let name): Self.forOthers(notice.kind, agent: agent, sentAt: sentAt, person: name)
        }
    }
    
    private init(context: AttributedString? = nil, title: String, account: String? = nil, detail: String? = nil, action: Action? = nil) {
        self.context = context
        self.title = title
        self.account = account
        self.detail = detail
        self.action = action
    }
    
    // MARK: - Private
    
    private static func forPersonConcerned(_ kind: PlatformNotice.Kind, agent: String, sentAt: Date) -> Self {
        typealias Strings = LeveragersL10n
        
        switch kind {
        case .appShared(let sharer, _, let title, let description, let url):
            return .init(context: emphasizing(sharer) { Strings.platformNoticeAppShared(name: $0) },
                         title: title,
                         detail: description,
                         action: .init(label: Strings.platformNoticeAppOpen, url: url))
        case .skillShared(let sharer, let title, let url):
            return .init(context: emphasizing(sharer) { Strings.platformNoticeSkillShared(name: $0) },
                         title: title,
                         detail: Strings.platformNoticeSkillDetail,
                         action: .init(label: Strings.platformNoticeSkillOpen, url: url))
        case .keyRequest(let service, let minutes, let url):
            return .init(context: emphasizing(service) { Strings.platformNoticeKeyRequest(service: $0, agent: agent) },
                         title: Strings.platformNoticeKeyTitle(service: service),
                         detail: minutes.map { Strings.platformNoticeKeyDetailMinutes(minutes: String($0)) } ?? Strings.platformNoticeKeyDetail,
                         action: .init(label: Strings.platformNoticeKeyAdd, url: url))
        case .connectRequest(let service, let minutes, let url):
            return .init(context: emphasizing(service) { Strings.platformNoticeConnectRequest(service: $0, agent: agent) },
                         title: Strings.platformNoticeConnectTitle(service: service),
                         detail: minutes.map { Strings.platformNoticeConnectDetailMinutes(minutes: String($0)) },
                         action: .init(label: Strings.platformNoticeConnect, url: url))
        case .integrationBroken(let service, let account, let url):
            return .init(title: Strings.platformNoticeIntegrationBroken(service: service),
                         account: account,
                         detail: Strings.platformNoticeIntegrationBrokenDetail,
                         action: .init(label: Strings.platformNoticeReconnect, url: url))
        case .claudeLogin(let url):
            return .init(title: Strings.platformNoticeClaudeLogin,
                         detail: Strings.platformNoticeClaudeLoginDetail,
                         action: .init(label: Strings.platformNoticeReconnect, url: url))
        case .claudeRestored:
            return .init(title: Strings.platformNoticeClaudeRestored, detail: Strings.platformNoticeClaudeRestoredDetail)
        case .usageLimit(let resetsAt, let willResume):
            let reset = resetsAt.map { date in
                day(of: date, unlessSameAs: sentAt).map { Strings.platformNoticeUsageLimitDate(day: $0, time: date.formattedTime()) }
                    ?? Strings.platformNoticeUsageLimitTime(time: date.formattedTime())
            }
            return .init(title: Strings.platformNoticeUsageLimit,
                         detail: sentences(reset, willResume ? Strings.platformNoticeUsageLimitResume(agent: agent) : nil))
        case .usageRestored:
            return .init(title: Strings.platformNoticeUsageRestored(agent: agent), detail: Strings.platformNoticeUsageRestoredDetail)
        case .messageHeld(.limit, _):
            return .init(title: Strings.platformNoticeMessageHeld, detail: Strings.platformNoticeMessageHeldLimit)
        case .messageHeld(.claudeLogin, let url):
            return .init(title: Strings.platformNoticeMessageHeld,
                         detail: Strings.platformNoticeMessageHeldClaude,
                         action: url.map { .init(label: Strings.platformNoticeReconnect, url: $0) })
        case .messageUnread:
            return .init(title: Strings.platformNoticeMessageUnread(agent: agent), detail: Strings.platformNoticeMessageUnreadDetail)
        case .messageFailed:
            return .init(title: Strings.platformNoticeMessageFailed, detail: Strings.platformNoticeMessageFailedDetail)
        case .secret(let secret):
            return .init(title: secret.title)
        }
    }
    
    /// What happened to whom, with nothing to do and without the account, which is the person's own address.
    private static func forOthers(_ kind: PlatformNotice.Kind, agent: String, sentAt: Date, person: String?) -> Self {
        typealias Strings = LeveragersL10n
        
        let name = person ?? Strings.platformNoticeAMember
        let whose = possessive(person)
        // "a member" may open the sentence, a name is kept as its owner writes it.
        let opening = { (title: String) in person == nil ? title.prefix(1).uppercased() + title.dropFirst() : title }
        
        switch kind {
        case .appShared(let sharer, _, let title, let description, _):
            return .init(context: emphasizing(sharer) { Strings.platformNoticeAppSharedMember(name: $0, person: name) },
                         title: title,
                         detail: description)
        case .skillShared(let sharer, let title, _):
            return .init(context: emphasizing(sharer) { Strings.platformNoticeSkillSharedMember(name: $0, person: name) },
                         title: title)
        case .keyRequest(let service, _, _):
            return .init(title: Strings.platformNoticeKeyRequestMember(agent: agent, of: whose, service: service))
        case .connectRequest(let service, _, _):
            return .init(title: Strings.platformNoticeConnectRequestMember(agent: agent, of: whose, service: service))
        case .integrationBroken(let service, _, _):
            return .init(title: opening(Strings.platformNoticeIntegrationBrokenMember(of: whose, service: service)),
                         detail: Strings.platformNoticeIntegrationBrokenMemberDetail)
        case .claudeLogin:
            return .init(title: opening(Strings.platformNoticeClaudeLoginMember(of: whose)),
                         detail: Strings.platformNoticeClaudeLoginMemberDetail)
        case .claudeRestored:
            return .init(title: opening(Strings.platformNoticeClaudeRestoredMember(of: whose)),
                         detail: Strings.platformNoticeClaudeRestoredMemberDetail)
        case .usageLimit(let resetsAt, let willResume):
            let reset = resetsAt.map { date in
                day(of: date, unlessSameAs: sentAt).map { Strings.platformNoticeUsageLimitMemberDate(day: $0, time: date.formattedTime()) }
                    ?? Strings.platformNoticeUsageLimitMemberTime(time: date.formattedTime())
            }
            return .init(title: opening(Strings.platformNoticeUsageLimitMember(name: name)),
                         detail: sentences(reset, willResume ? Strings.platformNoticeUsageLimitMemberResume(agent: agent) : nil))
        case .usageRestored:
            return .init(title: Strings.platformNoticeUsageRestoredMember(agent: agent, name: name),
                         detail: Strings.platformNoticeUsageRestoredMemberDetail)
        case .messageHeld(let reason, _):
            return .init(title: opening(Strings.platformNoticeMessageHeldMember(of: whose)),
                         detail: reason == .limit ? Strings.platformNoticeMessageHeldMemberLimit : Strings.platformNoticeMessageHeldMemberClaude)
        case .messageUnread:
            return .init(title: Strings.platformNoticeMessageUnreadMember(agent: agent, of: whose))
        case .messageFailed:
            return .init(title: opening(Strings.platformNoticeMessageFailedMember(of: whose)))
        case .secret(let secret):
            return .init(title: secret.title)
        }
    }
    
    /// "de Léa", "d'Arnaud", "d'un membre" in French; "Léa's", "a member's" in English.
    private static func possessive(_ person: String?) -> String {
        guard let person else { return LeveragersL10n.platformNoticeOfMember }
        let plainName = person.folding(options: .diacriticInsensitive, locale: nil)
        let isElided = plainName.range(of: "^([aeiouhœæ]|y[^aeiou])", options: [.regularExpression, .caseInsensitive]) != nil
        return isElided ? LeveragersL10n.platformNoticeOfNameVowel(name: person) : LeveragersL10n.platformNoticeOfName(name: person)
    }
    
    private static func emphasizing(_ name: String, in sentence: (String) -> String) -> AttributedString {
        // Marks the place of the name in the translated sentence, whatever the name contains.
        let marker = "\u{FFFC}"
        var result = AttributedString(sentence(marker))
        if let range = result.range(of: marker) {
            var emphasizedName = AttributedString(name)
            emphasizedName.inlinePresentationIntent = .stronglyEmphasized
            result.replaceSubrange(range, with: emphasizedName)
        }
        return result
    }
    
    private static func day(of date: Date, unlessSameAs otherDate: Date) -> String? {
        Calendar.current.isDate(date, inSameDayAs: otherDate) ? nil : date.formatted(date: .numeric, time: .omitted)
    }
    
    private static func sentences(_ parts: String?...) -> String? {
        let text = parts.compactMap(\.self).joined(separator: " ")
        return text.isEmpty ? nil : text
    }
}
