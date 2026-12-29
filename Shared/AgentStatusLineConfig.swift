//
//  AgentStatusLineConfig.swift
//  Notchyard
//
//  Routes Claude Code's status line through a forwarder: Claude Code documents the status
//  line's input (it includes the plan's rate limits and the session's context use), so the
//  forwarder posts that input to Notchyard and then runs the user's own status line command
//  with the same input, unchanged. Removing it puts the original setting back.
//

import Foundation

enum AgentStatusLineConfig {
    static let scriptFileName = "notchyard-statusline"
    /// The user's own status line command, run by the forwarder.
    static let commandFileName = "statusline-command"
    /// The user's original `statusLine` setting, restored on removal.
    static let originalFileName = "statusline-original.json"

    static func folder(home: String) -> String {
        (home as NSString).appendingPathComponent(AgentHookConfig.scriptRelativeFolder)
    }

    static func scriptPath(home: String) -> String {
        (folder(home: home) as NSString).appendingPathComponent(scriptFileName)
    }

    static func isOwn(_ statusLine: Any?) -> Bool {
        guard let object = statusLine as? [String: Any], let command = object["command"] as? String else { return false }
        return command.contains("/Notchyard/AgentHooks/\(scriptFileName)")
    }

    /// The settings with the forwarder as status line, and the setting it replaced (nil when
    /// there was none, or when the forwarder was already installed).
    static func installing(in root: [String: Any], scriptPath: String) -> (root: [String: Any], replaced: [String: Any]?)? {
        guard !scriptPath.contains("'") else { return nil }
        let current = root["statusLine"]
        if current != nil, !(current is [String: Any]) { return nil }
        var result = root
        var statusLine = current as? [String: Any] ?? [:]
        let replaced = isOwn(current) ? nil : current as? [String: Any]
        statusLine["type"] = "command"
        statusLine["command"] = "'\(scriptPath)'"
        result["statusLine"] = statusLine
        return (result, replaced)
    }

    /// The settings with `original` back as status line (or none). A status line the user set
    /// after the forwarder is left alone.
    static func removing(from root: [String: Any], original: [String: Any]?) -> [String: Any] {
        guard isOwn(root["statusLine"]) else { return root }
        var result = root
        if let original {
            result["statusLine"] = original
        } else {
            result.removeValue(forKey: "statusLine")
        }
        return result
    }

    static func scriptContents(port: Int, token: String) -> String {
        """
        #!/bin/sh
        # Notchyard status line forwarder, installed from Notchyard's Agents settings (remove it
        # there). Sends Claude Code's status line input to Notchyard on this Mac, then runs your
        # own status line command (if any) with the same input. Prints nothing of its own.
        dir=$(/usr/bin/dirname "$0")
        input=$(/bin/cat)
        printf '%s' "$input" | /usr/bin/curl -sf --connect-timeout 1 --max-time 2 \\
          -H "Authorization: Bearer \(token)" -H "Content-Type: application/json" \\
          --data-binary @- "http://127.0.0.1:\(port)/v1/status/claude" >/dev/null 2>&1 &
        if [ -s "$dir/\(commandFileName)" ]; then
          printf '%s' "$input" | /bin/sh -c "$(/bin/cat "$dir/\(commandFileName)")"
        fi
        exit 0

        """
    }
}
