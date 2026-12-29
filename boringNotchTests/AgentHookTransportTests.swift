//
//  AgentHookTransportTests.swift
//  boringNotchTests
//

import Foundation
import XCTest
@testable import boringNotch

final class AgentHookTransportTests: XCTestCase {
    private let token = String(repeating: "ab", count: 32)

    private func request(
        headers: [String: String] = [:], path: String = "/v1/hooks/claude/Stop", method: String = "POST"
    ) -> AgentHTTPRequest {
        var all = ["host": "127.0.0.1:45000", "authorization": "Bearer \(token)"]
        for (key, value) in headers { all[key] = value }
        return AgentHTTPRequest(method: method, path: path, headers: all.filter { !$0.value.isEmpty }, body: Data())
    }

    // MARK: Parsing

    func testParsesARequestArrivingInPieces() {
        let full = Data("POST /v1/hooks/claude/Stop HTTP/1.1\r\nHost: 127.0.0.1:45000\r\nContent-Length: 13\r\nX-Agent-TTY: ttys004\r\n\r\n{\"a\": \"body\"}".utf8)
        XCTAssertEqual(AgentHTTP.parse(full.prefix(20)), .incomplete)
        XCTAssertEqual(AgentHTTP.parse(full.prefix(full.count - 3)), .incomplete)
        guard case .complete(let parsed) = AgentHTTP.parse(full) else { return XCTFail("not parsed") }
        XCTAssertEqual(parsed.method, "POST")
        XCTAssertEqual(parsed.path, "/v1/hooks/claude/Stop")
        XCTAssertEqual(parsed.headers["x-agent-tty"], "ttys004")
        XCTAssertEqual(parsed.body, Data("{\"a\": \"body\"}".utf8))
    }

    func testParsesChunkedBodies() {
        let full = Data("POST /p HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n4\r\nWiki\r\n5\r\npedia\r\n0\r\n\r\n".utf8)
        guard case .complete(let parsed) = AgentHTTP.parse(full) else { return XCTFail("not parsed") }
        XCTAssertEqual(String(decoding: parsed.body, as: UTF8.self), "Wikipedia")
        XCTAssertEqual(AgentHTTP.parse(full.prefix(full.count - 5)), .incomplete)
    }

    func testRefusesOversizedOrMalformedRequests() {
        XCTAssertEqual(AgentHTTP.parse(Data("POST / HTTP/1.1\r\nContent-Length: 99999999\r\n\r\n".utf8)), .invalid)
        XCTAssertEqual(AgentHTTP.parse(Data("garbage\r\n\r\n".utf8)), .invalid)
        XCTAssertEqual(AgentHTTP.parse(Data(repeating: 0x41, count: AgentHTTP.maximumHeaderSize + 1)), .invalid)
    }

    // MARK: Authorisation

    func testAcceptsOnlyTheTokenFromALoopbackNonBrowserCaller() {
        XCTAssertTrue(AgentHookAuth.authorize(request(), token: token, port: 45000))
        XCTAssertTrue(AgentHookAuth.authorize(request(headers: ["host": "localhost:45000"]), token: token, port: 45000))
        XCTAssertFalse(AgentHookAuth.authorize(request(headers: ["authorization": ""]), token: token, port: 45000))
        XCTAssertFalse(AgentHookAuth.authorize(request(headers: ["authorization": "Bearer \(String(repeating: "cd", count: 32))"]), token: token, port: 45000))
        XCTAssertFalse(AgentHookAuth.authorize(request(headers: ["origin": "https://example.com"]), token: token, port: 45000), "browser requests are refused")
        XCTAssertFalse(AgentHookAuth.authorize(request(headers: ["host": "evil.example:45000"]), token: token, port: 45000), "DNS rebinding is refused")
        XCTAssertFalse(AgentHookAuth.authorize(request(method: "GET"), token: token, port: 45000))
        XCTAssertFalse(AgentHookAuth.authorize(request(), token: token, port: 45001))
    }

    func testRoutes() {
        XCTAssertEqual(AgentHookAuth.route(for: "/v1/hooks/codex/PermissionRequest"), .hook(.codex, event: "PermissionRequest"))
        XCTAssertNil(AgentHookAuth.route(for: "/v1/hooks/cursor/Stop"))
        XCTAssertNil(AgentHookAuth.route(for: "/v1/hooks/claude/Stop/extra"))
        XCTAssertNil(AgentHookAuth.route(for: "/v1/hooks/claude/St%20op"))
        XCTAssertEqual(AgentHookAuth.route(for: "/v1/status/claude"), .statusLine)
        XCTAssertNil(AgentHookAuth.route(for: "/v1/status/codex"))
    }

    func testHostHeadersAreKeptOnlyWhenWellFormed() {
        let host = AgentHookAuth.host(from: ["x-agent-tty": "ttys012", "x-agent-host": "com.googlecode.iterm2", "x-agent-term": "iTerm.app"])
        XCTAssertEqual(host, AgentHost(tty: "ttys012", bundleIdentifier: "com.googlecode.iterm2", termProgram: "iTerm.app"))
        let bad = AgentHookAuth.host(from: ["x-agent-tty": "../../etc", "x-agent-host": "a b"])
        XCTAssertNil(bad.tty)
        XCTAssertNil(bad.bundleIdentifier)
    }

    // MARK: End to end

    /// The generated script, run by `/bin/sh`, reaches the listener with the token and
    /// prints the app's answer; a script with the wrong token gets nothing.
    func testScriptDeliversEventsAndPrintsTheAnswer() async throws {
        let delegate = RecordingDelegate(answer: Data(#"{"ok":true}"#.utf8))
        let port = AgentHookScriptRunner.closedPort()
        let server = AgentHookServer(port: port, token: token, delegate: delegate)
        try await server.start { _ in }
        defer { Task { await server.stop() } }
        try await Task.sleep(for: .milliseconds(200))

        let input = #"{"session_id":"abc","hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"ls"}}"#
        let result = try await Task.detached {
            try AgentHookScriptRunner.run(port: port, token: self.token, agent: "claude", event: "PermissionRequest", input: input)
        }.value
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.output, #"{"ok":true}"#)
        let events = await delegate.events
        XCTAssertEqual(events.map(\.sessionID), ["abc"])
        XCTAssertEqual(events.first?.toolInput?["command"]?.string, "ls")

        let refused = try await Task.detached {
            try AgentHookScriptRunner.run(port: port, token: String(repeating: "cd", count: 32), agent: "claude", event: "Stop", input: #"{"session_id":"x"}"#)
        }.value
        XCTAssertEqual(refused.status, 0)
        XCTAssertEqual(refused.output, "")
        let afterRefusal = await delegate.events
        XCTAssertEqual(afterRefusal.count, 1)
    }
}

private actor RecordingDelegate: AgentHookServerDelegate {
    let answer: Data
    private(set) var events: [AgentHookEvent] = []

    init(answer: Data) { self.answer = answer }

    func handleHook(_ event: AgentHookEvent, connectionID: UUID) async -> Data {
        events.append(event)
        return answer
    }

    func hookConnectionClosed(_ connectionID: UUID) async {}

    func handleStatusLine(_ payload: AgentStatusLinePayload) async {}
}
