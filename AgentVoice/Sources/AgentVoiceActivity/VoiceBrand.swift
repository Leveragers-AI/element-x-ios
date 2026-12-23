import SwiftUI

/// The colours of a Leveragers Voice call, shared by the call screen, the minimized pill and the
/// Live Activity (which is why they live here: the widget extension cannot import `AgentVoiceUI`).
///
/// Two families meet here:
/// - the fork's Leveragers theme (`LeveragersTheme.swift`): cream canvas, navy ink, beige borders,
///   so the call screen reads as part of the Agents app;
/// - the call's own colours: the turquoise of the logo, and the orb's
///   two turn-taking colours, indigo (the floor is mine) and amber (the floor is the agent's).
public enum VoiceBrand {
    // MARK: Brand
    
    /// Bright turquoise of the logo. Fills only (avatars, glows); never text on light backgrounds.
    public static let turquoise = Color(voiceHex: 0x2CF8E5)
    /// Navy of the logo.
    public static let navy = Color(voiceHex: 0x0A082B)
    /// The fork's navy ink (`bgActionPrimaryRest`, `textPrimary`): actions and text.
    public static let ink = Color(voiceHex: 0x0F1627)
    /// The fork's secondary text.
    public static let inkSecondary = Color(voiceHex: 0x6A645B)
    /// Faint labels and timestamps.
    public static let inkFaint = Color(voiceHex: 0x867F74)
    
    // MARK: Surfaces (fork theme)
    
    /// The fork's cream canvas.
    public static let canvas = Color(voiceHex: 0xFAF8F4)
    /// Cards and incoming bubbles.
    public static let card = Color.white
    /// Slightly darker cream: pills, fields.
    public static let surfaceElevated = Color(voiceHex: 0xF1EDE6)
    /// The fork's separator and border.
    public static let border = Color(voiceHex: 0xE5E0D7)
    /// Our own bubbles (the fork's outgoing bubble is a pale blue on cream; in a call the user's
    /// words are set in navy so they stand out over the orb's light).
    public static let outgoingBubble = Color(voiceHex: 0x1C293C)
    public static let onOutgoing = Color.white
    public static let onOutgoingSecondary = Color.white.opacity(0.70)
    
    // MARK: Orb: whose turn it is
    
    /// Indigo: the floor is mine.
    public static let orbOpen = Color(voiceHex: 0x626EFC)
    public static let orbOpenLight = Color(voiceHex: 0xCDD4FC)
    public static let orbOpenDeep = Color(voiceHex: 0x4A52C0)
    /// Amber: the floor is the agent's (it speaks, thinks, or a tool runs).
    public static let orbAgent = Color(voiceHex: 0xF5A623)
    public static let orbAgentLight = Color(voiceHex: 0xFFD79A)
    public static let orbAgentDeep = Color(voiceHex: 0x9A5A00)
    /// Grey: no conversation yet, or any more.
    public static let orbDormant = Color(voiceHex: 0xA8B0BC)
    public static let orbDormantLight = Color(voiceHex: 0xD3D8E0)
    public static let orbDormantDeep = Color(voiceHex: 0x6E7683)
    
    // MARK: States
    
    /// amber-600: a running tool, text on light backgrounds.
    public static let toolAccent = Color(voiceHex: 0xD97706)
    /// emerald-600: a finished tool.
    public static let success = Color(voiceHex: 0x059669)
    /// red-600: muted microphone and hang up, on light backgrounds.
    public static let danger = Color(voiceHex: 0xDC2626)
    
    // MARK: Dark surfaces (Live Activity, minimized pill)
    
    /// Background of the lock-screen card and of the pill.
    public static let night = Color(voiceHex: 0x151E31)
    public static let nightTop = Color(voiceHex: 0x1F2C42)
    public static let nightBottom = Color(voiceHex: 0x121A2C)
    /// Indigo lifted for dark backgrounds: the floor is mine.
    public static let nightMine = Color(voiceHex: 0x8B93FF)
    /// Amber lifted for dark backgrounds: the floor is the agent's.
    public static let nightAgent = Color(voiceHex: 0xF0A72E)
    /// Red for dark backgrounds: muted microphone and hang up.
    public static let nightAlert = Color(voiceHex: 0xDB4E54)
    public static let nightDormant = Color.white.opacity(0.42)
    /// Glass fill of secondary controls on dark backgrounds.
    public static let nightControl = Color.white.opacity(0.11)
    /// Core of the avatar badge, darker than the card so the ring detaches it.
    public static let nightBadgeCore = Color(voiceHex: 0x0C1220)
    
    /// The initial shown when an agent has no picture.
    public static func initial(for name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "A" : String(trimmed.prefix(1)).uppercased()
    }
}

public extension Color {
    /// A colour from a 0xRRGGBB integer, in sRGB.
    init(voiceHex hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}
