//
//  AgentSessionTests.swift
//  boringNotchTests
//

import Foundation
import XCTest
@testable import boringNotch

final class AgentSessionTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func event(_ name: String, agent: AgentHookAgent = .claude, _ fields: [String: Any] = [:], host: AgentHost = AgentHost()) -> AgentHookEvent {
        var object: [String: Any] = ["session_id": "s1", "hook_event_name": name, "cwd": "/Users/me/Projects/notchyard"]
        for (key, value) in fields { object[key] = value }
        let data = try! JSONSerialization.data(withJSONObject: object)
        return AgentHookEvent.parse(agent: agent, eventName: name, body: data, host: host)!
    }

    func testParsesTheFieldsTheNotchUses() {
        let parsed = event("PermissionRequest", [
            "model": "claude-opus-4-8", "tool_name": "Bash", "tool_input": ["command": "rm -rf build"],
            "permission_suggestions": [["type": "addRules", "behavior": "allow"]],
            "context_window": ["context_window_size": 200_000],
        ])
        XCTAssertEqual(parsed.model, "claude-opus-4-8")
        XCTAssertEqual(parsed.toolInput?["command"]?.string, "rm -rf build")
        XCTAssertEqual(parsed.permissionSuggestions.count, 1)
        XCTAssertEqual(parsed.contextWindowSize, 200_000)
    }

    func testRefusesPayloadsThatDoNotMatch() {
        let mismatch = Data(#"{"session_id":"s","hook_event_name":"Stop"}"#.utf8)
        XCTAssertNil(AgentHookEvent.parse(agent: .claude, eventName: "PreToolUse", body: mismatch, host: AgentHost()))
        XCTAssertNil(AgentHookEvent.parse(agent: .claude, eventName: "Stop", body: Data(#"{"hook_event_name":"Stop"}"#.utf8), host: AgentHost()))
        XCTAssertNil(AgentHookEvent.parse(agent: .claude, eventName: "Stop", body: Data("[]".utf8), host: AgentHost()))
        XCTAssertNil(AgentHookEvent.parse(agent: .claude, eventName: "St op", body: Data(#"{"session_id":"s"}"#.utf8), host: AgentHost()))
    }

    func testATurnFromPromptToReply() {
        var session = AgentSession(agent: .claude, sessionID: "s1", startedAt: start, updatedAt: start)
        let host = AgentHost(tty: "ttys003", bundleIdentifier: "com.apple.Terminal", termProgram: "Apple_Terminal")
        session = session.applying(event("SessionStart", host: host), at: start)
        XCTAssertEqual(session.status, .idle)
        XCTAssertEqual(session.project, "notchyard")
        XCTAssertEqual(session.host.tty, "ttys003")

        session = session.applying(event("UserPromptSubmit", ["prompt": "Fix the tests"]), at: start + 1)
        XCTAssertEqual(session.status, .working)
        XCTAssertEqual(session.lastPrompt, "Fix the tests")
        XCTAssertEqual(session.currentStep, "Thinking")
        XCTAssertEqual(session.host.tty, "ttys003", "events without host details keep the known terminal")

        session = session.applying(event("PreToolUse", ["tool_name": "Bash", "tool_use_id": "t1", "tool_input": ["command": "swift test\nmore"]]), at: start + 2)
        XCTAssertEqual(session.currentStep, "Bash · swift test")
        XCTAssertEqual(session.actions.last?.detail, "swift test\nmore")
        session = session.applying(event("PostToolUse", ["tool_name": "Bash", "tool_use_id": "t1"]), at: start + 3)
        XCTAssertEqual(session.actions.last?.isFinished, true)

        session = session.applying(event("Notification", ["notification_type": "permission_prompt", "message": "Claude needs your permission"]), at: start + 4)
        XCTAssertEqual(session.status, .waiting)
        XCTAssertEqual(session.currentStep, "Claude needs your permission")

        session = session.applying(event("Stop", ["last_assistant_message": "All green."]), at: start + 5)
        XCTAssertEqual(session.status, .idle)
        XCTAssertEqual(session.lastReply, "All green.")
        XCTAssertNil(session.currentTool)

        session = session.applying(event("SessionEnd"), at: start + 6)
        XCTAssertEqual(session.status, .ended)
        XCTAssertEqual(session.endedAt, start + 6)
    }

    func testPlanAndSubagentsComeFromTheirTools() {
        var session = AgentSession(agent: .claude, sessionID: "s1", startedAt: start, updatedAt: start)
        session = session.applying(event("PreToolUse", ["tool_name": "TodoWrite", "tool_input": ["todos": [
            ["content": "Read the code", "status": "completed"],
            ["content": "Write the fix", "status": "in_progress"],
            ["content": "Run tests", "status": "pending"],
        ]]]), at: start)
        XCTAssertEqual(session.todos.map(\.state), [.completed, .inProgress, .pending])
        session = session.applying(event("PreToolUse", ["tool_name": "Task", "tool_use_id": "t9", "tool_input": ["subagent_type": "Explore", "description": "Find callers"]]), at: start)
        XCTAssertEqual(session.subagents, [AgentSubagent(id: "t9", kind: "Explore", summary: "Find callers", isRunning: true)])
        session = session.applying(event("SubagentStop", ["agent_type": "Explore"]), at: start)
        XCTAssertEqual(session.subagents.first?.isRunning, false)
    }

    func testCodexPatchSummaryNamesTheFiles() {
        let patch = "*** Begin Patch\n*** Update File: Sources/App/main.swift\n@@\n-a\n+b\n*** Add File: README.md\n*** End Patch"
        XCTAssertEqual(AgentToolSummary.summary(tool: "apply_patch", input: .object(["command": .string(patch)])), "main.swift, README.md")
        XCTAssertEqual(AgentToolSummary.displayName("apply_patch"), "Edit")
        XCTAssertEqual(AgentToolSummary.displayName("mcp__github__get_issue"), "github get issue")
    }

    func testEditDetailShowsTheChange() {
        let input = AgentJSON.object(["file_path": .string("/a/b.swift"), "old_string": .string("let x = 1"), "new_string": .string("let x = 2")])
        XCTAssertEqual(AgentToolSummary.detail(tool: "Edit", input: input), "/a/b.swift\n- let x = 1\n+ let x = 2")
    }

    func testActionHistoryIsBounded() {
        var session = AgentSession(agent: .codex, sessionID: "s1", startedAt: start, updatedAt: start)
        for index in 0..<(AgentSession.maximumActions + 5) {
            session = session.applying(event("PreToolUse", agent: .codex, ["tool_name": "Bash", "tool_use_id": "t\(index)", "tool_input": ["command": "echo \(index)"]]), at: start)
        }
        XCTAssertEqual(session.actions.count, AgentSession.maximumActions)
        XCTAssertEqual(session.actions.first?.id, "t5")
        XCTAssertEqual(session.toolCount, AgentSession.maximumActions + 5)
    }
}
