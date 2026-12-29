//
//  NowPlayingAdapterOrphans.swift
//  boringNotch
//
//  Recognises Now Playing adapters (mediaremote-adapter.pl) left running by a
//  copy of the app that was killed before its adapters were wrapped in the
//  stdin watcher. The sandboxed app cannot signal processes started by an
//  earlier run, so the unsandboxed helper reaps them at launch.
//

import Foundation

enum NowPlayingAdapterOrphans {
    static let scriptName = "mediaremote-adapter.pl"

    /// The app bundle whose adapter script appears in `arguments`, or nil when
    /// the command line is not an adapter's. Matches only the script inside a
    /// bundle's `Contents/Resources`, the way the app runs it.
    static func appBundleURL(adapterArguments arguments: [String]) -> URL? {
        for argument in arguments {
            let scriptURL = URL(fileURLWithPath: argument)
            guard scriptURL.lastPathComponent == scriptName else { continue }
            let resourcesURL = scriptURL.deletingLastPathComponent()
            let contentsURL = resourcesURL.deletingLastPathComponent()
            let appURL = contentsURL.deletingLastPathComponent()
            guard resourcesURL.lastPathComponent == "Resources",
                  contentsURL.lastPathComponent == "Contents",
                  appURL.pathExtension == "app"
            else { continue }
            return appURL
        }
        return nil
    }

    /// The argument vector in a `KERN_PROCARGS2` buffer: `argc` as a 32-bit
    /// integer, the executable path, NUL padding, then `argc` NUL-terminated
    /// arguments (the environment follows and is ignored).
    static func arguments(fromProcArgs buffer: [UInt8]) -> [String] {
        let countSize = MemoryLayout<Int32>.size
        guard buffer.count > countSize else { return [] }
        let argc = buffer.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }

        var index = countSize
        while index < buffer.count, buffer[index] != 0 { index += 1 }
        while index < buffer.count, buffer[index] == 0 { index += 1 }

        var arguments: [String] = []
        arguments.reserveCapacity(max(0, argc))
        while arguments.count < argc, index < buffer.count {
            let start = index
            while index < buffer.count, buffer[index] != 0 { index += 1 }
            arguments.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return arguments
    }
}
