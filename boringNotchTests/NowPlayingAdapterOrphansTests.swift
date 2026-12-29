//
//  NowPlayingAdapterOrphansTests.swift
//  boringNotch
//
//  Covers how the helper recognises an orphaned Now Playing adapter from its
//  command line before killing it.
//

import XCTest
@testable import boringNotch

final class NowPlayingAdapterOrphansTests: XCTestCase {

    func testFindsTheAppOfAPlainAdapter() {
        let arguments = [
            "/usr/bin/perl",
            "/Applications/Boring Notch.app/Contents/Resources/mediaremote-adapter.pl",
            "/Applications/Boring Notch.app/Contents/Frameworks/MediaRemoteAdapter.framework",
            "stream",
        ]
        XCTAssertEqual(
            NowPlayingAdapterOrphans.appBundleURL(adapterArguments: arguments)?.path,
            "/Applications/Boring Notch.app"
        )
    }

    func testFindsTheAppOfAWatchedAdapter() {
        let arguments = [
            "/usr/bin/perl", "-e", "my $adapter = $$; exec($^X, @ARGV)",
            "/tmp/build/boringNotch.app/Contents/Resources/mediaremote-adapter.pl",
            "/tmp/build/boringNotch.app/Contents/Frameworks/MediaRemoteAdapter.framework",
            "stream",
        ]
        XCTAssertEqual(
            NowPlayingAdapterOrphans.appBundleURL(adapterArguments: arguments)?.path,
            "/tmp/build/boringNotch.app"
        )
    }

    func testIgnoresScriptsOutsideAnAppBundle() {
        for script in [
            "/Users/me/mediaremote-adapter/mediaremote-adapter.pl",
            "/Applications/Boring Notch.app/Contents/mediaremote-adapter.pl",
            "/opt/Contents/Resources/mediaremote-adapter.pl",
            "mediaremote-adapter.pl",
        ] {
            XCTAssertNil(
                NowPlayingAdapterOrphans.appBundleURL(adapterArguments: ["/usr/bin/perl", script, "stream"]),
                script
            )
        }
        XCTAssertNil(NowPlayingAdapterOrphans.appBundleURL(adapterArguments: ["/usr/bin/perl", "-e", "sleep 1"]))
    }

    func testParsesProcArgsAndSkipsTheEnvironment() {
        var buffer: [UInt8] = []
        withUnsafeBytes(of: Int32(3)) { buffer.append(contentsOf: $0) }
        buffer += Array("/usr/bin/perl".utf8) + [0, 0, 0, 0]
        for argument in ["perl", "/A.app/Contents/Resources/mediaremote-adapter.pl", "stream", "HOME=/Users/me"] {
            buffer += Array(argument.utf8) + [0]
        }

        XCTAssertEqual(
            NowPlayingAdapterOrphans.arguments(fromProcArgs: buffer),
            ["perl", "/A.app/Contents/Resources/mediaremote-adapter.pl", "stream"]
        )
    }

    func testParsesTruncatedProcArgsWithoutReadingPastTheEnd() {
        var buffer: [UInt8] = []
        withUnsafeBytes(of: Int32(5)) { buffer.append(contentsOf: $0) }
        buffer += Array("/usr/bin/perl".utf8) + [0] + Array("perl".utf8)

        XCTAssertEqual(NowPlayingAdapterOrphans.arguments(fromProcArgs: buffer), ["perl"])
        XCTAssertEqual(NowPlayingAdapterOrphans.arguments(fromProcArgs: [1, 0]), [])
    }
}
