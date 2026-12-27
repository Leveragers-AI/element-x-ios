import Foundation

/// The language of the call card's own labels ("Micro", "Raccrocher").
///
/// The widget extension runs in another process and cannot read the app's language, so the app
/// passes it in the activity's attributes when the call starts. The status line arrives already
/// translated by the app (`CallVisualState.status`); the card only translates what it writes.
///
/// Same three languages as `AgentVoiceCore`'s `AppLanguage`; the app maps one to the other by
/// raw value. A separate type because this target must not depend on `AgentVoiceCore`.
public enum CallActivityLanguage: String, Codable, Hashable, Sendable, CaseIterable {
    case fr, en, es
    
    /// The phone's language if the app speaks it, English otherwise.
    public static var system: CallActivityLanguage {
        for id in Locale.preferredLanguages {
            let base = id.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
            if let language = CallActivityLanguage(rawValue: base.lowercased()) {
                return language
            }
        }
        return .en
    }
}

/// The Voice code's `tr(fr, en, es)` helper, local copy for this target (it cannot import
/// `AgentVoiceCore`). All three languages are mandatory.
func tr(_ fr: String, _ en: String, _ es: String, in language: CallActivityLanguage) -> String {
    switch language {
    case .fr: return fr
    case .en: return en
    case .es: return es
    }
}
