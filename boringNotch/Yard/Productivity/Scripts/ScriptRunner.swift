//
//  ScriptRunner.swift
//  Notchyard
//
//  Runs a script from the scripts folder with the sandbox-approved NSUserScriptTask
//  classes and keeps its output and result for the notch and the window.
//

import AppKit
import Defaults
import Foundation

struct ScriptRunResult: Equatable {
    enum Status: Equatable {
        case running
        case succeeded
        case failed(String)
    }

    var status: Status
    var output: String
    var startedAt: Date
    var finishedAt: Date?

    var statusText: String {
        switch status {
        case .running: String(localized: "Running…", comment: "Script status")
        case .succeeded: String(localized: "Finished, exit status 0", comment: "Script status")
        case .failed(let message): String(localized: "Failed: \(message)", comment: "Script status")
        }
    }
}

/// Collects a script's output up to a limit, so a chatty script cannot fill memory.
struct ScriptOutputBuffer {
    static let limit = 32 * 1024
    private(set) var data = Data()
    private(set) var truncated = false

    mutating func append(_ chunk: Data) {
        let room = Self.limit - data.count
        guard room > 0 else {
            truncated = truncated || !chunk.isEmpty
            return
        }
        data.append(chunk.prefix(room))
        if chunk.count > room { truncated = true }
    }

    var text: String {
        let string = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return truncated ? string + "\n…" : string
    }
}

@MainActor
final class ScriptRunner: ObservableObject {
    static let shared = ScriptRunner()

    /// The latest run of each script, by file name.
    @Published private(set) var results: [String: ScriptRunResult] = [:]

    private init() {}

    func isRunning(_ entry: ScriptEntry) -> Bool { results[entry.fileName]?.status == .running }

    func run(_ entry: ScriptEntry) {
        guard Defaults[.scriptsEnabled], !isRunning(entry) else { return }
        // Only files listed from the scripts folder run; anything else is refused.
        guard let folder = ScriptLibrary.shared.folderURL,
              entry.url.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path
        else { return }
        results[entry.fileName] = ScriptRunResult(status: .running, output: "", startedAt: Date())
        switch entry.kind {
        case .shell: runUnix(entry)
        case .appleScript: runAppleScript(entry)
        case .automator: runAutomator(entry)
        }
    }

    private func finish(_ entry: ScriptEntry, output: String, error: Error?) {
        guard var result = results[entry.fileName] else { return }
        result.output = output
        result.finishedAt = Date()
        result.status = error.map { .failed(Self.describe($0)) } ?? .succeeded
        results[entry.fileName] = result
    }

    static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        if let message = nsError.userInfo[NSAppleScript.errorMessage] as? String { return message }
        if nsError.domain == NSPOSIXErrorDomain {
            return String(localized: "exit status \(nsError.code)", comment: "Script failure detail")
        }
        return nsError.localizedDescription
    }

    // MARK: - Kinds

    private func runUnix(_ entry: ScriptEntry) {
        let task: NSUserUnixTask
        do {
            task = try NSUserUnixTask(url: entry.url)
        } catch {
            finish(entry, output: "", error: error)
            return
        }
        let pipe = Pipe()
        let collector = OutputCollector()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            collector.append(handle.availableData)
        }
        task.standardOutput = pipe.fileHandleForWriting
        task.standardError = pipe.fileHandleForWriting
        task.execute(withArguments: nil) { error in
            try? pipe.fileHandleForWriting.close()
            pipe.fileHandleForReading.readabilityHandler = nil
            collector.append(pipe.fileHandleForReading.readDataToEndOfFile())
            let output = collector.text
            Task { @MainActor in ScriptRunner.shared.finish(entry, output: output, error: error) }
        }
    }

    private func runAppleScript(_ entry: ScriptEntry) {
        do {
            let task = try NSUserAppleScriptTask(url: entry.url)
            task.execute(withAppleEvent: nil) { result, error in
                let output = result?.stringValue ?? ""
                Task { @MainActor in ScriptRunner.shared.finish(entry, output: output, error: error) }
            }
        } catch {
            finish(entry, output: "", error: error)
        }
    }

    private func runAutomator(_ entry: ScriptEntry) {
        do {
            let task = try NSUserAutomatorTask(url: entry.url)
            task.execute(withInput: nil) { result, error in
                let output = result.map { String(describing: $0) } ?? ""
                Task { @MainActor in ScriptRunner.shared.finish(entry, output: output, error: error) }
            }
        } catch {
            finish(entry, output: "", error: error)
        }
    }
}

/// Thread-safe output collection for the pipe's background reads.
private final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = ScriptOutputBuffer()

    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        buffer.append(data)
        lock.unlock()
    }

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return buffer.text
    }
}
