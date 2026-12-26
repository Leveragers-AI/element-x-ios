import SwiftUI
import UIKit

/// The colours of a Leveragers Voice call, shared by the call screen, the minimized pill and the
/// Live Activity (which is why they live here: the widget extension cannot import `AgentVoiceUI`).
///
/// Two families meet here:
/// - the fork's Leveragers theme (`LeveragersTheme.swift`): cream canvas, navy ink, beige borders,
///   so the call screen reads as part of the Agents app;
/// - the call's own colours: the turquoise of the logo, and the orb's
///   two turn-taking colours, indigo (the floor is mine) and amber (the floor is the agent's).
///
/// The call screen's colours follow the light or dark appearance; the "night" ones never change.
public enum VoiceBrand {
    // MARK: Brand
    
    /// Bright turquoise of the logo. Fills only (avatars, glows); never text on light backgrounds.
    public static let turquoise = Color(voiceHex: 0x2CF8E5)
    /// Navy of the logo.
    public static let navy = Color(voiceHex: 0x0A082B)
    /// The fork's navy ink (`bgActionPrimaryRest`, `textPrimary`): actions and text.
    public static let ink = Color(voiceLight: 0x0F1627, dark: 0xF4F2EE)
    /// The fork's secondary text.
    public static let inkSecondary = Color(voiceLight: 0x6A645B, dark: 0xA9AFBD)
    /// Faint labels and timestamps.
    public static let inkFaint = Color(voiceLight: 0x867F74, dark: 0x868D9C)
    
    // MARK: Surfaces (fork theme)
    
    /// The fork's cream canvas.
    public static let canvas = Color(voiceLight: 0xFAF8F4, dark: 0x0D1220)
    /// Cards and incoming bubbles.
    public static let card = Color(voiceLight: 0xFFFFFF, dark: 0x1A2234)
    /// Slightly darker cream: pills, fields.
    public static let surfaceElevated = Color(voiceLight: 0xF1EDE6, dark: 0x222B3F)
    /// The fork's separator and border.
    public static let border = Color(voiceLight: 0xE5E0D7, dark: 0x2C364C)
    /// Our own bubbles: the pale blue of the fork's outgoing messages.
    public static let outgoingBubble = Color(voiceLight: 0xE7EDF6, dark: 0x26324A)
    public static let onOutgoing = ink
    public static let onOutgoingSecondary = inkSecondary
    
    // MARK: Orb: whose turn it is
    
    /// Indigo: the floor is mine. The halo only: no other part of the app is indigo.
    public static let orbOpen = Color(voiceHex: 0x626EFC)
    public static let orbOpenLight = Color(voiceHex: 0xCDD4FC)
    public static let orbOpenDeep = Color(voiceHex: 0x4A52C0)
    /// Amber: the floor is the agent's (it speaks, thinks, or a tool runs). Close to a warning on
    /// purpose: it reads as "something is happening".
    public static let orbAgent = Color(voiceHex: 0xF5A623)
    public static let orbAgentLight = Color(voiceHex: 0xFFD79A)
    public static let orbAgentDeep = Color(voiceHex: 0x9A5A00)
    /// Grey: no one is heard (no conversation, or the microphone is closed).
    public static let orbDormant = Color(voiceHex: 0xA8B0BC)
    public static let orbDormantLight = Color(voiceHex: 0xD3D8E0)
    public static let orbDormantDeep = Color(voiceHex: 0x6E7683)
    
    // MARK: States
    
    /// A running tool: the agent's amber, readable on the canvas.
    public static let toolAccent = Color(voiceLight: 0xC96A00, dark: 0xFFBF5C)
    /// red-600: hang up.
    public static let danger = Color(voiceHex: 0xDC2626)
    
    // MARK: Dark surfaces (Live Activity, minimized pill)
    
    /// Background of the lock-screen card and of the pill.
    public static let night = Color(voiceHex: 0x151E31)
    public static let nightTop = Color(voiceHex: 0x1F2C42)
    public static let nightBottom = Color(voiceHex: 0x121A2C)
    /// Indigo lifted for dark backgrounds: the floor is mine.
    public static let nightMine = Color(voiceHex: 0x8B93FF)
    /// Amber for dark backgrounds: the floor is the agent's.
    public static let nightAgent = Color(voiceHex: 0xF0A72E)
    /// Red for dark backgrounds: hang up. Dark enough for its white label (4.5:1).
    public static let nightAlert = Color(voiceHex: 0xC9383F)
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
    /// A colour that follows the light or dark appearance.
    init(voiceLight light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { UIColor(Color(voiceHex: $0.userInterfaceStyle == .dark ? dark : light)) })
    }
    
    /// A colour from a 0xRRGGBB integer, in sRGB.
    init(voiceHex hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}
