//
//  SystemNotificationManager.swift
//  boringNotch
//
import AppKit
import Combine
import Defaults

struct SystemNotification: Identifiable, Equatable {
    let id: String
    let appName: String?
    let bundleID: String?
    let title: String?
    let subtitle: String?
    let body: String?
    let receivedAt: Date
}

/// A mirrored notification kept for the Notifications tab.
struct NotificationHistoryEntry: Identifiable, Equatable {
    let notification: SystemNotification
    var isRead = false

    var id: String { notification.id }
}

@MainActor
final class SystemNotificationManager: ObservableObject {
    static let shared = SystemNotificationManager()

    @Published private(set) var activeNotification: SystemNotification?
    @Published private(set) var queuedNotifications: [SystemNotification] = []
    /// Newest first. Filled only while the Notifications tab is enabled; memory only.
    @Published private(set) var history: [NotificationHistoryEntry] = []

    private let queueLimit = 5
    private let historyLimit = 200
    private var historyEnabledCancellable: AnyCancellable?
    private var dismissTask: Task<Void, Never>?
    private var notificationObserver: NSObjectProtocol?
    private var helperLostObserver: NSObjectProtocol?
    private var isUserPresent = false
    private var isWatching = false

    /// True while the notch is open only because a notification arrived
    /// (notificationAutoExpand). The expanded view must not count that as the
    /// user being present, or the countdown would never run.
    private(set) var isAutoPresenting = false

    /// The notification whose card has a reply or an attachment in progress.
    /// It stays on screen, and the notch open, until that ends.
    private(set) var composingNotificationID: String?

    /// 0 keeps the notification until the user dismisses it.
    private var displayDuration: TimeInterval {
        Defaults[.notificationDisplayDuration]
    }

    private init() {
        notificationObserver = NotificationCenter.default.addObserver(
            forName: .systemNotificationDidAppear, object: nil, queue: .main
        ) { [weak self] note in
            guard let payload = note.userInfo as? [String: String] else { return }
            Task { @MainActor in self?.add(payload) }
        }
        helperLostObserver = NotificationCenter.default.addObserver(
            forName: .xpcHelperConnectionLost, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.restartAfterHelperLoss() }
        }
        historyEnabledCancellable = Defaults.publisher(.notificationHistoryEnabled, options: [])
            .sink { [weak self] change in
                guard !change.newValue else { return }
                Task { @MainActor in self?.clearHistory() }
            }
    }

    deinit {
        if let notificationObserver {
            NotificationCenter.default.removeObserver(notificationObserver)
        }
        if let helperLostObserver {
            NotificationCenter.default.removeObserver(helperLostObserver)
        }
    }

    func start() async {
        guard await XPCHelperClient.shared.isAccessibilityAuthorized() else { return }
        isWatching = true
        updateFilter()
        _ = await XPCHelperClient.shared.startNotificationWatching()
    }

    func stop() {
        isWatching = false
        XPCHelperClient.shared.stopNotificationWatching()
        queuedNotifications.removeAll()
        isUserPresent = false
        dismissActive()
    }

    /// The banner watcher lives in the helper and died with it. Start it
    /// again; the short pause keeps a helper that keeps crashing from being
    /// relaunched in a tight loop.
    private func restartAfterHelperLoss() async {
        guard isWatching else { return }
        try? await Task.sleep(for: .seconds(1))
        guard isWatching else { return }
        await start()
    }

    func beginAutoPresentation() {
        isAutoPresenting = true
    }

    func holdActive() {
        // The pointer is on the notch: from here on it behaves like a notch
        // the user opened, whether or not it opened on its own.
        isAutoPresenting = false
        isUserPresent = true
        dismissTask?.cancel()
        dismissTask = nil
    }

    func beginComposing(_ id: String) {
        guard activeNotification?.id == id else { return }
        composingNotificationID = id
        holdActive()
    }

    func endComposing(_ id: String) {
        guard composingNotificationID == id else { return }
        composingNotificationID = nil
    }

    func resumeDismiss(after delay: TimeInterval = 2) {
        if let composingNotificationID, composingNotificationID == activeNotification?.id { return }
        isUserPresent = false
        queuedNotifications.removeAll()
        guard let notification = activeNotification, displayDuration > 0 else { return }
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.dismissActive(token: notification.id)
        }
    }

    func dismissActive(token: String? = nil) {
        guard token == nil || activeNotification?.id == token else { return }
        dismissTask?.cancel()
        dismissTask = nil
        isAutoPresenting = false
        if composingNotificationID == activeNotification?.id {
            composingNotificationID = nil
        }
        activeNotification = nil
        if isUserPresent {
            promoteNext()
        } else {
            queuedNotifications.removeAll()
        }
    }

    func markRead(_ id: String) {
        guard let index = history.firstIndex(where: { $0.id == id }), !history[index].isRead else { return }
        history[index].isRead = true
    }

    func markAllRead() {
        guard history.contains(where: { !$0.isRead }) else { return }
        history = history.map { entry in
            var entry = entry
            entry.isRead = true
            return entry
        }
    }

    func clearHistory() {
        guard !history.isEmpty else { return }
        history.removeAll()
    }

    private func record(_ notification: SystemNotification) {
        guard Defaults[.notificationHistoryEnabled],
              !history.contains(where: { $0.id == notification.id }) else { return }
        history.insert(NotificationHistoryEntry(notification: notification), at: 0)
        if history.count > historyLimit {
            history.removeLast(history.count - historyLimit)
        }
    }

    func showNextQueued() {
        guard isUserPresent, let next = queuedNotifications.first else { return }
        if let activeNotification {
            queuedNotifications.append(activeNotification)
        }
        queuedNotifications.removeFirst()
        show(next)
    }

    func open(_ notification: SystemNotification) async -> Bool {
        let workspace = NSWorkspace.shared

        for bundleID in candidateBundleIDs(for: notification) {
            let running = workspace.runningApplications.first { application in
                guard !application.isTerminated,
                      let applicationBundleID = application.bundleIdentifier else { return false }
                return normalizeBundleIdentifier(applicationBundleID) == bundleID
            }

            if let running {
                if running.activate(options: [.activateAllWindows]) {
                    return true
                }
                if let appURL = running.bundleURL,
                   await launchApplication(at: appURL) {
                    return true
                }
            }

            if let appURL = workspace.urlForApplication(withBundleIdentifier: bundleID),
               await launchApplication(at: appURL) {
                return true
            }
        }

        return false
    }

    private func add(_ payload: [String: String]) {
        guard let token = payload["token"], !token.isEmpty else { return }
        let appName = nonEmpty(payload["appName"])
        var bundleID = nonEmpty(payload["bundleID"]).map {
            normalizeBundleIdentifier($0.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        // The helper only has the banner's display name and can miss when the
        // source is a helper process or is no longer running. Re-resolve here
        // so both the icon and launch action get the real application.
        if bundleID.map(isLaunchable) != true,
           let appName,
           let resolved = BundleIDResolver.shared.bundleID(forAppNamed: appName) {
            let resolved = normalizeBundleIdentifier(resolved)
            bundleID = resolved
        }

        let notification = SystemNotification(
            id: token,
            appName: appName,
            bundleID: bundleID,
            title: nonEmpty(payload["title"]),
            subtitle: nonEmpty(payload["subtitle"]),
            body: nonEmpty(payload["body"]),
            receivedAt: Date()
        )
        guard isAllowed(notification) else { return }
        record(notification)
        guard activeNotification == nil else {
            guard isUserPresent else {
                show(notification)
                return
            }
            guard !queuedNotifications.contains(where: { $0.id == notification.id }) else { return }
            queuedNotifications.append(notification)
            if queuedNotifications.count > queueLimit {
                queuedNotifications.removeFirst()
            }
            return
        }
        show(notification)
    }

    private func show(_ notification: SystemNotification) {
        dismissTask?.cancel()
        activeNotification = notification
        scheduleDismiss(for: notification.id)
    }

    private func scheduleDismiss(for token: String) {
        let duration = displayDuration
        guard duration > 0 else { return }
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            await self?.dismissActive(token: token)
        }
    }

    private func promoteNext() {
        guard activeNotification == nil, !queuedNotifications.isEmpty else { return }
        show(queuedNotifications.removeFirst())
    }

    func updateFilter() {
        XPCHelperClient.shared.setNotificationFilter(
            bundleIDs: mirroredBundleIDs,
            allApps: Defaults[.notificationsFromAllApps]
        )
    }

    /// The apps picked in Settings plus the chat apps whose message cards
    /// are switched on.
    private var mirroredBundleIDs: Set<String> {
        Defaults[.notificationAllowedApps].union(MessageApp.bundleIDs(enabled: MessageApp.enabledApps))
    }

    private func isAllowed(_ notification: SystemNotification) -> Bool {
        if Defaults[.notificationsFromAllApps] { return true }
        let allowed = mirroredBundleIDs
        if let bundleID = notification.bundleID {
            return allowed.contains(bundleID)
        }
        guard let appName = notification.appName.map(BundleIDResolver.normalizedAppName),
              !appName.isEmpty else {
            return false
        }
        return allowed.contains { bundleID in
            guard let lastComponent = bundleID.split(separator: ".").last else { return false }
            return appName == BundleIDResolver.normalizedAppName(String(lastComponent))
        }
    }

    private func candidateBundleIDs(for notification: SystemNotification) -> [String] {
        let resolved: String?
        if let bundleID = notification.bundleID, isLaunchable(bundleID) {
            resolved = nil
        } else {
            resolved = notification.appName.flatMap {
                BundleIDResolver.shared.bundleID(forAppNamed: $0)
            }
        }
        return Self.bundleIDCandidates(for: notification, resolvedBundleID: resolved)
    }

    nonisolated static func bundleIDCandidates(
        for notification: SystemNotification,
        resolvedBundleID: String? = nil
    ) -> [String] {
        var result: [String] = []
        for candidate in [notification.bundleID, resolvedBundleID].compactMap({ $0 }) {
            let normalized = normalizeBundleIdentifier(candidate)
            guard !normalized.isEmpty, !result.contains(normalized) else { continue }
            result.append(normalized)
        }
        return result
    }

    private func isLaunchable(_ bundleID: String) -> Bool {
        let workspace = NSWorkspace.shared
        return workspace.urlForApplication(withBundleIdentifier: bundleID) != nil
            || workspace.runningApplications.contains { application in
                guard !application.isTerminated,
                      let applicationBundleID = application.bundleIdentifier else { return false }
                return normalizeBundleIdentifier(applicationBundleID) == bundleID
            }
    }

    private func launchApplication(at appURL: URL) async -> Bool {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.addsToRecentItems = false
        do {
            _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
            return true
        } catch {
            return false
        }
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }
}
