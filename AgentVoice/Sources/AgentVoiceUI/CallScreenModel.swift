import AgentVoiceCore
import Foundation
import Observation
import UIKit

/// What the call screen and the pill read from a call, and the gestures they send back.
///
/// `CallModel` conforms; the debug gallery uses a fake with settable fields, so every state can be
/// rendered without a server (`CallModel`'s state is read-only from outside, as it should be).
@MainActor
protocol CallScreenModel: AnyObject, Observable {
    var messages: [CallModel.ChatMessage] { get }
    var visualInput: CallModel.VisualInput { get }
    var isConnected: Bool { get }
    var micMuted: Bool { get }
    var listening: Bool { get }
    var introWaiting: Bool { get }
    var pushToTalk: Bool { get }
    var assistantSpeaking: Bool { get }
    var acceptsSpeech: Bool { get }
    var micLevel: Float { get }
    var outputLevel: Float { get }
    var downloadingFilePath: String? { get }
    var previewURL: URL? { get set }
    var downloadError: String? { get set }
    
    func toggleMicMuted()
    func redial()
    func startListening()
    func pttBegin()
    func pttEnd()
    func openAttachment(_ message: CallModel.ChatMessage)
}

extension CallModel: CallScreenModel { }

/// The microphone permission is only given back in the Settings app. Not through SwiftUI's
/// `openURL`: Element replaces it to route Matrix links.
@MainActor
func openAppSettings() {
    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
    UIApplication.shared.open(url)
}

extension CallScreenModel {
    var visual: CallVisualState {
        CallVisualState(visualInput)
    }
    
    /// The orb's loudness: whoever has the floor. The agent's voice while it answers; otherwise
    /// mine, but only when it is really heard (`acceptsSpeech`): the aura must not promise
    /// "I hear you" while a tool runs or before the session is ready.
    var speakerLevel: CGFloat {
        if assistantSpeaking {
            return CGFloat(outputLevel)
        }
        if !acceptsSpeech {
            return 0
        }
        return CGFloat(micLevel)
    }
}
