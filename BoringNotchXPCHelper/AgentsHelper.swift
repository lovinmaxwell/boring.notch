//
//  AgentsHelper.swift
//  BoringNotchXPCHelper
//
//  The Agents feature's file and Apple Event work, which the sandboxed app cannot do:
//  editing the agents' user hook files, and typing a reply into a Terminal or iTerm tab.
//

import AppKit
import Darwin
import Foundation

enum AgentsHelperPaths {
    /// The login user's real home folder (never `$HOME`, which a caller could change).
    static var home: String? {
        guard let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir else { return nil }
        return String(cString: directory)
    }
}

extension BoringNotchXPCHelper {
    private static let agentsFileQueue = DispatchQueue(label: "BoringNotchXPCHelper.agents.files")
    private static let agentsScriptQueue = DispatchQueue(label: "BoringNotchXPCHelper.agents.applescript")

    // MARK: - Hooks

    @objc func installAgentHooks(_ agent: String, port: Int, token: String, with reply: @escaping (Bool, String?) -> Void) {
        guard let kind = AgentHookAgent(rawValue: agent),
              AgentHookConfig.isValidPort(port),
              AgentHookConfig.isValidToken(token),
              let home = AgentsHelperPaths.home
        else {
            reply(false, "Invalid request.")
            return
        }
        Self.agentsFileQueue.async {
            do {
                try Self.writeHookScript(home: home, port: port, token: token)
                try Self.updateConfig(for: kind, home: home) { root in
                    AgentHookConfig.addingEntries(to: root, agent: kind, scriptPath: AgentHookConfig.scriptPath(home: home))
                }
                reply(true, nil)
            } catch let error as AgentsHelperError {
                reply(false, error.message)
            } catch {
                reply(false, error.localizedDescription)
            }
        }
    }

    @objc func removeAgentHooks(_ agent: String, with reply: @escaping (Bool, String?) -> Void) {
        guard let kind = AgentHookAgent(rawValue: agent), let home = AgentsHelperPaths.home else {
            reply(false, "Invalid request.")
            return
        }
        Self.agentsFileQueue.async {
            do {
                if FileManager.default.fileExists(atPath: Self.configPath(for: kind, home: home)) {
                    try Self.updateConfig(for: kind, home: home) { AgentHookConfig.removingEntries(from: $0) }
                }
                let stillUsed = AgentHookAgent.allCases.contains { other in
                    other != kind && Self.readConfig(for: other, home: home).map(AgentHookConfig.isInstalled(in:)) == true
                }
                if !stillUsed {
                    try? FileManager.default.removeItem(atPath: AgentHookConfig.scriptPath(home: home))
                }
                reply(true, nil)
            } catch let error as AgentsHelperError {
                reply(false, error.message)
            } catch {
                reply(false, error.localizedDescription)
            }
        }
    }

    @objc func agentHooksStatus(_ agent: String, with reply: @escaping (Int) -> Void) {
        guard let kind = AgentHookAgent(rawValue: agent), let home = AgentsHelperPaths.home else {
            reply(AgentHookStatusCode.agentMissing.rawValue)
            return
        }
        Self.agentsFileQueue.async {
            let folder = (home as NSString).appendingPathComponent(kind.configRelativePath.folder)
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder, isDirectory: &isDirectory), isDirectory.boolValue else {
                reply(AgentHookStatusCode.agentMissing.rawValue)
                return
            }
            guard let root = Self.readConfig(for: kind, home: home) else {
                reply(AgentHookStatusCode.unreadable.rawValue)
                return
            }
            let installed = AgentHookConfig.isInstalled(in: root)
                && FileManager.default.isExecutableFile(atPath: AgentHookConfig.scriptPath(home: home))
            reply((installed ? AgentHookStatusCode.installed : .notInstalled).rawValue)
        }
    }

    private static func configPath(for agent: AgentHookAgent, home: String) -> String {
        // Write through a symlinked file (dotfile managers) instead of replacing the link.
        let path = AgentHookConfig.configPath(for: agent, home: home)
        return (path as NSString).resolvingSymlinksInPath
    }

    /// The parsed file, `[:]` when it does not exist, nil when it is not a JSON object.
    private static func readConfig(for agent: AgentHookAgent, home: String) -> [String: Any]? {
        let path = configPath(for: agent, home: home)
        guard FileManager.default.fileExists(atPath: path) else { return [:] }
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return AgentHookConfig.parse(data)
    }

    private static func updateConfig(
        for agent: AgentHookAgent, home: String, transform: ([String: Any]) -> [String: Any]?
    ) throws {
        let folder = (home as NSString).appendingPathComponent(agent.configRelativePath.folder)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw AgentsHelperError("\(agent.displayName) does not seem to be installed: ~/\(agent.configRelativePath.folder) was not found.")
        }
        let path = configPath(for: agent, home: home)
        let existing = FileManager.default.contents(atPath: path)
        guard let root = AgentHookConfig.parse(existing) else {
            throw AgentsHelperError("~/\(agent.configRelativePath.folder)/\(agent.configRelativePath.file) is not valid JSON, so Notchyard left it unchanged.")
        }
        guard let updated = transform(root), let data = AgentHookConfig.serialize(updated) else {
            throw AgentsHelperError("The hooks in ~/\(agent.configRelativePath.folder)/\(agent.configRelativePath.file) have an unexpected shape, so Notchyard left the file unchanged.")
        }
        if let existing, AgentHookConfig.parse(existing).flatMap(AgentHookConfig.serialize) == data { return }
        let url = URL(fileURLWithPath: path)
        if let existing {
            // One backup of the file as it was before Notchyard's last change.
            try? existing.write(to: url.appendingPathExtension("notchyard-backup"), options: .atomic)
        }
        let permissions = (try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions]) as? NSNumber
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: permissions ?? NSNumber(value: 0o600)], ofItemAtPath: path)
    }

    private static func writeHookScript(home: String, port: Int, token: String) throws {
        let path = AgentHookConfig.scriptPath(home: home)
        let folder = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(
            atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: NSNumber(value: 0o700)]
        )
        let contents = Data(AgentHookConfig.scriptContents(port: port, token: token).utf8)
        try contents.write(to: URL(fileURLWithPath: path), options: .atomic)
        // Owner only: the script holds the token.
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o700)], ofItemAtPath: path)
    }

    // MARK: - Status line forwarder

    @objc func claudeStatusLineForwarding(with reply: @escaping (Bool) -> Void) {
        guard let home = AgentsHelperPaths.home else {
            reply(false)
            return
        }
        Self.agentsFileQueue.async {
            let root = Self.readConfig(for: .claude, home: home)
            reply(AgentStatusLineConfig.isOwn(root?["statusLine"])
                && FileManager.default.isExecutableFile(atPath: AgentStatusLineConfig.scriptPath(home: home)))
        }
    }

    @objc func setClaudeStatusLineForwarding(_ enabled: Bool, port: Int, token: String, with reply: @escaping (Bool, String?) -> Void) {
        guard let home = AgentsHelperPaths.home,
              !enabled || (AgentHookConfig.isValidPort(port) && AgentHookConfig.isValidToken(token))
        else {
            reply(false, "Invalid request.")
            return
        }
        Self.agentsFileQueue.async {
            do {
                if enabled {
                    try Self.installStatusLine(home: home, port: port, token: token)
                } else {
                    try Self.removeStatusLine(home: home)
                }
                reply(true, nil)
            } catch let error as AgentsHelperError {
                reply(false, error.message)
            } catch {
                reply(false, error.localizedDescription)
            }
        }
    }

    private static func installStatusLine(home: String, port: Int, token: String) throws {
        guard let root = readConfig(for: .claude, home: home) else {
            throw AgentsHelperError("~/.claude/settings.json is not valid JSON, so Notchyard left it unchanged.")
        }
        let folder = AgentStatusLineConfig.folder(home: home)
        try FileManager.default.createDirectory(
            atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: NSNumber(value: 0o700)]
        )
        let originalPath = (folder as NSString).appendingPathComponent(AgentStatusLineConfig.originalFileName)
        let commandPath = (folder as NSString).appendingPathComponent(AgentStatusLineConfig.commandFileName)
        // Keep the user's own status line (once) so the forwarder can run it and removal can
        // put it back.
        if !AgentStatusLineConfig.isOwn(root["statusLine"]) {
            if let original = root["statusLine"] as? [String: Any], let data = AgentHookConfig.serialize(original) {
                try data.write(to: URL(fileURLWithPath: originalPath), options: .atomic)
                try Data((original["command"] as? String ?? "").utf8).write(to: URL(fileURLWithPath: commandPath), options: .atomic)
            } else {
                try? FileManager.default.removeItem(atPath: originalPath)
                try? FileManager.default.removeItem(atPath: commandPath)
            }
        }
        let script = AgentStatusLineConfig.scriptPath(home: home)
        try Data(AgentStatusLineConfig.scriptContents(port: port, token: token).utf8).write(to: URL(fileURLWithPath: script), options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o700)], ofItemAtPath: script)
        try updateConfig(for: .claude, home: home) { AgentStatusLineConfig.installing(in: $0, scriptPath: script)?.root }
    }

    private static func removeStatusLine(home: String) throws {
        let folder = AgentStatusLineConfig.folder(home: home)
        let originalPath = (folder as NSString).appendingPathComponent(AgentStatusLineConfig.originalFileName)
        let original = FileManager.default.contents(atPath: originalPath).flatMap(AgentHookConfig.parse)
        if FileManager.default.fileExists(atPath: configPath(for: .claude, home: home)) {
            try updateConfig(for: .claude, home: home) { AgentStatusLineConfig.removing(from: $0, original: original) }
        }
        for name in [AgentStatusLineConfig.scriptFileName, AgentStatusLineConfig.commandFileName, AgentStatusLineConfig.originalFileName] {
            try? FileManager.default.removeItem(atPath: (folder as NSString).appendingPathComponent(name))
        }
    }

    // MARK: - Replies

    @objc func deliverAgentReply(_ text: String, toTTY tty: String, inApp bundleIdentifier: String, with reply: @escaping (Bool, String?) -> Void) {
        guard let request = AgentReplyRequest(text: text, tty: tty, bundleIdentifier: bundleIdentifier) else {
            reply(false, "Invalid request.")
            return
        }
        Self.agentsScriptQueue.async {
            let source = request.appleScriptSource
            guard let script = NSAppleScript(source: source) else {
                reply(false, "Could not prepare the reply.")
                return
            }
            let parameters = NSAppleEventDescriptor.list()
            parameters.insert(NSAppleEventDescriptor(string: request.deviceTTY), at: 1)
            parameters.insert(NSAppleEventDescriptor(string: request.text), at: 2)
            // 'ascr'/'psbr' call a handler of the script; 'snam' names it (lowercase).
            let event = NSAppleEventDescriptor(
                eventClass: 0x6173_6372, eventID: 0x7073_6272, targetDescriptor: nil,
                returnID: AEReturnID(-1), transactionID: AETransactionID(0)
            )
            event.setDescriptor(NSAppleEventDescriptor(string: "deliverreply"), forKeyword: 0x736E_616D)
            event.setDescriptor(parameters, forKeyword: 0x2D2D_2D2D)
            var error: NSDictionary?
            let result = script.executeAppleEvent(event, error: &error)
            if let error {
                let number = (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue
                reply(false, number == -1743
                    ? "Notchyard is not allowed to control \(request.appName). Allow it in System Settings > Privacy & Security > Automation."
                    : "\(request.appName) did not accept the reply.")
                return
            }
            reply(result.booleanValue, result.booleanValue ? nil : "That session's tab was not found in \(request.appName).")
        }
    }
}

struct AgentsHelperError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}
