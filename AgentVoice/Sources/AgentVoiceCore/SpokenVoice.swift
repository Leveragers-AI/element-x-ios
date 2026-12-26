import Foundation

/// The voice the agents speak with. The server picks the actual one, for each language.
public enum SpokenVoice: String, CaseIterable, Sendable {
    case female
    case male
}
