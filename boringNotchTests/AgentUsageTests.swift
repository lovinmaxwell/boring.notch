//
//  AgentUsageTests.swift
//  boringNotchTests
//

import Foundation
import XCTest
@testable import boringNotch

final class AgentUsageTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func object(_ json: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
    }

    private func claudeLine(id: String, request: String = "r1", time: String = "2026-12-28T10:00:00.000Z", model: String = "claude-sonnet-4-5", output: Int = 10) -> String {
        #"{"type":"assistant","timestamp":"\#(time)","requestId":"\#(request)","message":{"id":"\#(id)","model":"\#(model)","content":[],"usage":{"input_tokens":3,"cache_creation_input_tokens":100,"cache_read_input_tokens":1000,"output_tokens":\#(output)}}}"#
    }

    func testClaudeEntries() throws {
        let line = claudeLine(id: "m1")
        XCTAssertTrue(AgentUsageParser.mayHoldClaudeUsage(Data(line.utf8)))
        let entry = try XCTUnwrap(AgentUsageParser.claudeEntry(object(line)))
        XCTAssertEqual(entry.input, 3)
        XCTAssertEqual(entry.cacheWrite, 100)
        XCTAssertEqual(entry.cacheRead, 1000)
        XCTAssertEqual(entry.output, 10)
        XCTAssertEqual(entry.model, "claude-sonnet-4-5")
        XCTAssertEqual(entry.dedupeKey, "m1:r1")
        XCTAssertNil(AgentUsageParser.claudeEntry(object(claudeLine(id: "m2", model: "<synthetic>"))))
        XCTAssertNil(AgentUsageParser.claudeEntry(object(#"{"type":"user","timestamp":"2026-12-28T10:00:00Z","message":{"usage":{}}}"#)))
    }

    func testAggregationCountsARepeatedResponseOnceAndSplitsDays() {
        let entries = [
            claudeLine(id: "m1"), claudeLine(id: "m1"), // streamed in two lines
            claudeLine(id: "m2", time: "2026-12-28T23:59:00.000Z"),
            claudeLine(id: "m3", time: "2026-12-29T00:01:00.000Z", model: "claude-opus-4-8"),
        ].compactMap { AgentUsageParser.claudeEntry(object($0)) }
        let records = AgentUsageAggregator.aggregate([("claude", entries)], since: nil, calendar: utc)
        XCTAssertEqual(records.map(\.day), ["2026-12-28", "2026-12-29"])
        XCTAssertEqual(records.first?.requests, 2)
        XCTAssertEqual(records.first?.output, 20)
        XCTAssertEqual(records.last?.model, "claude-opus-4-8")
        let recent = AgentUsageAggregator.aggregate([("claude", entries)], since: utc.date(from: DateComponents(year: 2026, month: 12, day: 29)), calendar: utc)
        XCTAssertEqual(recent.count, 1)
    }

    func testCodexCountsEachIncreaseOfTheRunningTotal() {
        var reader = AgentUsageParser.CodexReader()
        func tokenCount(_ input: Int, cached: Int, output: Int, time: String) -> [String: Any] {
            object(#"{"timestamp":"\#(time)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\#(input),"cached_input_tokens":\#(cached),"output_tokens":\#(output)},"last_token_usage":{"input_tokens":\#(input)},"model_context_window":272000}}}"#)
        }
        reader.read(object(#"{"timestamp":"2026-12-28T10:00:00.000Z","type":"turn_context","payload":{"model":"gpt-5-codex"}}"#))
        reader.read(tokenCount(1000, cached: 200, output: 50, time: "2026-12-28T10:00:01.000Z"))
        reader.read(tokenCount(1000, cached: 200, output: 50, time: "2026-12-28T10:00:02.000Z")) // repeated, no new tokens
        reader.read(tokenCount(2500, cached: 900, output: 80, time: "2026-12-28T10:00:03.000Z"))
        XCTAssertEqual(reader.entries.count, 2)
        XCTAssertEqual(reader.entries[0].input, 800)
        XCTAssertEqual(reader.entries[0].cacheRead, 200)
        XCTAssertEqual(reader.entries[1].input, 800, "1600 more input of which 700 cached")
        XCTAssertEqual(reader.entries[1].cacheRead, 700)
        XCTAssertEqual(reader.entries[1].output, 30)
        XCTAssertEqual(reader.entries[1].model, "gpt-5-codex")
        XCTAssertEqual(reader.contextWindow, 272_000)
        // A restarted process starts its total again.
        reader.read(tokenCount(100, cached: 0, output: 5, time: "2026-12-28T11:00:00.000Z"))
        XCTAssertEqual(reader.entries.last?.input, 100)
    }

    func testTotalsPerPeriod() throws {
        let records = [
            AgentUsageRecord(day: "2026-12-29", agent: "claude", model: "claude-sonnet-4-5", input: 1_000_000, output: 0, requests: 1),
            AgentUsageRecord(day: "2026-12-28", agent: "codex", model: "gpt-5-codex", input: 0, output: 1_000_000, requests: 1),
            AgentUsageRecord(day: "2026-12-01", agent: "claude", model: "mystery-model", input: 500, requests: 1),
            AgentUsageRecord(day: "2026-01-02", agent: "claude", model: "claude-sonnet-4-5", output: 10, requests: 1),
            AgentUsageRecord(day: "2025-12-31", agent: "claude", model: "claude-sonnet-4-5", output: 99, requests: 1),
        ]
        let now = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 12)))
        let day = AgentUsageTotals(records: records, period: .day, now: now, calendar: utc, price: AgentPricing.cost)
        XCTAssertEqual(day.tokens, 1_000_000)
        XCTAssertEqual(try XCTUnwrap(day.cost), 3, accuracy: 0.0001)
        let week = AgentUsageTotals(records: records, period: .week, now: now, calendar: utc, price: AgentPricing.cost)
        XCTAssertEqual(week.tokens, 2_000_000, "Monday 28 and Tuesday 29")
        XCTAssertEqual(try XCTUnwrap(week.cost), 13, accuracy: 0.0001)
        let month = AgentUsageTotals(records: records, period: .month, now: now, calendar: utc, price: AgentPricing.cost)
        XCTAssertEqual(month.tokens, 2_000_500)
        XCTAssertTrue(month.hasUnpricedTokens)
        XCTAssertEqual(month.daily.map(\.day), ["2026-12-01", "2026-12-28", "2026-12-29"])
        let year = AgentUsageTotals(records: records, period: .year, now: now, calendar: utc, price: AgentPricing.cost)
        XCTAssertEqual(year.tokens, 2_000_510)
    }

    func testPricesOnlyForKnownModels() {
        XCTAssertNotNil(AgentPricing.rates(for: "claude-opus-4-5-20251101"))
        XCTAssertEqual(AgentPricing.rates(for: "claude-opus-4-1-20250805")?.input, 15)
        XCTAssertEqual(AgentPricing.rates(for: "claude-3-5-haiku-20241022")?.input, 0.8)
        XCTAssertEqual(AgentPricing.rates(for: "gpt-5-codex")?.output, 10)
        XCTAssertNil(AgentPricing.rates(for: "gpt-4.1"))
        XCTAssertNil(AgentPricing.cost(of: AgentUsageRecord(day: "d", agent: "a", model: "unknown", input: 5)))
    }
}

final class AgentLimitsTests: XCTestCase {
    private func object(_ json: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testCodexWindows() throws {
        let limits = object(#"{"limit_id":"codex","primary":{"used_percent":42.5,"window_minutes":300,"resets_at":1800003600},"secondary":{"used_percent":10,"window_minutes":10080,"resets_in_seconds":86400}}"#)
        let windows = try XCTUnwrap(AgentLimitParser.codexWindows(limits, observedAt: now, now: now))
        XCTAssertEqual(windows.map(\.label), ["5 hours", "Week"])
        XCTAssertEqual(windows[0].usedPercent, 42.5)
        XCTAssertEqual(windows[0].resetsAt, Date(timeIntervalSince1970: 1_800_003_600))
        XCTAssertEqual(windows[1].resetsAt, now.addingTimeInterval(86_400))
        XCTAssertEqual(windows[1].windowSeconds, 604_800)
        let expired = object(#"{"primary":{"used_percent":99,"window_minutes":300,"resets_at":1700000000}}"#)
        XCTAssertEqual(AgentLimitParser.codexWindows(expired, observedAt: now, now: now), [], "a window that already reset says nothing")
        XCTAssertNil(AgentLimitParser.codexWindows(object(#"{"limit_id":"other","primary":{"used_percent":1}}"#), observedAt: now, now: now))
    }

    func testClaudeStatusLineWindows() throws {
        let input = object(#"{"session_id":"s","rate_limits":{"five_hour":{"used_percentage":23.5,"resets_at":1800001000},"seven_day":{"used_percentage":41.2,"resets_at":1800500000}}}"#)
        let windows = try XCTUnwrap(AgentLimitParser.claudeStatusLineWindows(input, now: now))
        XCTAssertEqual(windows.map(\.label), ["5 hours", "Week"])
        XCTAssertEqual(windows[1].usedPercent, 41.2)
        XCTAssertNil(AgentLimitParser.claudeStatusLineWindows(object(#"{"session_id":"s"}"#), now: now), "API-key sessions have no limits")
        let payload = try XCTUnwrap(AgentStatusLinePayload.parse(Data(#"{"session_id":"s","context_window":{"used_percentage":37,"context_window_size":200000},"cost":{"total_cost_usd":1.25},"model":{"id":"claude-opus-4-8"}}"#.utf8), now: now))
        XCTAssertNil(payload.windows)
        XCTAssertEqual(payload.contextUsedPercent, 37)
        XCTAssertEqual(payload.costUSD, 1.25)
        XCTAssertEqual(payload.model, "claude-opus-4-8")
    }

    func testCopilotWindows() throws {
        let response = object(#"{"quota_reset_date":"2027-01-01","quota_snapshots":{"premium_interactions":{"entitlement":300,"remaining":75,"percent_remaining":25.0,"unlimited":false},"chat":{"unlimited":true,"percent_remaining":100}}}"#)
        let windows = try XCTUnwrap(AgentLimitParser.copilotWindows(response))
        XCTAssertEqual(windows.map(\.label), ["Premium requests"])
        XCTAssertEqual(windows[0].usedPercent, 75)
        XCTAssertNotNil(windows[0].resetsAt)
        XCTAssertNil(AgentLimitParser.copilotWindows(object(#"{"login":"x"}"#)))
    }

    func testPace() {
        let window = AgentLimitWindow(label: "5 hours", usedPercent: 50, resetsAt: now.addingTimeInterval(3 * 3600), windowSeconds: 5 * 3600)
        // Half used in two hours: the rest lasts two more hours, one before the reset.
        XCTAssertEqual(AgentLimitParser.pace(of: window, now: now), .runsOut(now.addingTimeInterval(2 * 3600)))
        let slow = AgentLimitWindow(label: "5 hours", usedPercent: 10, resetsAt: now.addingTimeInterval(3 * 3600), windowSeconds: 5 * 3600)
        XCTAssertEqual(AgentLimitParser.pace(of: slow, now: now), .lasts)
        let early = AgentLimitWindow(label: "5 hours", usedPercent: 3, resetsAt: now.addingTimeInterval(5 * 3600 - 60), windowSeconds: 5 * 3600)
        XCTAssertEqual(AgentLimitParser.pace(of: early, now: now), .unknown)
        XCTAssertEqual(AgentLimitParser.pace(of: AgentLimitWindow(label: "x", usedPercent: 50, resetsAt: nil, windowSeconds: 60), now: now), .unknown)
    }

    func testCodexLimitsFromSessionFiles() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("agents-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        XCTAssertNotNil(AgentCodexLimits.read(home: home.path, now: Date()).unavailableReason)
        let folder = home.appendingPathComponent(".codex/sessions/2026/12/29")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let reset = Int(Date().timeIntervalSince1970) + 3600
        let lines = [
            #"{"timestamp":"2026-12-29T08:00:00.000Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":20,"window_minutes":300,"resets_at":\#(reset)}}}}"#,
            #"{"timestamp":"2026-12-29T09:00:00.000Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":35,"window_minutes":300,"resets_at":\#(reset)}}}}"#,
        ]
        try lines.joined(separator: "\n").write(to: folder.appendingPathComponent("rollout-a.jsonl"), atomically: true, encoding: .utf8)
        let report = AgentCodexLimits.read(home: home.path, now: Date())
        XCTAssertEqual(report.source, .localRecords)
        XCTAssertEqual(report.windows.first?.usedPercent, 35, "the newest record wins")
    }
}

final class AgentLogAccessTests: XCTestCase {
    func testTranscriptPathsMustBeInsideTheAgentsLogFolder() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("agents-home-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: home) }
        let project = (home as NSString).appendingPathComponent(".claude/projects/-Users-me-app")
        try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
        let transcript = (project as NSString).appendingPathComponent("abc.jsonl")
        FileManager.default.createFile(atPath: transcript, contents: Data())
        let outside = (home as NSString).appendingPathComponent("secret.jsonl")
        FileManager.default.createFile(atPath: outside, contents: Data())
        let link = (project as NSString).appendingPathComponent("link.jsonl")
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: outside)

        XCTAssertNotNil(AgentTranscriptLocation.validatedTranscript(path: transcript, agent: .claude, home: home))
        XCTAssertNil(AgentTranscriptLocation.validatedTranscript(path: transcript, agent: .codex, home: home), "another agent's folder")
        XCTAssertNil(AgentTranscriptLocation.validatedTranscript(path: outside, agent: .claude, home: home))
        XCTAssertNil(AgentTranscriptLocation.validatedTranscript(path: link, agent: .claude, home: home), "a symlink out of the folder")
        XCTAssertNil(AgentTranscriptLocation.validatedTranscript(path: "\(project)/../../../secret.jsonl", agent: .claude, home: home))
        XCTAssertNil(AgentTranscriptLocation.validatedTranscript(path: project, agent: .claude, home: home))
    }

    func testTranscriptSummaryReadsOnlyAppendedLines() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("t-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let first = #"{"type":"assistant","timestamp":"2026-12-29T10:00:00.000Z","requestId":"r","message":{"id":"m1","model":"claude-opus-4-8","usage":{"input_tokens":5,"cache_read_input_tokens":1000,"cache_creation_input_tokens":0,"output_tokens":100}}}"#
        let second = #"{"type":"assistant","timestamp":"2026-12-29T10:02:00.000Z","requestId":"s","message":{"id":"m2","model":"claude-opus-4-8","usage":{"input_tokens":7,"cache_read_input_tokens":1200,"cache_creation_input_tokens":50,"output_tokens":20}}}"#
        try (first + "\n" + String(second.prefix(40))).write(to: url, atomically: true, encoding: .utf8)
        var cursor = AgentLineCursor()
        var reader = AgentTranscriptReader(agent: .claude)
        XCTAssertTrue(cursor.readNewLines(at: url, reset: {}) { reader.read(line: $0) })
        XCTAssertEqual(reader.summary.responses, 1, "a half-written line waits")
        try (first + "\n" + second + "\n").write(to: url, atomically: true, encoding: .utf8)
        XCTAssertTrue(cursor.readNewLines(at: url, reset: {}) { reader.read(line: $0) })
        XCTAssertEqual(reader.summary.responses, 2)
        XCTAssertEqual(reader.summary.output, 120)
        XCTAssertEqual(reader.summary.contextTokens, 1257)
        XCTAssertEqual(reader.summary.model, "claude-opus-4-8")
        XCTAssertEqual(try XCTUnwrap(reader.summary.outputPerMinute), 60, accuracy: 0.001)
    }

    func testOpenCodeStorageRecords() throws {
        let message: [String: Any] = ["id": "msg_1", "role": "assistant", "modelID": "claude-sonnet-4-5", "time": ["created": 1_800_000_000_000.0],
                                      "tokens": ["input": 10, "output": 20, "reasoning": 5, "cache": ["read": 100, "write": 1]]]
        let entry = try XCTUnwrap(AgentOpenCodeStore.usageEntry(message))
        XCTAssertEqual(entry.output, 25)
        XCTAssertEqual(entry.cacheRead, 100)
        XCTAssertEqual(entry.date, Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertNil(AgentOpenCodeStore.usageEntry(["role": "user", "tokens": ["input": 1], "time": ["created": 1]]))
        let session = try XCTUnwrap(AgentOpenCodeStore.session(["id": "ses_1", "title": "Fix bug", "directory": "/p", "time": ["created": 1_000.0, "updated": 2_000.0]]))
        XCTAssertEqual(session.title, "Fix bug")
        XCTAssertEqual(session.updatedAt, Date(timeIntervalSince1970: 2))
    }

    func testStatusLineForwarderKeepsAndRestoresTheUsersStatusLine() throws {
        let script = "/Users/me/Library/Application Support/Notchyard/AgentHooks/notchyard-statusline"
        let original: [String: Any] = ["type": "command", "command": "~/bin/line.sh", "padding": 0]
        let root: [String: Any] = ["model": "opus", "statusLine": original]
        let installed = try XCTUnwrap(AgentStatusLineConfig.installing(in: root, scriptPath: script))
        XCTAssertEqual(installed.replaced?["command"] as? String, "~/bin/line.sh")
        let line = try XCTUnwrap(installed.root["statusLine"] as? [String: Any])
        XCTAssertEqual(line["command"] as? String, "'\(script)'")
        XCTAssertEqual(line["padding"] as? Int, 0, "other status line options stay")
        XCTAssertTrue(AgentStatusLineConfig.isOwn(line))
        // Installing again does not take the forwarder for the user's setting.
        XCTAssertNil(try XCTUnwrap(AgentStatusLineConfig.installing(in: installed.root, scriptPath: script)).replaced)
        let removed = AgentStatusLineConfig.removing(from: installed.root, original: installed.replaced)
        XCTAssertEqual(AgentHookConfig.serialize(removed), AgentHookConfig.serialize(root))
        // Without an earlier status line, removal leaves none.
        let fresh = try XCTUnwrap(AgentStatusLineConfig.installing(in: ["model": "opus"], scriptPath: script))
        XCTAssertNil(fresh.replaced)
        XCTAssertNil(AgentStatusLineConfig.removing(from: fresh.root, original: nil)["statusLine"])
        // A status line the user set later is left alone.
        let userChanged: [String: Any] = ["statusLine": ["type": "command", "command": "other"]]
        XCTAssertEqual(AgentHookConfig.serialize(AgentStatusLineConfig.removing(from: userChanged, original: original)), AgentHookConfig.serialize(userChanged))
    }
}
