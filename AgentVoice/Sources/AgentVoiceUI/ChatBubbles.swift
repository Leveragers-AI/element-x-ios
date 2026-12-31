import AgentVoiceActivity
import AgentVoiceCore
import SwiftUI

/// The call's live thread: my words on the right, the agent's on the left, tool rows aligned
/// with the agent, and what arrives in the room during the call (a file, a written reply).
/// The room's history is Element's.

typealias ChatMessage = CallModel.ChatMessage

/// One message of the thread.
struct ChatMessageRow: View {
    let message: ChatMessage
    var downloadingFilePath: String?
    var onOpenFile: ((ChatMessage) -> Void)?
    
    var body: some View {
        switch message.role {
        case .user:
            // Someone else writing in the room during the call: their name over the bubble.
            UserBubble(text: message.text, senderName: message.sender)
        case .assistant:
            AssistantBubble(text: message.text)
        case .tool:
            ToolRow(message: message)
        case .file:
            FileBubble(message: message,
                       isDownloading: downloadingFilePath != nil && downloadingFilePath == message.filePath,
                       onOpen: onOpenFile)
        case .topicReply:
            TopicReplyCard(message: message)
        case .call, .handoff:
            // Never in the thread; Element shows the room's history.
            EmptyView()
        }
    }
}

/// "HH:mm" of a message, empty when unknown.
private func timeLabel(_ date: Date?) -> String {
    guard let date else { return "" }
    return date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
}

// MARK: - Agent avatar

/// The agent's picture from Element, or its initial on navy.
struct AgentAvatar: View {
    let name: String
    var image: UIImage?
    var size: CGFloat = 32
    
    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Circle().fill(VoiceBrand.navy)
                    Text(VoiceBrand.initial(for: name))
                        .font(.system(size: size * 0.44, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

// MARK: - Bubbles

/// My words, on the right, in pale blue. No time: the call's timer is on screen.
struct UserBubble: View {
    let text: String
    var senderName: String?
    
    var body: some View {
        HStack {
            Spacer(minLength: 48)
            VStack(alignment: .leading, spacing: 3) {
                if let senderName, !senderName.isEmpty {
                    Text(senderName.uppercased())
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(VoiceBrand.onOutgoingSecondary)
                        .lineLimit(1)
                }
                BubbleText(text: text, color: VoiceBrand.onOutgoing)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(VoiceBrand.outgoingBubble, in: BubbleShape(tail: .right))
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

/// The agent's words: a reading block rather than a bubble, so long answers get the screen's
/// width. No name nor picture: the agent is the only one there, right above.
struct AssistantBubble: View {
    let text: String
    
    var body: some View {
        BubbleText(text: text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
    }
}

private struct BubbleText: View {
    let text: String
    var color: Color = VoiceBrand.ink
    
    var body: some View {
        Text(Self.markdown(text))
            .foregroundStyle(color)
            .font(.body)
            .lineSpacing(4)
            .tint(color)
            .fixedSize(horizontal: false, vertical: true)
    }
    
    /// Inline markdown keeping line breaks; plain text when parsing fails.
    static func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }
}

/// A rounded bubble with a smaller top corner on the sender's side.
struct BubbleShape: InsettableShape {
    enum Tail { case left, right, none }
    var tail: Tail
    var radius: CGFloat = 14
    var inset: CGFloat = 0
    
    func inset(by amount: CGFloat) -> some InsettableShape {
        var shape = self
        shape.inset += amount
        return shape
    }
    
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        let small: CGFloat = 4
        let tl = tail == .left ? small : radius
        let tr = tail == .right ? small : radius
        return Path(roundedRect: r, cornerRadii: .init(topLeading: tl, bottomLeading: radius,
                                                       bottomTrailing: radius, topTrailing: tr))
    }
}

// MARK: - Tool row

/// A tool call, one discreet line: a spinner then a check, and the plain summary in full. The
/// technical tool name is never shown: until the summary arrives, three dots.
struct ToolRow: View {
    let message: ChatMessage
    
    private var label: String? {
        if let summary = message.toolSummary, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return summary
        }
        return message.toolRunning ? nil : tr("Outil terminé", "Tool finished", "Herramienta terminada")
    }
    
    var body: some View {
        HStack(alignment: label == nil ? .center : .firstTextBaseline, spacing: 8) {
            Group {
                if message.toolRunning {
                    ProgressView().controlSize(.mini).tint(VoiceBrand.toolAccent)
                } else {
                    Image(systemName: "checkmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(VoiceBrand.inkSecondary)
                }
            }
            .frame(width: 14)
            .accessibilityHidden(true)
            if let label {
                Text(label)
                    .font(.footnote)
                    .foregroundStyle(VoiceBrand.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            } else {
                TypingDots(dot: 5, color: VoiceBrand.toolAccent.opacity(0.8))
                    .accessibilityLabel(tr("Un outil tourne", "A tool is running", "Una herramienta está en marcha"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .animation(.easeInOut(duration: 0.3), value: message.toolRunning)
        .animation(.easeInOut(duration: 0.3), value: message.toolSummary)
    }
}

/// Three dots lighting one after the other.
struct TypingDots: View {
    var dot: CGFloat = 7
    var color: Color = VoiceBrand.inkSecondary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    
    var body: some View {
        if reduceMotion {
            row(active: -1)
        } else {
            TimelineView(.periodic(from: .now, by: 0.38)) { ctx in
                row(active: Int(ctx.date.timeIntervalSinceReferenceDate / 0.38) % 3)
            }
        }
    }
    
    private func row(active: Int) -> some View {
        HStack(spacing: dot * 0.7) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(color)
                    .frame(width: dot, height: dot)
                    .opacity(active < 0 || active == i ? 1 : 0.3)
                    .scaleEffect(active == i ? 1 : 0.7)
                    .animation(.easeInOut(duration: 0.3), value: active)
            }
        }
    }
}

// MARK: - What arrives in the room during the call

/// A written reply of the agent posted in the room during the call (often the result of a
/// delegated task): shown in the live thread without being read aloud. Long ones fold.
struct TopicReplyCard: View {
    let message: ChatMessage
    @State private var expanded = false
    
    private var collapsible: Bool {
        message.text.count > 280
    }
    
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: "text.bubble.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(VoiceBrand.navy)
                        .frame(width: 20, height: 20)
                        .background(VoiceBrand.turquoise, in: Circle())
                    Text(tr("Écrit dans le salon", "Written in the room", "Escrito en la sala"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(VoiceBrand.ink)
                    Spacer(minLength: 4)
                    if let time = message.time {
                        Text(timeLabel(time)).font(.caption2).foregroundStyle(VoiceBrand.inkFaint)
                    }
                }
                Text(BubbleText.markdown(message.text))
                    .font(.callout)
                    .foregroundStyle(VoiceBrand.ink)
                    .tint(VoiceBrand.ink)
                    .lineLimit(collapsible && !expanded ? 6 : nil)
                    .fixedSize(horizontal: false, vertical: true)
                if collapsible {
                    Label(expanded ? tr("Réduire", "Show less", "Mostrar menos") : tr("Tout afficher", "Show all", "Mostrar todo"),
                          systemImage: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(VoiceBrand.ink)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .background(VoiceBrand.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(VoiceBrand.border, lineWidth: 1))
            Spacer(minLength: 32)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture {
            guard collapsible else { return }
            withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
        }
    }
}

/// A file posted in the room during the call: icon by type, name, and a tap to open it while the
/// call goes on.
struct FileBubble: View {
    let message: ChatMessage
    var isDownloading = false
    var onOpen: ((ChatMessage) -> Void)?
    
    private var isMine: Bool {
        message.fileSender != .assistant
    }
    
    private var name: String {
        message.fileName ?? message.text
    }
    
    private var openable: Bool {
        onOpen != nil && !message.fileUploading && message.filePath?.isEmpty == false
    }
    
    var body: some View {
        HStack(spacing: 6) {
            if isMine {
                Spacer(minLength: 48)
            }
            Button {
                if openable {
                    onOpen?(message)
                }
            } label: { bubble }
                .buttonStyle(.plain)
                .disabled(!openable)
            if !isMine {
                Spacer(minLength: 48)
            }
        }
        .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
    }
    
    private var ink: Color {
        isMine ? VoiceBrand.onOutgoing : VoiceBrand.ink
    }
    
    private var inkSecondary: Color {
        isMine ? VoiceBrand.onOutgoingSecondary : VoiceBrand.inkSecondary
    }
    
    private var bubble: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(isMine ? VoiceBrand.ink.opacity(0.08) : VoiceBrand.turquoise.opacity(0.22))
                    .frame(width: 34, height: 34)
                if message.fileUploading || isDownloading {
                    ProgressView().controlSize(.small).tint(ink)
                } else {
                    Image(systemName: iconName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(ink)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(inkSecondary)
            }
            if openable, !isDownloading {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 16))
                    .foregroundStyle(inkSecondary)
                    .padding(.leading, 2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(isMine ? VoiceBrand.outgoingBubble : VoiceBrand.card, in: BubbleShape(tail: isMine ? .right : .left))
        .overlay(isMine ? nil : BubbleShape(tail: .left).strokeBorder(VoiceBrand.border, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
    
    private var subtitle: String {
        if message.fileUploading {
            return tr("Envoi en cours…", "Sending…", "Enviando…")
        }
        if isDownloading {
            return tr("Téléchargement…", "Downloading…", "Descargando…")
        }
        switch ext {
        case "jpg", "jpeg", "png", "gif", "webp", "heic": return tr("Image", "Image", "Imagen")
        case "mp4", "mov", "m4v", "avi", "webm": return tr("Vidéo", "Video", "Vídeo")
        case "mp3", "m4a", "wav", "aac", "ogg", "oga", "opus", "flac": return "Audio"
        case "pdf": return "PDF"
        case "": return tr("Fichier", "File", "Archivo")
        default: return ext.uppercased()
        }
    }
    
    private var iconName: String {
        switch ext {
        case "jpg", "jpeg", "png", "gif", "webp", "heic": return "photo"
        case "mp4", "mov", "m4v", "avi", "webm": return "video"
        case "mp3", "m4a", "wav", "aac", "ogg", "oga", "opus", "flac": return "waveform"
        case "pdf": return "doc.richtext"
        case "zip", "tar", "gz", "7z", "rar": return "doc.zipper"
        default: return "doc"
        }
    }
    
    private var ext: String {
        (name as NSString).pathExtension.lowercased()
    }
}

// MARK: - Thread

/// The call's scrolling thread. It always follows the bottom: the thread is a few centimetres
/// tall under the orb, the conversation starts empty and unfolds under the eyes, so there is no
/// history to protect from a jump.
struct ChatThread: View {
    let messages: [ChatMessage]
    var downloadingFilePath: String?
    var onOpenFile: ((ChatMessage) -> Void)?
    /// The height of all the messages, scrolled out or not.
    var onHeightChange: (CGFloat) -> Void = { _ in }
    
    private let bottomID = "chat-bottom-sentinel"
    
    @State private var following = ThreadFollowing()
    /// A finger moves the thread, or let it go on its way.
    @State private var isPersonScrolling = false
    
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(messages) { message in
                        ChatMessageRow(message: message,
                                       downloadingFilePath: downloadingFilePath,
                                       onOpenFile: onOpenFile)
                            .id(message.id)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                    Color.clear.frame(height: 1).id(bottomID)
                }
                .padding(.top, 16)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeightChange($0) }
            }
            .defaultScrollAnchor(.bottom)
            .scrollIndicators(.hidden)
            .softTopEdge()
            .onScrollPhaseChange { _, phase in
                isPersonScrolling = phase == .interacting || phase == .decelerating
            }
            .onScrollGeometryChange(for: ThreadPosition.self) { geometry in
                ThreadPosition(offset: geometry.visibleRect.minY, contentHeight: geometry.contentSize.height, visibleHeight: geometry.visibleRect.height)
            } action: { old, new in
                following.positionChanged(from: old, to: new, byPerson: isPersonScrolling)
            }
            .onChange(of: messages.count) { _, _ in
                guard following.isFollowing else { return }
                withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(bottomID, anchor: .bottom) }
            }
            // The reply being said: the count does not move, a message grows, the last one or the one
            // above a tool. A plain scroll, often, is the smooth motion; an animation per chunk would stutter.
            .onChange(of: messages.reduce(0) { $0 + $1.text.utf8.count }) { _, _ in
                guard following.isFollowing else { return }
                proxy.scrollTo(bottomID, anchor: .bottom)
            }
            .overlay(alignment: .bottomTrailing) {
                ScrollToEndButton(isHidden: !following.offersReturn) {
                    following.returnToEnd()
                    withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(bottomID, anchor: .bottom) }
                }
                // Above the fade at the thread's end.
                .padding(.bottom, 16)
            }
        }
    }
}

/// What the scroll view shows of the thread.
struct ThreadPosition: Equatable {
    let offset: CGFloat
    let contentHeight: CGFloat
    let visibleHeight: CGFloat
    
    var distanceToEnd: CGFloat {
        contentHeight - offset - visibleHeight
    }
}

/// Whether the thread keeps up with what is being said: until the person moves up to read, and again
/// once they are back at the end.
struct ThreadFollowing: Equatable {
    private(set) var isFollowing = true
    /// There is something to come back to.
    private(set) var offersReturn = false
    
    /// Less than two lines: the end is in sight.
    private static let endMargin: CGFloat = 40
    
    /// - Parameter byPerson: the thread also moves by itself, when the header or a message changes size.
    mutating func positionChanged(from old: ThreadPosition, to new: ThreadPosition, byPerson: Bool) {
        if byPerson {
            if new.offset < old.offset, new.distanceToEnd > 1 {
                isFollowing = false
            } else if new.offset > old.offset, new.distanceToEnd < Self.endMargin {
                isFollowing = true
            }
        }
        offersReturn = !isFollowing && new.distanceToEnd >= Self.endMargin
    }
    
    mutating func returnToEnd() {
        isFollowing = true
        offersReturn = false
    }
}

/// The room's button to its newest message (`TimelineScrollButton`), for the call's thread.
private struct ScrollToEndButton: View {
    let isHidden: Bool
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.down")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(VoiceBrand.ink)
                .frame(width: 36, height: 36)
                .background { CallGlass() }
                .overlay { Circle().strokeBorder(VoiceBrand.border, lineWidth: 1) }
                .padding(4)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(isHidden ? 0 : 1)
        .allowsHitTesting(!isHidden)
        .accessibilityHidden(isHidden)
        .accessibilityLabel(tr("Retourner à la fin de la conversation", "Jump to bottom", "Ir al final"))
        .animation(.easeInOut(duration: 0.2), value: isHidden)
    }
}

private extension View {
    /// iOS 26's soft scroll edge under the header; nothing before.
    @ViewBuilder func softTopEdge() -> some View {
        if #available(iOS 26, *) {
            scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
    }
}
