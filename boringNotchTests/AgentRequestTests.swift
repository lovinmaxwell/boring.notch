//
//  AgentRequestTests.swift
//  boringNotchTests
//

import Foundation
import XCTest
@testable import boringNotch

final class AgentRequestTests: XCTestCase {
    private func request(agent: AgentHookAgent = .claude, tool: String, input: [String: Any], suggestions: [[String: Any]] = []) -> AgentPendingRequest {
        let object: [String: Any] = [
            "session_id": "s", "hook_event_name": "PermissionRequest", "tool_name": tool,
            "tool_input": input, "permission_suggestions": suggestions,
        ]
        let event = AgentHookEvent.parse(
            agent: agent, eventName: "PermissionRequest",
            body: try! JSONSerialization.data(withJSONObject: object), host: AgentHost()
        )!
        return AgentPendingRequest(event: event, receivedAt: Date(timeIntervalSince1970: 0), wait: 60)
    }

    private func decision(_ data: Data) -> [String: Any]? {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let output = object?["hookSpecificOutput"] as? [String: Any]
        XCTAssertEqual(output?["hookEventName"] as? String, "PermissionRequest")
        return output?["decision"] as? [String: Any]
    }

    func testAllowAndDeny() {
        let pending = request(tool: "Bash", input: ["command": "make"])
        XCTAssertEqual(decision(AgentHookResponse.body(for: .allow, request: pending))?["behavior"] as? String, "allow")
        let deny = decision(AgentHookResponse.body(for: .deny, request: pending))
        XCTAssertEqual(deny?["behavior"] as? String, "deny")
        XCTAssertEqual(deny?["message"] as? String, AgentHookResponse.denyMessage)
        XCTAssertTrue(AgentHookResponse.body(for: .noDecision, request: pending).isEmpty, "no decision prints nothing")
    }

    func testAlwaysAllowKeepsClaudesOwnRule() {
        let rule: [String: Any] = ["type": "addRules", "rules": [["toolName": "Bash", "ruleContent": "make"]], "behavior": "allow", "destination": "localSettings"]
        let pending = request(tool: "Bash", input: ["command": "make"], suggestions: [rule, ["type": "setMode", "mode": "acceptEdits", "destination": "session"]])
        XCTAssertTrue(pending.canAlwaysAllow)
        let verdict = decision(AgentHookResponse.body(for: .alwaysAllow, request: pending))
        let permissions = verdict?["updatedPermissions"] as? [[String: Any]]
        XCTAssertEqual(permissions?.count, 1)
        XCTAssertEqual(permissions?.first?["destination"] as? String, "localSettings")
        XCTAssertFalse(request(tool: "Bash", input: ["command": "make"]).canAlwaysAllow, "no offer, no Always button")
    }

    func testCodexGetsOnlyBehaviourAndMessage() {
        let pending = request(agent: .codex, tool: "Bash", input: ["command": "ls"], suggestions: [["type": "addRules", "behavior": "allow"]])
        XCTAssertFalse(pending.canAlwaysAllow)
        XCTAssertEqual(pending.kind, .permission)
        XCTAssertEqual(decision(AgentHookResponse.body(for: .allow, request: pending)).map { Set($0.keys) }, ["behavior"])
    }

    func testAnswersAQuestionWithTheOriginalInputPlusAnswers() throws {
        let questions: [[String: Any]] = [[
            "question": "Which framework?", "header": "Framework", "multiSelect": false,
            "options": [["label": "React", "description": "Components"], ["label": "Vue"]],
        ]]
        let pending = request(tool: "AskUserQuestion", input: ["questions": questions])
        guard case .questions(let parsed) = pending.kind else { return XCTFail("not a question") }
        XCTAssertEqual(parsed.first?.options.map(\.label), ["React", "Vue"])
        let verdict = try XCTUnwrap(decision(AgentHookResponse.body(for: .answers(["Which framework?": "React"]), request: pending)))
        XCTAssertEqual(verdict["behavior"] as? String, "allow")
        let input = try XCTUnwrap(verdict["updatedInput"] as? [String: Any])
        XCTAssertEqual((input["answers"] as? [String: String])?["Which framework?"], "React")
        XCTAssertEqual((input["questions"] as? [[String: Any]])?.count, 1)
    }

    func testApprovingAPlanPassesItsInputBack() throws {
        let pending = request(tool: "ExitPlanMode", input: ["plan": "1. Do it"])
        XCTAssertEqual(pending.kind, .plan("1. Do it"))
        let verdict = try XCTUnwrap(decision(AgentHookResponse.body(for: .allow, request: pending)))
        XCTAssertEqual((verdict["updatedInput"] as? [String: Any])?["plan"] as? String, "1. Do it")
    }

    func testDeadlineFollowsTheWait() {
        let pending = request(tool: "Bash", input: [:])
        XCTAssertEqual(pending.deadline.timeIntervalSince(pending.receivedAt), 60)
    }
}

final class AgentTextTests: XCTestCase {
    func testExtractsFencedCodeBlocks() {
        let message = """
        Here is the fix:

        ```swift
        let a = 1
          let b = 2
        ```

        And run:
        ~~~
        swift test
        ~~~
        Inline `code` is not a block.
        """
        XCTAssertEqual(AgentText.codeBlocks(in: message), ["let a = 1\n  let b = 2", "swift test"])
        XCTAssertEqual(AgentText.copyableCode(in: message), "let a = 1\n  let b = 2\n\nswift test")
    }

    func testFenceRules() {
        XCTAssertEqual(AgentText.codeBlocks(in: "````\n```\ninside\n```\n````"), ["```\ninside\n```"], "a longer fence contains shorter ones")
        XCTAssertEqual(AgentText.codeBlocks(in: "```\nunclosed"), ["unclosed"])
        XCTAssertNil(AgentText.copyableCode(in: "No code here, only ``inline``."))
    }

    func testScreenSharingFlag() {
        XCTAssertTrue(AgentText.isScreenShared(sessionInfo: ["CGSSessionScreenIsShared": NSNumber(value: true)]))
        XCTAssertFalse(AgentText.isScreenShared(sessionInfo: ["CGSSessionScreenIsShared": NSNumber(value: false)]))
        XCTAssertFalse(AgentText.isScreenShared(sessionInfo: nil))
    }
}

final class AgentReplyTests: XCTestCase {
    func testReplyRequestValidation() throws {
        let request = try XCTUnwrap(AgentReplyRequest(text: "yes\nplease ", tty: "ttys003", bundleIdentifier: "com.apple.Terminal"))
        XCTAssertEqual(request.text, "yes please")
        XCTAssertEqual(request.deviceTTY, "/dev/ttys003")
        XCTAssertNotNil(AgentReplyRequest(text: "ok", tty: "/dev/ttys12", bundleIdentifier: "com.googlecode.iterm2"))
        XCTAssertNil(AgentReplyRequest(text: "ok", tty: "ttys003", bundleIdentifier: "com.microsoft.VSCode"))
        XCTAssertNil(AgentReplyRequest(text: "ok", tty: "/dev/disk0", bundleIdentifier: "com.apple.Terminal"))
        XCTAssertNil(AgentReplyRequest(text: "ok", tty: "ttys003; rm", bundleIdentifier: "com.apple.Terminal"))
        XCTAssertNil(AgentReplyRequest(text: "  \n ", tty: "ttys003", bundleIdentifier: "com.apple.Terminal"))
        XCTAssertNil(AgentReplyRequest(text: "a\u{1b}[2J", tty: "ttys003", bundleIdentifier: "com.apple.Terminal"))
        XCTAssertNil(AgentReplyRequest(text: String(repeating: "x", count: AgentReplyRequest.maximumLength + 1), tty: "ttys003", bundleIdentifier: "com.apple.Terminal"))
        XCTAssertFalse(request.appleScriptSource.contains("yes please"), "the text is a parameter, never script source")
    }

    func testRoutes() {
        let terminal = AgentHost(tty: "ttys004", bundleIdentifier: "com.apple.Terminal", termProgram: "Apple_Terminal")
        XCTAssertEqual(AgentReplyRoute.route(for: terminal, typeIntoTerminal: true), .typeIntoTerminal(bundleIdentifier: "com.apple.Terminal", tty: "ttys004"))
        XCTAssertEqual(AgentReplyRoute.route(for: terminal, typeIntoTerminal: false), .copy(bundleIdentifier: "com.apple.Terminal"))
        let iTermViaEnvironment = AgentHost(tty: "ttys009", bundleIdentifier: nil, termProgram: "iTerm.app")
        XCTAssertEqual(AgentReplyRoute.route(for: iTermViaEnvironment, typeIntoTerminal: true), .typeIntoTerminal(bundleIdentifier: "com.googlecode.iterm2", tty: "ttys009"))
        let editor = AgentHost(tty: "ttys001", bundleIdentifier: "com.microsoft.VSCode", termProgram: "vscode")
        XCTAssertEqual(AgentReplyRoute.route(for: editor, typeIntoTerminal: true), .copy(bundleIdentifier: "com.microsoft.VSCode"))
        XCTAssertEqual(AgentReplyRoute.route(for: AgentHost(), typeIntoTerminal: true), .copy(bundleIdentifier: nil))
    }
}
