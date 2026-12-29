//
//  TerminalSessionController.swift
//  Notchyard
//
//  The Terminal workspace's one shell session: started through the helper while the workspace
//  is on, kept while other workspaces are shown, ended when it is switched off or the app quits.
//

import AppKit
import Combine
import Defaults
import Foundation

extension Defaults.Keys {
    /// The Terminal workspace (a shell run by the helper). Off by default.
    static let showTerminalTab = Key<Bool>("showTerminalTab", default: false)
    static let terminalFontSize = Key<Double>("terminalFontSize", default: 11)
}

enum TerminalSessionState: Equatable {
    case idle
    case starting
    case running
    /// The shell exited with this status (as returned by waitpid).
    case exited(Int32)
    case failed
}

@MainActor
final class TerminalSessionController: ObservableObject {
    static let shared = TerminalSessionController()

    @Published private(set) var state = TerminalSessionState.idle
    @Published private(set) var title = ""

    let emulator = TerminalEmulator(columns: 80, rows: 24)
    /// Called after the screen changed, for the view to redraw.
    var onScreenUpdate: (() -> Void)?

    private var sessionID: Int?
    /// Output (and an exit) that arrived before the helper's reply naming the new session.
    private var earlyOutput: [(session: Int, data: Data)] = []
    private var earlyEnd: (session: Int, status: Int32)?
    private var cancellables: Set<AnyCancellable> = []

    private init() {
        Defaults.publisher(.showTerminalTab, options: [])
            .sink { [weak self] change in
                guard !change.newValue else { return }
                Task { @MainActor in self?.end() }
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .xpcHelperConnectionLost)
            .sink { [weak self] _ in
                Task { @MainActor in self?.helperConnectionLost() }
            }
            .store(in: &cancellables)
    }

    /// Starts the shell if the workspace is on and none is running.
    func startIfNeeded() {
        guard Defaults[.showTerminalTab] else { return }
        switch state {
        case .idle, .exited, .failed: start()
        case .starting, .running: break
        }
    }

    private func start() {
        state = .starting
        earlyOutput.removeAll()
        earlyEnd = nil
        let columns = emulator.columns
        let rows = emulator.rows
        Task {
            let id = await XPCHelperClient.shared.startTerminalSession(columns: columns, rows: rows)
            guard state == .starting else {
                if id > 0 { XPCHelperClient.shared.endTerminalSession(id) }
                return
            }
            guard id > 0 else {
                state = .failed
                return
            }
            sessionID = id
            state = .running
            let early = earlyOutput
            earlyOutput.removeAll()
            for chunk in early where chunk.session == id { receive(chunk.data, session: id) }
            if let earlyEnd, earlyEnd.session == id {
                self.earlyEnd = nil
                sessionEnded(id, status: earlyEnd.status)
                return
            }
            // The screen may have changed size while the shell started.
            if emulator.columns != columns || emulator.rows != rows {
                XPCHelperClient.shared.resizeTerminalSession(id, columns: emulator.columns, rows: emulator.rows)
            }
        }
    }

    /// Hangs up the shell.
    func end() {
        if let sessionID { XPCHelperClient.shared.endTerminalSession(sessionID) }
        sessionID = nil
        if state != .idle { state = .idle }
    }

    func restart() {
        end()
        emulator.feed("\u{1B}c")
        onScreenUpdate?()
        startIfNeeded()
    }

    /// Sends keyboard input or pasted text to the shell.
    func send(_ bytes: [UInt8]) {
        guard let sessionID, state == .running, !bytes.isEmpty else { return }
        var start = 0
        while start < bytes.count {
            let end = min(start + TerminalSessionLimits.maximumInputBytes, bytes.count)
            XPCHelperClient.shared.writeTerminalInput(Data(bytes[start..<end]), session: sessionID)
            start = end
        }
    }

    func resize(columns: Int, rows: Int) {
        guard TerminalSessionLimits.isValidSize(columns: columns, rows: rows),
              columns != emulator.columns || rows != emulator.rows
        else { return }
        emulator.resize(columns: columns, rows: rows)
        onScreenUpdate?()
        if let sessionID, state == .running {
            XPCHelperClient.shared.resizeTerminalSession(sessionID, columns: columns, rows: rows)
        }
    }

    // MARK: - From the helper

    func receive(_ data: Data, session: Int) {
        guard session == sessionID else {
            if sessionID == nil && state == .starting { earlyOutput.append((session, data)) }
            return
        }
        emulator.feed(data)
        let responses = emulator.takeResponses()
        if !responses.isEmpty { send(responses) }
        if title != emulator.title { title = emulator.title }
        onScreenUpdate?()
    }

    func sessionEnded(_ session: Int, status: Int32) {
        guard session == sessionID else {
            if sessionID == nil && state == .starting { earlyEnd = (session, status) }
            return
        }
        sessionID = nil
        state = .exited(status)
    }

    private func helperConnectionLost() {
        // The helper's shells end with its connection.
        guard sessionID != nil || state == .starting else { return }
        sessionID = nil
        state = .failed
    }
}

// MARK: - Helper calls

extension XPCHelperClient {
    func startTerminalSession(columns: Int, rows: Int) async -> Int {
        guard TerminalSessionLimits.isValidSize(columns: columns, rows: rows) else { return 0 }
        do {
            let service = ensureRemoteService()
            return try await service.withContinuation { service, continuation in
                service.startTerminalSession(columns: columns, rows: rows) { id in
                    continuation.resume(returning: id)
                }
            }
        } catch {
            return 0
        }
    }

    func writeTerminalInput(_ data: Data, session: Int) {
        guard TerminalSessionLimits.isValidSessionID(session), TerminalSessionLimits.isValidInput(data) else { return }
        orderedProxy()?.writeTerminalInput(data, session: session)
    }

    func resizeTerminalSession(_ session: Int, columns: Int, rows: Int) {
        guard TerminalSessionLimits.isValidSessionID(session),
              TerminalSessionLimits.isValidSize(columns: columns, rows: rows)
        else { return }
        orderedProxy()?.resizeTerminalSession(session, columns: columns, rows: rows)
    }

    func endTerminalSession(_ session: Int) {
        guard TerminalSessionLimits.isValidSessionID(session) else { return }
        orderedProxy()?.endTerminalSession(session)
    }
}

extension NotificationXPCDelegate {
    // Delivered on the connection's queue; the main queue keeps the chunks in order.
    func terminalSessionDidOutput(_ session: Int, data: Data, with reply: @escaping () -> Void) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                TerminalSessionController.shared.receive(data, session: session)
            }
            reply()
        }
    }

    func terminalSessionDidEnd(_ session: Int, status: Int32) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                TerminalSessionController.shared.sessionEnded(session, status: status)
            }
        }
    }
}
