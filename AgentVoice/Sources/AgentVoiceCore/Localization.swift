import Foundation
import Observation

public enum AppLanguage: String, Codable, CaseIterable, Sendable {
    case fr
    case en
    case es
    
    public var label: String {
        switch self {
        case .fr: return "Français"
        case .en: return "English"
        case .es: return "Español"
        }
    }
    
    public var locale: Locale {
        switch self {
        case .fr: return Locale(identifier: "fr_FR")
        case .en: return Locale(identifier: "en_US")
        case .es: return Locale(identifier: "es_ES")
        }
    }
    
    /// The phone's language if Voice speaks it, English otherwise, like the rest of the app.
    public static var systemDefault: AppLanguage {
        for id in Locale.preferredLanguages {
            let base = id.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
            if let lang = AppLanguage(rawValue: base.lowercased()) {
                return lang
            }
        }
        return .en
    }
    
    public static var appDefault: AppLanguage {
        for id in Bundle.main.preferredLocalizations {
            let base = id.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
            if let lang = AppLanguage(rawValue: base.lowercased()) {
                return lang
            }
        }
        return systemDefault
    }
}

@Observable
public final class AppLocale: @unchecked Sendable {
    public static let shared = AppLocale()
    public var language: AppLanguage = .appDefault
    private init() { }
}

@inline(__always)
public func tr(_ fr: String, _ en: String, _ es: String) -> String {
    tr(fr, en, es, in: AppLocale.shared.language)
}

public func tr(_ fr: String, _ en: String, _ es: String, in lang: AppLanguage) -> String {
    switch lang {
    case .fr: return fr
    case .en: return en
    case .es: return es
    }
}
