//
//  AgentHookConfig.swift
//  Notchyard
//
//  Adds and removes Notchyard's entries in a coding agent's hook configuration
//  (Claude Code's ~/.claude/settings.json, Codex's ~/.codex/hooks.json), and writes
//  the small forwarding script those entries run. Compiled into the app (for tests)
//  and the helper (which writes the files).
//
//  The entries only run the forwarding script. The script posts the hook's JSON to
//  Notchyard on loopback with a per-install token and prints Notchyard's answer; when
//  Notchyard is not running it prints nothing and exits 0, so the agent behaves as if
//  the hook were not there.
//

import Foundation

/// A coding agent whose hooks Notchyard can connect.
enum AgentHookAgent: String, CaseIterable, Sendable, Codable {
    case claude
    case codex

    /// Hook events Notchyard registers, with the hook timeout in seconds.
    ///
    /// The permission request blocks while the notch waits for an answer; the app answers
    /// with "no decision" before this runs out (its own wait is shorter), and the agent then
    /// shows its normal prompt. Everything else is answered at once.
    var events: [(name: String, timeout: Int)] {
        switch self {
        case .claude:
            return [
                ("SessionStart", 5), ("UserPromptSubmit", 5), ("PreToolUse", 5), ("PostToolUse", 5),
                ("PermissionRequest", AgentHookConfig.permissionHookTimeout), ("Notification", 5),
                ("Stop", 5), ("SubagentStop", 5), ("SessionEnd", 3),
            ]
        case .codex:
            // Codex caps SessionEnd at three seconds.
            return [
                ("SessionStart", 5), ("UserPromptSubmit", 5), ("PreToolUse", 5), ("PostToolUse", 5),
                ("PermissionRequest", AgentHookConfig.permissionHookTimeout),
                ("Stop", 5), ("SubagentStop", 5), ("SessionEnd", 3),
            ]
        }
    }

    var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        }
    }

    /// Folder (below the home folder) and file of the agent's user-level hook configuration.
    var configRelativePath: (folder: String, file: String) {
        switch self {
        case .claude: (".claude", "settings.json")
        case .codex: (".codex", "hooks.json")
        }
    }
}

enum AgentHookConfig {
    /// Seconds the agent lets the permission hook run. The script's own limit and the app's
    /// wait are shorter, so the hook never ends by being killed.
    static let permissionHookTimeout = 900
    /// Longest wait the app may choose for an answer from the notch.
    static let maximumApprovalWait = 600
    static let scriptFileName = "notchyard-agent-hook"
    /// Folder below the home folder that holds the script. Notchyard's entries are recognised
    /// by their command naming this path, so the user's own hooks are never touched.
    static let scriptRelativeFolder = "Library/Application Support/Notchyard/AgentHooks"
    static let portRange: ClosedRange<Int> = 1024...65535

    static func scriptPath(home: String) -> String {
        (home as NSString).appendingPathComponent("\(scriptRelativeFolder)/\(scriptFileName)")
    }

    /// The configuration file the helper may write for `agent`; no other path is accepted.
    static func configPath(for agent: AgentHookAgent, home: String) -> String {
        let parts = agent.configRelativePath
        return (home as NSString).appendingPathComponent("\(parts.folder)/\(parts.file)")
    }

    /// 32 random bytes as 64 lowercase hex characters.
    static func isValidToken(_ token: String) -> Bool {
        token.utf8.count == 64 && token.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func isValidPort(_ port: Int) -> Bool { portRange.contains(port) }

    /// Shell command for one entry. The path is single-quoted (it contains a space); the home
    /// folder never contains a single quote on macOS user accounts, and one that did is refused.
    static func command(scriptPath: String, agent: AgentHookAgent, event: String) -> String? {
        guard !scriptPath.contains("'") else { return nil }
        return "'\(scriptPath)' \(agent.rawValue) \(event)"
    }

    /// Whether a hook handler object is one of Notchyard's.
    static func isOwnHandler(_ handler: Any) -> Bool {
        guard let handler = handler as? [String: Any], let command = handler["command"] as? String else { return false }
        return command.contains("/Notchyard/AgentHooks/\(scriptFileName)")
    }

    /// Whether `root` (the parsed configuration) contains any of Notchyard's entries.
    static func isInstalled(in root: [String: Any]) -> Bool {
        guard let hooks = root["hooks"] as? [String: Any] else { return false }
        return hooks.values.contains { groups in
            (groups as? [Any])?.contains { group in
                ((group as? [String: Any])?["hooks"] as? [Any])?.contains(where: isOwnHandler) ?? false
            } ?? false
        }
    }

    /// `root` without Notchyard's entries. Groups and events that only held Notchyard's
    /// entries go away; everything else, including the order of the user's hooks, stays.
    static func removingEntries(from root: [String: Any]) -> [String: Any] {
        guard var hooks = root["hooks"] as? [String: Any] else { return root }
        var result = root
        for (event, value) in hooks {
            guard let groups = value as? [Any] else { continue }
            var kept: [Any] = []
            var changed = false
            for group in groups {
                guard var object = group as? [String: Any], let handlers = object["hooks"] as? [Any] else {
                    kept.append(group)
                    continue
                }
                let remaining = handlers.filter { !isOwnHandler($0) }
                if remaining.count == handlers.count {
                    kept.append(group)
                    continue
                }
                changed = true
                if !remaining.isEmpty {
                    object["hooks"] = remaining
                    kept.append(object)
                }
            }
            guard changed else { continue }
            if kept.isEmpty {
                hooks.removeValue(forKey: event)
            } else {
                hooks[event] = kept
            }
        }
        if hooks.isEmpty {
            result.removeValue(forKey: "hooks")
        } else {
            result["hooks"] = hooks
        }
        return result
    }

    /// `root` with exactly one Notchyard entry per event of `agent`, added after the user's
    /// own groups. Running it again gives the same result.
    static func addingEntries(to root: [String: Any], agent: AgentHookAgent, scriptPath: String) -> [String: Any]? {
        var result = removingEntries(from: root)
        if let existing = result["hooks"], !(existing is [String: Any]) { return nil }
        var hooks = result["hooks"] as? [String: Any] ?? [:]
        for event in agent.events {
            guard let command = command(scriptPath: scriptPath, agent: agent, event: event.name) else { return nil }
            if let existing = hooks[event.name], !(existing is [Any]) { return nil }
            var groups = hooks[event.name] as? [Any] ?? []
            groups.append([
                "hooks": [["type": "command", "command": command, "timeout": event.timeout] as [String: Any]],
            ] as [String: Any])
            hooks[event.name] = groups
        }
        result["hooks"] = hooks
        return result
    }

    /// Parses a configuration file's bytes. An empty or missing file is an empty object;
    /// anything that is not a JSON object is refused so the file is never overwritten blindly.
    static func parse(_ data: Data?) -> [String: Any]? {
        guard let data, !data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func serialize(_ root: [String: Any]) -> Data? {
        guard var data = try? JSONSerialization.data(
            withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ) else { return nil }
        data.append(0x0A)
        return data
    }

    /// The forwarding script. `port` and `token` are validated by the caller.
    static func scriptContents(port: Int, token: String) -> String {
        """
        #!/bin/sh
        # Notchyard agent hook, installed from Notchyard's Agents settings (remove it there).
        # Forwards one hook event (JSON on stdin) to Notchyard on this Mac over loopback and
        # prints Notchyard's answer. When Notchyard is not running it prints nothing and
        # exits 0, so the agent carries on as if this hook did not exist.
        agent="$1"
        event="$2"
        case "$event" in
          PermissionRequest) wait=\(permissionHookTimeout - 20) ;;
          SessionEnd) wait=1 ;;
          *) wait=3 ;;
        esac
        tty=""
        case "$event" in
          SessionStart|UserPromptSubmit|Stop)
            p=$PPID
            for _ in 1 2 3 4 5 6; do
              t=$(/bin/ps -o tty= -p "$p" 2>/dev/null | /usr/bin/tr -d ' ')
              case "$t" in
                ""|"??")
                  p=$(/bin/ps -o ppid= -p "$p" 2>/dev/null | /usr/bin/tr -d ' ')
                  [ -n "$p" ] && [ "$p" -gt 1 ] 2>/dev/null || break ;;
                *) tty="$t"; break ;;
              esac
            done ;;
        esac
        /usr/bin/curl -sf --connect-timeout 1 --max-time "$wait" \\
          -H "Authorization: Bearer \(token)" \\
          -H "Content-Type: application/json" \\
          -H "X-Agent-TTY: $tty" \\
          -H "X-Agent-Host: ${__CFBundleIdentifier:-}" \\
          -H "X-Agent-Term: ${TERM_PROGRAM:-}" \\
          --data-binary @- "http://127.0.0.1:\(port)/v1/hooks/$agent/$event" 2>/dev/null
        exit 0

        """
    }
}
