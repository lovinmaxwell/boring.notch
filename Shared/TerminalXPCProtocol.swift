//
//  TerminalXPCProtocol.swift
//  Notchyard
//
//  The helper side of the Terminal workspace: the helper owns the pseudo-terminal and the
//  user's login shell (the sandboxed app cannot start one) and streams bytes both ways.
//  The app only calls these while the Terminal workspace is switched on.
//

import Foundation

@objc protocol BoringNotchXPCHelperTerminalProtocol {
    /// Starts the user's login shell in their home folder on a new pseudo-terminal of the given
    /// size. Replies the new session's id, or 0 when the size is refused or the shell did not start.
    func startTerminalSession(columns: Int, rows: Int, with reply: @escaping (Int) -> Void)
    /// Sends keyboard input (UTF-8 bytes) to a session.
    func writeTerminalInput(_ data: Data, session: Int)
    /// Tells a session's programs the terminal's new size.
    func resizeTerminalSession(_ session: Int, columns: Int, rows: Int)
    /// Hangs up a session's shell.
    func endTerminalSession(_ session: Int)
}

/// Callbacks from the helper to the app.
@objc protocol BoringNotchXPCAppTerminalListener {
    /// Output of a session. The app replies once it has taken the bytes, which paces the helper
    /// (until then it collects further output, and stops reading the terminal when too much waits).
    func terminalSessionDidOutput(_ session: Int, data: Data, with reply: @escaping () -> Void)
    /// A session's shell exited (`status` as returned by waitpid) or was ended.
    func terminalSessionDidEnd(_ session: Int, status: Int32)
}

/// Argument limits both ends check.
enum TerminalSessionLimits {
    static let columns = 2...1000
    static let rows = 1...500
    /// Largest input chunk the app sends in one call.
    static let maximumInputBytes = 64 * 1024
    /// Most shells the helper keeps at once.
    static let maximumSessions = 4
    /// Output the helper collects while the app is busy before it stops reading the terminal
    /// (which then makes the shell's programs wait).
    static let maximumPendingOutput = 256 * 1024

    static func isValidSize(columns: Int, rows: Int) -> Bool {
        Self.columns.contains(columns) && Self.rows.contains(rows)
    }

    static func isValidSessionID(_ session: Int) -> Bool {
        session > 0
    }

    static func isValidInput(_ data: Data) -> Bool {
        !data.isEmpty && data.count <= maximumInputBytes
    }
}
