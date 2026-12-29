//
//  AppleScriptHelper.swift
//  boringNotch
//
//  Created by Alexander on 2025-03-29.
//

import Foundation
import os

enum AppleScriptError: Error {
    case timedOut
}

/// Runs AppleScript off the main thread, so that a slow or hung application never stalls the UI.
///
/// Apple documents `NSAppleScript` as main-thread only, and following that here would block the
/// main thread for as long as the target application takes to answer. The hazard that was
/// reproduced is compiling on several threads at once: the compiler spins while holding
/// AppleScript's process-wide lock, and no script in the app runs again until a relaunch.
/// Compiling is therefore serialised. Execution is not, so a script that is waiting on an
/// application doesn't queue the others behind it: AppleScript gives up its lock while waiting.
final class AppleScriptHelper {
    private static let compileLock = NSLock()

    @discardableResult
    class func execute(_ scriptText: String, timeout: TimeInterval = 5) async throws -> NSAppleEventDescriptor? {
        // A hung target app never returns; whichever side finishes first claims the single resume.
        let resumed = OSAllocatedUnfairLock(initialState: false)
        let claim: @Sendable () -> Bool = {
            resumed.withLock { done in
                if done { return false }
                done = true
                return true
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            Task.detached(priority: .userInitiated) {
                var error: NSDictionary?
                let script = compile(scriptText, error: &error)
                let descriptor = script?.executeAndReturnError(&error)
                guard claim() else { return }
                if let descriptor {
                    continuation.resume(returning: descriptor)
                } else if let error {
                    continuation.resume(throwing: NSError(domain: "AppleScriptError", code: 1, userInfo: error as? [String: Any]))
                } else {
                    continuation.resume(throwing: NSError(domain: "AppleScriptError", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unknown error"]))
                }
            }
            Task {
                try? await Task.sleep(for: .seconds(timeout))
                guard claim() else { return }
                continuation.resume(throwing: AppleScriptError.timedOut)
            }
        }
    }

    /// Returns nil, and says why in `error`, for a script that doesn't compile: running it anyway
    /// would compile it again, outside the lock.
    private class func compile(_ source: String, error: inout NSDictionary?) -> NSAppleScript? {
        compileLock.lock()
        defer { compileLock.unlock() }
        guard let script = NSAppleScript(source: source), script.compileAndReturnError(&error) else {
            return nil
        }
        return script
    }

    class func executeVoid(_ scriptText: String, timeout: TimeInterval = 5) async throws {
        _ = try await execute(scriptText, timeout: timeout)
    }
}
