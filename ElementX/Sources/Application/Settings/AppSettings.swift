//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

#if IS_MAIN_APP
import EmbeddedElementCall
#endif

import Combine
import Foundation
import Macros
import SwiftUI

nonisolated enum AppBuildType {
    case debug
    case nightly
    case release
    
    static var current: AppBuildType {
        #if DEBUG
        return .debug
        #else
        if InfoPlistReader.main.isNightlyBuild {
            .nightly
        } else {
            .release
        }
        #endif
    }
}

/// Store Element specific app settings.
///
/// State is persisted in `UserDefaults`, which is thread-safe per Apple's documentation, hence `@unchecked`.
final nonisolated class AppSettings: @unchecked Sendable {
    static let suiteName: String = InfoPlistReader.main.appGroupIdentifier
    
    /// UserDefaults to be used on reads and writes.
    private let store: UserDefaultsProtocol
    
    static var appBuildType: AppBuildType {
        AppBuildType.current
    }
    
    func resetAllSettings() {
        MXLog.warning("Resetting the AppSettings.")
        store.reset()
    }
    
    // MARK: - Hooks
    
    // swiftlint:disable:next function_parameter_count
    func override(accountProviders: [AccountProvider],
                  allowOtherAccountProviders: Bool,
                  hideBrandChrome: Bool,
                  pushGatewayBaseURL: URL,
                  oAuthRedirectURL: URL,
                  oAuthClientURIPath: String?,
                  websiteURL: URL,
                  logoURL: URL,
                  copyrightURL: URL,
                  acceptableUseURL: URL,
                  privacyURL: URL,
                  encryptionURL: URL,
                  deviceVerificationURL: URL,
                  chatBackupDetailsURL: URL,
                  identityPinningViolationDetailsURL: URL,
                  historySharingDetailsURL: URL,
                  elementWebHosts: [String],
                  accountProvisioningHost: String,
                  defaultPermalinkType: PermalinkType,
                  bugReportApplicationID: String,
                  analyticsTermsURL: URL?,
                  bundledMapTilerConfiguration: MapTilerConfiguration) {
        self.accountProviders = accountProviders
        self.allowOtherAccountProviders = allowOtherAccountProviders
        self.hideBrandChrome = hideBrandChrome
        self.pushGatewayBaseURL = pushGatewayBaseURL
        self.oAuthRedirectURL = oAuthRedirectURL
        self.oAuthClientURIPath = oAuthClientURIPath
        self.websiteURL = websiteURL
        self.logoURL = logoURL
        self.copyrightURL = copyrightURL
        self.acceptableUseURL = acceptableUseURL
        self.privacyURL = privacyURL
        self.encryptionURL = encryptionURL
        self.deviceVerificationURL = deviceVerificationURL
        self.chatBackupDetailsURL = chatBackupDetailsURL
        self.identityPinningViolationDetailsURL = identityPinningViolationDetailsURL
        self.historySharingDetailsURL = historySharingDetailsURL
        self.elementWebHosts = elementWebHosts
        self.accountProvisioningHost = accountProvisioningHost
        self.defaultPermalinkType = defaultPermalinkType
        self.bugReportApplicationID = bugReportApplicationID
        self.analyticsTermsURL = analyticsTermsURL
        self.bundledMapTilerConfiguration = bundledMapTilerConfiguration
    }
    
    // MARK: - Application
    
    /// The last known version of the app that was launched on this device, which is
    /// used to detect when migrations should be run. When `nil` the app may have been
    /// deleted between runs so should clear data in the shared container and keychain.
    @UserPreference
    var lastVersionLaunched: String?
    
    /// Whether a user session has ever been set up on this device. Deliberately not cleared on
    /// logout: it stops the Classic app migration prompt from reappearing when an Element X
    /// user is signed out unexpectedly (invalidated token, corrupted storage, etc).
    @UserPreference(defaultValue: false)
    var hasSignedInBefore: Bool
    
    /// Defaults to `true` for new users, and we use a migration to set it to `false` for existing users.
    @UserPreference(defaultValue: true)
    var hasSeenNewSoundBanner: Bool
    
    /// Defaults to `true` so new users never see it. Developer options arms it for now, an upgrade migration will at launch.
    @UserPreference(defaultValue: true)
    var hasSeenMultiAccountAnnouncement: Bool
    
    /// Whether the banner explaining how to swipe the avatar to switch accounts has been dismissed.
    @UserPreference(defaultValue: false)
    var hasSeenMultiAccountGestureBanner: Bool
    
    /// Whether Settings lists the other accounts, rather than only showing their avatars.
    @UserPreference(defaultValue: true)
    var hasExpandedAccountPicker: Bool
    
    /// The initial set of account providers shown to the user in the authentication flow.
    ///
    /// Account provider is the friendly term for the server name. It should not contain an `https` prefix and should
    /// match the last part of the user ID. For example `example.com` and not `https://matrix.example.com`.
    /// Leveragers: our pro server. The app signs in to the chat server the front door names for the email typed on the
    /// start screen (`leveragersFrontDoorURL`, `signsInWithEmail`), only one under `.leveragers.com`
    /// (`FrontDoorService.isAllowedServerName`), and never offers to pick or type a server.
    private(set) var accountProviders: [AccountProvider] = [.managed(serverName: "chat.leveragers.com", baseURL: "https://chat.leveragers.com")]
    /// Whether or not the user is allowed to manually enter their own account provider or must select from one of `defaultAccountProviders`.
    private(set) var allowOtherAccountProviders = false
    /// Whether the components surrounding the app brand/logo should be hidden or not
    private(set) var hideBrandChrome = true
    /// Leveragers: the home screen is a single chats list, without tabs, filters, search or space filters.
    let hasSimplifiedHomeScreen = true
    /// Leveragers: the settings hide the user status, location sharing, Labs, the developer options, the appearance
    /// and the media upload quality, and the message menu hides "View source".
    let hasSimplifiedSettings = true
    /// Leveragers: nobody was given a recovery key, so the app only mentions it to sign in with it: no banner on the home
    /// screen, no Encryption row in the settings, and a plain confirmation to sign out.
    private(set) var hidesRecoveryKey = true
    /// Leveragers: new rooms go in the first space by default and open to its members, without the access and address options.
    private(set) var hasSimplifiedRoomCreation = true
    /// Leveragers: the start screen asks for an email address, then signs in to the chat server the front door names for it.
    /// An input without "@" is a username on the pro server.
    private(set) var signsInWithEmail = true
    /// Leveragers: the last email address or username used to sign in on this device, to pre-fill the start screen.
    @UserPreference
    var lastSignInEmail: String?
    /// Leveragers: whether users can block other users or report rooms and messages. Our agents and colleagues
    /// share one organisation, so the blocking and reporting entry points are hidden.
    static let allowsBlockingAndReporting = false
    /// Leveragers: whether a message can be pinned. Hidden, as on Element Web: a message that is already pinned
    /// can still be unpinned, and its banner and list stay.
    static let allowsPinningMessages = false
    /// Leveragers: whether a private chat offers to invite people, which starts a new room with its recipient.
    /// Hidden for now: we don't want to encourage rooms built around an agent's private chat.
    static let allowsInvitingToNewRoomFromDirectMessages = false
    /// Leveragers: whether rooms and spaces offer to share their link. Our rooms are only reached from the apps.
    static let allowsSharingRooms = false
    /// Leveragers: whether screens offer "Learn more" links to Element's help pages (encryption, verification, backup,
    /// history sharing). Hidden: the sentences end without them.
    static let showsElementHelpLinks = false
    /// Leveragers: whether a joined space opens its first room instead of its page, as on Element Web.
    /// The page stays for a space with no room.
    static let opensFirstRoomOfSpaces = true
    /// Leveragers: whether a wide screen (iPad, Mac) opens a room beside the room list at launch, as on Element Web:
    /// the last room visited on this device, otherwise the first room of the space shown. Off: the empty screen, as in Element X.
    static let opensRoomOnLaunch = true
    /// Leveragers: the typing notice is a bubble with the avatars of the people typing and Element Web's dots, without names.
    static let showsTypingBubble = true
    /// Leveragers: links in messages are underlined, and blue in our own bubbles, as on Element Web.
    static let underlinesMessageLinks = true
    /// Leveragers: a tap on inline code in a message copies it, as on Element Web (a password, an identifier…).
    static let copiesInlineCodeOnTap = true
    /// Leveragers: the reset identity of a room member is accepted without the banner above the composer, as on Element Web.
    /// A member the user had verified still shows the critical banner.
    static let acceptsIdentityResets = true
    /// Leveragers: whether the user can reset their own identity ("Can't confirm?", "Forgot recovery key?"), as on Element Web.
    /// Hidden: without another device or the recovery key, the Leveragers team helps confirm the device.
    static let offersIdentityReset = false
    /// Leveragers: notices (`m.notice`, the agents' system messages) look like on Element Web, without Element's "i" icon:
    /// a short one is small grey text without a bubble, a formatted one sits on a white card.
    static let hasWebNoticeStyle = true
    /// Leveragers: a file is a card as on Element Web: a sheet whose coloured band names its type (PDF, MD, CSV…)
    /// beside its name and size, on the canvas colour with a fine border instead of a bubble. Audio files keep Element's look.
    static let hasWebFileCard = true
    /// Leveragers: whether the app opens extra windows on iPad and Mac: a room in its own window (double tap on a room,
    /// "Open in new window" in its menu), and on Mac the settings. Off: everything stays in the main window, the only one
    /// the app lock and the update check cover.
    static let allowsSecondaryWindows = false
    /// Leveragers: on iPad, a file opens beside the conversation as on Element Web's document mode, the room list hidden,
    /// rather than over it. Images, videos and audio, and narrow screens, keep the full-screen preview.
    static let hasDocumentMode = true
    /// Leveragers: whether some reactions (🎉, hearts, weather…) play a particle effect over the timeline. Element X 26.12
    /// plays them for everyone (its flag was off in App Store builds): kept off, as before. True: Element X's behaviour.
    static let playsReactionEffects = false
    /// Leveragers: whether the media upload preview offers to draw on a picture (pencil next to crop). Element X 26.12
    /// offers it to everyone (its flag was off): kept off, as before. True: Element X's behaviour.
    static let allowsDrawingOnMedia = false
    /// Leveragers: the P-256 public key (uncompressed point, base64url) that a copy of every new recovery key is sealed to,
    /// whose private half only Leveragers holds. Empty: no copy and no silent recovery setup, as in Element X.
    static let leveragersRecoveryKeyRecipient = "BC7DZZ8JpxHe0k_JRmWaGxZJPkDCnVcjen_bMnyRP6gEkl2KoD0TtIQ9K2c3SGQaEyqv2AckbzKLSI7j2Z0PL9c"
    /// Leveragers: the space last picked from the home screen title menu.
    @UserPreference
    var homeScreenSpaceID: String?
    
    /// The task identifier used for background app refresh. Also used in main target's the Info.plist
    let backgroundAppRefreshTaskIdentifier = "io.element.elementx.background.refresh"
    /// The task identifier used for the search index backfill. Also used in main target's the Info.plist
    let searchBackfillTaskIdentifier = "io.element.elementx.background.search-backfill"
    
    /// A URL where users can go read more about the app.
    /// Leveragers: `websiteURL` is also the OAuth `client_uri`; the logo, terms, privacy and redirect URLs
    /// sent at client registration must share its host or be a subdomain of it (Tuwunel rule).
    private(set) var websiteURL: URL = "https://leveragers.com"
    /// A URL that contains the app's logo that may be used when showing content in a web view.
    private(set) var logoURL: URL = "https://agents.leveragers.com/vector-icons/1024.png"
    /// A URL that contains that app's copyright notice.
    /// Leveragers: the public source of this modified build (AGPL-3.0).
    private(set) var copyrightURL: URL = "https://github.com/Leveragers-AI/element-x-ios/tree/leveragers"
    /// A URL that contains the app's Terms of use.
    /// Leveragers: the content moderation policy of www.leveragers.com (footer, "Légal").
    private(set) var acceptableUseURL: URL = "https://www.leveragers.com/legal/politique-de-moderation-du-contenu"
    /// A URL that contains the app's Privacy Policy.
    private(set) var privacyURL: URL = "https://www.leveragers.com/legal/politique-de-confidentialite"
    /// A URL where users can go read more about encryption in general.
    private(set) var encryptionURL: URL = "https://element.io/help#encryption"
    /// A URL where users can go read more about device verification..
    private(set) var deviceVerificationURL: URL = "https://element.io/help#encryption-device-verification"
    /// A URL where users can go read more about the chat backup.
    private(set) var chatBackupDetailsURL: URL = "https://element.io/help#encryption5"
    /// A URL where users can go read more about identity pinning violations
    private(set) var identityPinningViolationDetailsURL: URL = "https://element.io/help#encryption18"
    /// A URL describing how history sharing works
    private(set) var historySharingDetailsURL: URL = "https://element.io/en/help#e2ee-history-sharing"
    
    /// Any domains that Element web may be hosted on - used for handling links.
    private(set) var elementWebHosts = ["agents.leveragers.com"]
    /// The domain that account provisioning links will be hosted on - used for handling the links.
    private(set) var accountProvisioningHost = "agents.leveragers.com"
    /// Leveragers: the front door, a public storage bucket that names the chat server of an email address before sign-in
    /// (`d/<domain>.json`, `t/<Microsoft tenant ID>.json`) and holds the app update thresholds (`app/agents.json`).
    private(set) var leveragersFrontDoorURL: URL = "https://login.leveragers.com"
    /// The App Store URL for Element Pro, shown to the user when a homeserver requires that app.
    /// **Note:** This property isn't overridable as it in unexpected for forks to come across the error (or to even have a "Pro" app).
    let elementProAppStoreURL: URL = "https://apps.apple.com/app/element-pro-for-work/id6502951615"
    
    @UserPreference(defaultValue: AppAppearance.system)
    var appAppearance: AppAppearance
    
    /// Tracks previous servers the user connected to for autocompletion purposes. Entries are made lowercase on write.
    @UserPreference(key: "previousServers", defaultValue: [])
    var previousServers: [String]
    
    var defaultAccountProvider: AccountProvider {
        if allowOtherAccountProviders {
            previousServers.first.map { .generic($0) } ?? accountProviders[0]
        } else {
            accountProviders[0]
        }
    }
    
    /// The type of permalinks the app generates, both internally and externally.
    ///
    /// Can be overridden by the ``permalinkType`` feature flag.
    private(set) var defaultPermalinkType = PermalinkType.matrixTo
    
    // MARK: - Security
    
    /// The app must be locked with a PIN code as part of the authentication flow.
    let appLockIsMandatory = false
    /// The amount of time the app can remain in the background for without requesting the PIN/TouchID/FaceID.
    let appLockGracePeriod: TimeInterval = 0
    /// Any codes that the user isn't allowed to use for their PIN.
    let appLockPINCodeBlockList = ["0000", "1234"]
    /// The number of attempts the user has made to unlock the app with a PIN code (resets when unlocked).
    @UserPreference(defaultValue: 0)
    var appLockNumberOfPINAttempts: Int
    
    // MARK: - Authentication
    
    /// Any pre-defined static client registrations for OAuth issuers.
    let oAuthStaticRegistrations: [URL: String] = ["https://id.thirdroom.io/realms/thirdroom": "elementx"]
    /// The redirect URL used for OAuth. For the normal case we don't actually need the bundle ID as the web authentication session handles the redirect internally.
    /// However in the case where MAS sends the user to an external app, we need to make sure that the system will open the correct variant of the app (e.g. Nightly).
    /// Leveragers: agents.leveragers.com is in the chat server's redirect allowlist and serves the
    /// apple-app-site-association file that lists this app.
    private(set) nonisolated(unsafe) var oAuthRedirectURL: URL! = URL(string: "https://agents.leveragers.com/oauth/ios/\(InfoPlistReader.main.bundleIdentifier)")
    /// A path that is appended to `websiteURL` to form the OAuth `clientURI`. MAS uses `clientURI` as the identifier for a specific app, allowing us to
    /// distinguish the various clients we have for Android, iOS and Web from each other.
    /// Intentionally a distinct property so it can be easily overridden without having to manipulate the website URL.
    private(set) var oAuthClientURIPath: String?
    
    var oAuthConfiguration: OAuthConfiguration {
        OAuthConfiguration(clientName: InfoPlistReader.main.bundleDisplayName,
                           redirectURI: oAuthRedirectURL,
                           clientURI: oAuthClientURIPath.map { websiteURL.appending(path: $0) } ?? websiteURL,
                           logoURI: logoURL,
                           tosURI: acceptableUseURL,
                           policyURI: privacyURL,
                           staticRegistrations: oAuthStaticRegistrations.mapKeys { $0.absoluteString })
    }
    
    /// Whether or not the Create Account button is shown on the start screen.
    ///
    /// **Note:** Setting this to false doesn't prevent someone from creating an account when the selected homeserver's MAS allows registration.
    let showCreateAccountButton = true
    
    /// The maximum number of simultaneous user sessions that the app allows.
    let multiAccountUserSessionLimit = 5
    
    // MARK: - Notifications
    
    var pusherAppID: String {
        #if DEBUG
        InfoPlistReader.main.baseBundleIdentifier + ".ios.dev"
        #else
        InfoPlistReader.main.baseBundleIdentifier + ".ios.prod"
        #endif
    }
    
    /// Leveragers: our own push gateway will live on the chat server (not deployed yet: no push for now).
    private(set) var pushGatewayBaseURL: URL = "https://chat.leveragers.com"
    var pushGatewayNotifyEndpoint: URL {
        pushGatewayBaseURL.appending(path: "_matrix/push/v1/notify")
    }
    
    @UserPreference(defaultValue: false)
    var hasRunNotificationPermissionsOnboarding: Bool
    
    /// The device's last boot time as recorded by the NSE.
    @UserPreference
    var lastNotificationBootTime: TimeInterval?
    
    /// The app icon badge value the app last computed from the SDK's unread notification counts.
    @UserPreference(defaultValue: 0)
    var lastKnownBadgeCount: Int
    
    // MARK: - Logging
    
    @UserPreference(defaultValue: LogLevel.info)
    var logLevel: LogLevel
    
    @UserPreference(defaultValue: Set<TraceLogPack>())
    var traceLogPacks: Set<TraceLogPack>
    
    // MARK: - Bug report
    
    let bundledBugReportRageshakeConfiguration: RageshakeConfiguration = Secrets.rageshakeURL.map { .url(URL(string: $0)!) } ?? .disabled // swiftlint:disable:this force_unwrapping
    let bugReportSentryURL: URL? = Secrets.sentryDSN.map { URL(string: $0)! } // swiftlint:disable:this force_unwrapping
    let bugReportSentryRustURL: URL? = Secrets.sentryRustDSN.map { URL(string: $0)! } // swiftlint:disable:this force_unwrapping
    /// The name allocated by the bug report server
    private(set) var bugReportApplicationID = "agents-leveragers-ios"
    
    // MARK: - Analytics
    
    /// The configuration to use for analytics. Set to `nil` to disable analytics.
    let analyticsConfiguration: AnalyticsConfiguration? = AppSettings.makeAnalyticsConfiguration()
    /// The URL to open with more information about analytics terms. When this is `nil` the "Learn more" link will be hidden.
    private(set) var analyticsTermsURL: URL?
    /// Whether or not there the app is able ask for user consent to enable analytics or sentry reporting.
    var canPromptForAnalytics: Bool {
        analyticsConfiguration != nil || bugReportSentryURL != nil
    }
    
    private static func makeAnalyticsConfiguration() -> AnalyticsConfiguration? {
        guard let host = Secrets.postHogHost, let apiKey = Secrets.postHogAPIKey else { return nil }
        return AnalyticsConfiguration(host: host, apiKey: apiKey)
    }
    
    /// Whether the user has opted in to send analytics.
    ///
    /// **Note:** Opt-in is app-wide, not per-session.
    @UserPreference(defaultValue: AnalyticsConsentState.unknown)
    var analyticsConsentState: AnalyticsConsentState
    
    // MARK: - Live Location
    
    @UserPreference(defaultValue: 10)
    var liveLocationMinimumDistanceUpdate: Int
    
    @UserPreference(defaultValue: false)
    var liveLocationDisclaimerDisplayed: Bool
    
    @UserPreference(defaultValue: false)
    var hasRequestedLocationAlwaysLocationAuthorization: Bool
    
    // MARK: - Room Screen
    
    @UserPreference(defaultValue: AppBuildType.current == .debug)
    var viewSourceEnabled: Bool
    
    @UserPreference(defaultValue: true)
    var optimizeMediaUploads: Bool
    
    @UserPreference(defaultValue: AudioPlaybackSpeed.default)
    var voiceMessagePlaybackSpeed: AudioPlaybackSpeed
    
    @UserPreference(defaultValue: [FrequentlyUsedEmoji]())
    var frequentlyUsedSystemEmojis: [FrequentlyUsedEmoji]
    
    /// Whether or not to show a warning on the media caption composer so the user knows
    /// that captions might not be visible to users who are using other Matrix clients.
    /// Leveragers: off, our web and mobile apps both show captions.
    let shouldShowMediaCaptionWarning = false
    
    // MARK: - Element Call
    
    #if IS_MAIN_APP
    // swiftlint:disable:next force_unwrapping
    let elementCallBaseURL: URL = EmbeddedElementCall.appURL!
    #endif
    
    // These are publicly availble on https://call.element.io so we don't neeed to treat them as secrets
    let elementCallPosthogAPIHost = "https://posthog-element-call.element.io"
    let elementCallPosthogAPIKey = "phc_rXGHx9vDmyEvyRxPziYtdVIv0ahEv8A9uLWFcCi1WcU"
    let elementCallPosthogSentryDSN = "https://3bd2f95ba5554d4497da7153b552ffb5@sentry.tools.element.io/41"
    
    @UserPreference
    var elementCallBaseURLOverride: URL?
    
    // MARK: - Users
    
    /// Whether to hide the display name and avatar of ignored users as these may contain objectionable content.
    let hideIgnoredUserProfiles = true
    
    // MARK: - Maps
    
    /// The locally-bundled MapTiler configuration.
    private(set) var bundledMapTilerConfiguration = MapTilerConfiguration(baseURL: "https://api.maptiler.com/maps",
                                                                          apiKey: Secrets.mapLibreAPIKey,
                                                                          lightStyleID: "9bc819c8-e627-474a-a348-ec144fe3d810",
                                                                          darkStyleID: "dea61faf-292b-4774-9660-58fcef89a7f3")
    
    // MARK: - Feature Flags
    
    @UserPreference(defaultValue: AppBuildType.current != .release)
    var developerOptionsEnabled: Bool
    
    @UserPreference(defaultValue: false)
    var fuzzyRoomListSearchEnabled: Bool
    
    @UserPreference(defaultValue: false)
    var lowPriorityFilterEnabled: Bool
    
    @UserPreference(defaultValue: false)
    var mentionsFilterEnabled: Bool
    
    /// Puts the invites filter first while there are invites and hides it when there are none.
    @UserPreference(defaultValue: false)
    var prominentInvitesFilterEnabled: Bool
    
    /// Configuration to enable only signed device isolation mode for  crypto. In this mode only devices signed by their owner will be considered in e2ee rooms.
    @UserPreference(defaultValue: false)
    var enableOnlySignedDeviceIsolationMode: Bool
    
    @UserPreference(defaultValue: false)
    var knockingEnabled: Bool
    
    @UserPreference(defaultValue: false)
    var threadsEnabled: Bool
    
    @UserPreference(key: "globalSearchEnabledV2", defaultValue: true)
    var globalSearchEnabled: Bool
    
    @UserPreference(defaultValue: false)
    var focusEventOnNotificationTap: Bool
    
    /// Link previews in unencrypted rooms, which always come from the homeserver.
    @UserPreference(defaultValue: false)
    var unencryptedRoomsLinkPreviewsEnabled: Bool
    
    @UserPreference(defaultValue: LinkPreviewMode.off)
    var encryptedRoomsLinkPreviewsMode: LinkPreviewMode
    
    /// Enables *sending* gallery messages (multiple media in a single message).
    /// Received galleries are always rendered regardless of this flag.
    @UserPreference(defaultValue: false)
    var galleryEnabled: Bool
    
    @UserPreference(defaultValue: AppBuildType.current != .release)
    var jumpToReadMarkerEnabled: Bool
    
    @UserPreference(defaultValue: false)
    var linkNewDeviceEnabled: Bool
    
    @UserPreference(key: "clientPausingAndResumingEnabledV2", defaultValue: false, volatile: true)
    var clientPausingAndResumingEnabled: Bool
    
    @UserPreference(defaultValue: false)
    var hideQuietNotificationAlerts: Bool
    
    /// Runs calls through the native matrix-rust-rtc stack instead of the Element Call web view.
    @UserPreference(defaultValue: false)
    var nativeCallEnabled: Bool
    
    @UserPreference(defaultValue: false)
    var multiAccountEnabled: Bool
    
    /// Lets it snow on top of the whole app.
    @UserPreference(defaultValue: false)
    var snowEnabled: Bool
    
    /// A feature flag that overrides ``defaultPermalinkType`` when set.
    @UserPreference
    var permalinkType: PermalinkType?
    
    init(store: UserDefaultsProtocol) {
        self.store = store
    }
    
    func userSettings(for userID: String) -> UserSettings {
        UserSettings(appSettings: self, accountSettings: .init(userID: userID,
                                                               store: store,
                                                               bundledMapTilerConfiguration: bundledMapTilerConfiguration,
                                                               bundledBugReportRageshakeConfiguration: bundledBugReportRageshakeConfiguration))
    }
    
    /// Carries the old link previews toggle over to the per room type settings.
    func migrateLinkPreviewsSetting() {
        let linkPreviewsEnabled: Bool? = store["linkPreviewsEnabled"]
        guard linkPreviewsEnabled == true else { return }
        
        // The old toggle used Apple everywhere, unencrypted rooms now only use the homeserver.
        unencryptedRoomsLinkPreviewsEnabled = true
        encryptedRoomsLinkPreviewsMode = .apple
    }
    
    static func volatile() -> AppSettings {
        AppSettings(store: VolatileUserDefaults())
    }
    
    /// Restores Element's room creation, start screen and recovery key mentions, for the tests written against them.
    func disableLeveragersFlows() {
        hasSimplifiedRoomCreation = false
        signsInWithEmail = false
        hidesRecoveryKey = false
    }
}
