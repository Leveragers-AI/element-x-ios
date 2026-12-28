import ActivityKit
import Foundation
import os
import UIKit

private let log = Logger(subsystem: "com.leveragers.agentvoice", category: "live-activity")

/// Starts, updates and ends the call card. The app drives it with plain values (agent name and
/// picture, and a `ContentState` built from `CallVisualState` with the conversation's start); it knows nothing of
/// the call model, so the widget extension can link it for `endStrays()`.
@MainActor
public final class CallActivityController {
    private var activity: Activity<CallActivityAttributes>?
    
    /// The last state really pushed, for deduplication (see `update`).
    private var lastSent: CallActivityAttributes.ContentState?
    
    public init() { }
    
    // MARK: - Lifecycle
    
    /// Starts the card. Call it when the call starts: `Activity.request()` needs the app in the
    /// foreground, which is always true there.
    ///
    /// `avatar` is the agent's picture from Element, at any size: it is shrunk here to fit the
    /// payload limit (`CallActivityAttributes.encodePortrait`); `nil` or too heavy shows the initial.
    public func start(agentName: String,
                      avatar: UIImage?,
                      language: CallActivityLanguage = .system,
                      state: CallActivityAttributes.ContentState) {
        guard activity == nil else { return }
        
        // Live Activities switched off by the person: not a failure, the call goes on without a card.
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            log.info("Live Activities disabled, call without a card")
            return
        }
        
        let name = agentName.isEmpty ? "Agent" : agentName
        let attributes = CallActivityAttributes(agentName: name,
                                                portrait: CallActivityAttributes.encodePortrait(avatar),
                                                language: language)
        do {
            activity = try Activity.request(attributes: attributes, content: .init(state: state, staleDate: nil))
            lastSent = state
            log.info("card started")
        } catch {
            // Denied, too many activities…: the card is an extra, it never breaks the call.
            log.error("card not started: \(error.localizedDescription, privacy: .public)")
        }
    }
    
    /// Pushes a new state if it changed. The app calls this from an observation of the call
    /// state, which wakes up on much chattier fields (audio levels…): without the equality test
    /// it would push several identical updates per second.
    public func update(_ state: CallActivityAttributes.ContentState) {
        guard let activity, state != lastSent else { return }
        lastSent = state
        Task { await activity.update(.init(state: state, staleDate: nil)) }
    }
    
    /// Pushes a state and waits until it is taken. For gestures made from the card itself
    /// (`CallActivityActions.toggleMic`): the system redraws the card when the intent returns.
    /// No deduplication: an explicit gesture is always pushed.
    public func pushNow(_ state: CallActivityAttributes.ContentState) async {
        guard let activity else { return }
        lastSent = state
        await activity.update(.init(state: state, staleDate: nil))
    }
    
    /// Ends the card at once: a finished call leaves nothing on the lock screen.
    public func end() {
        Task { await endNow() }
    }
    
    /// The same, and waits until the card is gone: once a card's own button returns, iOS may suspend the app.
    public func endNow() async {
        guard let activity else { return }
        let language = activity.attributes.language
        self.activity = nil
        lastSent = nil
        let content = ActivityContent(state: Self.endedState(language), staleDate: nil)
        await activity.end(content, dismissalPolicy: .immediate)
        log.info("card ended")
    }
    
    private static func endedState(_ language: CallActivityLanguage) -> CallActivityAttributes.ContentState {
        .init(status: tr("Appel terminé", "Call ended", "Llamada terminada", in: language),
              tone: .dormant, micMuted: false)
    }
    
    // MARK: - Safety net
    
    /// Ends every card of this app. An app killed mid-call runs none of its exit paths and the
    /// card would stay up to twelve hours with a hang-up button that hangs up nothing. Call it at
    /// launch; `EndCallIntent` calls it when it wakes up without a call.
    public nonisolated static func endStrays() async {
        for activity in Activity<CallActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
            log.info("stray card removed")
        }
    }
}
