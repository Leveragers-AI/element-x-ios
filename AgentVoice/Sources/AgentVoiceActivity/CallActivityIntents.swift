import AppIntents

/// What the lock-screen card may do to the call, and nothing else.
///
/// The widget needs the intents' types to build `Button(intent:)`; the app runs them
/// (`LiveActivityIntent` runs in the app's process). The intents cannot name the call model,
/// which the extension does not link, so they reach the call through this registry: the app sets
/// the two closures at launch.
@MainActor
public final class CallActivityActions {
    public static let shared = CallActivityActions()
    
    /// Hangs up the open call by the same path as the call screen's button, and returns once the card is gone.
    public var hangUp: (@MainActor () async -> Void)?
    
    /// Toggles the microphone from the card, and returns only once the card shows the new state
    /// (`CallActivityController.pushNow`): the system redraws the card when the intent returns,
    /// so an update pushed later in the background would redraw the previous state.
    public var toggleMic: (@MainActor () async -> Void)?
    
    /// Window during which a second tap on the card's microphone is ignored. The card takes a
    /// moment to redraw; someone who thinks the tap was lost taps again and undid their own mute.
    public static let toggleGrace: Duration = .milliseconds(900)
    
    private var lastToggle: ContinuousClock.Instant?
    
    private init() { }
    
    func performHangUp() async {
        // No handler: the intent woke the app from cold and there is no call, but a stray card
        // may still show. Remove it, otherwise the button visibly does nothing.
        guard let hangUp else {
            await CallActivityController.endStrays()
            return
        }
        await hangUp()
    }
    
    func performToggleMic() async {
        // Cold start: there is no microphone to toggle. Touch nothing, especially not the card:
        // removing it would take away the hang-up button.
        guard let toggleMic else { return }
        let now = ContinuousClock.now
        if let lastToggle, now - lastToggle < Self.toggleGrace {
            return
        }
        lastToggle = now
        await toggleMic()
    }
}

/// Hang up from the lock screen or the Dynamic Island.
public struct EndCallIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Raccrocher"
    public static let description = IntentDescription("Termine l'appel en cours avec votre agent.")
    /// Without this line the button is useless: by default iOS wants the device unlocked.
    public static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    /// Opening the app would require unlocking, the very gesture the button avoids.
    public static let openAppWhenRun = false
    /// The card's buttons only: hanging up a call from the Shortcuts app or Spotlight makes no sense.
    public static let isDiscoverable = false
    
    public init() { }
    
    @MainActor
    public func perform() async throws -> some IntentResult {
        await CallActivityActions.shared.performHangUp()
        return .result()
    }
}

/// Mute or unmute the microphone from the lock screen or the Dynamic Island.
public struct ToggleMicIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Couper le micro"
    public static let description = IntentDescription("Coupe ou rouvre votre micro pendant l'appel.")
    public static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    public static let openAppWhenRun = false
    public static let isDiscoverable = false
    
    public init() { }
    
    @MainActor
    public func perform() async throws -> some IntentResult {
        await CallActivityActions.shared.performToggleMic()
        return .result()
    }
}

/// Registers this target's App Intents with the app and the widget extension, which list it in
/// their own `AppIntentsPackage.includedPackages`.
public struct AgentVoiceActivityIntents: AppIntentsPackage { }
