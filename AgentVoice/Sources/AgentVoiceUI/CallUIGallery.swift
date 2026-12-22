#if DEBUG
import AgentVoiceActivity
import AgentVoiceCore
import Observation
import SwiftUI

/// The call's states, rendered without a server: the call screen, the minimized pill and the Live
/// Activity, from fake data. Debug builds only, for inspection and screenshots.
///
/// It renders the real views (`CallScreen`, the pill, `CallActivityCard`) fed by a fake call; the
/// texts come from `CallVisualState` like in a real call, nothing is copied here. Notes are in
/// French and not translated: they never leave a developer's phone.
public struct CallUIGallery: View {
    public enum Surface: String, CaseIterable, Identifiable, Sendable {
        case call, pill, liveActivity
        public var id: String {
            rawValue
        }
        
        var title: String {
            switch self {
            case .call: return "Appel"
            case .pill: return "Réduit"
            case .liveActivity: return "Carte"
            }
        }
    }
    
    private let agentName: String
    private let agentAvatar: UIImage?
    @State private var surface: Surface
    @State private var index = 0
    @State private var showsPortrait = true
    @State private var model = PreviewCallModel()
    @Environment(\.dismiss) private var dismiss
    
    /// - Parameters:
    ///   - agentName: the name shown in every state.
    ///   - agentAvatar: a picture to show (e.g. a room's avatar); `nil` shows the cloudy orb.
    public init(agentName: String = "Atlas", agentAvatar: UIImage? = nil, surface: Surface = .call) {
        self.agentName = agentName
        self.agentAvatar = agentAvatar
        _surface = State(initialValue: surface)
    }
    
    private var scenario: GalleryScenario {
        GalleryScenario.all[index]
    }
    
    private var avatar: UIImage? {
        showsPortrait ? agentAvatar : nil
    }
    
    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                picker
                Divider()
                GalleryStage(surface: surface, scenario: scenario, model: model,
                             agentName: agentName, agentAvatar: avatar,
                             onMinimize: { surface = .pill }, onExpand: { surface = .call })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(VoiceBrand.canvas.ignoresSafeArea())
            .navigationTitle("États d'appel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if agentAvatar != nil {
                        Toggle(isOn: $showsPortrait) { Image(systemName: "person.crop.circle") }
                            .toggleStyle(.button)
                            .accessibilityLabel("Portrait")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fermer") { dismiss() }
                }
            }
        }
        .tint(VoiceBrand.ink)
        .task { scenario.apply(to: model) }
        .onChange(of: index) { _, _ in scenario.apply(to: model) }
    }
    
    private var picker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Surface", selection: $surface) {
                ForEach(Surface.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(Array(GalleryScenario.all.enumerated()), id: \.offset) { i, scenario in
                        Button { index = i } label: {
                            Text(scenario.title)
                                .font(.caption.weight(index == i ? .bold : .medium))
                                .foregroundStyle(index == i ? Color.white : VoiceBrand.inkSecondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(index == i ? VoiceBrand.ink : VoiceBrand.card, in: Capsule())
                                .overlay(Capsule().strokeBorder(index == i ? Color.clear : VoiceBrand.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            
            Text(scenario.note)
                .font(.caption)
                .foregroundStyle(VoiceBrand.inkFaint)
                .padding(.horizontal, 18)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 10)
        .background(VoiceBrand.card)
    }
}

// MARK: - Stage

/// One surface in one state. Shared with the snapshot tests.
struct GalleryStage: View {
    let surface: CallUIGallery.Surface
    let scenario: GalleryScenario
    let model: PreviewCallModel
    var agentName = "Atlas"
    var agentAvatar: UIImage?
    var startedAt = Date().addingTimeInterval(-754)
    /// Off for still renders: the levels are then the scenario's fixed ones.
    var animatesVoice = true
    var onMinimize: () -> Void = { }
    var onExpand: () -> Void = { }
    
    var body: some View {
        switch surface {
        case .call:
            voiceDriver {
                CallScreen(model: model, agentName: agentName, agentAvatar: agentAvatar, startedAt: startedAt,
                           onMinimize: onMinimize, onHangUp: { })
            }
        case .pill:
            voiceDriver {
                ZStack {
                    FakeRoom(agentName: agentName)
                    FloatingPill(edge: .constant(.top)) {
                        PillContent(model: model, agentName: agentName, agentAvatar: agentAvatar, startedAt: startedAt,
                                    onExpand: onExpand, onHangUp: { })
                    }
                }
            }
        case .liveActivity:
            LiveActivityBoard(attributes: CallActivityAttributes(agentName: agentName,
                                                                 portrait: CallActivityAttributes.encodePortrait(agentAvatar),
                                                                 language: CallActivityLanguage(AppLocale.shared.language)),
                              state: .init(CallVisualState(scenario.input),
                                           startedAt: scenario.input.sessionReady ? startedAt : nil))
        }
    }
    
    /// Plays a voice in the fake call, at the two time scales of real speech (syllables and
    /// sentences), so the orb shows a behaviour and not a pose.
    @ViewBuilder private func voiceDriver<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let view = content()
        if animatesVoice, scenario.voice != .silent {
            TimelineView(.animation) { ctx in
                view
                    .onChange(of: ctx.date) { _, date in
                        let level = Self.envelope(date.timeIntervalSinceReferenceDate)
                        switch scenario.voice {
                        case .silent: break
                        case .mic: model.micLevel = level
                        case .output: model.outputLevel = level
                        }
                    }
            }
        } else {
            view
        }
    }
    
    static func envelope(_ t: TimeInterval) -> Float {
        let syllables = abs(sin(t * 5.3)) * 0.62 + abs(sin(t * 8.1)) * 0.38
        let phrase = max(0, sin(t * 0.42))
        return Float(min(1, syllables * phrase * 1.35))
    }
}

/// A stand-in for an Element room behind the pill.
private struct FakeRoom: View {
    let agentName: String
    
    var body: some View {
        ZStack(alignment: .top) {
            VoiceBrand.canvas.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Text(agentName)
                    .font(VoiceFont.display(17, .semibold, relativeTo: .headline))
                    .foregroundStyle(VoiceBrand.ink)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 84)
                ForEach(0..<6) { i in
                    HStack {
                        if i.isMultiple(of: 2) {
                            Spacer(minLength: 60)
                        }
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(i.isMultiple(of: 2) ? Color(voiceHex: 0xE7EDF6) : Color(voiceHex: 0xF1EDE6))
                            .frame(height: CGFloat(44 + (i * 17) % 50))
                        if !i.isMultiple(of: 2) {
                            Spacer(minLength: 60)
                        }
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 16)
        }
        .accessibilityHidden(true)
    }
}

/// The lock-screen card on a light photo-like wallpaper (the hard case: navy on navy would flatter
/// it), and the Dynamic Island's presentations approximated. iOS draws the real container's
/// margins and radius; the widget's Xcode previews show them exactly.
struct LiveActivityBoard: View {
    let attributes: CallActivityAttributes
    let state: CallActivityAttributes.ContentState
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                section("Écran verrouillé") {
                    CallActivityCard(attributes: attributes, state: state)
                        .background(VoiceBrand.night)
                        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                        .environment(\.colorScheme, .dark)
                        .padding(18)
                        .background(Self.wallpaper, in: RoundedRectangle(cornerRadius: 38, style: .continuous))
                }
                section("Dynamic Island · étendue") {
                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            CallAgentBadge(initial: attributes.initial, portrait: attributes.portrait, tone: state.tone, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(attributes.agentName).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                                Text(state.status).font(.system(size: 13)).foregroundStyle(.white.opacity(0.62))
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            if let startedAt = state.startedAt {
                                CallTimer(since: startedAt)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.62))
                            }
                        }
                        CallActivityControls(micMuted: state.micMuted, language: attributes.language)
                    }
                    .padding(18)
                    .background(.black, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
                }
                HStack(spacing: 24) {
                    section("Compacte") {
                        HStack(spacing: 0) {
                            CallOrbGlyph(tone: state.tone, muted: state.micMuted, size: 12)
                            Spacer().frame(width: 78)
                            if let startedAt = state.startedAt {
                                CallTimer(since: startedAt)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.72))
                            } else {
                                Image(systemName: "phone.fill")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(VoiceBrand.turquoise)
                                    .frame(width: 52, alignment: .leading)
                            }
                        }
                        .padding(.horizontal, 13)
                        .frame(height: 37)
                        .background(.black, in: Capsule())
                    }
                    section("Minimale") {
                        CallOrbGlyph(tone: state.tone, muted: state.micMuted, size: 12)
                            .frame(width: 37, height: 37)
                            .background(.black, in: Circle())
                    }
                }
            }
            .padding(20)
        }
        // Inspection only: a tap on the card's buttons would run the real intents.
        .allowsHitTesting(false)
    }
    
    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.caption2.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(VoiceBrand.inkFaint)
            content()
        }
    }
    
    private static let wallpaper = LinearGradient(colors: [Color(voiceHex: 0x9FB6CC), Color(voiceHex: 0xE8C79A), Color(voiceHex: 0xC98F63)],
                                                  startPoint: .top, endPoint: .bottom)
}

// MARK: - Fake call

/// A call whose every field can be set: what `CallModel` keeps read-only.
@MainActor
@Observable
final class PreviewCallModel: CallScreenModel {
    var input = CallModel.VisualInput()
    var messages: [CallModel.ChatMessage] = []
    var micLevel: Float = 0
    var outputLevel: Float = 0
    var downloadingFilePath: String?
    var previewURL: URL?
    var downloadError: String?
    
    var visualInput: CallModel.VisualInput {
        input
    }
    
    var isConnected: Bool {
        input.connection == .connected
    }
    
    var micMuted: Bool {
        input.micMuted
    }
    
    var listening: Bool {
        input.listening
    }
    
    var introWaiting: Bool {
        input.introWaiting
    }
    
    var pushToTalk: Bool {
        input.pushToTalk
    }
    
    var assistantSpeaking: Bool {
        input.assistantSpeaking
    }
    
    var acceptsSpeech: Bool {
        isConnected && input.sessionReady && input.listening && !input.micMuted && !input.tooling && !input.introWaiting
    }
    
    func toggleMicMuted() {
        input.micMuted.toggle()
    }
    
    func redial() {
        input = .init(connection: .connecting, listening: false, sessionReady: false); messages = []
    }
    
    func startListening() {
        input.listening = true; input.micFailure = nil
    }
    
    func pttBegin() { }
    func pttEnd() { }
    func openAttachment(_ message: CallModel.ChatMessage) { }
}

/// One state of a call.
struct GalleryScenario {
    enum Voice { case silent, mic, output }
    
    let title: String
    let note: String
    var input = CallModel.VisualInput()
    var messages: [CallModel.ChatMessage] = GalleryScenario.sampleThread
    var voice: Voice = .silent
    /// Level held in still renders (the snapshot tests), where no clock plays the voice.
    var stillLevel: Float {
        switch voice {
        case .silent: return 0
        case .mic, .output: return 0.7
        }
    }
    
    @MainActor
    func apply(to model: PreviewCallModel) {
        model.input = input
        model.messages = messages
        model.micLevel = voice == .mic ? stillLevel : 0
        model.outputLevel = voice == .output ? stillLevel : 0
    }
    
    static let sampleThread: [CallModel.ChatMessage] = [
        .init(role: .user, text: "Où en est le dossier de financement ?", time: Date()),
        .init(role: .tool, text: "", time: Date(), toolSummary: "Je relis le dossier dans le Drive", toolRunning: false, toolDurationMs: 1840),
        .init(role: .assistant, text: "Il est complet côté juridique. Il manque le **prévisionnel à 18 mois** : je te le prépare ?", time: Date())
    ]
    
    static let all: [GalleryScenario] = [
        .init(title: "À l'écoute", note: "Micro ouvert, personne ne parle. L'orbe indigo : la parole est à moi."),
        .init(title: "Je parle", note: "Ma voix ne travaille que le halo ; le portrait ne bouge pas, aucun anneau.", voice: .mic),
        .init(title: "Il réfléchit", note: "J'ai fini de parler, il calcule : anneau conique, respiration ample, turquoise.",
              input: .init(awaitingReply: true)),
        .init(title: "Il répond", note: "Du son sort : anneaux qui s'échappent. Barge-in armé, la phrase le dit.",
              input: .init(assistantSpeaking: true, bargeInArmed: true, assistantAudible: true), voice: .output),
        .init(title: "Répond · pas audible", note: "La réponse s'écrit, aucun son encore : il réfléchit toujours.",
              input: .init(assistantSpeaking: true)),
        .init(title: "Outil", note: "Non interruptible pendant ce temps.",
              input: .init(tooling: true),
              messages: sampleThread + [.init(role: .tool, text: "", time: Date(), toolSummary: nil, toolRunning: true)]),
        .init(title: "Micro coupé", note: "L'orbe reste indigo : couper mon micro ne change pas à qui est la parole. La phrase et le bouton le disent.",
              input: .init(micMuted: true)),
        .init(title: "Coupé · il parle", note: "« Micro coupé, je ne t'entends plus ».",
              input: .init(micMuted: true, assistantSpeaking: true, assistantAudible: true), voice: .output),
        .init(title: "Fil vide", note: "L'appel vient de démarrer, rien n'a encore été dit.", messages: []),
        .init(title: "Connexion", note: "Le WebSocket n'est pas encore ouvert.",
              input: .init(connection: .connecting, listening: false, sessionReady: false), messages: []),
        .init(title: "Mot d'accueil", note: "Micro fermé le temps de l'intro.",
              input: .init(introWaiting: true), messages: []),
        .init(title: "Reconnexion", note: "Coupure en cours de rattrapage : ce qu'on vient de se dire n'est pas perdu.",
              input: .init(connection: .connecting, listening: false, sessionReady: false, reconnecting: true)),
        .init(title: "Liaison perdue", note: "La fenêtre de reprise a expiré.",
              input: .init(connection: .disconnected, listening: false, notice: .lost)),
        .init(title: "Pas de réponse", note: "Aucune réponse au bout du fil.",
              input: .init(connection: .disconnected, listening: false, sessionReady: false, notice: .unreachable), messages: []),
        .init(title: "Accès refusé", note: "403 : ce compte n'a pas accès aux agents.",
              input: .init(connection: .disconnected, listening: false, sessionReady: false, notice: .noAccess), messages: []),
        .init(title: "Connexion requise", note: "401 : l'app présente la connexion puis reprend l'appel.",
              input: .init(connection: .disconnected, listening: false, sessionReady: false, notice: .signInRequired), messages: []),
        .init(title: "Appel impossible", note: "L'agent l'a dit à voix haute avant de fermer.",
              input: .init(connection: .disconnected, listening: false, notice: .callUnavailable)),
        .init(title: "Micro refusé", note: "Permission refusée : la panne de micro passe devant tout.",
              input: .init(listening: false, micFailure: .denied)),
        .init(title: "Micro occupé", note: "Une autre app tient la route d'entrée.",
              input: .init(listening: false, micFailure: .busy)),
        .init(title: "Sans réponse", note: "`turn_stalled` : rien produit dans le budget du tour.",
              input: .init(notice: .agentSilent)),
        .init(title: "Fichier reçu", note: "Un document et une réponse écrite arrivent dans le salon pendant l'appel.",
              messages: sampleThread + [
                  .init(role: .file, text: "previsionnel-18-mois.pdf", time: Date(), fileName: "previsionnel-18-mois.pdf",
                        filePath: "files/previsionnel-18-mois.pdf", fileSender: .assistant),
                  .init(role: .topicReply, text: "Voici le prévisionnel à 18 mois. Les hypothèses de croissance sont celles du dernier comité ; la trésorerie reste positive sur toute la période.", time: Date())
              ]),
        .init(title: "Fin d'appel", note: "Raccroché : le récap se prépare.", input: .init(notice: .ending))
    ]
}

#Preview("Gallery") {
    CallUIGallery()
}
#endif
