//
//  TerminalSessions.swift
//  BoringNotchXPCHelper
//
//  Pseudo-terminals running the user's login shell for the app's Terminal workspace.
//  Every session ends when the app's connection closes (the app quit or crashed).
//

import Darwin
import Foundation
import XPC

extension BoringNotchXPCHelper {
    @objc func startTerminalSession(columns: Int, rows: Int, with reply: @escaping (Int) -> Void) {
        guard TerminalSessionLimits.isValidSize(columns: columns, rows: rows) else {
            reply(0)
            return
        }
        // Capture the callback proxy now: NSXPCConnection.current() is only valid inside the call.
        let proxy = NSXPCConnection.current()?.remoteObjectProxyWithErrorHandler { error in
            NSLog("[Notchyard] terminal callback failed: \(error.localizedDescription)")
        }
        guard let listener = proxy as? BoringNotchXPCAppDelegate else {
            reply(0)
            return
        }
        TerminalSessionRegistry.shared.start(columns: columns, rows: rows, listener: listener, reply: reply)
    }

    @objc func writeTerminalInput(_ data: Data, session: Int) {
        guard TerminalSessionLimits.isValidSessionID(session), TerminalSessionLimits.isValidInput(data) else { return }
        TerminalSessionRegistry.shared.write(data, to: session)
    }

    @objc func resizeTerminalSession(_ session: Int, columns: Int, rows: Int) {
        guard TerminalSessionLimits.isValidSessionID(session),
              TerminalSessionLimits.isValidSize(columns: columns, rows: rows)
        else { return }
        TerminalSessionRegistry.shared.resize(session, columns: columns, rows: rows)
    }

    @objc func endTerminalSession(_ session: Int) {
        guard TerminalSessionLimits.isValidSessionID(session) else { return }
        TerminalSessionRegistry.shared.end(session)
    }
}

/// All state lives on one serial queue.
final class TerminalSessionRegistry: @unchecked Sendable {
    static let shared = TerminalSessionRegistry()

    private let queue = DispatchQueue(label: "dev.lovinmaxwell.notchyard.helper.terminal")
    private var sessions: [Int: TerminalPTYSession] = [:]
    private var nextID = 1
    /// Held while any shell runs, so launchd does not reclaim the helper as idle.
    private var holdsTransaction = false

    func start(columns: Int, rows: Int, listener: BoringNotchXPCAppDelegate, reply: @escaping (Int) -> Void) {
        queue.async {
            guard self.sessions.count < TerminalSessionLimits.maximumSessions else {
                reply(0)
                return
            }
            let id = self.nextID
            guard let session = TerminalPTYSession(
                id: id, columns: columns, rows: rows, queue: self.queue, listener: listener,
                onFinish: { [weak self] id in self?.remove(id) }
            ) else {
                reply(0)
                return
            }
            self.nextID += 1
            self.sessions[id] = session
            if !self.holdsTransaction {
                xpc_transaction_begin()
                self.holdsTransaction = true
            }
            session.resume()
            reply(id)
        }
    }

    func write(_ data: Data, to id: Int) {
        queue.async { self.sessions[id]?.write(data) }
    }

    func resize(_ id: Int, columns: Int, rows: Int) {
        queue.async { self.sessions[id]?.resize(columns: columns, rows: rows) }
    }

    func end(_ id: Int) {
        queue.async { self.sessions[id]?.hangUp() }
    }

    /// The app's connection closed: hang up every shell.
    func endAll() {
        queue.async { self.sessions.values.forEach { $0.hangUp() } }
    }

    /// Called on `queue` once a session's shell has exited and been reaped.
    private func remove(_ id: Int) {
        sessions[id] = nil
        if sessions.isEmpty && holdsTransaction {
            xpc_transaction_end()
            holdsTransaction = false
        }
    }
}

/// One shell on one pseudo-terminal. Used only on the registry's queue.
private final class TerminalPTYSession {
    let id: Int
    private let pid: pid_t
    private let master: Int32
    private let queue: DispatchQueue
    private let listener: BoringNotchXPCAppDelegate
    private let onFinish: (Int) -> Void
    private var readSource: DispatchSourceRead?
    private var exitSource: DispatchSourceProcess?
    private var readSuspended = false
    private var pending = Data()
    private var unansweredOutput = 0
    private var finished = false
    private var killTimer: DispatchWorkItem?

    init?(
        id: Int, columns: Int, rows: Int, queue: DispatchQueue,
        listener: BoringNotchXPCAppDelegate, onFinish: @escaping (Int) -> Void
    ) {
        guard let launch = ShellLaunch.current() else { return nil }
        var size = winsize(ws_row: UInt16(rows), ws_col: UInt16(columns), ws_xpixel: 0, ws_ypixel: 0)
        var masterFD: Int32 = -1
        // Everything the child touches is prepared before fork: between fork and exec it
        // may only make async-signal-safe calls.
        let highestFD = min(Int32(getdtablesize()), 4096)
        var noSignals = sigset_t()
        sigemptyset(&noSignals)
        let defaultSignals: [Int32] = [SIGHUP, SIGINT, SIGQUIT, SIGPIPE, SIGTERM, SIGCHLD, SIGTSTP, SIGTTIN, SIGTTOU]
        let child = launch.withCStrings { path, argv, envp, home in
            forkpty(&masterFD, nil, nil, &size).flatMapChild {
                var fd: Int32 = 3
                while fd < highestFD {
                    close(fd)
                    fd += 1
                }
                // The shell starts with default signal handling, whatever the helper changed.
                sigprocmask(SIG_SETMASK, &noSignals, nil)
                for number in defaultSignals {
                    signal(number, SIG_DFL)
                }
                if chdir(home) != 0 { _ = chdir("/") }
                execve(path, argv, envp)
                _exit(127)
            }
        }
        guard child > 0, masterFD >= 0 else {
            if masterFD >= 0 { close(masterFD) }
            return nil
        }
        _ = fcntl(masterFD, F_SETFD, FD_CLOEXEC)
        _ = fcntl(masterFD, F_SETFL, fcntl(masterFD, F_GETFL) | O_NONBLOCK)
        self.id = id
        self.pid = child
        self.master = masterFD
        self.queue = queue
        self.listener = listener
        self.onFinish = onFinish
    }

    func resume() {
        let read = DispatchSource.makeReadSource(fileDescriptor: master, queue: queue)
        read.setEventHandler { [weak self] in self?.readAvailable() }
        readSource = read
        read.resume()

        let exit = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
        exit.setEventHandler { [weak self] in self?.shellExited() }
        exitSource = exit
        exit.resume()
    }

    func write(_ data: Data) {
        guard !finished else { return }
        data.withUnsafeBytes { raw in
            guard var pointer = raw.baseAddress else { return }
            var remaining = raw.count
            var attempts = 0
            while remaining > 0 && attempts < 64 {
                let written = Darwin.write(master, pointer, remaining)
                if written > 0 {
                    remaining -= written
                    pointer += written
                } else if written < 0 && (errno == EAGAIN || errno == EINTR) {
                    // The shell is not reading; give it a moment rather than drop keystrokes.
                    attempts += 1
                    usleep(2_000)
                } else {
                    return
                }
            }
        }
    }

    func resize(columns: Int, rows: Int) {
        guard !finished else { return }
        var size = winsize(ws_row: UInt16(rows), ws_col: UInt16(columns), ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(master, TIOCSWINSZ, &size)
    }

    /// SIGHUP to the shell (which passes it on to its jobs), SIGKILL if it is still there later.
    func hangUp() {
        guard !finished, killTimer == nil else { return }
        kill(pid, SIGHUP)
        let timer = DispatchWorkItem { [weak self] in
            guard let self, !self.finished else { return }
            kill(-self.pid, SIGKILL)
            kill(self.pid, SIGKILL)
        }
        killTimer = timer
        queue.asyncAfter(deadline: .now() + 3, execute: timer)
    }

    /// Reads what the terminal holds. Output goes to the app at once when the app has answered
    /// the previous chunk; otherwise it collects here and leaves as one message with the next
    /// answer, so a fast stream becomes a few large messages instead of thousands of tiny ones.
    private func readAvailable() {
        guard !finished else { return }
        let closed = drainTerminal()
        if unansweredOutput == 0 { flushPending() }
        if closed || pending.count >= TerminalSessionLimits.maximumPendingOutput { pauseReading() }
    }

    /// Appends everything readable to `pending`. Returns true at EOF or EIO (every process holding
    /// the terminal has closed it).
    private func drainTerminal() -> Bool {
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while pending.count < TerminalSessionLimits.maximumPendingOutput {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(master, $0.baseAddress, $0.count) }
            if count > 0 {
                pending.append(contentsOf: buffer[0..<count])
            } else {
                return count == 0 || (errno != EAGAIN && errno != EINTR)
            }
        }
        return false
    }

    private func flushPending() {
        guard !pending.isEmpty else { return }
        let data = pending
        pending = Data()
        unansweredOutput += 1
        listener.terminalSessionDidOutput(id, data: data) { [weak self, queue] in
            queue.async { self?.outputAnswered() }
        }
    }

    private func outputAnswered() {
        unansweredOutput = max(0, unansweredOutput - 1)
        guard !finished, unansweredOutput == 0 else { return }
        flushPending()
        if readSuspended && pending.isEmpty {
            readSuspended = false
            readSource?.resume()
        }
    }

    private func pauseReading() {
        guard !readSuspended else { return }
        readSuspended = true
        readSource?.suspend()
    }

    private func shellExited() {
        var status: Int32 = 0
        let reaped = waitpid(pid, &status, WNOHANG)
        guard reaped == pid || (reaped < 0 && errno == ECHILD) else { return }
        // Hand over what the shell wrote last, then stop.
        var full = true
        while full {
            _ = drainTerminal()
            full = pending.count >= TerminalSessionLimits.maximumPendingOutput
            flushPending()
        }
        finish(status: status)
    }

    private func finish(status: Int32) {
        guard !finished else { return }
        finished = true
        killTimer?.cancel()
        exitSource?.cancel()
        if let readSource {
            // A suspended source must be resumed before it can be cancelled.
            if readSuspended { readSource.resume() }
            readSource.cancel()
        }
        close(master)
        listener.terminalSessionDidEnd(id, status: status)
        onFinish(id)
    }
}

private extension pid_t {
    /// Runs `body` in the forked child (it must not return); passes the parent's result through.
    func flatMapChild(_ body: () -> Never) -> pid_t {
        if self == 0 { body() }
        return self
    }
}

/// The user's login shell, its arguments and a clean environment.
struct ShellLaunch {
    let path: String
    let arguments: [String]
    let environment: [String]
    let home: String

    static func current() -> ShellLaunch? {
        guard let entry = getpwuid(getuid()) else { return nil }
        let home = String(cString: entry.pointee.pw_dir)
        let user = String(cString: entry.pointee.pw_name)
        let configured = entry.pointee.pw_shell.map { String(cString: $0) } ?? ""
        let shell = isUsableShell(configured) ? configured : "/bin/zsh"
        let name = (shell as NSString).lastPathComponent
        return ShellLaunch(
            path: shell,
            // A leading dash makes it a login shell, which reads the user's profile (PATH and so on).
            arguments: ["-" + name],
            environment: environment(home: home, user: user, shell: shell),
            home: home
        )
    }

    /// A shell listed in /etc/shells that exists and can be run.
    static func isUsableShell(_ path: String) -> Bool {
        guard path.hasPrefix("/"), access(path, X_OK) == 0,
              let listed = try? String(contentsOfFile: "/etc/shells", encoding: .utf8)
        else { return false }
        return listed.split(whereSeparator: \.isNewline).contains { $0.trimmingCharacters(in: .whitespaces) == path }
    }

    static func environment(home: String, user: String, shell: String) -> [String] {
        let inherited = ProcessInfo.processInfo.environment
        let language = inherited["LANG"].flatMap { $0.isEmpty ? nil : $0 }
            ?? (Locale.current.identifier.replacingOccurrences(of: "-", with: "_")
                .split(separator: "@").first.map(String.init) ?? "en_US") + ".UTF-8"
        return [
            "TERM=xterm-256color",
            "COLORTERM=truecolor",
            "TERM_PROGRAM=Notchyard",
            "HOME=\(home)",
            "USER=\(user)",
            "LOGNAME=\(user)",
            "SHELL=\(shell)",
            "PATH=/usr/bin:/bin:/usr/sbin:/sbin",
            "LANG=\(language)",
            "TMPDIR=\(inherited["TMPDIR"] ?? NSTemporaryDirectory())",
        ]
    }

    /// Calls `body` with C strings that stay valid for the whole call.
    func withCStrings<R>(
        _ body: (
            UnsafePointer<CChar>, UnsafePointer<UnsafeMutablePointer<CChar>?>,
            UnsafePointer<UnsafeMutablePointer<CChar>?>, UnsafePointer<CChar>
        ) -> R
    ) -> R {
        let argv = arguments.map { strdup($0) } + [nil]
        let envp = environment.map { strdup($0) } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }
        return path.withCString { path in
            home.withCString { home in
                argv.withUnsafeBufferPointer { argv in
                    envp.withUnsafeBufferPointer { envp in
                        body(path, argv.baseAddress!, envp.baseAddress!, home)
                    }
                }
            }
        }
    }
}
