import XCTest
@testable import boringNotch

final class AgentUsageScannerTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("usage-scan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private var home: String { root.appendingPathComponent("home").path }
    private var cacheURL: URL { root.appendingPathComponent("cache/AgentUsage.plist") }

    private func claudeLine(_ id: String, output: Int, day: Int = 29, hour: Int = 10) -> String {
        #"{"type":"assistant","timestamp":"2026-12-\#(day)T\#(String(format: "%02d", hour)):00:00.000Z","requestId":"r\#(id)","message":{"id":"m\#(id)","model":"claude-opus-4-8","content":[{"type":"text","text":"line with \"usage\" in it"}],"usage":{"input_tokens":1,"cache_read_input_tokens":0,"cache_creation_input_tokens":0,"output_tokens":\#(output)}}}"#
    }

    @discardableResult
    private func writeClaude(_ name: String, _ lines: [String], modified: Date? = nil) throws -> URL {
        let folder = URL(fileURLWithPath: home).appendingPathComponent(".claude/projects/-Users-me-app", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
        return url
    }

    private func append(_ text: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    private func outputTokens(_ report: AgentUsageReport) -> Int { report.records.reduce(0) { $0 + $1.output } }

    private let now = ISO8601DateFormatter().date(from: "2026-12-30T00:00:00Z")!

    // MARK: Lines

    func testCursorFindsLinesAcrossChunksAndLeavesAHalfWrittenLine() throws {
        let url = root.appendingPathComponent("lines.jsonl")
        try "first line\nsecond, longer line\nthird".write(to: url, atomically: true, encoding: .utf8)
        var cursor = AgentLineCursor()
        var lines: [String] = []
        let collect: (UnsafeRawBufferPointer) -> Void = { lines.append(String(decoding: $0, as: UTF8.self)) }
        XCTAssertEqual(cursor.readNewLineBytes(at: url, chunkSize: 4, maxBytes: 5, reset: {}, collect), .stoppedEarly)
        XCTAssertEqual(lines, ["first line"], "stops at a line end once maxBytes were read")
        XCTAssertEqual(cursor.readNewLineBytes(at: url, chunkSize: 4, reset: {}, collect), .reachedEnd)
        XCTAssertEqual(lines, ["first line", "second, longer line"], "lines split over 4-byte chunks; the unfinished one waits")
        try append(" line\n\nfourth\n", to: url)
        XCTAssertEqual(cursor.readNewLineBytes(at: url, chunkSize: 4, reset: {}, collect), .reachedEnd)
        XCTAssertEqual(lines.suffix(2), ["third line", "fourth"], "only appended lines, empty lines skipped")

        var wasReset = false
        try "new\n".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(cursor.readNewLineBytes(at: url, reset: { wasReset = true }, collect), .reachedEnd)
        XCTAssertTrue(wasReset, "a shorter file is read again from the start")
        XCTAssertEqual(lines.last, "new")
        XCTAssertEqual(cursor.readNewLineBytes(at: root.appendingPathComponent("missing.jsonl"), reset: {}) { _ in }, .unreadable)
    }

    func testAgentTimestampsWithoutAFormatter() throws {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for text in ["2026-12-29T10:00:00.123Z", "2024-02-29T23:59:59.999Z", "2027-01-01T00:00:00.000Z", "1999-03-01T05:06:07.500Z"] {
            let fast = try XCTUnwrap(AgentUsageParser.utcDate(text), text)
            XCTAssertEqual(fast.timeIntervalSince1970, try XCTUnwrap(formatter.date(from: text)).timeIntervalSince1970, accuracy: 0.0005, text)
        }
        XCTAssertEqual(AgentUsageParser.utcDate("2026-12-29T10:00:00Z"), ISO8601DateFormatter().date(from: "2026-12-29T10:00:00Z"))
        for text in ["2026-12-29T10:00:00+05:30", "2026-13-01T00:00:00Z", "2026-12-29 10:00:00Z", "2026-12-29T10:00:00.Z", "garbage"] {
            XCTAssertNil(AgentUsageParser.utcDate(text), text)
        }
        XCTAssertNotNil(AgentUsageParser.date("2026-12-29T10:00:00+05:30"), "other forms still go through the formatter")
    }

    // MARK: Scanner

    func testReadsOnlyWhatWasAppendedAndKeepsItAcrossARestart() throws {
        let url = try writeClaude("a.jsonl", [claudeLine("1", output: 10), claudeLine("2", output: 20)])
        let scanner = AgentUsageScanner(home: home, cacheURL: cacheURL)
        let first = scanner.report(sources: [.claude], budget: 10, now: now)
        XCTAssertTrue(first.complete)
        XCTAssertEqual(outputTokens(first), 30)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheURL.path))

        try append(claudeLine("3", output: 5) + "\n", to: url)
        // Whole seconds, so the date survives being set again below.
        let stamp = Date(timeIntervalSince1970: 1_798_000_000)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: url.path)
        XCTAssertEqual(outputTokens(scanner.report(sources: [.claude], budget: 10, now: now)), 35)

        // Same size and date: a new scanner (a restarted helper) trusts what it kept, so it
        // must not read the file again. The changed bytes prove it did not.
        let text = try String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: #""output_tokens":10"#, with: #""output_tokens":90"#)
        try text.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: url.path)
        let restarted = AgentUsageScanner(home: home, cacheURL: cacheURL)
        XCTAssertEqual(outputTokens(restarted.report(sources: [.claude], budget: 10, now: now)), 35)

        restarted.forget()
        XCTAssertFalse(FileManager.default.fileExists(atPath: cacheURL.path))
        XCTAssertEqual(outputTokens(AgentUsageScanner(home: home, cacheURL: cacheURL).report(sources: [.claude], budget: 10, now: now)), 115)
    }

    func testATightBudgetReportsPartialResultsNewestFileFirst() throws {
        try writeClaude("old.jsonl", [claudeLine("o", output: 1, day: 20)], modified: now.addingTimeInterval(-3 * 86_400))
        try writeClaude("mid.jsonl", [claudeLine("m", output: 10, day: 25)], modified: now.addingTimeInterval(-2 * 86_400))
        try writeClaude("new.jsonl", [claudeLine("n", output: 100, day: 29)], modified: now.addingTimeInterval(-86_400))
        let scanner = AgentUsageScanner(home: home, cacheURL: nil)

        let first = scanner.report(sources: [.claude], budget: 0, now: now)
        XCTAssertFalse(first.complete)
        XCTAssertEqual(first.filesRead, 1)
        XCTAssertEqual(first.filesTotal, 3)
        XCTAssertEqual(outputTokens(first), 100, "the most recently changed file comes first")
        XCTAssertEqual(outputTokens(scanner.report(sources: [.claude], budget: 0, now: now)), 110)
        let last = scanner.report(sources: [.claude], budget: 0, now: now)
        XCTAssertTrue(last.complete)
        XCTAssertEqual(last.filesRead, 3)
        XCTAssertEqual(last.records, AgentUsageScanner(home: home, cacheURL: nil).report(sources: [.claude], budget: 10, now: now).records)
    }

    func testCodexContinuesFromTheTotalsItKept() throws {
        let folder = URL(fileURLWithPath: home).appendingPathComponent(".codex/sessions/2026/12/29", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("rollout-a.jsonl")
        func tokens(_ output: Int, _ minute: Int) -> String {
            #"{"timestamp":"2026-12-29T10:\#(String(format: "%02d", minute)):00.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":100,"cached_input_tokens":0,"output_tokens":\#(output)}}}}"#
        }
        let context = #"{"timestamp":"2026-12-29T10:00:00.000Z","type":"turn_context","payload":{"model":"gpt-5.5-codex"}}"#
        let filler = #"{"timestamp":"2026-12-29T10:00:30.000Z","type":"response_item","payload":{"type":"message","content":"no counts here"}}"#
        try [context, filler, tokens(10, 1), tokens(30, 2)].joined(separator: "\n").appending("\n").write(to: url, atomically: true, encoding: .utf8)
        let first = AgentUsageScanner(home: home, cacheURL: cacheURL).report(sources: [.codex], budget: 10, now: now)
        XCTAssertEqual(outputTokens(first), 30)
        XCTAssertEqual(first.records.first?.model, "gpt-5.5-codex")

        try append(tokens(45, 3) + "\n", to: url)
        let next = AgentUsageScanner(home: home, cacheURL: cacheURL).report(sources: [.codex], budget: 10, now: now)
        XCTAssertEqual(outputTokens(next), 45, "only the increase since the kept total is added")
        XCTAssertEqual(next.records.map(\.model), ["gpt-5.5-codex"])
    }

    // MARK: Limits reasons

    func testCopilotAnswersMapToReasons() throws {
        XCTAssertEqual(AgentCopilotLimits.report(status: nil, body: nil).unavailableKind, .failed)
        XCTAssertEqual(AgentCopilotLimits.report(status: 401, body: nil).unavailableKind, .refused)
        XCTAssertEqual(AgentCopilotLimits.report(status: 403, body: nil).unavailableKind, .refused)
        XCTAssertEqual(AgentCopilotLimits.report(status: 500, body: nil).unavailableKind, .failed)
        XCTAssertEqual(AgentCopilotLimits.report(status: 200, body: Data("not json".utf8)).unavailableKind, .failed)
        let unlimited = Data(#"{"quota_snapshots":{"chat":{"unlimited":true,"percent_remaining":100}}}"#.utf8)
        XCTAssertEqual(AgentCopilotLimits.report(status: 200, body: unlimited).unavailableKind, .noRecords)
        let limited = Data(#"{"quota_reset_date":"2027-01-01","quota_snapshots":{"premium_interactions":{"unlimited":false,"percent_remaining":25}}}"#.utf8)
        let report = AgentCopilotLimits.report(status: 200, body: limited)
        XCTAssertNil(report.unavailableKind)
        XCTAssertEqual(report.windows.first?.usedPercent, 75)
    }

    func testCopilotSignInIsLookedForOnlyInItsPluginFolder() throws {
        XCTAssertNil(AgentCopilotLimits.token(home: home))
        XCTAssertEqual(AgentCopilotLimits.noSignIn.unavailableKind, .noSignIn)
        let folder = URL(fileURLWithPath: home).appendingPathComponent(".config/github-copilot", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #"{"github.com:Iv1.made-up":{"user":"someone","oauth_token":"made-up-token"}}"#
            .write(to: folder.appendingPathComponent("apps.json"), atomically: true, encoding: .utf8)
        XCTAssertEqual(AgentCopilotLimits.token(home: home), "made-up-token")
    }

    func testCodexWithoutSessionsSaysSo() {
        XCTAssertEqual(AgentCodexLimits.read(home: home, now: now).unavailableKind, .noRecords)
    }
}
