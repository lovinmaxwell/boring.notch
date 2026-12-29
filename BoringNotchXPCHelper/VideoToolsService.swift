//
//  VideoToolsService.swift
//  BoringNotchXPCHelper
//
//  Installs, verifies and runs yt-dlp and ffmpeg for video link downloads.
//  Each method does one job and checks its arguments; the tools only ever run
//  after their checksums (and ffmpeg's Developer ID) pass, inside a
//  sandbox-exec profile that confines them to their own folders.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import Darwin
import Foundation
import Security

extension BoringNotchXPCHelper {
    @objc func installVideoTools(with reply: @escaping (Data) -> Void) {
        Task { reply(VideoToolsService.encode(await VideoToolsService.shared.install(onlyIfMissing: true))) }
    }

    @objc func updateVideoTools(with reply: @escaping (Data) -> Void) {
        Task { reply(VideoToolsService.encode(await VideoToolsService.shared.install(onlyIfMissing: false))) }
    }

    @objc func removeVideoTools(with reply: @escaping (Bool) -> Void) {
        reply(VideoToolsService.shared.remove())
    }

    @objc func videoInfo(_ link: String, with reply: @escaping (Data) -> Void) {
        Task { reply(VideoToolsService.encode(await VideoToolsService.shared.info(link: link))) }
    }

    @objc func startVideoDownload(
        _ jobID: String, link: String, quality: Int, trimStart: Double, trimEnd: Double,
        with reply: @escaping (Data) -> Void
    ) {
        // The listener proxy has to be taken while this call is current.
        let listener = NSXPCConnection.current()?
            .remoteObjectProxyWithErrorHandler { _ in } as? BoringNotchXPCAppDelegate
        Task {
            let result = await VideoToolsService.shared.download(
                jobID: jobID, link: link, quality: quality, trimStart: trimStart, trimEnd: trimEnd
            ) { fraction, stage in
                listener?.videoDownloadDidProgress(jobID, fraction: fraction, stage: stage)
            }
            reply(VideoToolsService.encode(result))
        }
    }

    @objc func cancelVideoDownload(_ jobID: String, with reply: @escaping (Bool) -> Void) {
        reply(VideoToolsService.shared.cancel(jobID: jobID))
    }
}

final class VideoToolsService: @unchecked Sendable {
    static let shared = VideoToolsService()

    private let lock = NSLock()
    private var running: [String: Process] = [:]
    private var installing = false
    /// Set once the confinement check has passed in this helper process.
    private var confinementChecked = false

    static func encode<T: Encodable>(_ value: T) -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(value)) ?? Data()
    }

    // MARK: Paths

    /// The app's Application Support (inside its container when it has one) and its bundle id.
    static func layout() -> VideoToolsLayout? {
        let appURL = Bundle.main.bundleURL      // …/Notchyard.app/Contents/XPCServices/Helper.xpc
            .deletingLastPathComponent()        // XPCServices
            .deletingLastPathComponent()        // Contents
            .deletingLastPathComponent()        // Notchyard.app
        let bundleID = Bundle(url: appURL)?.bundleIdentifier ?? XPCPeerRequirement.appIdentifier
        let home = FileManager.default.homeDirectoryForCurrentUser
        let container = home.appendingPathComponent("Library/Containers/\(bundleID)/Data", isDirectory: true)
        let base = FileManager.default.fileExists(atPath: container.path) ? container : home
        return VideoToolsLayout(
            applicationSupport: base.appendingPathComponent("Library/Application Support", isDirectory: true),
            bundleIdentifier: bundleID
        )
    }

    // MARK: Install and update

    func install(onlyIfMissing: Bool) async -> VideoToolsReply {
        guard let layout = Self.layout() else { return VideoToolsReply(error: "No folder for the video tools.") }
        let alreadyBusy: Bool = lock.withLock {
            if installing { return true }
            installing = true
            return false
        }
        guard !alreadyBusy else { return VideoToolsReply(error: "An install is already running.") }
        defer { lock.withLock { installing = false } }

        if onlyIfMissing, let manifest = layout.readManifest(), (try? VideoToolsVerifier.verifyInstalled(layout: layout, manifest: manifest)) != nil {
            return VideoToolsReply(manifest: manifest)
        }
        do {
            let manifest = try await VideoToolsInstaller(layout: layout).installLatest()
            return VideoToolsReply(manifest: manifest)
        } catch {
            // The previous tools, if any, are untouched.
            return VideoToolsReply(manifest: layout.readManifest(), error: Self.describe(error))
        }
    }

    func remove() -> Bool {
        let jobs = lock.withLock { Array(running.keys) }
        jobs.forEach { _ = cancel(jobID: $0) }
        guard let layout = Self.layout() else { return false }
        return layout.removeAll()
    }

    // MARK: Running

    func info(link: String) async -> VideoInfoReply {
        guard let link = VideoLinkValidator.validate(link) else { return VideoInfoReply(error: "That is not a web link.") }
        guard let layout = Self.layout() else { return VideoInfoReply(error: "The video tools are not installed.") }
        let jobID = UUID().uuidString
        guard let job = layout.jobDirectory(jobID) else { return VideoInfoReply(error: "Bad job.") }
        defer { try? FileManager.default.removeItem(at: job) }
        do {
            try VideoToolsVerifier.verifyInstalled(layout: layout, manifest: layout.readManifest())
            let output = try await run(jobID: jobID, layout: layout, job: job, arguments: VideoToolsArguments.info(link: link, layout: layout), timeout: 240) { _ in }
            guard output.status == 0,
                  let line = output.lines.last(where: { $0.hasPrefix("{") }),
                  let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
                return VideoInfoReply(error: output.errorMessage ?? "Could not read the video's details.")
            }
            return VideoInfoReply(title: object["title"] as? String, durationSeconds: (object["duration"] as? NSNumber)?.doubleValue)
        } catch {
            return VideoInfoReply(error: Self.describe(error))
        }
    }

    func download(
        jobID: String, link: String, quality rawQuality: Int, trimStart: Double, trimEnd: Double,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async -> VideoDownloadReply {
        guard VideoJobID.isValid(jobID) else { return VideoDownloadReply(error: "Bad job id.") }
        guard let link = VideoLinkValidator.validate(link) else { return VideoDownloadReply(error: "That is not a web link.") }
        guard let quality = VideoQuality(rawValue: rawQuality) else { return VideoDownloadReply(error: "Unknown quality.") }
        guard let trim = VideoTrim.validate(start: trimStart, end: trimEnd) else { return VideoDownloadReply(error: "The trim times are not valid.") }
        guard let layout = Self.layout(), let job = layout.jobDirectory(jobID) else { return VideoDownloadReply(error: "No folder for the download.") }
        do {
            try VideoToolsVerifier.verifyInstalled(layout: layout, manifest: layout.readManifest())
            let arguments = VideoToolsArguments.download(link: link, quality: quality, trim: trim, layout: layout, jobDirectory: job)
            let resultPath = LockedValue<String?>(nil)
            let output = try await run(jobID: jobID, layout: layout, job: job, arguments: arguments, timeout: nil) { line in
                switch VideoProgressParser.parse(line) {
                case .progress(let fraction): progress(fraction, "downloading")
                case .stage(let stage): progress(-1, stage)
                case .result(let path): resultPath.set(path)
                case .other: break
                }
            }
            if output.cancelled { return VideoDownloadReply(error: "Cancelled.") }
            guard output.status == 0, let result = resultPath.value, let relative = VideoProgressParser.relativeResultPath(result, jobDirectory: job) else {
                return VideoDownloadReply(error: output.errorMessage ?? "The download failed.")
            }
            return VideoDownloadReply(relativePath: relative)
        } catch {
            return VideoDownloadReply(error: Self.describe(error))
        }
    }

    func cancel(jobID: String) -> Bool {
        guard VideoJobID.isValid(jobID) else { return false }
        guard let process = lock.withLock({ running[jobID] }) else { return false }
        ProcessTree.terminate(process.processIdentifier)
        return true
    }

    struct RunOutput {
        var status: Int32
        var lines: [String]
        var errorMessage: String?
        var cancelled: Bool
    }

    private func run(
        jobID: String, layout: VideoToolsLayout, job: URL, arguments: [String], timeout: Double?,
        onLine: @escaping (String) -> Void
    ) async throws -> RunOutput {
        let fileManager = FileManager.default
        for folder in ["out", "parts", "tmp"] {
            try fileManager.createDirectory(at: job.appendingPathComponent(folder, isDirectory: true), withIntermediateDirectories: true)
        }
        guard let profile = VideoToolsSandboxProfile.make(home: fileManager.homeDirectoryForCurrentUser, tools: layout.toolsDirectory, job: job) else {
            throw VideoToolsError.confinement
        }
        try ensureConfinementHolds()
        let process = VideoToolsSelfCheck.confinedProcess(executable: layout.ytDlp, arguments: arguments, profile: profile, job: job)
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        let collector = LineCollector(onLine: onLine)
        let errors = LineCollector(onLine: { _ in })
        stdout.fileHandleForReading.readabilityHandler = { collector.append($0.availableData) }
        stderr.fileHandleForReading.readabilityHandler = { errors.append($0.availableData) }

        let waiter = TerminationWaiter()
        process.terminationHandler = { _ in waiter.fire() }
        try lock.withLock {
            guard running[jobID] == nil else { throw VideoToolsError.busy }
            try process.run()
            running[jobID] = process
        }
        var timer: DispatchSourceTimer?
        if let timeout {
            let source = DispatchSource.makeTimerSource()
            source.schedule(deadline: .now() + timeout)
            source.setEventHandler { ProcessTree.terminate(process.processIdentifier) }
            source.resume()
            timer = source
        }
        await waiter.wait()
        timer?.cancel()
        stdout.fileHandleForReading.readabilityHandler = nil
        stderr.fileHandleForReading.readabilityHandler = nil
        collector.append(stdout.fileHandleForReading.readDataToEndOfFile())
        errors.append(stderr.fileHandleForReading.readDataToEndOfFile())
        collector.finish()
        errors.finish()
        lock.withLock { running[jobID] = nil }

        let errorLine = errors.lines.last { $0.hasPrefix("ERROR:") }
            .map { String($0.dropFirst("ERROR:".count)).trimmingCharacters(in: .whitespaces) }
        return RunOutput(
            status: process.terminationStatus, lines: collector.lines, errorMessage: errorLine,
            cancelled: process.terminationReason == .uncaughtSignal
        )
    }

    /// The tools never run unconfined: before the first run in this helper process the
    /// profile is tried on fixed system programs, and a failure stops every run.
    private func ensureConfinementHolds() throws {
        if lock.withLock({ confinementChecked }) { return }
        guard VideoToolsSelfCheck.run(includeCancel: false).confinementHolds else { throw VideoToolsError.confinement }
        lock.withLock { confinementChecked = true }
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case let error as VideoToolsError: error.message
        case OpenPGPError.badSignature, OpenPGPError.wrongKey: "The yt-dlp checksum list is not signed by the yt-dlp release key."
        case is OpenPGPError: "The yt-dlp signature could not be read."
        default: error.localizedDescription
        }
    }
}

// MARK: - Verification

enum VideoToolsVerifier {
    /// Before every run: both files still match what was verified at install, and ffmpeg's
    /// signature still holds.
    static func verifyInstalled(layout: VideoToolsLayout, manifest: VideoToolsManifest?) throws {
        try layout.verifyChecksums(manifest: manifest)
        try verifyFFmpegSignature(layout.ffmpeg)
    }

    static func verifyFFmpegSignature(_ url: URL) throws {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(VideoToolsSource.ffmpegRequirement as CFString, [], &requirement) == errSecSuccess,
              let requirement else { throw VideoToolsError.codeSignature }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate)
        guard SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else { throw VideoToolsError.codeSignature }
    }

    /// Removes the quarantine mark from a file that passed verification.
    static func clearQuarantine(_ url: URL) {
        removexattr(url.path, "com.apple.quarantine", 0)
    }
}

/// Downloads the latest releases into a staging folder, verifies them, and only then swaps
/// them in. A failure leaves the installed tools as they were.
struct VideoToolsInstaller {
    let layout: VideoToolsLayout

    func installLatest() async throws -> VideoToolsManifest {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: layout.stagingDirectory)
        try fileManager.createDirectory(at: layout.stagingDirectory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: layout.stagingDirectory) }
        let redirects = RedirectGuard()
        let session = URLSession(configuration: .ephemeral, delegate: redirects, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        // yt-dlp: the signed checksum list of the latest release, then that release's binary
        // against it (by tag, so a release published in between cannot mix the two).
        let sums = try await fetch(VideoToolsSource.ytDlpSums, hosts: VideoToolsSource.ytDlpHosts, session: session)
        guard let tag = sums.firstRedirect.flatMap(VideoToolsSource.ytDlpReleaseTag(fromRedirect:)) else {
            throw VideoToolsError.download("could not tell which yt-dlp release this is")
        }
        let signature = try await fetch(VideoToolsSource.ytDlpAsset("SHA2-256SUMS.sig", tag: tag), hosts: VideoToolsSource.ytDlpHosts, session: session)
        try YtDlpSigningKey.verify(sums: sums.data, signature: signature.data)
        guard let expectedYtDlp = VideoToolsChecksum.parseSumsFile(String(decoding: sums.data, as: UTF8.self))[VideoToolsSource.ytDlpAssetName] else {
            throw VideoToolsError.signatureMissing("yt-dlp")
        }
        let ytDlp = try await fetch(VideoToolsSource.ytDlpAsset(VideoToolsSource.ytDlpAssetName, tag: tag), hosts: VideoToolsSource.ytDlpHosts, session: session)
        guard VideoToolsChecksum.matches(ytDlp.data, expected: expectedYtDlp) else { throw VideoToolsError.checksumMismatch("yt-dlp") }
        let ytDlpVersion = tag

        // ffmpeg: the zip against its published checksum, then the Developer ID of the binary.
        var arm64 = false
        #if arch(arm64)
        arm64 = true
        #endif
        let zip = try await fetch(VideoToolsSource.ffmpegZip(arm64: arm64), hosts: VideoToolsSource.ffmpegHosts, session: session)
        let sumURL = zip.finalURL.deletingLastPathComponent().appendingPathComponent(zip.finalURL.lastPathComponent + ".sha256")
        let sum = try await fetch(sumURL, hosts: VideoToolsSource.ffmpegHosts, session: session)
        guard VideoToolsChecksum.matches(zip.data, expected: VideoToolsChecksum.parseSingleSum(String(decoding: sum.data, as: UTF8.self))) else {
            throw VideoToolsError.checksumMismatch("ffmpeg")
        }
        let ffmpegBuild = zip.finalURL.deletingLastPathComponent().lastPathComponent

        let stagedBin = layout.stagingDirectory.appendingPathComponent("bin", isDirectory: true)
        try fileManager.createDirectory(at: stagedBin, withIntermediateDirectories: true)
        let stagedYtDlp = stagedBin.appendingPathComponent("yt-dlp")
        try ytDlp.data.write(to: stagedYtDlp)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stagedYtDlp.path)

        let zipURL = layout.stagingDirectory.appendingPathComponent("ffmpeg.zip")
        try zip.data.write(to: zipURL)
        let unpacked = layout.stagingDirectory.appendingPathComponent("unzipped", isDirectory: true)
        try unzip(zipURL, to: unpacked)
        let unpackedFFmpeg = unpacked.appendingPathComponent("ffmpeg")
        guard fileManager.fileExists(atPath: unpackedFFmpeg.path) else { throw VideoToolsError.unzip }
        try VideoToolsVerifier.verifyFFmpegSignature(unpackedFFmpeg)
        let stagedFFmpeg = stagedBin.appendingPathComponent("ffmpeg")
        try fileManager.moveItem(at: unpackedFFmpeg, to: stagedFFmpeg)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stagedFFmpeg.path)

        // Both passed: only now clear quarantine and swap them in.
        VideoToolsVerifier.clearQuarantine(stagedYtDlp)
        VideoToolsVerifier.clearQuarantine(stagedFFmpeg)
        let manifest = VideoToolsManifest(
            ytDlpVersion: ytDlpVersion,
            ytDlpSHA256: expectedYtDlp,
            ffmpegBuild: ffmpegBuild,
            ffmpegSHA256: try VideoToolsChecksum.sha256Hex(ofFile: stagedFFmpeg),
            installedAt: Date()
        )
        try layout.installStaged(bin: stagedBin, manifest: manifest)
        return manifest
    }

    private struct Fetched {
        let data: Data
        let finalURL: URL
        /// Where the first redirect pointed, if there was one.
        let firstRedirect: URL?
    }

    private func fetch(_ url: URL, hosts: [String], session: URLSession) async throws -> Fetched {
        guard VideoToolsSource.isAllowed(url, hosts: hosts) else { throw VideoToolsError.unexpectedHost }
        var request = URLRequest(url: url)
        request.timeoutInterval = 120
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, let finalURL = http.url else { throw VideoToolsError.download("no response") }
        guard (200..<300).contains(http.statusCode) else { throw VideoToolsError.download("HTTP \(http.statusCode)") }
        guard VideoToolsSource.isAllowed(finalURL, hosts: hosts) else { throw VideoToolsError.unexpectedHost }
        let firstRedirect = (session.delegate as? RedirectGuard)?.firstRedirect(for: url)
        return Fetched(data: data, finalURL: finalURL, firstRedirect: firstRedirect)
    }

    private func unzip(_ zip: URL, to folder: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", zip.path, folder.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw VideoToolsError.unzip }
    }
}

/// Follows redirects only to HTTPS hosts of the two tool sources, and remembers where each
/// request was first redirected (that URL names the release).
private final class RedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var first: [URL: URL] = [:]

    func firstRedirect(for url: URL) -> URL? { lock.withLock { first[url] } }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let hosts = VideoToolsSource.ytDlpHosts + VideoToolsSource.ffmpegHosts
        guard let next = request.url, VideoToolsSource.isAllowed(next, hosts: hosts) else {
            completionHandler(nil)
            return
        }
        if let original = task.originalRequest?.url {
            lock.withLock { if first[original] == nil { first[original] = next } }
        }
        completionHandler(request)
    }
}

// MARK: - Process helpers

private final class LineCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private(set) var lines: [String] = []
    private let onLine: (String) -> Void
    private let maximumLines = 400

    init(onLine: @escaping (String) -> Void) { self.onLine = onLine }

    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        let complete: [String] = lock.withLock {
            buffer.append(data)
            var found: [String] = []
            while let newline = buffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
                buffer.removeSubrange(buffer.startIndex...newline)
                if !line.isEmpty { found.append(line) }
            }
            lines.append(contentsOf: found)
            if lines.count > maximumLines { lines.removeFirst(lines.count - maximumLines) }
            return found
        }
        complete.forEach(onLine)
    }

    func finish() {
        let rest: String? = lock.withLock {
            defer { buffer.removeAll() }
            let line = String(decoding: buffer, as: UTF8.self)
            if !line.isEmpty { lines.append(line) }
            return line.isEmpty ? nil : line
        }
        rest.map(onLine)
    }
}

private final class LockedValue<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    func set(_ value: Value) { lock.withLock { stored = value } }
    var value: Value { lock.withLock { stored } }
}

/// Resumes exactly once, whether the process ends before or after `wait()` starts.
private final class TerminationWaiter: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false
    private var continuation: CheckedContinuation<Void, Never>?

    func fire() {
        let pending: CheckedContinuation<Void, Never>? = lock.withLock {
            fired = true
            defer { continuation = nil }
            return continuation
        }
        pending?.resume()
    }

    func wait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let alreadyFired: Bool = lock.withLock {
                if fired { return true }
                self.continuation = continuation
                return false
            }
            if alreadyFired { continuation.resume() }
        }
    }
}
