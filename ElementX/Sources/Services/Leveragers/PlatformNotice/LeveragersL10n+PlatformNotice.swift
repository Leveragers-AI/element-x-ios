//
// Copyright 2026 Element Creations Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation

/// Leveragers: the texts of the platform's cards, the same as on Element Web (`leveragers_notice`).
nonisolated extension LeveragersL10n {
    /// a member
    static var platformNoticeAMember: String {
        L10n.tr("Leveragers", "platform_notice_a_member")
    }
    
    /// Open
    static var platformNoticeAppOpen: String {
        L10n.tr("Leveragers", "platform_notice_app_open")
    }
    
    /// `name` just shared an app with you
    static func platformNoticeAppShared(name: String) -> String {
        L10n.tr("Leveragers", "platform_notice_app_shared", name)
    }
    
    /// `name` just shared an app with `person`
    static func platformNoticeAppSharedMember(name: String, person: String) -> String {
        L10n.tr("Leveragers", "platform_notice_app_shared_member", name, person)
    }
    
    /// Your Claude account is disconnected
    static var platformNoticeClaudeLogin: String {
        L10n.tr("Leveragers", "platform_notice_claude_login")
    }
    
    /// Your messages are saved and will be processed once you reconnect.
    static var platformNoticeClaudeLoginDetail: String {
        L10n.tr("Leveragers", "platform_notice_claude_login_detail")
    }
    
    /// `of` Claude account is disconnected
    static func platformNoticeClaudeLoginMember(of: String) -> String {
        L10n.tr("Leveragers", "platform_notice_claude_login_member", of)
    }
    
    /// Their messages are saved and will be processed once they reconnect.
    static var platformNoticeClaudeLoginMemberDetail: String {
        L10n.tr("Leveragers", "platform_notice_claude_login_member_detail")
    }
    
    /// Your Claude account is reconnected
    static var platformNoticeClaudeRestored: String {
        L10n.tr("Leveragers", "platform_notice_claude_restored")
    }
    
    /// You can carry on, your messages on hold are being processed.
    static var platformNoticeClaudeRestoredDetail: String {
        L10n.tr("Leveragers", "platform_notice_claude_restored_detail")
    }
    
    /// `of` Claude account is reconnected
    static func platformNoticeClaudeRestoredMember(of: String) -> String {
        L10n.tr("Leveragers", "platform_notice_claude_restored_member", of)
    }
    
    /// Their messages on hold are being processed.
    static var platformNoticeClaudeRestoredMemberDetail: String {
        L10n.tr("Leveragers", "platform_notice_claude_restored_member_detail")
    }
    
    /// Connect
    static var platformNoticeConnect: String {
        L10n.tr("Leveragers", "platform_notice_connect")
    }
    
    /// Link valid for `minutes` minutes
    static func platformNoticeConnectDetailMinutes(minutes: String) -> String {
        L10n.tr("Leveragers", "platform_notice_connect_detail_minutes", minutes)
    }
    
    /// To use `service`, `agent` needs you to connect your account
    static func platformNoticeConnectRequest(service: String, agent: String) -> String {
        L10n.tr("Leveragers", "platform_notice_connect_request", service, agent)
    }
    
    /// `agent` needs `of` `service` account
    static func platformNoticeConnectRequestMember(agent: String, of: String, service: String) -> String {
        L10n.tr("Leveragers", "platform_notice_connect_request_member", agent, of, service)
    }
    
    /// `service` account
    static func platformNoticeConnectTitle(service: String) -> String {
        L10n.tr("Leveragers", "platform_notice_connect_title", service)
    }
    
    /// `service` has stopped working
    static func platformNoticeIntegrationBroken(service: String) -> String {
        L10n.tr("Leveragers", "platform_notice_integration_broken", service)
    }
    
    /// Reconnect your account so your agents can use it.
    static var platformNoticeIntegrationBrokenDetail: String {
        L10n.tr("Leveragers", "platform_notice_integration_broken_detail")
    }
    
    /// `of` `service` account has stopped working
    static func platformNoticeIntegrationBrokenMember(of: String, service: String) -> String {
        L10n.tr("Leveragers", "platform_notice_integration_broken_member", of, service)
    }
    
    /// Their agents can no longer use it.
    static var platformNoticeIntegrationBrokenMemberDetail: String {
        L10n.tr("Leveragers", "platform_notice_integration_broken_member_detail")
    }
    
    /// Add my key
    static var platformNoticeKeyAdd: String {
        L10n.tr("Leveragers", "platform_notice_key_add")
    }
    
    /// Secure page
    static var platformNoticeKeyDetail: String {
        L10n.tr("Leveragers", "platform_notice_key_detail")
    }
    
    /// Secure page, open for `minutes` minutes
    static func platformNoticeKeyDetailMinutes(minutes: String) -> String {
        L10n.tr("Leveragers", "platform_notice_key_detail_minutes", minutes)
    }
    
    /// To connect `service`, `agent` needs your key
    static func platformNoticeKeyRequest(service: String, agent: String) -> String {
        L10n.tr("Leveragers", "platform_notice_key_request", service, agent)
    }
    
    /// `agent` needs `of` `service` key
    static func platformNoticeKeyRequestMember(agent: String, of: String, service: String) -> String {
        L10n.tr("Leveragers", "platform_notice_key_request_member", agent, of, service)
    }
    
    /// `service` key
    static func platformNoticeKeyTitle(service: String) -> String {
        L10n.tr("Leveragers", "platform_notice_key_title", service)
    }
    
    /// Your message wasn't processed
    static var platformNoticeMessageFailed: String {
        L10n.tr("Leveragers", "platform_notice_message_failed")
    }
    
    /// Try again in a few moments.
    static var platformNoticeMessageFailedDetail: String {
        L10n.tr("Leveragers", "platform_notice_message_failed_detail")
    }
    
    /// `of` message wasn't processed
    static func platformNoticeMessageFailedMember(of: String) -> String {
        L10n.tr("Leveragers", "platform_notice_message_failed_member", of)
    }
    
    /// Your message is on hold
    static var platformNoticeMessageHeld: String {
        L10n.tr("Leveragers", "platform_notice_message_held")
    }
    
    /// It will be processed as soon as your Claude account is reconnected.
    static var platformNoticeMessageHeldClaude: String {
        L10n.tr("Leveragers", "platform_notice_message_held_claude")
    }
    
    /// It will be processed as soon as your usage limit resets.
    static var platformNoticeMessageHeldLimit: String {
        L10n.tr("Leveragers", "platform_notice_message_held_limit")
    }
    
    /// `of` message is on hold
    static func platformNoticeMessageHeldMember(of: String) -> String {
        L10n.tr("Leveragers", "platform_notice_message_held_member", of)
    }
    
    /// It will be processed as soon as their Claude account is reconnected.
    static var platformNoticeMessageHeldMemberClaude: String {
        L10n.tr("Leveragers", "platform_notice_message_held_member_claude")
    }
    
    /// It will be processed as soon as their usage limit resets.
    static var platformNoticeMessageHeldMemberLimit: String {
        L10n.tr("Leveragers", "platform_notice_message_held_member_limit")
    }
    
    /// `agent` couldn't read your message
    static func platformNoticeMessageUnread(agent: String) -> String {
        L10n.tr("Leveragers", "platform_notice_message_unread", agent)
    }
    
    /// Send it again to get an answer.
    static var platformNoticeMessageUnreadDetail: String {
        L10n.tr("Leveragers", "platform_notice_message_unread_detail")
    }
    
    /// `agent` couldn't read `of` message
    static func platformNoticeMessageUnreadMember(agent: String, of: String) -> String {
        L10n.tr("Leveragers", "platform_notice_message_unread_member", agent, of)
    }
    
    /// a member's
    static var platformNoticeOfMember: String {
        L10n.tr("Leveragers", "platform_notice_of_member")
    }
    
    /// `name`'s
    static func platformNoticeOfName(name: String) -> String {
        L10n.tr("Leveragers", "platform_notice_of_name", name)
    }
    
    /// `name`'s
    static func platformNoticeOfNameVowel(name: String) -> String {
        L10n.tr("Leveragers", "platform_notice_of_name_vowel", name)
    }
    
    /// Reconnect
    static var platformNoticeReconnect: String {
        L10n.tr("Leveragers", "platform_notice_reconnect")
    }
    
    /// Copied
    static var platformNoticeSecretCopied: String {
        L10n.tr("Leveragers", "platform_notice_secret_copied")
    }
    
    /// Copy
    static var platformNoticeSecretCopy: String {
        L10n.tr("Leveragers", "platform_notice_secret_copy")
    }
    
    /// Disappears at `time`
    static func platformNoticeSecretDisappears(time: String) -> String {
        L10n.tr("Leveragers", "platform_notice_secret_disappears", time)
    }
    
    /// This secret is no longer shown.
    static var platformNoticeSecretExpired: String {
        L10n.tr("Leveragers", "platform_notice_secret_expired")
    }
    
    /// Hide
    static var platformNoticeSecretHide: String {
        L10n.tr("Leveragers", "platform_notice_secret_hide")
    }
    
    /// Show
    static var platformNoticeSecretShow: String {
        L10n.tr("Leveragers", "platform_notice_secret_show")
    }
    
    /// Choose which agents will use it
    static var platformNoticeSkillDetail: String {
        L10n.tr("Leveragers", "platform_notice_skill_detail")
    }
    
    /// View skill
    static var platformNoticeSkillOpen: String {
        L10n.tr("Leveragers", "platform_notice_skill_open")
    }
    
    /// `name` just shared a skill with you
    static func platformNoticeSkillShared(name: String) -> String {
        L10n.tr("Leveragers", "platform_notice_skill_shared", name)
    }
    
    /// `name` just shared a skill with `person`
    static func platformNoticeSkillSharedMember(name: String, person: String) -> String {
        L10n.tr("Leveragers", "platform_notice_skill_shared_member", name, person)
    }
    
    /// You've reached your usage limit
    static var platformNoticeUsageLimit: String {
        L10n.tr("Leveragers", "platform_notice_usage_limit")
    }
    
    /// It resets on `day` at `time`.
    static func platformNoticeUsageLimitDate(day: String, time: String) -> String {
        L10n.tr("Leveragers", "platform_notice_usage_limit_date", day, time)
    }
    
    /// `name` has reached their usage limit
    static func platformNoticeUsageLimitMember(name: String) -> String {
        L10n.tr("Leveragers", "platform_notice_usage_limit_member", name)
    }
    
    /// The limit resets on `day` at `time`.
    static func platformNoticeUsageLimitMemberDate(day: String, time: String) -> String {
        L10n.tr("Leveragers", "platform_notice_usage_limit_member_date", day, time)
    }
    
    /// `agent` will then pick up their last request.
    static func platformNoticeUsageLimitMemberResume(agent: String) -> String {
        L10n.tr("Leveragers", "platform_notice_usage_limit_member_resume", agent)
    }
    
    /// The limit resets at `time`.
    static func platformNoticeUsageLimitMemberTime(time: String) -> String {
        L10n.tr("Leveragers", "platform_notice_usage_limit_member_time", time)
    }
    
    /// `agent` will then pick up your last request.
    static func platformNoticeUsageLimitResume(agent: String) -> String {
        L10n.tr("Leveragers", "platform_notice_usage_limit_resume", agent)
    }
    
    /// It resets at `time`.
    static func platformNoticeUsageLimitTime(time: String) -> String {
        L10n.tr("Leveragers", "platform_notice_usage_limit_time", time)
    }
    
    /// `agent` can reply to you again
    static func platformNoticeUsageRestored(agent: String) -> String {
        L10n.tr("Leveragers", "platform_notice_usage_restored", agent)
    }
    
    /// Your usage limit has reset.
    static var platformNoticeUsageRestoredDetail: String {
        L10n.tr("Leveragers", "platform_notice_usage_restored_detail")
    }
    
    /// `agent` can reply to `name` again
    static func platformNoticeUsageRestoredMember(agent: String, name: String) -> String {
        L10n.tr("Leveragers", "platform_notice_usage_restored_member", agent, name)
    }
    
    /// Their usage limit has reset.
    static var platformNoticeUsageRestoredMemberDetail: String {
        L10n.tr("Leveragers", "platform_notice_usage_restored_member_detail")
    }
    
    /// Your agent
    static var platformNoticeYourAgent: String {
        L10n.tr("Leveragers", "platform_notice_your_agent")
    }
}
