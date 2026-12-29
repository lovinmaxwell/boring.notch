//
//  VideoToolsTests.swift
//  boringNotchTests
//
//  Video link downloads: link, time and job checks, the arguments handed to
//  yt-dlp, checksum and OpenPGP signature verification, the confinement
//  profile, stopping a process tree, and removing and swapping the tools.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import Darwin
import Foundation
import XCTest
@testable import boringNotch

final class VideoToolsTests: XCTestCase {
    // Real yt-dlp 2026.12.12 SHA2-256SUMS and its detached signature by the release key.
    private let sums = Data(base64Encoded: "NjRkYzIzZmNkMTgzOGIxYzA4NWQyMGI0ZTYwYzYzYWRkN2Q4ODQ3ZjkzMzQ4ZjU4ZjI4ZGM5MWRkZjlhMDdjZiAgeXQtZGxwCjRlY2YyNjljZjhkNDkyZGY5YTFlNWM4YjUyNjU4YTJiNTMxYmIxOGNiNzczOTA0NTIyOTcwN2ZhM2Q4Yzc2YjYgIHl0LWRscC5leGUKODM3NmUzYjI5ZDM0MDg1MWE4ZTE3ZmUxZDA2MWRjNzhjOWU5ZmYxMzdmMGUzYmMyMTU4MTEwNTAzOWFjZWMyNSAgeXQtZGxwLnRhci5negozZDY3MmViZGE4NTQxOGU1NzIwMzNmNjIzOWM5ZjkzZjFjOTNiMGRiNGY4NTQ2MGE4NGU2MjMzM2UzZTJhMjI5ICB5dC1kbHBfYXJtNjQuZXhlCjU3ZmI5NzZkNjYyMTIzYmUzNjYwNjVlMzY0ZjBmNGE4OTI0MDA3YzI5ODhjN2IxY2EzYjMwOTIwMTMzM2NjN2EgIHl0LWRscF9saW51eAozNzQ5MDUzMmM4NDRiNjI3MzZmMDYyNWIzNTVlZjdhZjdmOTAwNmZmYzdhN2ZjYjUxYTRhMGVkZDA3Mjk0MzY3ICB5dC1kbHBfbGludXguemlwCjEzYmZlNTU0YmMzM2E0YzQ3NmE1N2Y5NTQ4NGRkYzMwMDNhNjdkNTczODEwMDJjZTIxOTMwMDViODRjYmI4MWEgIHl0LWRscF9saW51eF9hYXJjaDY0CmU4ZDBkNzg5MWQyNGI1NThhYThkOTliY2QxNTliMGJjOTY3M2MwN2M4NWMzZmIzYmE0OTJkZjhlYmFlMDhkMTYgIHl0LWRscF9saW51eF9hYXJjaDY0LnppcAphZTkyMDgyNWNjMmI2OTAzN2ZjMzYyNzIxZjUwZDAwNGExOTdhYWZkOWE2ZWQwNmZlMmVmNmU3ZGMwOTIwYzcyICB5dC1kbHBfbGludXhfYXJtdjdsLnppcAoxZjU4OTZlOGQ4ZjZhMjljOTdjZTFiOTgzMTkyMzI4NGNiZTg1MmQwODZhNTJiOWQ3Mjg2MDY1ZTViYmVkNjE5ICB5dC1kbHBfbWFjb3MKMjkxNDhjZTM3YjUxMWM5MGM3ZGYxOTcyYjBjNDI3NDZiMjBlZWYyMmRmYzMwNzIyNGExMzY0Y2EzYjVlMTk5MSAgeXQtZGxwX21hY29zLnppcAplZjNmYTIyNzlkNDM3NjkyN2ZlYmU3OWFlY2FlMDg4ZDUxYjVlZTQ1NDk3YzAyNmY3Y2RlNjUwZDNmMGFmYmRjICB5dC1kbHBfbXVzbGxpbnV4Cjg5YjA4MzdjMTEyZmMwZWRjZThhNDk3NGE5MDhiOTYyMjE1ZjNlNWI0YWYwYTE2ODQyOTIwM2U0YTI2NDM1ZTEgIHl0LWRscF9tdXNsbGludXguemlwCmQ5Mzc4YmI5MWIyYzMxOGMxNjZhNTc3OWNkZGMxOGEyZTM4ODY1MmQ4MTUzZDY1MTcyNjE1M2UyNjM1Y2JjN2UgIHl0LWRscF9tdXNsbGludXhfYWFyY2g2NApiNDQwMTAyOTg5Y2NkZWQzMGIxYmNhZDE4ZDI5ZjVjZWM1MjFjMWYwM2FmOWFiZWI1NDgwMDkwZTI1NGYyZDMxICB5dC1kbHBfbXVzbGxpbnV4X2FhcmNoNjQuemlwCjgzODIyNDY4MGU1Njg5NGQyODczZmFkNjQ0MWMyOWE2ZjUyNjQxZDk2ZjdlY2ZkMDNkZDNjNzk5YmU1M2E5ZDcgIHl0LWRscF93aW4uemlwCjkwYzEzODA2NzNkNTBjZjFlNWQ4NjQzMjhlMDQwMzZjMjE5OWQwOGVhNDIwNWExNjVkZGIzODZmYTkzNjRlMWYgIHl0LWRscF93aW5fYXJtNjQuemlwCjIwMTU5ZjY2MmYyZjNiN2EzZDU1NzFkZjY2NWE2N2JiMzM2NGFlZjNhMzU2ODc0ZDgzY2IyMThlOTM2NzFjMmQgIHl0LWRscF93aW5feDg2LnppcAoyOTdlNGI0ZTg2YTFiN2ZlMzVjMTU0YjEzOTFlOTliY2E3ZTMwMjViN2RkOTZhZmE5ZmNhNzk0Mzg5YWNjODYzICB5dC1kbHBfeDg2LmV4ZQo=")!
    private let signature = Data(base64Encoded: "iQIzBAABCgAdFiEErAy75oSNaoc0ZK9OV89lkztadYEFAmsd47oACgkQV89lkztadYFNrBAAmqy5zo+oXzIkxxFNiABQ80HRJLh9IgrVGuwjBKNH9Tkyd7eqPxJMAx8Y+Y708T/j4CeNB+M3R8YAOOVzUj1MN6BAQY4OrcwprX2dzxTL7zWqMHY2M6Zz5A+sf27bc3EMDLrI7Kc1yACFHr1j1dWXGl/yxhMlvncwHRhpOd7jAVP2Lz0HUxwLsW6i12dV1vg+Ep7bfSD0XR6IEMocMFchIaEvaih9G9L3DnWonQU88Yhq73q5/WACao7jsfvoGjrJ0usAvAWNq8ph7L4s40RjZtdVzpo8q3AKxbktEMvJiusahaEtGFU9/EQcKUv13YzFiQRYNgiywQx0iufdvIy5k5fOYL+TXiyMuc3lIVZ60uU9yVgLxc83dU3rZG0KWLl2WqZn9VJNK5FW26dYtJh4QohFi+1qtQbmSVnUXvHoB296dPUaialRRL5duIju2qfizJV9PvXdlCKCidbrkByRD4wUC9mcwBVRrXdy6kSNj5xiQd5tSkF7SqMM75hu6csjaQaBW2OK9ut5q0SrPluD2lQ+cTjfXlQlTRheUSDWr/ILsOg4rAqmw/lkrJJpBpTjCmWyH7g1iA55sVRCfnXzaC1Y9vld9/1nFY1Cf4BJ3U+fnrdBCYe77HDjJcfHjH/FIuUsKeCe3pCwuKFvoObDc++aEhq3fDUNDTUGV5Lxrfk=")!

    // MARK: Links

    func testOrdinaryWebLinksPass() {
        XCTAssertEqual(VideoLinkValidator.validate("https://www.youtube.com/watch?v=jNQXAC9IVRw"), "https://www.youtube.com/watch?v=jNQXAC9IVRw")
        XCTAssertNotNil(VideoLinkValidator.validate("http://vimeo.com/76979871"))
        XCTAssertNotNil(VideoLinkValidator.validate("HTTPS://example.com/clip.mp4"))
    }

    func testOtherSchemesAreRefused() {
        for link in ["file:///etc/passwd", "ftp://example.com/a.mp4", "javascript:alert(1)", "data:text/plain,hi",
                     "ytsearch:cats", "-https://example.com", "--exec=rm", "example.com/video", "https://", "https://user:pass@example.com/v"] {
            XCTAssertNil(VideoLinkValidator.validate(link), link)
        }
    }

    func testControlCharactersAndSpacesAreRefused() {
        for link in ["https://example.com/a\n--exec rm", "https://example.com/a\rb", "https://example.com/\tx",
                     "https://example.com/a b", "https://example.com/\u{0}", "https://example.com/\u{7F}"] {
            XCTAssertNil(VideoLinkValidator.validate(link), link.debugDescription)
        }
    }

    func testVeryLongLinksAreRefused() {
        let path = String(repeating: "a", count: VideoLinkValidator.maximumLength)
        XCTAssertNil(VideoLinkValidator.validate("https://example.com/" + path))
        XCTAssertNotNil(VideoLinkValidator.validate("https://example.com/" + String(repeating: "a", count: 1_000)))
    }

    func testJobIDsMustBeUUIDs() {
        XCTAssertTrue(VideoJobID.isValid(UUID().uuidString))
        for id in ["", "../../etc", "1234", "ZZZZZZZZ-ZZZZ-ZZZZ-ZZZZ-ZZZZZZZZZZZZ", UUID().uuidString + "/x"] {
            XCTAssertFalse(VideoJobID.isValid(id), id)
        }
        let layout = VideoToolsLayout(root: URL(fileURLWithPath: "/tmp/vt-layout"))
        XCTAssertNil(layout.jobDirectory("../escape"))
    }

    func testTrimTimes() {
        XCTAssertEqual(VideoTrim.validate(start: 0, end: 0)?.isWholeVideo, true)
        XCTAssertNil(VideoTrim.validate(start: 0, end: 0)?.sectionArgument)
        XCTAssertEqual(VideoTrim.validate(start: 12.5, end: 30)?.sectionArgument, "*12.500-30.000")
        XCTAssertNil(VideoTrim.validate(start: 30, end: 10))
        XCTAssertNil(VideoTrim.validate(start: -1, end: 10))
        XCTAssertNil(VideoTrim.validate(start: 0, end: .infinity))
        XCTAssertNil(VideoTrim.validate(start: .nan, end: 4))
        XCTAssertNil(VideoTrim.validate(start: 0, end: VideoTrim.maximumSeconds + 1))
    }

    func testTimeText() {
        XCTAssertEqual(VideoTimeText.seconds("1:05"), 65)
        XCTAssertEqual(VideoTimeText.seconds("1:00:00"), 3600)
        XCTAssertEqual(VideoTimeText.seconds("42"), 42)
        XCTAssertNil(VideoTimeText.seconds("1:75"))
        XCTAssertNil(VideoTimeText.seconds("a:00"))
        XCTAssertEqual(VideoTimeText.string(3725), "1:02:05")
    }

    // MARK: Arguments

    func testDownloadArgumentsAreFixedAndTheLinkComesAfterTheEndOfOptions() throws {
        let layout = VideoToolsLayout(root: URL(fileURLWithPath: "/tmp/vt-layout"))
        let job = try XCTUnwrap(layout.jobDirectory(UUID().uuidString))
        let link = "https://example.com/watch?v=1"
        let trim = try XCTUnwrap(VideoTrim.validate(start: 1, end: 5))
        let arguments = VideoToolsArguments.download(link: link, quality: .p720, trim: trim, layout: layout, jobDirectory: job)
        XCTAssertEqual(arguments.last, link)
        XCTAssertEqual(arguments[arguments.count - 2], "--")
        XCTAssertEqual(arguments.filter { $0 == link }.count, 1)
        for option in ["--ignore-config", "--no-plugin-dirs", "--no-cookies-from-browser", "--no-cookies", "--no-exec", "--no-batch-file", "--no-update"] {
            XCTAssertTrue(arguments.contains(option), option)
        }
        XCTAssertFalse(arguments.contains { $0.hasPrefix("--exec") || $0 == "--cookies-from-browser" || $0 == "--config-locations" })
        XCTAssertTrue(arguments.contains("*1.000-5.000"))
        XCTAssertTrue(arguments.contains(layout.ffmpeg.path))

        let info = VideoToolsArguments.info(link: link, layout: layout)
        XCTAssertEqual(Array(info.suffix(2)), ["--", link])
    }

    func testQualityChoicesMapToFormatSelections() {
        XCTAssertTrue(VideoQuality.automatic.formatArguments.contains("res:1080,ext:mp4:m4a"))
        XCTAssertTrue(VideoQuality.p480.formatArguments.contains("res:480,ext:mp4:m4a"))
        XCTAssertTrue(VideoQuality.soundOnly.formatArguments.contains("-x"))
        XCTAssertNil(VideoQuality(rawValue: 99))
    }

    func testProgressLines() throws {
        XCTAssertEqual(VideoProgressParser.parse("NYPROGRESS  42.5%"), .progress(0.425))
        XCTAssertEqual(VideoProgressParser.parse("NYPROGRESS 100.0%"), .progress(1))
        XCTAssertEqual(VideoProgressParser.parse("NYPROGRESS   N/A"), .other)
        XCTAssertEqual(VideoProgressParser.parse("[Merger] Merging formats"), .stage("finishing"))
        XCTAssertEqual(VideoProgressParser.parse("NYRESULT /x/out/a.mp4"), .result("/x/out/a.mp4"))
        XCTAssertEqual(VideoProgressParser.parse("[youtube] abc: Downloading webpage"), .other)

        let job = URL(fileURLWithPath: "/tmp/vt-layout/jobs/J")
        XCTAssertEqual(VideoProgressParser.relativeResultPath("/tmp/vt-layout/jobs/J/out/a b.mp4", jobDirectory: job), "out/a b.mp4")
        XCTAssertNil(VideoProgressParser.relativeResultPath("/tmp/vt-layout/jobs/J/out/../../secret", jobDirectory: job))
        XCTAssertNil(VideoProgressParser.relativeResultPath("/etc/passwd", jobDirectory: job))
    }

    func testDownloadsOnlyFollowTheToolsOwnHosts() {
        XCTAssertTrue(VideoToolsSource.isAllowed(URL(string: "https://github.com/yt-dlp/yt-dlp/releases")!, hosts: VideoToolsSource.ytDlpHosts))
        XCTAssertFalse(VideoToolsSource.isAllowed(URL(string: "http://github.com/x")!, hosts: VideoToolsSource.ytDlpHosts))
        XCTAssertFalse(VideoToolsSource.isAllowed(URL(string: "https://evil.example/x")!, hosts: VideoToolsSource.ytDlpHosts))
        XCTAssertFalse(VideoToolsSource.isAllowed(URL(string: "https://github.com.evil.example/x")!, hosts: VideoToolsSource.ytDlpHosts))
        XCTAssertTrue(VideoToolsSource.isAllowed(VideoToolsSource.ffmpegZip(arm64: true), hosts: VideoToolsSource.ffmpegHosts))
        XCTAssertTrue(VideoToolsSource.ffmpegRequirement.contains("\"KU3N25YGLU\""))
    }

    func testReleaseTagComesOnlyFromAGitHubReleaseRedirect() {
        let redirect = URL(string: "https://github.com/yt-dlp/yt-dlp/releases/download/2026.12.12/SHA2-256SUMS")!
        XCTAssertEqual(VideoToolsSource.ytDlpReleaseTag(fromRedirect: redirect), "2026.12.12")
        XCTAssertEqual(VideoToolsSource.ytDlpAsset("yt-dlp_macos", tag: "2026.12.12").absoluteString,
                       "https://github.com/yt-dlp/yt-dlp/releases/download/2026.12.12/yt-dlp_macos")
        for bad in ["https://github.com/evil/yt-dlp/releases/download/1/SHA2-256SUMS",
                    "https://github.com/yt-dlp/yt-dlp/releases/download/../SHA2-256SUMS",
                    "https://github.com/yt-dlp/yt-dlp/releases/download/a%20b/SHA2-256SUMS",
                    "http://github.com/yt-dlp/yt-dlp/releases/download/1/SHA2-256SUMS",
                    "https://objects.githubusercontent.com/yt-dlp/yt-dlp/releases/download/1/x"] {
            XCTAssertNil(VideoToolsSource.ytDlpReleaseTag(fromRedirect: URL(string: bad)!), bad)
        }
    }

    // MARK: Checksums

    func testSumsFileParsingAndABadChecksum() {
        let parsed = VideoToolsChecksum.parseSumsFile(String(decoding: sums, as: UTF8.self))
        XCTAssertEqual(parsed["yt-dlp_macos"], "1f5896e8d8f6a29c97ce1b9831923284cbe852d086a52b9d7286065e5bbed619")
        let data = Data("hello".utf8)
        let good = VideoToolsChecksum.sha256Hex(of: data)
        XCTAssertTrue(VideoToolsChecksum.matches(data, expected: good))
        XCTAssertTrue(VideoToolsChecksum.matches(data, expected: good.uppercased()))
        XCTAssertFalse(VideoToolsChecksum.matches(Data("hellO".utf8), expected: good))
        XCTAssertFalse(VideoToolsChecksum.matches(data, expected: nil))
        XCTAssertFalse(VideoToolsChecksum.matches(data, expected: "abc"))
        XCTAssertEqual(VideoToolsChecksum.parseSingleSum("\(good)  ffmpeg.zip\n"), good)
        XCTAssertNil(VideoToolsChecksum.parseSingleSum("<html>not found</html>"))
    }

    // MARK: Signature

    func testPinnedKeyMatchesItsFingerprint() throws {
        XCTAssertEqual(try YtDlpSigningKey.load().fingerprint, YtDlpSigningKey.fingerprint)
    }

    func testRealSignatureVerifies() throws {
        XCTAssertNoThrow(try YtDlpSigningKey.verify(sums: sums, signature: signature))
    }

    func testChangedChecksumListFailsTheSignature() {
        var tampered = sums
        tampered[10] ^= 0x01
        XCTAssertThrowsError(try YtDlpSigningKey.verify(sums: tampered, signature: signature)) { error in
            XCTAssertEqual(error as? OpenPGPError, .badSignature)
        }
        XCTAssertThrowsError(try YtDlpSigningKey.verify(sums: sums + Data("x".utf8), signature: signature))
    }

    func testDamagedSignatureFails() {
        var damaged = signature
        damaged[damaged.count - 5] ^= 0xFF
        XCTAssertThrowsError(try YtDlpSigningKey.verify(sums: sums, signature: damaged)) { error in
            XCTAssertEqual(error as? OpenPGPError, .badSignature)
        }
        XCTAssertThrowsError(try YtDlpSigningKey.verify(sums: sums, signature: Data()))
        XCTAssertThrowsError(try YtDlpSigningKey.verify(sums: sums, signature: Data("-----BEGIN PGP SIGNATURE-----".utf8)))
    }

    func testSignatureFromAnotherKeyIsRefused() throws {
        // Same signature, but the issuer fingerprint subpacket names a different key.
        var other = signature
        let fingerprint = Data([0xAC, 0x0C, 0xBB, 0xE6])
        let range = try XCTUnwrap(other.range(of: fingerprint))
        other[range.lowerBound] = 0xAD
        XCTAssertThrowsError(try YtDlpSigningKey.verify(sums: sums, signature: other)) { error in
            XCTAssertEqual(error as? OpenPGPError, .wrongKey)
        }
    }

    // MARK: Installed tools

    private func makeLayout() throws -> (VideoToolsLayout, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vt-\(UUID().uuidString)", isDirectory: true)
        let layout = VideoToolsLayout(root: root)
        try FileManager.default.createDirectory(at: layout.toolsDirectory, withIntermediateDirectories: true)
        for url in [layout.ytDlp, layout.ffmpeg] {
            try Data("tool \(url.lastPathComponent)".utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        return (layout, root)
    }

    private func manifest(for layout: VideoToolsLayout) throws -> VideoToolsManifest {
        VideoToolsManifest(
            ytDlpVersion: "1", ytDlpSHA256: try VideoToolsChecksum.sha256Hex(ofFile: layout.ytDlp),
            ffmpegBuild: "1", ffmpegSHA256: try VideoToolsChecksum.sha256Hex(ofFile: layout.ffmpeg),
            installedAt: Date(timeIntervalSince1970: 0)
        )
    }

    func testChangedToolFailsItsChecksumBeforeARun() throws {
        let (layout, root) = try makeLayout()
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = try manifest(for: layout)
        XCTAssertNoThrow(try layout.verifyChecksums(manifest: manifest))
        try Data("swapped".utf8).write(to: layout.ffmpeg)
        XCTAssertThrowsError(try layout.verifyChecksums(manifest: manifest)) { error in
            XCTAssertEqual(error as? VideoToolsError, .checksumMismatch("ffmpeg"))
        }
        XCTAssertThrowsError(try layout.verifyChecksums(manifest: nil)) { error in
            XCTAssertEqual(error as? VideoToolsError, .notInstalled)
        }
    }

    func testFailedSwapKeepsTheLastGoodTools() throws {
        let (layout, root) = try makeLayout()
        defer { try? FileManager.default.removeItem(at: root) }
        let good = try manifest(for: layout)
        let missing = root.appendingPathComponent("missing-staging", isDirectory: true)
        XCTAssertThrowsError(try layout.installStaged(bin: missing, manifest: good))
        XCTAssertNoThrow(try layout.verifyChecksums(manifest: good), "the previous tools are back in place")
        XCTAssertNil(layout.readManifest(), "no manifest is written for a failed update")
    }

    func testRemoveDeletesEverything() throws {
        let (layout, root) = try makeLayout()
        defer { try? FileManager.default.removeItem(at: root) }
        try layout.installStaged(bin: try {
            let staged = root.appendingPathComponent("staged", isDirectory: true)
            try FileManager.default.copyItem(at: layout.toolsDirectory, to: staged)
            return staged
        }(), manifest: try manifest(for: layout))
        XCTAssertNotNil(layout.readManifest())
        XCTAssertTrue(layout.removeAll())
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        XCTAssertNil(layout.readManifest())
        XCTAssertTrue(layout.removeAll(), "removing twice is fine")
    }

    // MARK: Confinement and cancel

    func testProfileRefusesPathsThatCouldBreakOutOfIt() {
        let ok = URL(fileURLWithPath: "/tmp/a")
        XCTAssertNil(VideoToolsSandboxProfile.make(home: ok, tools: URL(fileURLWithPath: "/tmp/a\") (allow default"), job: ok))
        XCTAssertNil(VideoToolsSandboxProfile.make(home: ok, tools: ok, job: URL(fileURLWithPath: "/tmp/a\\b")))
        XCTAssertNotNil(VideoToolsSandboxProfile.make(home: ok, tools: ok, job: ok))
        XCTAssertEqual(VideoToolsSandboxProfile.environment(job: ok)["SSL_CERT_FILE"], "/etc/ssl/cert.pem")
        XCTAssertNil(VideoToolsSandboxProfile.environment(job: ok)["DYLD_INSERT_LIBRARIES"])
    }

    /// Runs /bin/cat under the profile with /bin as the tools folder (a copied system binary is
    /// not allowed to start): it may read the job folder and nothing else in the stand-in home
    /// folder, and nothing outside the tools folder may be started.
    func testConfinedToolCanReadOnlyItsJobFolder() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("vt-home-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let tools = URL(fileURLWithPath: "/bin", isDirectory: true)
        let job = home.appendingPathComponent("job", isDirectory: true)
        try FileManager.default.createDirectory(at: job, withIntermediateDirectories: true)
        let cat = tools.appendingPathComponent("cat")
        let secret = home.appendingPathComponent("secret.txt")
        try Data("secret".utf8).write(to: secret)
        let allowed = job.appendingPathComponent("ok.txt")
        try Data("fine".utf8).write(to: allowed)
        let profile = try XCTUnwrap(VideoToolsSandboxProfile.make(home: home, tools: tools, job: job))

        func run(_ executable: URL, _ arguments: [String]) throws -> (Int32, String) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
            process.arguments = ["-p", profile, executable.path] + arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }
        XCTAssertEqual(try run(cat, [allowed.path]).1, "fine")
        let denied = try run(cat, [secret.path])
        XCTAssertNotEqual(denied.0, 0)
        XCTAssertEqual(denied.1, "")
        // Only the tools folder may be executed.
        XCTAssertNotEqual(try run(URL(fileURLWithPath: "/usr/bin/head"), [allowed.path]).0, 0)
    }

    func testCancelStopsTheProcessAndWhatItStarted() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "/bin/sleep 30 & /bin/sleep 30 & wait"]
        try process.run()
        var children: [pid_t] = []
        for _ in 0..<50 where children.count < 2 {
            Thread.sleep(forTimeInterval: 0.05)
            children = ProcessTree.descendants(of: process.processIdentifier)
        }
        XCTAssertEqual(children.count, 2)
        ProcessTree.terminate(process.processIdentifier)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationReason, .uncaughtSignal)
        Thread.sleep(forTimeInterval: 0.2)
        for child in children {
            XCTAssertNotEqual(kill(child, 0), 0, "child \(child) still running")
        }
    }

    // MARK: Offering a link

    @MainActor
    func testOnlyAFreshCopiedLinkIsOffered() {
        let now = Date()
        let link = ClipboardItem(kind: .link(URL(string: "https://youtu.be/abc")!), createdAt: now.addingTimeInterval(-60), contentHash: "a")
        let old = ClipboardItem(kind: .link(URL(string: "https://youtu.be/old")!), createdAt: now.addingTimeInterval(-7200), contentHash: "b")
        let text = ClipboardItem(kind: .text("just words"), createdAt: now, contentHash: "c")
        XCTAssertEqual(VideoLinkOffer.link(in: [old, link], now: now), "https://youtu.be/abc")
        XCTAssertNil(VideoLinkOffer.link(in: [old], now: now))
        XCTAssertNil(VideoLinkOffer.link(in: [link, text], now: now), "the newest item is not a link")
    }
}
