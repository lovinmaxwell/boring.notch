//
//  AgentReplyRequest.swift
//  Notchyard
//
//  A checked request to type a reply into one terminal tab. Built by the helper from the
//  app's arguments; anything outside these limits is refused.
//

import Foundation

struct AgentReplyRequest: Equatable, Sendable {
    enum Terminal: String, Sendable {
        case terminal = "com.apple.Terminal"
        case iTerm = "com.googlecode.iterm2"
    }

    static let maximumLength = 4000

    let text: String
    /// Device path, e.g. `/dev/ttys003`.
    let deviceTTY: String
    let terminal: Terminal

    /// `tty` may be `ttys003` (as `ps` prints it) or `/dev/ttys003`. Line breaks in `text`
    /// become spaces, so the reply is one line followed by Return; other control characters
    /// are refused.
    init?(text: String, tty: String, bundleIdentifier: String) {
        guard let terminal = Terminal(rawValue: bundleIdentifier) else { return nil }
        let name = tty.hasPrefix("/dev/") ? String(tty.dropFirst(5)) : tty
        guard name.hasPrefix("ttys"), (5...8).contains(name.count),
              name.dropFirst(4).allSatisfy({ $0.isASCII && $0.isNumber })
        else { return nil }
        let oneLine = text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespaces)
        guard !oneLine.isEmpty, oneLine.count <= Self.maximumLength,
              !oneLine.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        self.text = oneLine
        self.deviceTTY = "/dev/\(name)"
        self.terminal = terminal
    }

    var appName: String {
        switch terminal {
        case .terminal: "Terminal"
        case .iTerm: "iTerm"
        }
    }

    /// A handler taking the device and the text as parameters, so the text is never part of
    /// the script's source.
    var appleScriptSource: String {
        switch terminal {
        case .terminal:
            return """
            on deliverReply(targetTTY, replyText)
                tell application id "com.apple.Terminal"
                    repeat with aWindow in windows
                        repeat with aTab in tabs of aWindow
                            if tty of aTab is targetTTY then
                                do script replyText in aTab
                                return true
                            end if
                        end repeat
                    end repeat
                end tell
                return false
            end deliverReply
            """
        case .iTerm:
            return """
            on deliverReply(targetTTY, replyText)
                tell application id "com.googlecode.iterm2"
                    repeat with aWindow in windows
                        repeat with aTab in tabs of aWindow
                            repeat with aSession in sessions of aTab
                                if tty of aSession is targetTTY then
                                    tell aSession to write text replyText
                                    return true
                                end if
                            end repeat
                        end repeat
                    end repeat
                end tell
                return false
            end deliverReply
            """
        }
    }
}
