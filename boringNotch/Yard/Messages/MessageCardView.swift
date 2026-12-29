//
//  MessageCardView.swift
//  Notchyard
//
//  The open-notch card for a mirrored Messages or WhatsApp notification:
//  the sender's photo or monogram, the message, and quick actions. Close it
//  with the X or a sideways swipe.
//

import AppKit
import Defaults
import SwiftUI
import UniformTypeIdentifiers

/// What a card is doing right now.
enum MessageCardPhase: Equatable {
    case idle
    case composing
    case working(String)
}

@MainActor
final class MessageCardModel: ObservableObject {
    let notification: SystemNotification
    let content: MessageCardContent

    @Published var phase: MessageCardPhase = .idle
    @Published var replyText = ""
    @Published var errorMessage: String?

    private let manager: SystemNotificationManager
    /// One lookup per card: the conversation does not change under it.
    private var resolvedChat: MessagesChat?
    private var holdsInteraction = false

    init(notification: SystemNotification, content: MessageCardContent, manager: SystemNotificationManager = .shared) {
        self.notification = notification
        self.content = content
        self.manager = manager
    }

    var canReply: Bool { content.app == .messages }

    // MARK: Reply

    func beginReply() {
        guard canReply else { return }
        errorMessage = nil
        phase = .composing
        hold()
    }

    func cancelReply() {
        replyText = ""
        errorMessage = nil
        phase = .idle
        release()
    }

    func sendReply() {
        let text = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canReply, !text.isEmpty, phase == .composing else { return }
        phase = .working("Sending…")
        errorMessage = nil
        Task {
            do {
                let chat = try await messagesChat()
                try await MessagesScripting.send(text, to: chat)
                replyText = ""
                finish()
            } catch {
                phase = .composing
                errorMessage = Self.describe(error)
            }
        }
    }

    // MARK: Attach

    func chooseAttachment() {
        guard canReply else { return }
        hold()
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Attach"
        panel.message = "Choose a file to send to \(content.conversation)"
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            Task { @MainActor in
                guard let self else { return }
                if response == .OK, let url = panel.url {
                    self.attach(url)
                } else if self.phase == .idle {
                    self.release()
                }
            }
        }
    }

    /// Opens Messages' compose sheet with the file and the conversation's
    /// people filled in; the user sends it from there.
    func attach(_ url: URL) {
        guard canReply, url.isFileURL else { return }
        hold()
        phase = .working("Preparing…")
        errorMessage = nil
        Task {
            let chat = try? await messagesChat()
            guard let service = NSSharingService(named: .composeMessage),
                  service.canPerform(withItems: [url])
            else {
                phase = replyText.isEmpty ? .idle : .composing
                errorMessage = "Messages can't send this file."
                if phase == .idle { release() }
                return
            }
            service.recipients = chat?.handles ?? []
            // A reply typed before attaching goes along with the file.
            let text = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
            service.perform(withItems: text.isEmpty ? [url] : [text, url])
            replyText = ""
            finish()
        }
    }

    // MARK: Open chat

    func openChat() {
        errorMessage = nil
        Task {
            if let url = await chatURL(), NSWorkspace.shared.open(url) {
                finish()
                return
            }
            if await manager.open(notification) {
                finish()
            } else {
                errorMessage = "Couldn't open \(content.app.displayName)."
            }
        }
    }

    private func chatURL() async -> URL? {
        switch content.app {
        case .messages:
            return try? await messagesChat().openURL
        case .whatsApp:
            if let digits = content.senderPhoneDigits {
                return MessageChatLinks.whatsAppChat(phoneDigits: digits)
            }
            guard content.group == nil, Defaults[.messageCardsContactPhotos],
                  let digits = await ContactAvatarManager.shared.phoneNumber(forContactNamed: content.sender)
            else { return nil }
            return MessageChatLinks.whatsAppChat(phoneDigits: digits)
        }
    }

    // MARK: Dismiss

    func dismiss() {
        release()
        manager.dismissActive(token: notification.id)
    }

    /// The card goes away when the view does; nothing may keep the notch open.
    func viewDidDisappear() {
        release()
    }

    // MARK: Private

    private func messagesChat() async throws -> MessagesChat {
        if let resolvedChat { return resolvedChat }
        var names = [content.conversation]
        if let subtitle = content.subtitle, subtitle != content.conversation { names.append(subtitle) }
        let chats = try await MessagesScripting.findChats(named: names)
        guard let chat = MessagesChat.target(among: chats) else {
            throw MessagesScriptingError.conversationNotFound
        }
        resolvedChat = chat
        return chat
    }

    private func finish() {
        phase = .idle
        dismiss()
    }

    private func hold() {
        guard !holdsInteraction else { return }
        holdsInteraction = true
        manager.beginComposing(notification.id)
        SharingStateManager.shared.beginInteraction()
    }

    private func release() {
        guard holdsInteraction else { return }
        holdsInteraction = false
        manager.endComposing(notification.id)
        SharingStateManager.shared.endInteraction()
    }

    private static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

struct MessageCardView: View {
    @ObservedObject private var manager = SystemNotificationManager.shared
    @StateObject private var model: MessageCardModel
    @Default(.messageCardsContactPhotos) private var usesContactPhotos
    @FocusState private var replyFocused: Bool
    @State private var hostWindow: BoringNotchSkyLightWindow?
    @State private var dragOffset: CGFloat = 0
    @State private var isDropTargeted = false

    private let dismissDistance: CGFloat = 80

    init(notification: SystemNotification, content: MessageCardContent) {
        self.init(model: MessageCardModel(notification: notification, content: content))
    }

    init(model: @autoclosure @escaping () -> MessageCardModel) {
        _model = StateObject(wrappedValue: model())
    }

    private var content: MessageCardContent { model.content }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 8) {
                header
                if model.phase == .idle {
                    actions
                } else {
                    replyRow
                }
                if let error = model.errorMessage {
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: 420, alignment: .leading)

            closeButtons
        }
        .background {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.effectiveAccent.opacity(isDropTargeted ? 0.9 : 0), lineWidth: 1.5)
                .padding(-4)
        }
        .offset(x: dragOffset)
        .opacity(1 - min(abs(dragOffset) / (dismissDistance * 2.5), 0.6))
        .simultaneousGesture(swipeGesture)
        .horizontalSwipe { direction in dismissBySwipe(direction: direction == .left ? -1 : 1) }
        // WhatsApp cards take no files, so they leave drops to the notch.
        .onDrop(of: model.canReply ? [.fileURL] : [], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
        .background(MessageCardWindowAccessor { hostWindow = $0 as? BoringNotchSkyLightWindow })
        .onChange(of: model.phase) { _, phase in
            hostWindow?.wantsKeyForTextInput = phase != .idle
            if phase == .composing { replyFocused = true }
        }
        .onAppear {
            if !manager.isAutoPresenting { manager.holdActive() }
        }
        .onDisappear {
            hostWindow?.wantsKeyForTextInput = false
            model.viewDidDisappear()
            if !manager.isAutoPresenting { manager.resumeDismiss() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Message from \(content.sender)")
    }

    // MARK: Parts

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                PersonAvatarView(name: content.sender, size: 42, looksUpContact: usesContactPhotos)
                NotificationSourceIcon(bundleID: model.notification.bundleID ?? content.app.bundleIDs.first, size: 17)
                    .offset(x: 3, y: 3)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(content.sender)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    if let group = content.group {
                        Text("in \(group)")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text(model.notification.receivedAt, style: .relative)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                }
                if let subtitle = content.subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let text = content.text {
                    Text(text)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary.opacity(0.9))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.trailing, 44)
        }
    }

    private var actions: some View {
        HStack(spacing: 6) {
            if model.canReply {
                MessageCardActionButton(title: "Reply", systemImage: "arrowshape.turn.up.left.fill") {
                    model.beginReply()
                }
                MessageCardActionButton(title: "Attach", systemImage: "paperclip") {
                    model.chooseAttachment()
                }
            }
            MessageCardActionButton(title: "Open Chat", systemImage: "bubble.left.and.bubble.right.fill") {
                model.openChat()
            }
        }
    }

    private var replyRow: some View {
        HStack(spacing: 6) {
            TextField("Reply to \(content.sender)", text: $model.replyText)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($replyFocused)
                .onSubmit { model.sendReply() }
                .disabled(model.phase != .composing)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.white.opacity(0.1), in: Capsule())
                .onExitCommand { model.cancelReply() }

            if case .working(let status) = model.phase {
                ProgressView().controlSize(.small)
                Text(status)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            } else {
                Button {
                    model.chooseAttachment()
                } label: {
                    Image(systemName: "paperclip")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .background(.white.opacity(0.1), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Attach a file")

                Button {
                    model.sendReply()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Color.effectiveAccent, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(model.replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Send reply")

                Button {
                    model.cancelReply()
                } label: {
                    Text("Cancel")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var closeButtons: some View {
        HStack(spacing: 4) {
            if !manager.queuedNotifications.isEmpty {
                Button {
                    manager.showNextQueued()
                } label: {
                    Text("+\(manager.queuedNotifications.count)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.white.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show next queued notification")
            }

            Button {
                model.dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .background(.white.opacity(0.1), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close message")
        }
        .padding(.trailing, 4)
    }

    // MARK: Gestures

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard model.phase == .idle,
                      abs(value.translation.width) > abs(value.translation.height) else { return }
                dragOffset = value.translation.width
            }
            .onEnded { value in
                guard model.phase == .idle else { return }
                if abs(value.translation.width) > dismissDistance
                    || abs(value.predictedEndTranslation.width) > dismissDistance * 2 {
                    dismissBySwipe(direction: value.translation.width < 0 ? -1 : 1)
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { dragOffset = 0 }
                }
            }
    }

    private func dismissBySwipe(direction: CGFloat = 1) {
        guard model.phase == .idle else { return }
        withAnimation(.easeOut(duration: 0.18)) {
            dragOffset = direction * 360
        }
        Task {
            try? await Task.sleep(for: .milliseconds(180))
            model.dismiss()
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard model.canReply,
              let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) })
        else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url, url.isFileURL else { return }
            Task { @MainActor in model.attach(url) }
        }
        return true
    }
}

private struct MessageCardActionButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 11, weight: .medium))
                .labelStyle(.titleAndIcon)
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.white.opacity(0.12), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct MessageCardWindowAccessor: NSViewRepresentable {
    let onResolve: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onResolve(view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// The closed notch's icon for a notification: the sender for a message
/// card, the app's icon otherwise.
struct NotificationLeadingIcon: View {
    let notification: SystemNotification
    let size: CGFloat
    @Default(.messageCardsContactPhotos) private var usesContactPhotos

    var body: some View {
        if let content = MessageCardContent.card(for: notification) {
            PersonAvatarView(name: content.sender, size: size, looksUpContact: usesContactPhotos)
        } else {
            NotificationSourceIcon(bundleID: notification.bundleID, size: size)
        }
    }
}
