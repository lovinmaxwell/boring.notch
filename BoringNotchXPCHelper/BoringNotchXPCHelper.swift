//
//  BoringNotchXPCHelper.swift
//  BoringNotchXPCHelper
//
//  Created by Alexander on 2025-11-16.
//

import AppKit
import ApplicationServices
import IOKit
import XPC

class BoringNotchXPCHelper: NSObject, BoringNotchXPCHelperProtocol {
    private weak var connection: NSXPCConnection?

    private let lunarStateQueue = DispatchQueue(label: "BoringNotchXPCHelper.lunar.state")
    private let lunarExecutableURL = URL(fileURLWithPath: "/Applications/Lunar.app/Contents/MacOS/Lunar")
    private var lunarProcess: Process?
    private var lunarPipeHandler: JSONLinesPipeHandler?
    private var lunarStreamTask: Task<Void, Never>?
    private var lunarListener: BoringNotchXPCHelperLunarListener?

    init(connection: NSXPCConnection) {
        self.connection = connection
        super.init()
    }

    override init() {
        super.init()
    }

    // MARK: - System Metrics

    @objc func systemMetrics(_ requestedMetrics: Int, with reply: @escaping (Data) -> Void) {
        let metrics = SystemMetricSampler.sample(
            requesting: BNSystemMetricSelection(rawValue: requestedMetrics)
        )
        reply((try? JSONEncoder().encode(metrics)) ?? Data())
    }

    deinit {
        var processToTerminate: Process?
        var taskToCancel: Task<Void, Never>?
        var pipeHandlerToClose: JSONLinesPipeHandler?

        lunarStateQueue.sync {
            processToTerminate = self.lunarProcess
            self.lunarProcess = nil

            taskToCancel = self.lunarStreamTask
            self.lunarStreamTask = nil

            pipeHandlerToClose = self.lunarPipeHandler
            self.lunarPipeHandler = nil

            self.lunarListener = nil
        }

        taskToCancel?.cancel()
        if let p = processToTerminate, p.isRunning { p.terminate() }
        if let ph = pipeHandlerToClose {
            Task { await ph.close() }
        }
    }

    @objc func isAccessibilityAuthorized(with reply: @escaping (Bool) -> Void) {
        reply(AXIsProcessTrusted())
    }

    @objc func migrateLegacyAppBundle(
        from sourcePath: String,
        to destinationPath: String,
        with reply: @escaping (Bool) -> Void
    ) {
        let sourceURL = URL(fileURLWithPath: sourcePath).standardizedFileURL
        let destinationURL = URL(fileURLWithPath: destinationPath).standardizedFileURL
        let fileManager = FileManager.default

        guard sourceURL.lastPathComponent == BoringNotchAppBundleNames.legacy,
              destinationURL.lastPathComponent == BoringNotchAppBundleNames.current,
              sourceURL.deletingLastPathComponent() == destinationURL.deletingLastPathComponent(),
              fileManager.fileExists(atPath: sourceURL.path),
              !fileManager.fileExists(atPath: destinationURL.path)
        else {
            NSLog("[boringNotch] refused legacy bundle migration for %@ -> %@", sourcePath, destinationPath)
            reply(false)
            return
        }

        do {
            try fileManager.moveItem(at: sourceURL, to: destinationURL)
            NSWorkspace.shared.noteFileSystemChanged(destinationURL.deletingLastPathComponent().path)
            reply(true)
        } catch {
            NSLog("[boringNotch] legacy bundle migration failed for %@: %@", sourcePath, error.localizedDescription)
            reply(false)
        }
    }

    @objc func requestAccessibilityAuthorization() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
    }

    @objc func ensureAccessibilityAuthorization(_ promptIfNeeded: Bool, with reply: @escaping (Bool) -> Void) {
        if AXIsProcessTrusted() {
            reply(true)
            return
        }

        guard promptIfNeeded else {
            reply(false)
            return
        }

        requestAccessibilityAuthorization()

        // macOS posts this on the distributed center when the AX trust database
        // changes, so we wait on it instead of polling AXIsProcessTrusted().
        // Everything below runs on main so `replied` needs no locking.
        DispatchQueue.main.async {
            let center = DistributedNotificationCenter.default()
            var observer: NSObjectProtocol?
            var replied = false
            func finish(_ granted: Bool) {
                guard !replied else { return }
                replied = true
                if let observer { center.removeObserver(observer) }
                reply(granted)
            }

            observer = center.addObserver(forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { _ in
                if AXIsProcessTrusted() { finish(true) }
            }
            // Single safety net in case the notification never arrives.
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(15)) {
                finish(AXIsProcessTrusted())
            }
        }
    }

    // MARK: - Notification Center banners

    private static let watcher = NotificationWatcher()
    /// Held while banners are watched. Between XPC messages launchd treats
    /// the helper as idle and may kill it under memory pressure
    /// (JETSAM_REASON_MEMORY_IDLE_EXIT), which silently ends the watching.
    /// Only touched on the main queue.
    nonisolated(unsafe) private static var holdsWatchingTransaction = false

    @objc func startNotificationWatching(with reply: @escaping (Bool) -> Void) {
        // Capture the delegate for this connection before hopping queues —
        // NSXPCConnection.current() is only valid inside the incoming call.
        //
        // Cast to BoringNotchXPCAppDelegate, not its parent protocol: the
        // proxy's conformance is built from the exact interface the
        // connection was configured with, so casting to the parent can
        // return nil and silently swallow every callback.
        let connection = NSXPCConnection.current()
        let proxy = connection?.remoteObjectProxyWithErrorHandler { error in
            NSLog("[boringNotch] notification callback failed: \(error.localizedDescription)")
        }
        let delegate = proxy as? BoringNotchXPCAppDelegate

        if delegate == nil {
            NSLog("[boringNotch] could not obtain notification delegate proxy — banners will not reach the app")
        }

        DispatchQueue.main.async {
            let watcher = Self.watcher
            watcher.onBanner = { notification in
                delegate?.notificationDidAppear([
                    "token": notification.token,
                    "appName": notification.appName ?? "",
                    "bundleID": notification.bundleID ?? "",
                    "title": notification.title ?? "",
                    "subtitle": notification.subtitle ?? "",
                    "body": notification.body ?? ""
                ])
            }
            let started = watcher.start()
            if started && !Self.holdsWatchingTransaction {
                xpc_transaction_begin()
                Self.holdsWatchingTransaction = true
            }
            NSLog("[boringNotch] notification watcher start -> \(started), AX trusted: \(AXIsProcessTrusted())")
            reply(started)
        }
    }

    @objc func stopNotificationWatching() {
        DispatchQueue.main.async { Self.stopWatching() }
    }

    /// The app quit or crashed. Stop at once: the open transaction keeps the
    /// helper alive for a few seconds after the app is gone, and a banner it
    /// hides in that time would stay off screen once launchd kills it.
    static func appConnectionDidInvalidate() {
        DispatchQueue.main.async { stopWatching() }
        TerminalSessionRegistry.shared.endAll()
    }

    private static func stopWatching() {
        watcher.stop()
        if holdsWatchingTransaction {
            xpc_transaction_end()
            holdsWatchingTransaction = false
        }
    }

    @objc func setNotificationFilter(_ bundleIDs: [String], allApps: Bool) {
        DispatchQueue.main.async {
            Self.watcher.configureFilter(bundleIDs: Set(bundleIDs), allApps: allApps)
        }
    }

    // MARK: - Menu bar

    @objc func readMenuBar(on display: CGRect, menuOwner: Int32, with reply: @escaping ([NSNumber]?, [NSNumber]?, [NSNumber]) -> Void) {
        MenuBarReader.queue.async {
            guard let bar = MenuBarReader.read(display) else {
                reply(nil, nil, [])
                return
            }
            func edges(_ frame: CGRect) -> [NSNumber] {
                [NSNumber(value: frame.minX - display.minX), NSNumber(value: frame.maxX - display.minX)]
            }
            let menus = MenuBarReader.readMenus(of: menuOwner, on: display)
            reply(bar.items.flatMap(edges), bar.overflow.map(edges), menus.flatMap(edges))
        }
    }

    private class KeyboardBrightnessClient {
        private static let keyboardID: UInt64 = 1
        private var clientInstance: NSObject?
        private let getSelector = NSSelectorFromString("brightnessForKeyboard:")
        private let setSelector = NSSelectorFromString("setBrightness:forKeyboard:")

        init() {
            var loaded = false
            let bundlePaths = [
                "/System/Library/PrivateFrameworks/CoreBrightness.framework",
                "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness"
            ]
            for path in bundlePaths where !loaded {
                if let bundle = Bundle(path: path) {
                    loaded = bundle.load()
                }
            }
            if loaded, let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type {
                clientInstance = cls.init()
            }
        }

        func currentBrightness() -> Float? {
            guard let clientInstance,
                  let fn: BrightnessGetter = methodIMP(on: clientInstance, selector: getSelector, as: BrightnessGetter.self)
            else { return nil }
            return fn(clientInstance, getSelector, Self.keyboardID)
        }

        func setBrightness(_ value: Float) -> Bool {
            guard let clientInstance,
                  let fn: BrightnessSetter = methodIMP(on: clientInstance, selector: setSelector, as: BrightnessSetter.self)
            else { return false }
            return fn(clientInstance, setSelector, value, Self.keyboardID).boolValue
        }

        private typealias BrightnessGetter = @convention(c) (NSObject, Selector, UInt64) -> Float
        private typealias BrightnessSetter = @convention(c) (NSObject, Selector, Float, UInt64) -> ObjCBool

        private func methodIMP<T>(on object: NSObject, selector: Selector, as type: T.Type) -> T? {
            guard let cls = object_getClass(object),
                  let method = class_getInstanceMethod(cls, selector)
            else { return nil }
            let imp = method_getImplementation(method)
            return unsafeBitCast(imp, to: type)
        }
    }

    private static let keyboardClient = KeyboardBrightnessClient()

    @objc func currentKeyboardBrightness(with reply: @escaping (NSNumber?) -> Void) {
        reply(Self.keyboardClient.currentBrightness().map { NSNumber(value: $0) })
    }

    @objc func setKeyboardBrightness(_ value: Float, with reply: @escaping (Bool) -> Void) {
        reply(Self.keyboardClient.setBrightness(value))
    }
    // MARK: - Screen Brightness (moved from client app into helper)

    private func brightnessDisplayID() -> CGDirectDisplayID? {
        let mainDisplayID = CGMainDisplayID()
        if controllableBrightness(displayID: mainDisplayID) != nil {
            return mainDisplayID
        }

        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        let allocated = Int(count)
        var ids = [CGDirectDisplayID](repeating: 0, count: allocated)
        CGGetOnlineDisplayList(count, &ids, &count)
        for id in ids where CGDisplayIsBuiltin(id) != 0 {
            if controllableBrightness(displayID: id) != nil {
                return id
            }
        }
        return nil
    }

    @objc func currentScreenBrightness(
        forDisplayID displayNumber: NSNumber,
        with reply: @escaping (NSNumber?, NSNumber?) -> Void
    ) {
        let displayID = CGDirectDisplayID(displayNumber.uint32Value)
        guard let value = readBrightness(displayID: displayID) else {
            reply(nil, nil)
            return
        }
        reply(NSNumber(value: displayID), NSNumber(value: value))
    }

    @objc func setScreenBrightness(
        _ value: Float, forDisplayID displayNumber: NSNumber,
        with reply: @escaping (NSNumber?, NSNumber?) -> Void
    ) {
        let clamped = max(0, min(1, value))
        let displayID = CGDirectDisplayID(displayNumber.uint32Value)
        guard writeBrightness(displayID: displayID, value: clamped),
              let result = readBrightness(displayID: displayID)
        else { reply(nil, nil); return }
        reply(NSNumber(value: displayID), NSNumber(value: result))
    }
    
    @objc func adjustScreenBrightness(
        by value: Float, forDisplayID displayNumber: NSNumber,
        with reply: @escaping (NSNumber?, NSNumber?) -> Void
    ) {
        let displayID = CGDirectDisplayID(displayNumber.uint32Value)
        if displayServicesSetBrightnessSmooth(displayID: displayID, value: value) {
            guard let result = readBrightness(displayID: displayID) else {
                reply(nil, nil)
                return
            }
            reply(NSNumber(value: displayID), NSNumber(value: result))
            return
        }
        if let io = ioServiceFor(displayID: displayID) {
            var ioCurrent: Float = 0
            if IODisplayGetFloatParameter(io, 0, kIODisplayBrightnessKey as CFString, &ioCurrent) == kIOReturnSuccess {
                let target = max(0, min(1, ioCurrent + value))
                let ok = IODisplaySetFloatParameter(io, 0, kIODisplayBrightnessKey as CFString, target) == kIOReturnSuccess
                IOObjectRelease(io)
                guard ok, let result = readBrightness(displayID: displayID) else {
                    reply(nil, nil)
                    return
                }
                reply(NSNumber(value: displayID), NSNumber(value: result))
                return
            }
            IOObjectRelease(io)
        }
        reply(nil, nil)
    }

    // MARK: - External Display Brightness

    @objc func externalDisplayBrightness(_ displayID: UInt32, with reply: @escaping (NSNumber?) -> Void) {
        ExternalDisplayBrightness.shared.read(displayID) { reply($0.map { NSNumber(value: $0) }) }
    }

    @objc func setExternalDisplayBrightness(_ value: Float, displayID: UInt32, with reply: @escaping (Bool) -> Void) {
        ExternalDisplayBrightness.shared.write(value, to: displayID, reply: reply)
    }

    // MARK: - Lunar Events

    @objc func displayIDForBrightness(with reply: @escaping (NSNumber?) -> Void) {
        reply(brightnessDisplayID().map { NSNumber(value: $0) })
    }

    @objc func isLunarAvailable(with reply: @escaping (Bool) -> Void) {
        reply(FileManager.default.isExecutableFile(atPath: lunarExecutableURL.path))
    }

    @objc func startLunarEventStream(with reply: @escaping (Bool) -> Void) {
        lunarStateQueue.async { [weak self] in
            guard let self else {
                reply(false)
                return
            }

            if let lunarProcess = self.lunarProcess, lunarProcess.isRunning {
                reply(true)
                return
            }

            guard FileManager.default.isExecutableFile(atPath: self.lunarExecutableURL.path) else {
                reply(false)
                return
            }

            guard let connection = self.connection else {
                reply(false)
                return
            }

            let listenerProxy = connection.remoteObjectProxyWithErrorHandler { _ in
                self.stopLunarEventStream()
            } as? BoringNotchXPCHelperLunarListener

            guard let listenerProxy else {
                reply(false)
                return
            }

            let process = Process()
            process.executableURL = self.lunarExecutableURL
            process.arguments = ["@", "listen", "--only-user-adjustments", "-j"]

            let pipeHandler = JSONLinesPipeHandler()
            process.standardOutput = pipeHandler.outputPipe
            process.standardError = FileHandle.nullDevice

            process.terminationHandler = { [weak self] _ in
                self?.stopLunarEventStream(reason: "Lunar stream ended")
            }

            do {
                try process.run()
            } catch {
                reply(false)
                return
            }

            self.lunarProcess = process
            self.lunarPipeHandler = pipeHandler
            self.lunarListener = listenerProxy

            let currentPipeHandler = pipeHandler
            self.lunarStreamTask = Task { [weak self] in
                await self?.readLunarEvents(pipeHandler: currentPipeHandler)
            }

            reply(true)
        }
    }

    @objc func stopLunarEventStream() {
        stopLunarEventStream(reason: nil)
    }

    private func stopLunarEventStream(reason: String?) {
        lunarStateQueue.async { [weak self] in
            guard let self else { return }

            self.lunarStreamTask?.cancel()
            self.lunarStreamTask = nil

            if let lunarProcess = self.lunarProcess, lunarProcess.isRunning {
                lunarProcess.terminate()
            }

            self.lunarProcess = nil

            if let pipeHandler = self.lunarPipeHandler {
                pipeHandler.close()
            }

            self.lunarPipeHandler = nil

            if let reason {
                self.lunarListener?.lunarStreamDidStop(reason)
            }

            self.lunarListener = nil
        }
    }

    private func readLunarEvents(pipeHandler: JSONLinesPipeHandler) async {
        await pipeHandler.readJSONLines(as: LunarBrightnessEvent.self) { [weak self] event in
            self?.emitLunarEvent(event)
        }
    }

    private func emitLunarEvent(_ event: LunarBrightnessEvent) {
        let payload = BNLunarBrightnessEvent(
            brightness: event.brightness,
            display: event.display
        )
        lunarStateQueue.async { [weak self] in
            self?.lunarListener?.lunarEventDidUpdate(payload)
        }
    }

    // MARK: - Lunar OSD preference (hideOSD)

    private static let lunarBundleID = "fyi.lunar.Lunar"
    private static let lunarHideOSDKey = "hideOSD"

    @objc func setLunarOSDHidden(_ hide: Bool, with reply: @escaping (Bool) -> Void) {
        let appID = Self.lunarBundleID as CFString
        let key = Self.lunarHideOSDKey as CFString
        let value = hide as CFBoolean
        NSLog("Hide OSD in Lunar: \(hide)")
        CFPreferencesSetValue(key, value, appID, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        let ok = CFPreferencesSynchronize(appID, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        reply(ok)
    }

    // MARK: - Clipboard history paste

    @objc func postPasteKeystroke(with reply: @escaping (Bool) -> Void) {
        guard AXIsProcessTrusted() else {
            reply(false)
            return
        }
        let vKey: CGKeyCode = 0x09 // kVK_ANSI_V
        let source = CGEventSource(stateID: .combinedSessionState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false) else {
            reply(false)
            return
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        reply(true)
    }

    // MARK: - Browser tabs

    /// Finds the tab whose title best matches `title` and selects it; `raise` also brings its window to the front.
    @objc func activateBrowserTab(_ bundleIdentifier: String, matching title: String, raise: Bool, with reply: @escaping (Bool) -> Void) {
        let needle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty, let axApp = browserElement(for: bundleIdentifier) else {
            reply(false)
            return
        }

        var best: (tab: AXUIElement, window: AXUIElement, score: Double)?
        for (window, tabs) in browserTabs(axApp) {
            for tab in tabs {
                let score = matchScore(needle: needle, label: tab.label.lowercased())
                if score > (best?.score ?? 0) {
                    best = (tab.element, window, score)
                }
            }
        }

        guard let best, best.score >= 0.6 else {
            reply(false)
            return
        }
        AXUIElementPerformAction(best.tab, kAXPressAction as CFString)
        if raise {
            AXUIElementPerformAction(best.window, kAXRaiseAction as CFString)
            AXUIElementSetAttributeValue(best.window, kAXMainAttribute as CFString, kCFBooleanTrue)
        }
        reply(true)
    }

    /// The page player's pause button, recognised by its label ("Pause", "Пауза (k)"...), or its play button.
    /// Pages list many "Play" buttons (thumbnails, tracks), so play only counts with the player's "k" shortcut.
    private func findPlayerButton(in window: AXUIElement, pause: Bool) -> AXUIElement? {
        let labels = pause ? ["пауза", "pause", "приостановить"] : ["смотреть", "воспроизвести", "воспроизведение", "play"]
        var visited = 0
        func search(_ element: AXUIElement, depth: Int, inPage: Bool) -> AXUIElement? {
            guard depth < 40, visited < 8000 else { return nil }
            visited += 1
            let role = axString(element, kAXRoleAttribute)
            let page = inPage || role == "AXWebArea"
            if page, role == kAXButtonRole as String {
                let label = (axString(element, kAXDescriptionAttribute) ?? axString(element, kAXTitleAttribute) ?? "").lowercased()
                let isPlayerKey = axString(element, "AXKeyShortcutsValue") == "k" || label.contains("(k)")
                if labels.contains(where: { label.hasPrefix($0) }), pause || isPlayerKey {
                    return element
                }
            }
            for child in axElements(element, kAXChildrenAttribute) {
                if let found = search(child, depth: depth + 1, inPage: page) {
                    return found
                }
            }
            return nil
        }
        return search(window, depth: 0, inPage: false)
    }

    /// Tabs that play audio (Firefox marks them with a sound indicator), in tab order, as JSON
    /// `{"sources": [{"title", "playing"}], "openTabs": [title]}`; `{}` when the app isn't a running browser.
    /// Only the browser's accessibility tree is read, never its profile or session files.
    @objc func listAudioTabs(_ bundleIdentifier: String, with reply: @escaping (Data) -> Void) {
        guard let axApp = browserElement(for: bundleIdentifier) else {
            reply(Data("{}".utf8))
            return
        }
        let allTabs = browserTabs(axApp).flatMap { $0.tabs }
        let sources: [[String: String]] = allTabs.filter(\.hasAudio).map { ["title": $0.label, "playing": "1"] }
        let result: [String: Any] = ["sources": sources, "openTabs": allTabs.map(\.label)]
        reply((try? JSONSerialization.data(withJSONObject: result)) ?? Data("{}".utf8))
    }

    /// Pause buttons pressed per tab, pressed again to resume (they turn into "Play" once pressed)
    private var pausedPlayerButtons: [String: AXUIElement] = [:]

    /// Pauses or resumes the player in the matching tab: 1 paused, 0 resumed, -1 no player button found.
    @objc func toggleBrowserTabPlayback(_ bundleIdentifier: String, matching title: String, with reply: @escaping (Int) -> Void) {
        activateBrowserTab(bundleIdentifier, matching: title, raise: false) { [self] selected in
            guard selected, let axApp = browserElement(for: bundleIdentifier) else {
                reply(-1)
                return
            }
            if let button = pausedPlayerButtons.removeValue(forKey: title),
               AXUIElementPerformAction(button, kAXPressAction as CFString) == .success {
                reply(0)
                return
            }
            // The page of a just-selected tab needs a moment to appear in the tree
            for _ in 0..<6 {
                for window in axElements(axApp, kAXWindowsAttribute) {
                    if let button = findPlayerButton(in: window, pause: true) {
                        AXUIElementPerformAction(button, kAXPressAction as CFString)
                        pausedPlayerButtons[title] = button
                        reply(1)
                        return
                    }
                    if let button = findPlayerButton(in: window, pause: false) {
                        AXUIElementPerformAction(button, kAXPressAction as CFString)
                        reply(0)
                        return
                    }
                }
                Thread.sleep(forTimeInterval: 0.2)
            }
            reply(-1)
        }
    }

    private struct BrowserTab {
        let element: AXUIElement
        let label: String
        let hasAudio: Bool
    }

    /// The accessibility element of a running browser, with its full tree switched on.
    private func browserElement(for bundleIdentifier: String) -> AXUIElement? {
        guard AXIsProcessTrusted(),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first,
              let appURL = app.bundleURL, let webURL = URL(string: "https://example.com"),
              NSWorkspace.shared.urlsForApplications(toOpen: webURL).contains(appURL) else {
            // Only browsers have tabs worth searching
            return nil
        }

        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, 1.0)
        // Switched on once per browser process; the tree takes a moment to build after that
        if !accessibleBrowserPIDs.contains(app.processIdentifier) {
            accessibleBrowserPIDs = accessibleBrowserPIDs.filter { NSRunningApplication(processIdentifier: $0) != nil }
            accessibleBrowserPIDs.insert(app.processIdentifier)
            browserTreeBuilding = true
            // Firefox only exposes its tab strip once an assistive client asks for it (as VoiceOver does);
            // Chromium browsers expose their pages with AXManualAccessibility
            if bundleIdentifier.hasPrefix("org.mozilla.") {
                AXUIElementSetAttributeValue(axApp, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            }
            AXUIElementSetAttributeValue(axApp, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        return axApp
    }

    /// Browsers whose accessibility tree this helper already switched on
    private var accessibleBrowserPIDs: Set<pid_t> = []
    /// Set when a browser's tree was just switched on, so the next tab read waits for it to build
    private var browserTreeBuilding = false

    private func browserTabs(_ axApp: AXUIElement) -> [(window: AXUIElement, tabs: [BrowserTab])] {
        // Waiting only right after switching the tree on: windows without tabs (PiP, popups) would
        // otherwise hold up the helper on every read
        let attempts = browserTreeBuilding ? 8 : 1
        browserTreeBuilding = false
        return axElements(axApp, kAXWindowsAttribute).map { window in
            var tabs: [BrowserTab] = []
            for attempt in 0..<attempts {
                if attempt > 0 { Thread.sleep(forTimeInterval: 0.25) }
                collectTabs(in: window, depth: 0, into: &tabs)
                if !tabs.isEmpty { break }
            }
            return (window, tabs)
        }
    }

    /// 1 when the label contains the whole title, otherwise the share of the title's words found in the label.
    private func matchScore(needle: String, label: String) -> Double {
        if label.contains(needle) { return 1 }
        let words: (String) -> Set<String> = { text in
            Set(text.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count >= 2 })
        }
        let needleWords = words(needle)
        guard !needleWords.isEmpty else { return 0 }
        return Double(needleWords.intersection(words(label)).count) / Double(needleWords.count)
    }

    private func axElements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }

    private func axString(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private func collectTabs(in element: AXUIElement, depth: Int, into tabs: inout [BrowserTab]) {
        guard depth < 12 else { return }
        let role = axString(element, kAXRoleAttribute)
        // Page content can be huge and never contains the tab strip
        if role == "AXWebArea" { return }

        if role == kAXRadioButtonRole as String || axString(element, kAXSubroleAttribute) == "AXTabButton" {
            let label = axString(element, kAXTitleAttribute) ?? axString(element, kAXDescriptionAttribute) ?? ""
            if !label.isEmpty {
                // Firefox adds a sound indicator button ("main-button") to tabs that play audio
                let hasAudio = axElements(element, kAXChildrenAttribute).contains {
                    axString($0, "AXDOMIdentifier") == "main-button"
                }
                tabs.append(BrowserTab(element: element, label: label, hasAudio: hasAudio))
            }
            return
        }

        for child in axElements(element, kAXChildrenAttribute) {
            collectTabs(in: child, depth: depth + 1, into: &tabs)
        }
    }

    // MARK: - Private helpers for DisplayServices / IOKit access
    // This is a write-based capability probe, not a read-only discovery API.
    // The client requests selection only while built-in brightness is enabled.
    private func controllableBrightness(displayID: CGDirectDisplayID) -> Float? {
        guard let current = readBrightness(displayID: displayID),
              writeBrightness(displayID: displayID, value: current)
        else { return nil }
        return current
    }

    private func readBrightness(displayID: CGDirectDisplayID) -> Float? {
        var value: Float = 0
        if displayServicesGetBrightness(displayID: displayID, out: &value) {
            return value
        }
        guard let service = ioServiceFor(displayID: displayID) else { return nil }
        defer { IOObjectRelease(service) }
        guard IODisplayGetFloatParameter(
            service, 0, kIODisplayBrightnessKey as CFString, &value) == kIOReturnSuccess
        else { return nil }
        return value
    }

    private func writeBrightness(displayID: CGDirectDisplayID, value: Float) -> Bool {
        if displayServicesSetBrightness(displayID: displayID, value: value) { return true }
        guard let service = ioServiceFor(displayID: displayID) else { return false }
        defer { IOObjectRelease(service) }
        return IODisplaySetFloatParameter(
            service, 0, kIODisplayBrightnessKey as CFString, value) == kIOReturnSuccess
    }

    private func displayServicesGetBrightness(displayID: CGDirectDisplayID, out: inout Float) -> Bool {
        guard let sym = dlsym(DisplayServicesHandle.handle, "DisplayServicesGetBrightness") else { return false }
        typealias Fn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
        let fn = unsafeBitCast(sym, to: Fn.self)
        var tmp: Float = 0
        let r = fn(displayID, &tmp)
        if r == 0 { out = tmp; return true }
        return false
    }

    private func displayServicesSetBrightness(displayID: CGDirectDisplayID, value: Float) -> Bool {
        guard let sym = dlsym(DisplayServicesHandle.handle, "DisplayServicesSetBrightness") else { return false }
        typealias Fn = @convention(c) (CGDirectDisplayID, Float) -> Int32
        let fn = unsafeBitCast(sym, to: Fn.self)
        return fn(displayID, value) == 0
    }

    private func displayServicesSetBrightnessSmooth(displayID: CGDirectDisplayID, value: Float) -> Bool {
        guard let sym = dlsym(DisplayServicesHandle.handle, "DisplayServicesSetBrightnessSmooth") else { return false }
        typealias Fn = @convention(c) (CGDirectDisplayID, Float) -> Int32
        let fn = unsafeBitCast(sym, to: Fn.self)
        return fn(displayID, value) == 0
    }

    private func ioServiceFor(displayID: CGDirectDisplayID) -> io_service_t? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"), &iterator) == kIOReturnSuccess else { return nil }
        defer { IOObjectRelease(iterator) }

        var matchingService: io_service_t?
        while case let service = IOIteratorNext(iterator), service != 0 {
            let info = IODisplayCreateInfoDictionary(service, 0).takeRetainedValue() as NSDictionary
            if let vendorID = info[kDisplayVendorID] as? UInt32,
               let productID = info[kDisplayProductID] as? UInt32,
               vendorID == CGDisplayVendorNumber(displayID),
               productID == CGDisplayModelNumber(displayID) {
                // Vendor/model does not identify a particular monitor when
                // identical displays are attached. Never choose an arbitrary one.
                if let matchingService {
                    IOObjectRelease(matchingService)
                    IOObjectRelease(service)
                    return nil
                }
                matchingService = service
            } else {
                IOObjectRelease(service)
            }
        }
        return matchingService
    }

    // MARK: - Helper handle for private framework
    private enum DisplayServicesHandle {
        static let handle: UnsafeMutableRawPointer? = {
            let paths = [
                "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
                "/System/Library/PrivateFrameworks/DisplayServices.framework/Versions/Current/DisplayServices"
            ]
            for p in paths {
                if let h = dlopen(p, RTLD_LAZY) { return h }
            }
            return nil
        }()
    }
}

// MARK: - System Metrics

// GPU sampling and the SMC temperature keys are adapted from Stats by
// Serhiy Mytrovtsiy: https://github.com/exelban/stats (MIT License).
// Everything here only reads: IORegistry properties and SMC read commands.
private enum SystemMetricSampler {
    static func sample(requesting selection: BNSystemMetricSelection) -> BNSystemMetricPayload {
        BNSystemMetricPayload(
            gpuUsagePercent: selection.contains(.gpu) ? gpuUsagePercent() : nil,
            cpuTemperatureCelsius: selection.contains(.cpuTemperature)
                ? SMCReadOnly.shared.averageCPUTemperature()
                : nil
        )
    }

    private static func gpuUsagePercent() -> Double? {
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOAccelerator"),
            &iterator
        )
        guard result == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var values: [Double] = []

        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }

            guard
                let statistics = IORegistryEntryCreateCFProperty(
                    entry,
                    "PerformanceStatistics" as CFString,
                    kCFAllocatorDefault,
                    0
                )?.takeRetainedValue() as? [String: Any],
                let usage = statistics["Device Utilization %"] as? NSNumber
                    ?? statistics["GPU Activity(%)"] as? NSNumber
            else { continue }
            values.append(usage.doubleValue)
        }

        return values.max().map { min(max($0, 0), 100) }
    }
}

// MARK: - Lunar Parsing

private struct LunarBrightnessEvent: Decodable, Sendable {
    let brightness: Double
    let display: Int
}
