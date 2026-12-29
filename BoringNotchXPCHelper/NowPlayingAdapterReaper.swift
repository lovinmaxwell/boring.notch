//
//  NowPlayingAdapterReaper.swift
//  BoringNotchXPCHelper
//
//  Kills Now Playing adapters left running by an earlier run of the app that
//  was killed (Xcode's Stop button, Force Quit, a crash). The sandboxed app
//  may not signal them: they belong to a sandbox instance that is gone.
//

import Darwin
import Foundation

extension BoringNotchXPCHelper {
    /// Takes no input from the app: only orphans (re-parented to launchd) of
    /// this user that run the adapter script of a bundle with the host app's
    /// bundle identifier are killed. Replies the number of processes killed.
    @objc func terminateOrphanedNowPlayingAdapters(with reply: @escaping (Int) -> Void) {
        reply(NowPlayingAdapterReaper.terminateOrphans())
    }
}

enum NowPlayingAdapterReaper {
    static func terminateOrphans() -> Int {
        // This service lives at <App>.app/Contents/XPCServices/<Helper>.xpc.
        let hostAppURL = Bundle.main.bundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        guard let hostBundleID = Bundle(url: hostAppURL)?.bundleIdentifier else { return 0 }

        var bundleIDs: [URL: String?] = [:]
        var killed = 0
        for pid in orphanedPerlProcesses() {
            guard let appURL = NowPlayingAdapterOrphans.appBundleURL(
                adapterArguments: arguments(of: pid)
            ) else { continue }

            let bundleID: String?
            if let cached = bundleIDs[appURL] {
                bundleID = cached
            } else {
                bundleID = Bundle(url: appURL)?.bundleIdentifier
                bundleIDs[appURL] = bundleID
            }
            guard bundleID == hostBundleID else { continue }

            if kill(pid, SIGKILL) == 0 {
                killed += 1
            } else {
                NSLog("[boringNotch] could not stop orphaned Now Playing adapter %d: %s", pid, strerror(errno))
            }
        }
        if killed > 0 {
            NSLog("[boringNotch] stopped %d orphaned Now Playing adapter process(es)", killed)
        }
        return killed
    }

    /// Processes of this user whose parent is launchd and whose name is perl's.
    private static func orphanedPerlProcesses() -> [pid_t] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(bitPattern: getuid())]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0 else { return [] }

        let stride = MemoryLayout<kinfo_proc>.stride
        // Leave room for processes started between the two calls.
        var processes = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32)
        size = processes.count * stride
        guard sysctl(&mib, u_int(mib.count), &processes, &size, nil, 0) == 0 else { return [] }

        return processes.prefix(size / stride).compactMap { process in
            guard process.kp_eproc.e_ppid == 1 else { return nil }
            let isPerl = withUnsafeBytes(of: process.kp_proc.p_comm) { name in
                name.starts(with: "perl".utf8)
            }
            return isPerl ? process.kp_proc.p_pid : nil
        }
    }

    private static func arguments(of pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0, size > 0 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, u_int(mib.count), &buffer, &size, nil, 0) == 0 else { return [] }
        return NowPlayingAdapterOrphans.arguments(fromProcArgs: Array(buffer.prefix(size)))
    }
}
