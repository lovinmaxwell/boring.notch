//
//  AgentHookConfigTests.swift
//  boringNotchTests
//

import Darwin
import Foundation
import XCTest
@testable import boringNotch

final class AgentHookConfigTests: XCTestCase {
    private let script = "/Users/me/Library/Application Support/Notchyard/AgentHooks/notchyard-agent-hook"

    private func userConfig() -> [String: Any] {
        [
            "model": "opus",
            "permissions": ["allow": ["Bash(ls)"]],
            "hooks": [
                "PreToolUse": [
                    ["matcher": "Bash", "hooks": [["type": "command", "command": "~/bin/guard.sh"]]],
                ],
                "Stop": [
                    ["hooks": [["type": "command", "command": "say done"]]],
                ],
            ],
        ]
    }

    private func handlers(_ root: [String: Any], _ event: String) -> [[String: Any]] {
        let groups = (root["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []
        return groups.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }
    }

    func testAddingKeepsUserHooksAndSettings() throws {
        let merged = try XCTUnwrap(AgentHookConfig.addingEntries(to: userConfig(), agent: .claude, scriptPath: script))
        XCTAssertEqual(merged["model"] as? String, "opus")
        XCTAssertNotNil(merged["permissions"])
        let pre = handlers(merged, "PreToolUse")
        XCTAssertEqual(pre.count, 2)
        XCTAssertEqual(pre.first?["command"] as? String, "~/bin/guard.sh", "the user's hook stays first")
        XCTAssertEqual(pre.last?["command"] as? String, "'\(script)' claude PreToolUse")
        XCTAssertEqual(handlers(merged, "Stop").map { $0["command"] as? String }, ["say done", "'\(script)' claude Stop"])
        XCTAssertEqual(handlers(merged, "PermissionRequest").first?["timeout"] as? Int, AgentHookConfig.permissionHookTimeout)
        for event in AgentHookAgent.claude.events {
            XCTAssertEqual(handlers(merged, event.name).filter(AgentHookConfig.isOwnHandler).count, 1, event.name)
        }
        XCTAssertTrue(AgentHookConfig.isInstalled(in: merged))
    }

    func testAddingTwiceIsIdempotent() throws {
        let once = try XCTUnwrap(AgentHookConfig.addingEntries(to: userConfig(), agent: .claude, scriptPath: script))
        let twice = try XCTUnwrap(AgentHookConfig.addingEntries(to: once, agent: .claude, scriptPath: script))
        XCTAssertEqual(AgentHookConfig.serialize(once), AgentHookConfig.serialize(twice))
    }

    func testRemovingRestoresTheUserConfiguration() throws {
        let original = userConfig()
        let merged = try XCTUnwrap(AgentHookConfig.addingEntries(to: original, agent: .claude, scriptPath: script))
        let removed = AgentHookConfig.removingEntries(from: merged)
        XCTAssertEqual(AgentHookConfig.serialize(removed), AgentHookConfig.serialize(original))
        XCTAssertFalse(AgentHookConfig.isInstalled(in: removed))
        // Removing again changes nothing.
        XCTAssertEqual(AgentHookConfig.serialize(AgentHookConfig.removingEntries(from: removed)), AgentHookConfig.serialize(original))
    }

    func testRemovingKeepsAUserHandlerThatSharesAGroup() {
        let root: [String: Any] = ["hooks": ["Stop": [["hooks": [
            ["type": "command", "command": "'\(script)' claude Stop"],
            ["type": "command", "command": "say done"],
        ]]]]]
        let removed = AgentHookConfig.removingEntries(from: root)
        XCTAssertEqual(handlers(removed, "Stop").map { $0["command"] as? String }, ["say done"])
    }

    func testEmptyFileGetsOnlyNotchyardHooksAndRemovesCleanly() throws {
        let empty = try XCTUnwrap(AgentHookConfig.parse(Data()))
        let merged = try XCTUnwrap(AgentHookConfig.addingEntries(to: empty, agent: .codex, scriptPath: script))
        XCTAssertEqual(Set((merged["hooks"] as? [String: Any])?.keys ?? [:].keys), Set(AgentHookAgent.codex.events.map(\.name)))
        XCTAssertEqual(handlers(merged, "SessionEnd").first?["timeout"] as? Int, 3, "Codex caps SessionEnd at three seconds")
        XCTAssertTrue(AgentHookConfig.removingEntries(from: merged).isEmpty)
    }

    func testRefusesUnexpectedShapes() {
        XCTAssertNil(AgentHookConfig.parse(Data("[1, 2]".utf8)))
        XCTAssertNil(AgentHookConfig.parse(Data("{ \"hooks\": ".utf8)))
        XCTAssertNil(AgentHookConfig.addingEntries(to: ["hooks": "nope"], agent: .claude, scriptPath: script))
        XCTAssertNil(AgentHookConfig.addingEntries(to: ["hooks": ["Stop": 3]], agent: .claude, scriptPath: script))
        XCTAssertNil(AgentHookConfig.command(scriptPath: "/Users/o'neil/x", agent: .claude, event: "Stop"))
    }

    func testTokenAndPortValidation() {
        XCTAssertTrue(AgentHookConfig.isValidToken(String(repeating: "a1", count: 32)))
        XCTAssertFalse(AgentHookConfig.isValidToken(String(repeating: "A1", count: 32)))
        XCTAssertFalse(AgentHookConfig.isValidToken(String(repeating: "a", count: 63)))
        XCTAssertFalse(AgentHookConfig.isValidToken(String(repeating: "a", count: 63) + "\""))
        XCTAssertTrue(AgentHookConfig.isValidPort(41_234))
        XCTAssertFalse(AgentHookConfig.isValidPort(80))
        XCTAssertFalse(AgentHookConfig.isValidPort(70_000))
    }

    /// With nothing listening, the hook must print nothing and exit 0 at once, so the agent
    /// carries on as if the hook were not there.
    func testScriptIsSilentAndQuickWhenNotchyardIsNotRunning() throws {
        let result = try AgentHookScriptRunner.run(
            port: AgentHookScriptRunner.closedPort(), token: String(repeating: "0f", count: 32),
            agent: "claude", event: "PreToolUse", input: #"{"session_id":"s","hook_event_name":"PreToolUse"}"#
        )
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.output, "")
        XCTAssertLessThan(result.elapsed, 3)
    }
}

/// Runs the generated hook script with `/bin/sh`, as an agent would.
enum AgentHookScriptRunner {
    struct Result {
        let status: Int32
        let output: String
        let elapsed: TimeInterval
    }

    static func run(port: Int, token: String, agent: String, event: String, input: String) throws -> Result {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hook-\(UUID().uuidString).sh")
        try AgentHookConfig.scriptContents(port: port, token: token).write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [url.path, agent, event]
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        let start = Date()
        try process.run()
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try stdin.fileHandleForWriting.close()
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Result(status: process.terminationStatus, output: String(decoding: output, as: UTF8.self), elapsed: Date().timeIntervalSince(start))
    }

    /// A loopback port nothing listens on: bound, read back, then closed.
    static func closedPort() -> Int {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        defer { close(socket) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, length) }
        }
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(socket, $0, &length) }
        }
        return Int(UInt16(bigEndian: address.sin_port))
    }
}
