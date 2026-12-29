//
//  AgentReplyRoute.swift
//  Notchyard
//
//  Where a reply typed in the notch goes: typed into the session's Terminal or iTerm tab
//  (through the helper, with Automation consent), or copied with the session's app brought
//  forward.
//

import Foundation

enum AgentReplyRoute: Equatable, Sendable {
    case typeIntoTerminal(bundleIdentifier: String, tty: String)
    /// Copy the reply; bring `bundleIdentifier`'s app forward when known.
    case copy(bundleIdentifier: String?)

    static func route(for host: AgentHost, typeIntoTerminal: Bool) -> AgentReplyRoute {
        let app = terminalBundleIdentifier(for: host)
        if typeIntoTerminal, let app, let tty = host.tty,
           AgentReplyRequest(text: "x", tty: tty, bundleIdentifier: app) != nil {
            return .typeIntoTerminal(bundleIdentifier: app, tty: tty)
        }
        return .copy(bundleIdentifier: app ?? host.bundleIdentifier)
    }

    /// Terminal or iTerm, from the launching app's bundle identifier or `TERM_PROGRAM`.
    static func terminalBundleIdentifier(for host: AgentHost) -> String? {
        if let id = host.bundleIdentifier, AgentReplyRequest.Terminal(rawValue: id) != nil { return id }
        switch host.termProgram {
        case "Apple_Terminal": return AgentReplyRequest.Terminal.terminal.rawValue
        case "iTerm.app": return AgentReplyRequest.Terminal.iTerm.rawValue
        default: return nil
        }
    }
}
