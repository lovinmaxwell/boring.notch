//
//  CodexAppSource.swift
//  Notchyard
//
//  A read-only second source of Codex sessions, for the Codex desktop app (which may not run
//  hooks): task titles and turn status from Codex's local SQLite indexes, in a ~/.codex
//  folder the user chooses (security-scoped, read-only bookmark). Off until the user switches
//  it on; it feeds the same sessions as the hooks, and a conversation the hooks also report
//  is shown once, with the hook data.
//
//  Originally the Codex live activity (merged community work), now a source of the Agents
//  workspace. Its settings keep their earlier names, so existing choices carry over.
//

import AppKit
import Combine
import Darwin
import Foundation
import SQLite3

struct CodexActivity: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let startedAt: Date
    let updatedAt: Date
    let status: CodexTaskStatus
    /// Codex's runtime session ids for this conversation (from the rollout file names); a
    /// hook can report either id.
    var aliases: Set<String> = []

    @MainActor
    func openConversation() {
        guard UUID(uuidString: id) != nil,
              let url = URL(string: "codex://threads/\(id)") else { return }
        NSWorkspace.shared.open(url)
    }
}

enum CodexTaskStatus: String, Sendable {
    case running, completed, interrupted, failed, idle

    var label: String {
        switch self {
        case .running: return "Running"
        case .completed: return "Completed"
        case .interrupted: return "Interrupted"
        case .failed: return "Failed"
        case .idle: return "Idle"
        }
    }
}

/// Polls the chosen ~/.codex folder and hands the threads to AgentsManager.
@MainActor
final class CodexAppSource: ObservableObject {
    static let shared = CodexAppSource()

    static let folderBookmarkKey = "codexActivityFolderBookmark"
    static let enabledKey = "codexActivityEnabled"
    static let taskNotificationsKey = "codexTaskNotificationsEnabled"

    @Published private(set) var isEnabled: Bool
    /// Off by default: briefly show a finished task on the closed notch.
    @Published private(set) var taskNotificationsEnabled: Bool
    @Published private(set) var hasFolderAccess = false
    @Published private(set) var errorMessage: String?
    /// Recent threads, running first (empty while the source is off or inactive).
    @Published private(set) var activities: [CodexActivity] = []

    /// Called after each scan with the threads that just stopped running.
    var onUpdate: ((_ finished: [CodexActivity]) -> Void)?

    private var lastStatuses: [String: CodexTaskStatus] = [:]
    private var folderURL: URL?
    private var isAccessing = false
    private var refreshTimer: Timer?
    /// The Agents feature is on, so the source may run.
    private var isActive = false

    private init() {
        let defaults = UserDefaults.standard
        isEnabled = Self.initialEnabled(
            stored: defaults.object(forKey: Self.enabledKey) as? Bool,
            hasBookmark: defaults.data(forKey: Self.folderBookmarkKey) != nil
        )
        taskNotificationsEnabled = defaults.bool(forKey: Self.taskNotificationsKey)
    }

    /// The earlier Codex activity defaulted to on but read nothing until a folder was chosen.
    /// So: an explicit choice is kept; without one the source is on only for someone who
    /// already chose a folder, and off for everyone else.
    nonisolated static func initialEnabled(stored: Bool?, hasBookmark: Bool) -> Bool {
        stored ?? hasBookmark
    }

    /// Tasks seen running on the previous scan that have since stopped. The first scan after
    /// connecting has no history, so existing finished tasks never notify.
    nonisolated static func finishedTasks(
        previous: [String: CodexTaskStatus], current: [CodexActivity]
    ) -> [CodexActivity] {
        current.filter { previous[$0.id] == .running && $0.status != .running && $0.status != .idle }
    }

    var hasSavedFolder: Bool {
        UserDefaults.standard.data(forKey: Self.folderBookmarkKey) != nil
    }

    var statusDescription: String {
        guard isEnabled else { return "Off." }
        if let errorMessage { return errorMessage }
        guard hasFolderAccess else { return "Choose the ~/.codex folder to connect." }
        let running = activities.filter { $0.status == .running }.count
        if running == 0 { return "Connected. No Codex tasks are running." }
        return running == 1 ? "1 Codex task is running." : "\(running) Codex tasks are running."
    }

    // MARK: - Lifecycle (driven by AgentsManager)

    func activate() {
        isActive = true
        startIfPossible()
    }

    func deactivate() {
        isActive = false
        stopReading()
    }

    private func startIfPossible() {
        guard isActive, isEnabled else { return }
        if !isAccessing {
            if let folderURL {
                isAccessing = folderURL.startAccessingSecurityScopedResource()
                hasFolderAccess = isAccessing
                errorMessage = isAccessing ? nil : "Codex folder access expired. Choose the folder again."
            } else {
                restoreFolderBookmark()
            }
        }
        refresh()
    }

    private func stopReading() {
        setPolling(false)
        lastStatuses = [:]
        if isAccessing {
            folderURL?.stopAccessingSecurityScopedResource()
            isAccessing = false
        }
        hasFolderAccess = false
        if !activities.isEmpty {
            activities = []
            onUpdate?([])
        }
    }

    /// Polling runs only while there is a connected folder to read.
    private func setPolling(_ active: Bool) {
        if active {
            guard refreshTimer == nil else { return }
            refreshTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
        } else {
            refreshTimer?.invalidate()
            refreshTimer = nil
        }
    }

    // MARK: - Settings

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        if enabled {
            if hasSavedFolder { startIfPossible() } else { chooseCodexFolder() }
        } else {
            stopReading()
        }
    }

    func setTaskNotificationsEnabled(_ enabled: Bool) {
        taskNotificationsEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.taskNotificationsKey)
    }

    func forgetCodexFolder() {
        stopReading()
        folderURL = nil
        errorMessage = nil
        UserDefaults.standard.removeObject(forKey: Self.folderBookmarkKey)
    }

    func chooseCodexFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose the Codex data folder"
        panel.message = "Select ~/.codex. Notchyard will read task titles and turn status only."
        panel.prompt = "Use Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        // The sandbox's homeDirectoryForCurrentUser points to the app container.
        if let user = getpwuid(getuid()), let homePath = user.pointee.pw_dir {
            panel.directoryURL = URL(fileURLWithPath: String(cString: homePath), isDirectory: true)
                .appendingPathComponent(".codex", isDirectory: true)
        }

        guard panel.runModal() == .OK, let selectedFolder = panel.url else { return }
        guard selectedFolder.startAccessingSecurityScopedResource() else {
            errorMessage = "Notchyard could not access that folder. Please choose it again."
            return
        }
        defer { selectedFolder.stopAccessingSecurityScopedResource() }
        guard CodexActivityScanner.containsCodexDatabases(in: selectedFolder) else {
            errorMessage = "That folder does not contain Codex activity databases."
            return
        }
        do {
            let bookmark = try selectedFolder.bookmarkData(
                options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                includingResourceValuesForKeys: nil, relativeTo: nil
            )
            stopReading()
            UserDefaults.standard.set(bookmark, forKey: Self.folderBookmarkKey)
            folderURL = nil
            errorMessage = nil
            startIfPossible()
        } catch {
            errorMessage = "Notchyard could not save access to that folder."
        }
    }

    // MARK: - Reading

    func refresh() {
        guard isActive, isEnabled, let folderURL, isAccessing else {
            stopReading()
            return
        }
        setPolling(true)
        let snapshot = CodexActivityScanner.scan(in: folderURL)
        let finished = Self.finishedTasks(previous: lastStatuses, current: snapshot.activities)
        lastStatuses = Dictionary(snapshot.activities.map { ($0.id, $0.status) }, uniquingKeysWith: { first, _ in first })
        errorMessage = snapshot.errorMessage
        if snapshot.activities != activities || !finished.isEmpty {
            activities = snapshot.activities
            onUpdate?(taskNotificationsEnabled ? finished : [])
        }
    }

    private func restoreFolderBookmark() {
        guard let bookmark = UserDefaults.standard.data(forKey: Self.folderBookmarkKey) else { return }
        do {
            var isStale = false
            let url = try URL(
                resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                relativeTo: nil, bookmarkDataIsStale: &isStale
            )
            guard url.startAccessingSecurityScopedResource() else {
                errorMessage = "Codex folder access expired. Choose the folder again."
                return
            }
            folderURL = url
            isAccessing = true
            hasFolderAccess = true
            if isStale, let refreshed = try? url.bookmarkData(
                options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                includingResourceValuesForKeys: nil, relativeTo: nil
            ) {
                UserDefaults.standard.set(refreshed, forKey: Self.folderBookmarkKey)
            }
        } catch {
            errorMessage = "Codex folder access expired. Choose the folder again."
        }
    }
}

struct CodexActivitySnapshot {
    let activities: [CodexActivity]
    let totalCount: Int
    let errorMessage: String?
}

/// Reads task status from local SQLite indexes and usage metadata from session files.
/// SQLite connections are read-only; session message text is not retained or displayed.
@MainActor
enum CodexActivityScanner {
    private static let maximumActivityAge: TimeInterval = 24 * 60 * 60
    private static let maximumDisplayedActivities = 12
    private static var sessionMap: [String: String] = [:]
    private static var lastSessionMapRefresh = Date.distantPast
    private static var lastSessionMapFolder: URL?

    private static var defaultTitleIndexURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CodexNotch", isDirectory: true)
            .appendingPathComponent("task-titles.json")
    }

    static func containsCodexDatabases(in folder: URL) -> Bool {
        !databaseFiles(in: folder, prefix: "state_").isEmpty
            && !databaseFiles(in: folder, prefix: "thread_history_").isEmpty
    }

    static func scan(in folder: URL, titleIndexURL: URL? = nil) -> CodexActivitySnapshot {
        let titleIndexURL = titleIndexURL ?? defaultTitleIndexURL
        let stateFiles = databaseFiles(in: folder, prefix: "state_")
        let historyFiles = databaseFiles(in: folder, prefix: "thread_history_")
        guard !stateFiles.isEmpty, !historyFiles.isEmpty else {
            return CodexActivitySnapshot(activities: [], totalCount: 0,
                errorMessage: "Codex activity databases were not found. Select ~/.codex.")
        }
        refreshSessionMap(in: folder)
        let cutoff = Int64(Date().timeIntervalSince1970 - maximumActivityAge)
        var turns: [String: (status: CodexTaskStatus, started: Date, updated: Date)] = [:]
        var succeeded = false
        for file in historyFiles {
            let rows = withDatabase(at: file) { database -> [(String, String, Int64, Int64)]? in
                let sql = """
                SELECT thread_id, status, started_at, COALESCE(completed_at, started_at)
                FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY thread_id ORDER BY started_at DESC, rollout_ordinal DESC) AS position
                      FROM thread_turns WHERE started_at >= ?) WHERE position = 1
                """
                var statement: OpaquePointer?
                guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
                      let statement else { return nil }
                defer { sqlite3_finalize(statement) }
                sqlite3_bind_int64(statement, 1, cutoff)
                var rows: [(String, String, Int64, Int64)] = []
                var result = sqlite3_step(statement)
                while result == SQLITE_ROW {
                    if let id = stringValue(statement, column: 0), let status = stringValue(statement, column: 1) {
                        rows.append((id, status, sqlite3_column_int64(statement, 2), sqlite3_column_int64(statement, 3)))
                    }
                    result = sqlite3_step(statement)
                }
                return result == SQLITE_DONE ? rows : nil
            }
            guard let rows = rows ?? nil else { continue }
            succeeded = true
            for (runtimeID, rawStatus, started, updated) in rows {
                let id = sessionMap[runtimeID] ?? runtimeID
                let status: CodexTaskStatus
                switch rawStatus {
                case "inProgress": status = .running
                case "completed": status = .completed
                case "interrupted": status = .interrupted
                case "failed": status = .failed
                default: status = .idle
                }
                let start = Date(timeIntervalSince1970: TimeInterval(started))
                let update = Date(timeIntervalSince1970: TimeInterval(updated))
                if let previous = turns[id] {
                    if previous.status == .running && status != .running { continue }
                    if previous.status == status && previous.started >= start { continue }
                    if status != .running && previous.updated >= update { continue }
                }
                turns[id] = (status, start, update)
            }
        }
        guard succeeded else {
            return CodexActivitySnapshot(activities: [], totalCount: 0,
                errorMessage: "Could not read Codex activity status. Choose ~/.codex again.")
        }
        var titleIndex = (try? Data(contentsOf: titleIndexURL))
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        let oldIndex = titleIndex
        var recent: [String: Date] = [:]
        var excludedIDs = Set<String>()
        for file in stateFiles {
            withDatabase(at: file) { database in
                let sql = "SELECT id, COALESCE(NULLIF(name, ''), title), updated_at, archived, source FROM threads ORDER BY updated_at DESC LIMIT 1000"
                var statement: OpaquePointer?
                guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
                      let statement else { return }
                defer { sqlite3_finalize(statement) }
                while sqlite3_step(statement) == SQLITE_ROW {
                    guard let id = stringValue(statement, column: 0) else { continue }
                    if sqlite3_column_int(statement, 3) != 0 || (stringValue(statement, column: 4)?.contains("\"subagent\"") ?? false) {
                        excludedIDs.insert(id)
                        continue
                    }
                    if let name = stringValue(statement, column: 1)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty {
                        titleIndex[id] = name
                    }
                    recent[id] = Date(timeIntervalSince1970: TimeInterval(sqlite3_column_int64(statement, 2)))
                }
            }
        }
        // Keep titles only for threads Codex still lists or that have recent turns; the index is
        // decoded on every refresh, so it must not grow with every thread ever seen.
        titleIndex = titleIndex.filter { recent[$0.key] != nil || turns[$0.key] != nil }
        if titleIndex != oldIndex, let data = try? JSONEncoder().encode(titleIndex) {
            try? FileManager.default.createDirectory(at: titleIndexURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: titleIndexURL, options: .atomic)
        }
        // Keep running conversations plus the most recently updated conversations.
        let recentIDs = recent.sorted { $0.value > $1.value }.prefix(maximumDisplayedActivities).map(\.key)
        let ids = Set(recentIDs).union(turns.keys).subtracting(excludedIDs)
        let aliases = Dictionary(grouping: sessionMap, by: \.value).mapValues { Set($0.map(\.key)) }
        let activities = ids.map { id -> CodexActivity in
            let turn = turns[id]
            let updated = turn?.updated ?? recent[id] ?? .distantPast
            return CodexActivity(id: id, title: titleIndex[id] ?? "Codex task",
                startedAt: turn?.started ?? updated, updatedAt: updated, status: turn?.status ?? .idle,
                aliases: aliases[id] ?? [])
        }.sorted {
            if ($0.status == .running) != ($1.status == .running) { return $0.status == .running }
            return $0.updatedAt > $1.updatedAt
        }
        return CodexActivitySnapshot(activities: Array(activities.prefix(maximumDisplayedActivities)),
            totalCount: activities.filter { $0.status == .running }.count, errorMessage: nil)
    }

    private static func refreshSessionMap(in folder: URL) {
        guard folder != lastSessionMapFolder || Date().timeIntervalSince(lastSessionMapRefresh) > 10 else { return }
        // Rebuilt from scratch so deleted session files drop out instead of accumulating.
        var sessionMap: [String: String] = [:]
        defer { Self.sessionMap = sessionMap }
        lastSessionMapFolder = folder
        lastSessionMapRefresh = Date()
        for directory in ["sessions", "archived_sessions"] {
            guard let files = FileManager.default.enumerator(at: folder.appendingPathComponent(directory),
                includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for case let file as URL in files where file.pathExtension == "jsonl" {
                // Rollout filenames contain conversationID_runtimeSessionID. Read filenames only.
                let parts = file.deletingPathExtension().lastPathComponent.split(separator: "_")
                guard parts.count == 2 else { continue }
                let conversationID = String(parts[0].suffix(36))
                let runtimeID = String(parts[1])
                if UUID(uuidString: conversationID) != nil, UUID(uuidString: runtimeID) != nil {
                    sessionMap[runtimeID] = conversationID
                }
            }
        }
    }

    private static func databaseFiles(in folder: URL, prefix: String) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]))?.filter {
                $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "sqlite"
            } ?? []
    }

    private static func withDatabase<T>(at file: URL, read: (OpaquePointer) -> T) -> T? {
        var database: OpaquePointer?
        guard sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let database else {
            if let database { sqlite3_close(database) }
            return nil
        }
        defer { sqlite3_close(database) }
        sqlite3_busy_timeout(database, 250)
        return read(database)
    }

    private static func stringValue(_ statement: OpaquePointer, column: Int32) -> String? {
        guard let value = sqlite3_column_text(statement, column) else { return nil }
        return String(cString: UnsafeRawPointer(value).assumingMemoryBound(to: CChar.self))
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}


/// Puts the Codex app's threads next to the hook sessions.
enum AgentSessionMerge {
    /// Threads finished longer ago than this stay out of the notch.
    static let recentWindow: TimeInterval = 2 * 60 * 60

    /// The hook sessions plus a session for each running or recently active Codex app thread
    /// that no hook session (open or ended) reports, matched by the conversation id or one of
    /// its runtime ids. When both report a conversation the hook session is kept; it only
    /// borrows the thread's title if it has none.
    static func merge(
        hookSessions: [AgentSession], endedHookSessions: [AgentSession], appThreads: [CodexActivity], now: Date
    ) -> [AgentSession] {
        var result = hookSessions
        let ended = Set(endedHookSessions.filter { $0.agent == .codex }.map(\.sessionID))
        for thread in appThreads {
            let ids = thread.aliases.union([thread.id])
            if let index = result.firstIndex(where: { $0.agent == .codex && ids.contains($0.sessionID) }) {
                if result[index].title == nil { result[index].title = thread.title }
                continue
            }
            guard ended.isDisjoint(with: ids),
                  thread.status == .running || now.timeIntervalSince(thread.updatedAt) <= recentWindow
            else { continue }
            result.append(AgentSession(codexThread: thread))
        }
        return result
    }
}

extension AgentSession {
    /// Bundle identifier of the Codex desktop app, brought forward for replies.
    static let codexAppBundleIdentifier = "com.openai.codex"

    init(codexThread thread: CodexActivity) {
        self.init(agent: .codex, sessionID: thread.id, startedAt: thread.startedAt, updatedAt: thread.updatedAt)
        source = .codexApp
        title = thread.title
        host = AgentHost(tty: nil, bundleIdentifier: Self.codexAppBundleIdentifier, termProgram: nil)
        switch thread.status {
        case .running: status = .working
        case .interrupted: status = .idle; lastNotice = "Interrupted"
        case .failed: status = .idle; lastNotice = "Failed"
        case .completed, .idle: status = .idle
        }
    }
}
