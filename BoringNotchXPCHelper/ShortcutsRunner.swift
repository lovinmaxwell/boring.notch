//
//  ShortcutsRunner.swift
//  BoringNotchXPCHelper
//
//  Lists and runs the user's Shortcuts with /usr/bin/shortcuts for the app's Shortcuts workspace.
//

import Foundation

extension BoringNotchXPCHelper {
    @objc func listShortcuts(with reply: @escaping (Data) -> Void) {
        ShortcutsRunner.queue.async {
            guard let entries = ShortcutsRunner.list() else {
                reply(Data())
                return
            }
            reply((try? JSONEncoder().encode(entries)) ?? Data())
        }
    }

    @objc func runShortcut(_ identifier: String, input: String?, with reply: @escaping (Bool, String) -> Void) {
        guard ShortcutsCommand.isValidIdentifier(identifier), ShortcutsCommand.isValidInput(input) else {
            reply(false, "")
            return
        }
        ShortcutsRunner.queue.async {
            // Only a shortcut the user actually has: list again and look the identifier up.
            guard let listed = ShortcutsRunner.list(), ShortcutsCommand.isRunnable(identifier, listed: listed) else {
                reply(false, "")
                return
            }
            ShortcutsRunner.run(identifier, input: input, reply: reply)
        }
    }
}

enum ShortcutsRunner {
    /// Listing is serial; runs happen off this queue so a slow shortcut does not block listing.
    static let queue = DispatchQueue(label: "dev.lovinmaxwell.notchyard.helper.shortcuts")
    private static let runQueue = DispatchQueue(label: "dev.lovinmaxwell.notchyard.helper.shortcuts.run", attributes: .concurrent)
    private static let runLimit = DispatchSemaphore(value: 2)
    private static let listTimeout: TimeInterval = 20
    private static let runTimeout: TimeInterval = 300

    static func list() -> [ShortcutEntry]? {
        guard let result = execute(["list", "--show-identifiers"], timeout: listTimeout), result.status == 0 else {
            return nil
        }
        return ShortcutsCommand.parseList(String(decoding: result.output, as: UTF8.self))
    }

    static func run(_ identifier: String, input: String?, reply: @escaping (Bool, String) -> Void) {
        runQueue.async {
            guard runLimit.wait(timeout: .now() + 1) == .success else {
                reply(false, "")
                return
            }
            defer { runLimit.signal() }

            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("NotchyardShortcuts-\(UUID().uuidString)", isDirectory: true)
            guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else {
                reply(false, "")
                return
            }
            defer { try? FileManager.default.removeItem(at: folder) }

            var arguments = ["run", identifier]
            if let input, !input.isEmpty {
                let inputFile = folder.appendingPathComponent("input.txt")
                guard (try? input.write(to: inputFile, atomically: true, encoding: .utf8)) != nil else {
                    reply(false, "")
                    return
                }
                arguments += ["--input-path", inputFile.path]
            }
            let outputFile = folder.appendingPathComponent("output.txt")
            arguments += ["--output-path", outputFile.path, "--output-type", "public.plain-text"]

            guard let result = execute(arguments, timeout: runTimeout) else {
                reply(false, "")
                return
            }
            if result.status == 0 {
                let output = (try? String(contentsOf: outputFile, encoding: .utf8)) ?? ""
                reply(true, ShortcutsCommand.displayOutput(output))
            } else {
                reply(false, ShortcutsCommand.displayOutput(String(decoding: result.errorOutput, as: UTF8.self)))
            }
        }
    }

    private struct Result {
        let status: Int32
        let output: Data
        let errorOutput: Data
    }

    /// Runs /usr/bin/shortcuts with fixed arguments (no shell), killing it after `timeout`.
    private static func execute(_ arguments: [String], timeout: TimeInterval) -> Result? {
        let process = Process()
        process.executableURL = ShortcutsCommand.executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors

        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do {
            try process.run()
        } catch {
            return nil
        }
        // Drain both pipes while it runs so a large list cannot fill a pipe and stall it.
        var outputData = Data()
        var errorData = Data()
        let readers = DispatchGroup()
        DispatchQueue.global().async(group: readers) { outputData = output.fileHandleForReading.readDataToEndOfFile() }
        DispatchQueue.global().async(group: readers) { errorData = errors.fileHandleForReading.readDataToEndOfFile() }

        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = done.wait(timeout: .now() + 2)
            return nil
        }
        readers.wait()
        return Result(status: process.terminationStatus, output: outputData, errorOutput: errorData)
    }
}
