import SwiftUI

/// Sora, the Leveragers display font, for proper names and screen titles (the agent's name).
/// SF Pro for everything else. The app registers Sora (`ElementX/Resources/Fonts/Sora.ttf`, a
/// variable font, hence the weight modifier); without it `Font.custom` falls back to the system
/// font. `relativeTo:` keeps Dynamic Type.
enum VoiceFont {
    static func display(_ size: CGFloat, _ weight: Font.Weight = .semibold,
                        relativeTo style: Font.TextStyle) -> Font {
        Font.custom("Sora", size: size, relativeTo: style).weight(weight)
    }
}
