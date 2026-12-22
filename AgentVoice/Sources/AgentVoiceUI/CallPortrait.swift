import SwiftUI
import UIKit

/// The agent's portrait during a call, filling the frame it is given.
///
/// The call screen and the minimized pill show the same one: with a shared namespace it glides from
/// one to the other instead of vanishing here and appearing there.
struct CallPortrait: View {
    let mode: AgentOrb.Mode
    let tone: AgentOrb.Tone
    let avatar: UIImage?
    let level: CGFloat
    let diameter: CGFloat
    var namespace: Namespace.ID?
    
    var body: some View {
        GeometryReader { geometry in
            // Drawn at one size and scaled: its layers redraw on their own clock and would not
            // follow an animated diameter together.
            AgentOrb(mode: mode, tone: tone, avatar: avatar, diameter: AgentOrb.coreDiameter, level: level)
                .scaleEffect(geometry.size.width / AgentOrb.coreDiameter)
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .modifier(SharedPortrait(namespace: namespace))
        .frame(width: diameter, height: diameter)
    }
}

private struct SharedPortrait: ViewModifier {
    let namespace: Namespace.ID?
    
    func body(content: Content) -> some View {
        if let namespace {
            content.matchedGeometryEffect(id: "portrait", in: namespace)
        } else {
            content
        }
    }
}
