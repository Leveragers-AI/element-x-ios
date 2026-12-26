import ActivityKit
import Foundation
import UIKit

/// The contract between the app and the call card on the lock screen and in the Dynamic Island.
///
/// It carries only what is already derived. `CallVisualState` (in `AgentVoiceUI`) stays the one
/// source of the call's display rules; the card reads its `status` and its orb tone and computes
/// nothing, so changing a wording touches `CallVisualState` only.
public struct CallActivityAttributes: ActivityAttributes {
    /// The agent's display name (from Element). Fixed for the whole call.
    public let agentName: String
    
    /// Fallback of the portrait: the badge shows it when there is no picture.
    public let initial: String
    
    /// The agent's picture, as a small JPEG (see `encodePortrait`). In the attributes rather than
    /// in `ContentState`: it never changes during a call, and pushing it with every update would
    /// waste the payload budget. `nil` shows the initial.
    public let portrait: Data?
    
    /// Language of the card's own labels.
    public var language: CallActivityLanguage
    
    public init(agentName: String, initial: String? = nil, portrait: Data?,
                language: CallActivityLanguage = .system) {
        self.agentName = agentName
        self.initial = initial ?? VoiceBrand.initial(for: agentName)
        self.portrait = portrait
        self.language = language
    }
    
    /// What changes during the call. No elapsed time here on purpose: `Text(_:style: .timer)`
    /// animates from `startedAt` without waking the app every second.
    public struct ContentState: Codable, Hashable, Sendable {
        /// `CallVisualState.status`, word for word.
        public let status: String
        /// Whose turn it is (`CallVisualState.orbTone`). Paints the ring around the avatar.
        public let tone: Tone
        /// Muted microphone. Separate from `tone`: while the agent speaks, the ring stays its colour.
        public let micMuted: Bool
        /// Start of the conversation (the server's first `ready`, `CallModel.callStartedAt`), the
        /// same date as the call screen's and the pill's timers; the system draws the timer from it.
        /// `nil` off the line: no timer. In the state, not the attributes: the card starts with
        /// the call, before the conversation does.
        public let startedAt: Date?
        /// The call ended by itself: the card only offers to close it.
        public let isOver: Bool
        
        public init(status: String, tone: Tone, micMuted: Bool, startedAt: Date? = nil, isOver: Bool = false) {
            self.status = status
            self.tone = tone
            self.micMuted = micMuted
            self.startedAt = startedAt
            self.isOver = isOver
        }
        
        public enum Tone: String, Codable, Hashable, Sendable {
            /// The floor is mine: indigo.
            case open
            /// The floor is the agent's (it speaks, thinks, a tool runs): amber.
            case blocked
            /// No one is heard (connecting, reconnecting, lost, my microphone closed): grey.
            case dormant
        }
    }
}

// MARK: - Portrait shrunk to what the card shows

public extension CallActivityAttributes {
    /// Side of the embedded portrait in pixels: a 44 pt badge on a @3x screen. A Live Activity
    /// refuses images bigger than their display size anyway.
    static let portraitSide: CGFloat = 132
    
    /// Our own cap for the portrait. ActivityKit allows 4 KB for the whole payload and the
    /// encoding may turn the bytes into base64 (+33 %): 2 600 bytes leave room for the rest.
    static let portraitBudget = 2600
    
    /// ActivityKit's payload limit (attributes and state together).
    static let payloadLimit = 4096
    
    /// Shrinks a portrait to the badge's size and compresses it under the budget.
    ///
    /// Quality goes down first, then size: a more compressed portrait stays sharp at 44 points,
    /// a smaller one shows at once. Returns `nil` when nothing fits: a card with the initial is a
    /// good card, a card over budget is not shown at all.
    static func encodePortrait(_ image: UIImage?) -> Data? {
        guard let image, image.size.width > 0, image.size.height > 0 else { return nil }
        for side in [portraitSide, 108, 88] {
            let small = downscaled(image, to: side)
            for quality in [0.6, 0.4, 0.25, 0.15] {
                if let data = small.jpegData(compressionQuality: quality), data.count <= portraitBudget {
                    return data
                }
            }
        }
        return nil
    }
    
    /// Same, from encoded image data (PNG, JPEG, HEIC… as Element's media cache returns it).
    static func encodePortrait(data: Data?) -> Data? {
        encodePortrait(data.flatMap(UIImage.init(data:)))
    }
    
    /// Redraws the portrait in a square of `side` pixels (`scale = 1`, otherwise the renderer
    /// takes the screen's scale and the image is three times too big), filling the square: the
    /// badge clips it to a circle.
    private static func downscaled(_ image: UIImage, to side: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            let s = max(side / image.size.width, side / image.size.height)
            let w = image.size.width * s, h = image.size.height * s
            image.draw(in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
        }
    }
}
