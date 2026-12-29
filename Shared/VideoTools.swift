//
//  VideoTools.swift
//  Notchyard
//
//  Video link downloads: the helper installs yt-dlp and ffmpeg into the app's
//  own folder, verifies them, and runs them confined. Everything that decides
//  what reaches those tools lives here, shared by the helper (which runs them)
//  and the app (which tests these rules). The app sends only a link, a quality
//  choice, trim times and a job id; the helper builds every argument itself.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import CryptoKit
import Darwin
import Foundation

// MARK: - XPC surface

/// Helper methods for video link downloads. The app calls them only while the
/// user has switched video downloads on.
@objc protocol BoringNotchXPCVideoToolsProtocol {
    /// Downloads, verifies and installs yt-dlp and ffmpeg. Replies a JSON `VideoToolsReply`.
    func installVideoTools(with reply: @escaping (Data) -> Void)
    /// Fetches the latest releases, verifies them, and swaps them in; keeps the old ones on failure.
    func updateVideoTools(with reply: @escaping (Data) -> Void)
    /// Stops running downloads and deletes the tools folder.
    func removeVideoTools(with reply: @escaping (Bool) -> Void)
    /// Title and length of the video at `link`. Replies a JSON `VideoInfoReply`.
    func videoInfo(_ link: String, with reply: @escaping (Data) -> Void)
    /// Downloads `link` into the job folder. Replies a JSON `VideoDownloadReply` when done.
    func startVideoDownload(_ jobID: String, link: String, quality: Int, trimStart: Double, trimEnd: Double, with reply: @escaping (Data) -> Void)
    func cancelVideoDownload(_ jobID: String, with reply: @escaping (Bool) -> Void)
    /// Tries the confinement and cancelling on fixed system programs. Replies a JSON `VideoToolsCheckReply`.
    func checkVideoTools(with reply: @escaping (Data) -> Void)
}

/// What the helper's self-check saw. Each flag is true only when that behaviour was observed.
struct VideoToolsCheckReply: Codable, Equatable, Sendable {
    /// A confined program can read a file in its job folder.
    var readsJobFolder = false
    /// A confined program cannot read a file elsewhere in the home folder.
    var blocksRestOfHome = false
    /// A program outside the tools folder cannot be started.
    var blocksOtherPrograms = false
    /// Cancelling stops the program and everything it started.
    var cancelStopsEverything = false
    var error: String?

    var confinementHolds: Bool { error == nil && readsJobFolder && blocksRestOfHome && blocksOtherPrograms }
}

/// Helper → app: progress of a running download.
@objc protocol BoringNotchXPCVideoToolsListener {
    /// `fraction` is 0…1, or a negative number when the size is unknown.
    func videoDownloadDidProgress(_ jobID: String, fraction: Double, stage: String)
}

struct VideoToolsManifest: Codable, Equatable, Sendable {
    var ytDlpVersion: String
    var ytDlpSHA256: String
    var ffmpegBuild: String
    var ffmpegSHA256: String
    var installedAt: Date
}

struct VideoToolsReply: Codable, Equatable, Sendable {
    var manifest: VideoToolsManifest?
    var error: String?
}

struct VideoInfoReply: Codable, Equatable, Sendable {
    var title: String?
    var durationSeconds: Double?
    var error: String?
}

struct VideoDownloadReply: Codable, Equatable, Sendable {
    /// Path of the result relative to the job folder.
    var relativePath: String?
    var error: String?
}

// MARK: - Where things live

/// `<Application Support>/<app bundle id>/VideoTools`. In the sandbox the app's
/// Application Support is inside its container; the helper computes the same path.
struct VideoToolsLayout: Equatable, Sendable {
    let root: URL

    init(root: URL) { self.root = root.standardizedFileURL }

    init(applicationSupport: URL, bundleIdentifier: String) {
        self.init(root: applicationSupport
            .appendingPathComponent(bundleIdentifier, isDirectory: true)
            .appendingPathComponent("VideoTools", isDirectory: true))
    }

    var toolsDirectory: URL { root.appendingPathComponent("bin", isDirectory: true) }
    var stagingDirectory: URL { root.appendingPathComponent("staging", isDirectory: true) }
    var jobsDirectory: URL { root.appendingPathComponent("jobs", isDirectory: true) }
    var manifestURL: URL { root.appendingPathComponent("installed.json") }
    var ytDlp: URL { toolsDirectory.appendingPathComponent("yt-dlp") }
    var ffmpeg: URL { toolsDirectory.appendingPathComponent("ffmpeg") }

    func jobDirectory(_ jobID: String) -> URL? {
        guard VideoJobID.isValid(jobID) else { return nil }
        return jobsDirectory.appendingPathComponent(jobID.uppercased(), isDirectory: true)
    }

    /// Both tools are still exactly what was verified at install.
    func verifyChecksums(manifest: VideoToolsManifest?) throws {
        guard let manifest,
              FileManager.default.isExecutableFile(atPath: ytDlp.path),
              FileManager.default.isExecutableFile(atPath: ffmpeg.path) else { throw VideoToolsError.notInstalled }
        guard try VideoToolsChecksum.sha256Hex(ofFile: ytDlp) == manifest.ytDlpSHA256 else {
            throw VideoToolsError.checksumMismatch("yt-dlp")
        }
        guard try VideoToolsChecksum.sha256Hex(ofFile: ffmpeg) == manifest.ffmpegSHA256 else {
            throw VideoToolsError.checksumMismatch("ffmpeg")
        }
    }

    /// Swaps a verified `bin` folder in and writes the manifest. If the swap fails, the
    /// previous tools are put back, so the last good version keeps working.
    func installStaged(bin stagedBin: URL, manifest: VideoToolsManifest) throws {
        let fileManager = FileManager.default
        let old = root.appendingPathComponent("bin.old", isDirectory: true)
        try? fileManager.removeItem(at: old)
        if fileManager.fileExists(atPath: toolsDirectory.path) {
            try fileManager.moveItem(at: toolsDirectory, to: old)
        }
        do {
            try fileManager.moveItem(at: stagedBin, to: toolsDirectory)
        } catch {
            if fileManager.fileExists(atPath: old.path) { try? fileManager.moveItem(at: old, to: toolsDirectory) }
            throw error
        }
        try? fileManager.removeItem(at: old)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(manifest).write(to: manifestURL, options: .atomic)
    }

    /// Deletes the tools, the manifest and any job folders.
    func removeAll() -> Bool {
        guard FileManager.default.fileExists(atPath: root.path) else { return true }
        return (try? FileManager.default.removeItem(at: root)) != nil
    }

    func readManifest() -> VideoToolsManifest? {
        guard let data = try? Data(contentsOf: manifestURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(VideoToolsManifest.self, from: data)
    }
}

enum VideoToolsError: Error, Equatable {
    case notInstalled
    case checksumMismatch(String)
    case signatureMissing(String)
    case codeSignature
    case download(String)
    case unexpectedHost
    case unzip
    case confinement
    case busy

    var message: String {
        switch self {
        case .notInstalled: "The video tools are not installed."
        case .checksumMismatch(let name): "\(name) does not match its published checksum; it was not used."
        case .signatureMissing(let name): "No checksum is published for \(name)."
        case .codeSignature: "ffmpeg is not signed by the expected developer; it was not used."
        case .download(let reason): "Download failed: \(reason)"
        case .unexpectedHost: "A download was redirected to an unexpected site; stopped."
        case .unzip: "Could not unpack ffmpeg."
        case .confinement: "Could not confine the video tools."
        case .busy: "That download is already running."
        }
    }
}

// MARK: - Sources

enum VideoToolsSource {
    /// Hosts the tools are fetched from (also named in the switch-on text).
    static let ytDlpHosts = ["github.com", "objects.githubusercontent.com", "release-assets.githubusercontent.com"]
    static let ffmpegHosts = ["ffmpeg.martin-riedl.de"]

    static let ytDlpSums = URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/SHA2-256SUMS")!
    static let ytDlpAssetName = "yt-dlp_macos"

    /// `https://github.com/yt-dlp/yt-dlp/releases/download/<tag>/<asset>`.
    static func ytDlpAsset(_ name: String, tag: String) -> URL {
        URL(string: "https://github.com/yt-dlp/yt-dlp/releases/download/\(tag)/\(name)")!
    }

    /// The release tag from the redirect of a `releases/latest/download/…` request, or nil
    /// when the redirect is not a github.com release download with a plain tag.
    static func ytDlpReleaseTag(fromRedirect url: URL) -> String? {
        guard isAllowed(url, hosts: ["github.com"]) else { return nil }
        let parts = url.pathComponents
        guard parts.count == 7, parts[1] == "yt-dlp", parts[2] == "yt-dlp", parts[3] == "releases", parts[4] == "download" else { return nil }
        let tag = parts[5]
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        guard !tag.isEmpty, tag.count <= 64, !tag.hasPrefix("."), tag.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return tag
    }

    /// Martin Riedl's release builds, signed with his Developer ID. The redirect resolves to a
    /// versioned folder that also holds `ffmpeg.zip.sha256`.
    static func ffmpegZip(arm64: Bool) -> URL {
        URL(string: "https://ffmpeg.martin-riedl.de/redirect/latest/macos/\(arm64 ? "arm64" : "amd64")/release/ffmpeg.zip")!
    }

    /// Martin Riedl's Apple Developer team.
    static let ffmpegTeamIdentifier = "KU3N25YGLU"
    /// The code requirement ffmpeg must satisfy: a Developer ID Application certificate of that team.
    static var ffmpegRequirement: String {
        "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] and certificate leaf[field.1.2.840.113635.100.6.1.13] and certificate leaf[subject.OU] = \"\(ffmpegTeamIdentifier)\""
    }

    /// A redirect or download must stay on the tool's own hosts and on HTTPS.
    static func isAllowed(_ url: URL, hosts: [String]) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return hosts.contains(host)
    }
}

// MARK: - Checksums

enum VideoToolsChecksum {
    static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256Hex(ofFile url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// `<64 hex>  <name>` lines (sha256sum format, optional `*` before binary names).
    static func parseSumsFile(_ text: String) -> [String: String] {
        var sums: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 2 else { continue }
            let hash = parts[0].lowercased()
            guard hash.count == 64, hash.allSatisfy(\.isHexDigit) else { continue }
            var name = parts[1].trimmingCharacters(in: .whitespaces)
            if name.hasPrefix("*") { name.removeFirst() }
            sums[name] = hash
        }
        return sums
    }

    /// The first 64-hex token, as in `ffmpeg.zip.sha256`.
    static func parseSingleSum(_ text: String) -> String? {
        text.split(whereSeparator: { $0.isWhitespace })
            .map { $0.lowercased() }
            .first { $0.count == 64 && $0.allSatisfy(\.isHexDigit) }
    }

    static func matches(_ data: Data, expected: String?) -> Bool {
        guard let expected, expected.count == 64 else { return false }
        return sha256Hex(of: data) == expected.lowercased()
    }
}

// MARK: - Input checks

enum VideoLinkValidator {
    static let maximumLength = 2_048

    /// The link as yt-dlp will receive it, or nil. Only http and https, no control
    /// characters or spaces, no user name or password, a real host, a sane length.
    static func validate(_ link: String) -> String? {
        guard !link.isEmpty, link.utf8.count <= maximumLength else { return nil }
        guard !link.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.whitespacesAndNewlines.contains($0) }) else { return nil }
        guard !link.hasPrefix("-") else { return nil }
        guard let components = URLComponents(string: link),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty, !host.hasPrefix("-"),
              components.user == nil, components.password == nil,
              let url = components.url else { return nil }
        return url.absoluteString
    }
}

enum VideoJobID {
    static func isValid(_ id: String) -> Bool {
        id.count == 36 && UUID(uuidString: id) != nil
    }
}

enum VideoQuality: Int, CaseIterable, Identifiable, Sendable {
    case automatic = 0
    case p1080 = 1
    case p720 = 2
    case p480 = 3
    case soundOnly = 4

    var id: Int { rawValue }

    var displayName: String {
        switch self {
        case .automatic: String(localized: "Automatic")
        case .p1080: "1080p"
        case .p720: "720p"
        case .p480: "480p"
        case .soundOnly: String(localized: "Sound only")
        }
    }

    /// yt-dlp format choice. Automatic is the best version up to 1080p, preferring MP4.
    var formatArguments: [String] {
        switch self {
        case .automatic: ["-f", "bv*+ba/b", "-S", "res:1080,ext:mp4:m4a", "--merge-output-format", "mp4"]
        case .p1080: ["-f", "bv*+ba/b", "-S", "res:1080,ext:mp4:m4a", "--merge-output-format", "mp4"]
        case .p720: ["-f", "bv*+ba/b", "-S", "res:720,ext:mp4:m4a", "--merge-output-format", "mp4"]
        case .p480: ["-f", "bv*+ba/b", "-S", "res:480,ext:mp4:m4a", "--merge-output-format", "mp4"]
        case .soundOnly: ["-f", "ba/b", "-x", "--audio-format", "m4a"]
        }
    }
}

/// Optional trim, in seconds. Both zero means the whole video.
struct VideoTrim: Equatable, Sendable {
    static let maximumSeconds: Double = 24 * 60 * 60

    let start: Double
    let end: Double

    /// Nil when the times make no sense. `.none` (start 0, end 0) is valid.
    static func validate(start: Double, end: Double) -> VideoTrim? {
        guard start.isFinite, end.isFinite, start >= 0, end >= 0 else { return nil }
        if start == 0 && end == 0 { return VideoTrim(start: 0, end: 0) }
        guard end > start, end <= maximumSeconds else { return nil }
        return VideoTrim(start: start, end: end)
    }

    var isWholeVideo: Bool { start == 0 && end == 0 }

    /// yt-dlp's `--download-sections` value, e.g. `*12.500-30.000`.
    var sectionArgument: String? {
        guard !isWholeVideo else { return nil }
        return String(format: "*%.3f-%.3f", locale: Locale(identifier: "en_US_POSIX"), start, end)
    }
}

// MARK: - Arguments

enum VideoToolsArguments {
    /// Options every run gets: no config files, no plugins, no cookies, no shell hooks.
    static func common(layout: VideoToolsLayout) -> [String] {
        [
            "--ignore-config",
            "--no-plugin-dirs",
            "--no-cookies-from-browser",
            "--no-cookies",
            "--no-exec",
            "--no-update",
            "--no-batch-file",
            "--no-playlist",
            "--no-mtime",
            "--ffmpeg-location", layout.ffmpeg.path,
        ]
    }

    static func download(link: String, quality: VideoQuality, trim: VideoTrim, layout: VideoToolsLayout, jobDirectory: URL) -> [String] {
        var arguments = common(layout: layout)
        arguments += quality.formatArguments
        if let section = trim.sectionArgument {
            arguments += ["--download-sections", section]
        }
        arguments += [
            "--paths", jobDirectory.appendingPathComponent("out", isDirectory: true).path,
            "--paths", "temp:" + jobDirectory.appendingPathComponent("parts", isDirectory: true).path,
            "-o", "%(title).120B [%(id)s].%(ext)s",
            "--restrict-filenames",
            "--newline",
            "--progress-template", "download:\(VideoProgressParser.marker)%(progress._percent_str)s",
            "--print", "after_move:\(VideoProgressParser.resultMarker)%(filepath)s",
            "--",
            link,
        ]
        return arguments
    }

    static func info(link: String, layout: VideoToolsLayout) -> [String] {
        common(layout: layout) + ["--skip-download", "--print", "%(.{title,duration})j", "--", link]
    }
}

/// Reads yt-dlp's output lines.
enum VideoProgressParser {
    static let marker = "NYPROGRESS "
    static let resultMarker = "NYRESULT "

    enum Line: Equatable {
        case progress(Double)
        case stage(String)
        case result(String)
        case other
    }

    static func parse(_ line: String) -> Line {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix(marker) {
            let value = trimmed.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
            guard value.hasSuffix("%"), let number = Double(value.dropLast()), number.isFinite else { return .other }
            return .progress(min(1, max(0, number / 100)))
        }
        if trimmed.hasPrefix(resultMarker) {
            return .result(String(trimmed.dropFirst(resultMarker.count)))
        }
        if trimmed.hasPrefix("[Merger]") || trimmed.hasPrefix("[ExtractAudio]") || trimmed.hasPrefix("[VideoConvertor]") || trimmed.hasPrefix("[FixupM3u8]") {
            return .stage("finishing")
        }
        return .other
    }

    /// The result path relative to the job folder, only if it is inside `out`.
    static func relativeResultPath(_ path: String, jobDirectory: URL) -> String? {
        let out = jobDirectory.appendingPathComponent("out", isDirectory: true).standardizedFileURL.path + "/"
        let file = URL(fileURLWithPath: path).standardizedFileURL.path
        guard file.hasPrefix(out), !file.contains("/../") else { return nil }
        return "out/" + file.dropFirst(out.count)
    }
}

// MARK: - Confinement

/// A sandbox-exec profile: network allowed, writes only into the job folder,
/// no reading of the home folder except the tools and the job, and only the
/// tools themselves may be executed.
enum VideoToolsSandboxProfile {
    /// Nil when a path cannot be written into the profile safely.
    static func make(home: URL, tools: URL, job: URL) -> String? {
        func quoted(_ url: URL) -> String? {
            // The kernel matches real paths (/private/var/…); URL.resolvingSymlinksInPath drops
            // "/private", so realpath(3) is used instead.
            let standardized = url.standardizedFileURL.path
            let path = realpath(standardized, nil).map { pointer in
                defer { free(pointer) }
                return String(cString: pointer)
            } ?? standardized
            guard path.hasPrefix("/"), !path.contains("\""), !path.contains("\\"),
                  !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
            return "\"\(path)\""
        }
        guard let home = quoted(home), let tools = quoted(tools), let job = quoted(job) else { return nil }
        return """
        (version 1)
        (allow default)
        (deny file-read-data file-write* (subpath \(home)))
        (deny file-write* (subpath "/Users") (subpath "/Volumes") (subpath "/Library") (subpath "/Applications") (subpath "/private/tmp") (subpath "/private/var/folders"))
        (allow file-read-data (subpath \(tools)) (subpath \(job)))
        (allow file-write* (subpath \(job)))
        (deny process-exec*)
        (allow process-exec* (subpath \(tools)))
        """
    }

    /// The environment the tools run with: nothing from the user's shell.
    static func environment(job: URL) -> [String: String] {
        [
            "PATH": "/usr/bin:/bin",
            "HOME": job.path,
            "TMPDIR": job.appendingPathComponent("tmp", isDirectory: true).path + "/",
            "LANG": "en_US.UTF-8",
            // ffmpeg's static OpenSSL does not know where macOS keeps its root certificates.
            "SSL_CERT_FILE": "/etc/ssl/cert.pem",
        ]
    }
}

// MARK: - Stopping

enum ProcessTree {
    /// SIGTERM to the process and everything it started, then SIGKILL to what is left.
    static func terminate(_ pid: pid_t) {
        let all = descendants(of: pid) + [pid]
        all.forEach { kill($0, SIGTERM) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
            all.forEach { kill($0, SIGKILL) }
        }
    }

    static func descendants(of pid: pid_t) -> [pid_t] {
        var buffer = [pid_t](repeating: 0, count: 256)
        let count = Int(proc_listchildpids(pid, &buffer, Int32(buffer.count * MemoryLayout<pid_t>.size)))
        guard count > 0 else { return [] }
        let children = Array(buffer.prefix(count)).filter { $0 > 0 }
        return children + children.flatMap(descendants(of:))
    }
}
