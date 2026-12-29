//
//  AgentsManager.swift
//  Notchyard
//
//  Runs the Agents feature: the loopback listener, the hook connections (through the
//  helper), the sessions built from hook events, and the requests waiting for an answer.
//

import AppKit
import Combine
import Defaults
import Foundation
import Security
import SwiftUI

@MainActor
final class AgentsManager: ObservableObject, AgentHookServerDelegate {
    static let shared = AgentsManager()

    enum ConnectionState: Equatable {
        case unknown
        case notConnected
        case connected
        case busy
        /// The agent's configuration folder does not exist.
        case agentMissing
        /// The agent's hook file is not valid JSON; Notchyard leaves it alone.
        case unreadable
        case failed(String)
    }

    enum ListenerState: Equatable {
        case off
        case listening(port: Int)
        case failed(String)
    }

    /// Open sessions: waiting ones first, then working, then the most recently updated.
    @Published private(set) var sessions: [AgentSession] = []
    /// Sessions reported by hooks; `sessions` adds the Codex app's threads to these.
    private var hookSessions: [AgentSession] = []
    /// Ended sessions, newest first, until archived.
    @Published private(set) var completed: [AgentSession] = []
    @Published private(set) var requests: [AgentPendingRequest] = []
    @Published private(set) var connections: [AgentHookAgent: ConnectionState] = [:]
    @Published private(set) var listener: ListenerState = .off
    @Published private(set) var screenShared = false
    @Published private(set) var isPrivate = false
    /// A session that just finished its turn, shown briefly on the closed notch.
    @Published private(set) var finishedSessionKey: String?
    /// Per-session status line after sending a reply or copying.
    @Published private(set) var notices: [String: String] = [:]

    /// Opens the notch on the Agents workspace. Set at launch by the app delegate, which owns
    /// the notches: `NSApp.delegate` is SwiftUI's adaptor, not `AppDelegate`, so it can't be
    /// looked up from here.
    var showWorkspace: @MainActor () -> Void = {}

    private var server: AgentHookServer?
    private var resolvers: [UUID: CheckedContinuation<AgentDecision, Never>] = [:]
    private var requestForConnection: [UUID: UUID] = [:]
    private var timeouts: [UUID: Task<Void, Never>] = [:]
    private var finishedDismissal: Task<Void, Never>?
    private var noticeDismissals: [String: Task<Void, Never>] = [:]
    private var sharingTimer: Timer?
    private var pruneTimer: Timer?
    private var cancellables: Set<AnyCancellable> = []
    private let keychain = KeychainStore(feature: "agents")
    private var token: String?

    static let maximumCompleted = 50
    /// Idle sessions without events for this long leave the notch.
    static let idleLifetime: TimeInterval = 6 * 60 * 60
    static let approvalWaitRange = 10...AgentHookConfig.maximumApprovalWait

    private init() {
        for agent in AgentHookAgent.allCases { connections[agent] = .unknown }
        Defaults.publisher(keys: .agentPrivacyMode, .agentPrivacyWhenSharing, options: [.initial])
            .sink { [weak self] _ in Task { @MainActor in self?.updatePrivacy() } }
            .store(in: &cancellables)
        Self.enableForEarlierCodexActivityUsers()
        CodexAppSource.shared.onUpdate = { [weak self] finished in
            self?.codexAppDidUpdate(finished: finished)
        }
        if Defaults[.agentsEnabled] { start() }
    }

    var isEnabled: Bool { Defaults[.agentsEnabled] }

    // MARK: - Lifecycle

    func setEnabled(_ enabled: Bool) {
        Defaults[.agentsEnabled] = enabled
        if enabled {
            start()
        } else {
            stop()
        }
    }

    private func start() {
        startListener()
        startTimers()
        AgentsDataStore.shared.start()
        CodexAppSource.shared.activate()
        Task { await reconnectConnectedAgents() }
    }

    private func stop() {
        for id in Array(resolvers.keys) { resolve(id, with: .noDecision) }
        let running = server
        server = nil
        Task { await running?.stop() }
        listener = .off
        sharingTimer?.invalidate()
        sharingTimer = nil
        pruneTimer?.invalidate()
        pruneTimer = nil
        CodexAppSource.shared.deactivate()
        hookSessions = []
        requests = []
        rebuildSessions()
        AgentsDataStore.shared.stop()
        finishedSessionKey = nil
        screenShared = false
        updatePrivacy()
    }

    private func startTimers() {
        updateScreenSharing()
        sharingTimer?.invalidate()
        sharingTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateScreenSharing() }
        }
        pruneTimer?.invalidate()
        pruneTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.prune(now: Date()) }
        }
    }

    /// The loopback port, picked once outside the ephemeral range.
    private var port: Int {
        if !AgentHookConfig.isValidPort(Defaults[.agentHookPort]) {
            Defaults[.agentHookPort] = Int.random(in: 41_000...48_999)
        }
        return Defaults[.agentHookPort]
    }

    /// The listener's port and token, for the helper to write into a forwarder.
    func endpoint() -> (port: Int, token: String) {
        (port, hookToken())
    }

    private func hookToken() -> String {
        if let token { return token }
        if let stored = keychain.string(for: "hookToken"), AgentHookConfig.isValidToken(stored) {
            token = stored
            return stored
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            bytes = (0..<32).map { _ in UInt8.random(in: .min ... .max) }
        }
        let fresh = bytes.map { String(format: "%02x", $0) }.joined()
        // If the Keychain refuses, the token still works until the app quits; the hooks are
        // rewritten with a new one on the next launch.
        try? keychain.set(fresh, for: "hookToken")
        token = fresh
        return fresh
    }

    private func startListener() {
        guard server == nil else { return }
        let port = port
        let newServer = AgentHookServer(port: port, token: hookToken(), delegate: self)
        server = newServer
        listener = .listening(port: port)
        Task {
            do {
                try await newServer.start { [weak self] message in
                    Task { @MainActor in self?.listenerFailed(newServer, message: message) }
                }
            } catch {
                listenerFailed(newServer, message: "Could not listen on port \(port).")
            }
        }
    }

    private func listenerFailed(_ failed: AgentHookServer, message: String) {
        guard server === failed else { return }
        server = nil
        listener = .failed("Port \(port) is not available (\(message)). Choose another port.")
    }

    /// Picks a new port, restarts the listener and rewrites the connected agents' hooks.
    func chooseNewPort() {
        Defaults[.agentHookPort] = Int.random(in: 41_000...48_999)
        let old = server
        server = nil
        Task {
            await old?.stop()
            startListener()
            await reconnectConnectedAgents()
        }
    }

    // MARK: - Hook connections

    func refreshConnectionStates() async {
        for agent in AgentHookAgent.allCases where connections[agent] != .busy {
            connections[agent] = await currentState(of: agent)
        }
    }

    private func currentState(of agent: AgentHookAgent) async -> ConnectionState {
        switch await XPCHelperClient.shared.agentHooksStatus(agent) {
        case .installed: return .connected
        case .notInstalled: return .notConnected
        case .agentMissing: return .agentMissing
        case .unreadable: return .unreadable
        case nil: return .failed("Notchyard's helper is not available.")
        }
    }

    func setConnected(_ agent: AgentHookAgent, _ connect: Bool) async {
        connections[agent] = .busy
        let outcome: AgentHelperOutcome
        if connect {
            outcome = await XPCHelperClient.shared.installAgentHooks(agent, port: port, token: hookToken())
        } else {
            outcome = await XPCHelperClient.shared.removeAgentHooks(agent)
        }
        if let message = outcome.message {
            connections[agent] = .failed(message)
            if connect { Defaults[agent.connectionKey] = false }
            return
        }
        Defaults[agent.connectionKey] = connect
        connections[agent] = await currentState(of: agent)
        if !connect {
            hookSessions.removeAll { $0.agent == agent }
            rebuildSessions()
            for request in requests where request.agent == agent { resolve(request.id, with: .noDecision) }
        }
    }

    /// Rewrites the script (port and token) and the entries of every agent the user connected,
    /// so a moved port, a new token or an entry removed by hand is put right.
    private func reconnectConnectedAgents() async {
        await AgentsDataStore.shared.reconnect(port: port, token: hookToken())
        for agent in AgentHookAgent.allCases {
            guard Defaults[agent.connectionKey] else {
                connections[agent] = await currentState(of: agent)
                continue
            }
            let outcome = await XPCHelperClient.shared.installAgentHooks(agent, port: port, token: hookToken())
            if let message = outcome.message {
                connections[agent] = .failed(message)
            } else {
                connections[agent] = await currentState(of: agent)
            }
        }
    }

    // MARK: - Hook events

    func handleHook(_ event: AgentHookEvent, connectionID: UUID) async -> Data {
        guard isEnabled, Defaults[event.agent.connectionKey] else { return Data() }
        apply(event, at: Date())
        guard event.name == "PermissionRequest", Defaults[.agentApprovalsInNotch] else { return Data() }

        let wait = TimeInterval(Defaults[.agentApprovalWaitSeconds].clamped(to: Self.approvalWaitRange))
        let request = AgentPendingRequest(event: event, receivedAt: Date(), wait: wait)
        requests.append(request)
        requestForConnection[connectionID] = request.id
        rebuildSessions()
        if Defaults[.agentOpenNotchOnRequest] {
            showWorkspace()
        }
        let decision = await withCheckedContinuation { continuation in
            resolvers[request.id] = continuation
            timeouts[request.id] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                self?.resolve(request.id, with: .noDecision)
            }
        }
        return AgentHookResponse.body(for: decision, request: request)
    }

    func handleStatusLine(_ payload: AgentStatusLinePayload) async {
        guard isEnabled else { return }
        AgentsDataStore.shared.handleStatusLine(payload)
        let key = AgentSession.key(agent: .claude, sessionID: payload.sessionID)
        guard let index = hookSessions.firstIndex(where: { $0.id == key }) else { return }
        var session = hookSessions[index]
        if let percent = payload.contextUsedPercent { session.contextUsedPercent = percent }
        if let cost = payload.costUSD { session.costUSD = cost }
        if let size = payload.contextWindowSize, size > 0 { session.contextWindowSize = size }
        if session.model == nil, let model = payload.model { session.model = model }
        // The status line runs often; publish only real changes.
        if session != hookSessions[index] {
            hookSessions[index] = session
            rebuildSessions()
        }
    }

    func hookConnectionClosed(_ connectionID: UUID) async {
        guard let id = requestForConnection.removeValue(forKey: connectionID) else { return }
        resolve(id, with: .noDecision)
    }

    /// Answers a waiting request from the notch.
    func decide(_ requestID: UUID, _ decision: AgentDecision) {
        resolve(requestID, with: decision)
    }

    private func resolve(_ id: UUID, with decision: AgentDecision) {
        guard let continuation = resolvers.removeValue(forKey: id) else { return }
        timeouts.removeValue(forKey: id)?.cancel()
        let request = requests.first { $0.id == id }
        requests.removeAll { $0.id == id }
        requestForConnection = requestForConnection.filter { $0.value != id }
        if let request, decision != .noDecision, let index = hookSessions.firstIndex(where: { $0.id == request.sessionKey }) {
            // The agent carries on (or, after a denial, tells the model and carries on).
            hookSessions[index].status = .working
        }
        rebuildSessions()
        continuation.resume(returning: decision)
    }

    func apply(_ event: AgentHookEvent, at date: Date) {
        let key = AgentSession.key(agent: event.agent, sessionID: event.sessionID)
        let existing = hookSessions.first { $0.id == key }
            ?? completed.first { $0.id == key }
            ?? AgentSession(agent: event.agent, sessionID: event.sessionID, startedAt: date, updatedAt: date)
        let updated = existing.applying(event, at: date)
        completed.removeAll { $0.id == key }
        hookSessions.removeAll { $0.id == key }
        if updated.status == .ended {
            completed.insert(updated, at: 0)
            if completed.count > Self.maximumCompleted { completed.removeLast(completed.count - Self.maximumCompleted) }
            for request in requests where request.sessionKey == key { resolve(request.id, with: .noDecision) }
        } else {
            hookSessions.append(updated)
        }
        rebuildSessions()
        if event.name == "Stop" { showFinished(key) }
        if event.name == "UserPromptSubmit" || event.name == "PreToolUse", finishedSessionKey == key {
            finishedSessionKey = nil
        }
    }

    /// `sessions`: the hook sessions plus the Codex app's threads, without duplicates.
    private func rebuildSessions() {
        let merged = AgentSessionMerge.merge(
            hookSessions: hookSessions, endedHookSessions: completed,
            appThreads: CodexAppSource.shared.activities, now: Date()
        )
        let pendingKeys = Set(requests.map(\.sessionKey))
        let sorted = merged.sorted { lhs, rhs in
            let left = rank(lhs, pending: pendingKeys), right = rank(rhs, pending: pendingKeys)
            return left != right ? left < right : lhs.updatedAt > rhs.updatedAt
        }
        if sorted != sessions { sessions = sorted }
    }

    private func codexAppDidUpdate(finished: [CodexActivity]) {
        rebuildSessions()
        // A finished thread the hooks also report has already shown its notice.
        for thread in finished {
            let key = AgentSession.key(agent: .codex, sessionID: thread.id)
            if sessions.first(where: { $0.id == key })?.source == .codexApp { showFinished(key) }
        }
    }

    private func rank(_ session: AgentSession, pending: Set<String>) -> Int {
        if pending.contains(session.id) || session.status == .waiting { return 0 }
        return session.status == .working ? 1 : 2
    }

    private func showFinished(_ key: String) {
        finishedSessionKey = key
        finishedDismissal?.cancel()
        finishedDismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            self?.finishedSessionKey = nil
        }
    }

    func prune(now: Date) {
        hookSessions.removeAll { $0.status == .idle && now.timeIntervalSince($0.updatedAt) > Self.idleLifetime }
        rebuildSessions()
    }

    func archiveCompleted() {
        completed.removeAll()
    }

    // MARK: - State for views

    func pendingRequests(for session: AgentSession) -> [AgentPendingRequest] {
        requests.filter { $0.sessionKey == session.id }
    }

    func session(for request: AgentPendingRequest) -> AgentSession? {
        sessions.first { $0.id == request.sessionKey }
    }

    var needsAttention: Bool {
        !requests.isEmpty || sessions.contains { $0.status == .waiting }
    }

    var activeCount: Int {
        sessions.filter { $0.status == .working || $0.status == .waiting }.count
    }

    var showsLiveActivity: Bool {
        isEnabled && Defaults[.agentLiveActivity] && (activeCount > 0 || !requests.isEmpty || finishedSessionKey != nil)
    }

    // MARK: - Privacy

    private func updateScreenSharing() {
        let shared = Defaults[.agentPrivacyWhenSharing] && AgentText.currentScreenShared()
        if shared != screenShared { screenShared = shared }
        updatePrivacy()
    }

    private func updatePrivacy() {
        let value = Defaults[.agentPrivacyMode] || (Defaults[.agentPrivacyWhenSharing] && screenShared)
        if value != isPrivate { isPrivate = value }
    }

    func togglePrivacy() {
        Defaults[.agentPrivacyMode].toggle()
    }

    // MARK: - Copy and reply

    func copyLastMessage(of session: AgentSession) {
        guard let reply = session.lastReply else { return }
        copy(reply)
        post("Copied the last message.", for: session.id)
    }

    func copyCode(of session: AgentSession) {
        guard let code = session.lastReply.flatMap(AgentText.copyableCode(in:)) else { return }
        copy(code)
        post("Copied the code.", for: session.id)
    }

    func sendReply(_ text: String, to session: AgentSession) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        switch AgentReplyRoute.route(for: session.host, typeIntoTerminal: Defaults[.agentRepliesTypeIntoTerminal]) {
        case .typeIntoTerminal(let app, let tty):
            let outcome = await XPCHelperClient.shared.deliverAgentReply(trimmed, tty: tty, bundleIdentifier: app)
            if let message = outcome.message {
                copy(trimmed)
                activate(app)
                post("\(message) The reply was copied instead.", for: session.id)
            } else {
                post("Sent.", for: session.id)
            }
        case .copy(let app):
            copy(trimmed)
            if let app { activate(app) }
            post(app == nil ? "Copied. Paste it into the session." : "Copied. Paste it into the session's window.", for: session.id)
        }
    }

    /// Brings the session's app forward.
    func openSession(_ session: AgentSession) {
        if session.source == .codexApp, UUID(uuidString: session.sessionID) != nil,
           let url = URL(string: "codex://threads/\(session.sessionID)") {
            NSWorkspace.shared.open(url)
            return
        }
        if let app = AgentReplyRoute.terminalBundleIdentifier(for: session.host) ?? session.host.bundleIdentifier {
            activate(app)
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func activate(_ bundleIdentifier: String) {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first?.activate()
    }

    private func post(_ notice: String, for key: String) {
        notices[key] = notice
        noticeDismissals[key]?.cancel()
        noticeDismissals[key] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.notices[key] = nil
        }
    }

    // MARK: - Migration

    /// Someone who used the earlier Codex activity (now the Codex app source of this
    /// workspace) gets the workspace switched on once, so their choice keeps working.
    private static func enableForEarlierCodexActivityUsers() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "agentsEnabled") == nil, CodexAppSource.shared.isEnabled,
              CodexAppSource.shared.hasSavedFolder
        else { return }
        Defaults[.agentsEnabled] = true
    }
}

extension AppDelegate {
    /// Opens the notch under the pointer on the Agents workspace.
    @MainActor
    func showAgentsWorkspace() {
        guard NotchViews.agents.isEnabled else { return }
        let viewModel = viewModelUnderPointer()
        closeNotchTask?.cancel()
        closeNotchTask = nil
        _ = viewModel.open()
        coordinator.currentView = .agents
    }
}
