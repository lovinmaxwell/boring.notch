//
//  VideoToolsSelfCheck.swift
//  BoringNotchXPCHelper
//
//  Checks, in the helper itself, that the confinement the video tools run under holds and
//  that cancelling stops a tool together with everything it started. The tools only ever
//  run in this process's context (outside the App Sandbox), so this is where it has to be
//  checked: a sandboxed process cannot start sandbox-exec or list another process's children.
//
//  Fixed programs and arguments only: /bin stands in for the tools folder, /bin/cat reads a
//  file in a fresh job folder and a file next to it, /usr/bin/head must not start, and a
//  shell with two sleeps is cancelled. Nothing comes from the caller.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import Darwin
import Foundation

extension BoringNotchXPCHelper {
    @objc func checkVideoTools(with reply: @escaping (Data) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            reply(VideoToolsService.encode(VideoToolsSelfCheck.run(includeCancel: true)))
        }
    }
}

enum VideoToolsSelfCheck {
    /// A process for `executable` under `profile`, with the environment and working folder
    /// every video tool run gets. The one place the confined launch is put together.
    static func confinedProcess(executable: URL, arguments: [String], profile: String, job: URL) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        process.arguments = ["-p", profile, executable.path] + arguments
        process.environment = VideoToolsSandboxProfile.environment(job: job)
        process.currentDirectoryURL = job
        process.standardInput = FileHandle.nullDevice
        return process
    }

    static func run(includeCancel: Bool) -> VideoToolsCheckReply {
        var reply = VideoToolsCheckReply()
        guard let layout = VideoToolsService.layout() else {
            reply.error = "No folder for the video tools."
            return reply
        }
        // A throwaway folder next to the tools' own, so it sits inside the home folder exactly
        // like a real job folder does.
        let scratch = layout.root.deletingLastPathComponent()
            .appendingPathComponent("VideoToolsCheck-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let job = scratch.appendingPathComponent("job", isDirectory: true)
        let tools = URL(fileURLWithPath: "/bin", isDirectory: true)
        let allowed = job.appendingPathComponent("allowed.txt")
        let outside = scratch.appendingPathComponent("outside.txt")
        do {
            try FileManager.default.createDirectory(
                at: job.appendingPathComponent("tmp", isDirectory: true), withIntermediateDirectories: true)
            try Data("allowed".utf8).write(to: allowed)
            try Data("outside".utf8).write(to: outside)
        } catch {
            reply.error = "Could not prepare the check: \(error.localizedDescription)"
            return reply
        }
        guard let profile = VideoToolsSandboxProfile.make(
            home: FileManager.default.homeDirectoryForCurrentUser, tools: tools, job: job) else {
            reply.error = VideoToolsError.confinement.message
            return reply
        }

        let cat = tools.appendingPathComponent("cat")
        let readInside = runToEnd(confinedProcess(executable: cat, arguments: [allowed.path], profile: profile, job: job))
        reply.readsJobFolder = readInside?.status == 0 && readInside?.output == "allowed"
        let readOutside = runToEnd(confinedProcess(executable: cat, arguments: [outside.path], profile: profile, job: job))
        reply.blocksRestOfHome = readOutside != nil && readOutside?.status != 0 && readOutside?.output.isEmpty == true
        let otherProgram = runToEnd(confinedProcess(
            executable: URL(fileURLWithPath: "/usr/bin/head"), arguments: [allowed.path], profile: profile, job: job))
        reply.blocksOtherPrograms = otherProgram != nil && otherProgram?.status != 0 && otherProgram?.output.isEmpty == true

        if includeCancel {
            reply.cancelStopsEverything = cancelStopsEverything(profile: profile, job: job, tools: tools)
        }
        return reply
    }

    /// Runs `process` to the end (at most 10 s) and returns its exit status and output.
    /// Nil when it could not be started or did not finish.
    private static func runToEnd(_ process: Process) -> (status: Int32, output: String)? {
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return nil }
        guard done.wait(timeout: .now() + 10) == .success else {
            ProcessTree.terminate(process.processIdentifier)
            return nil
        }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return (process.terminationStatus, output)
    }

    /// Starts a confined shell that starts two more programs, cancels it the way a download is
    /// cancelled, and checks that all three are gone.
    private static func cancelStopsEverything(profile: String, job: URL, tools: URL) -> Bool {
        let process = confinedProcess(
            executable: tools.appendingPathComponent("sh"),
            arguments: ["-c", "/bin/sleep 30 & /bin/sleep 30 & wait"], profile: profile, job: job)
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return false }

        var children: [pid_t] = []
        for _ in 0..<100 where children.count < 2 {
            Thread.sleep(forTimeInterval: 0.05)
            children = ProcessTree.descendants(of: process.processIdentifier)
        }
        ProcessTree.terminate(process.processIdentifier)
        guard done.wait(timeout: .now() + 10) == .success else { return false }
        guard children.count == 2, process.terminationReason == .uncaughtSignal else { return false }
        // The sleeps are orphaned once the shell ends; launchd reaps them shortly after.
        for _ in 0..<40 {
            if children.allSatisfy({ kill($0, 0) != 0 }) { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return false
    }
}
