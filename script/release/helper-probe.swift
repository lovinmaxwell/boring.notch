// Asks Notchyard's embedded XPC helper one harmless question (is Accessibility
// granted to the helper) and reports whether the helper answered.
//
// build-app.sh compiles this, signs it ad hoc with a chosen identifier, puts it in
// a copy of the built app's Contents/MacOS (the helper only answers callers from
// inside its own app bundle) and runs it there: once as the app, which must get an
// answer, and once under another identifier, which the helper must refuse. Debug
// builds are linker-signed and never set a code-signing requirement, so only a
// signed build exercises this path.
//
// Exit status: 0 answered, 2 refused or the connection closed, 3 no answer in time.
//
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// The same selector as BoringNotchXPCHelperProtocol.isAccessibilityAuthorized(with:).
@objc protocol HelperProbe {
    func isAccessibilityAuthorized(with reply: @escaping (Bool) -> Void)
}

let done = DispatchSemaphore(value: 0)
let lock = NSLock()
var status: Int32 = 3
func finish(_ code: Int32, _ message: String) {
    lock.lock()
    defer { lock.unlock() }
    guard status == 3 else { return }
    status = code
    print(message)
    done.signal()
}

let connection = NSXPCConnection(serviceName: "dev.lovinmaxwell.notchyard.XPCHelper")
connection.remoteObjectInterface = NSXPCInterface(with: HelperProbe.self)
connection.invalidationHandler = { finish(2, "refused: the connection was invalidated") }
connection.interruptionHandler = { finish(2, "refused: the connection was interrupted") }
connection.resume()

let proxy = connection.remoteObjectProxyWithErrorHandler { error in
    finish(2, "refused: \(error.localizedDescription)")
} as? HelperProbe
proxy?.isAccessibilityAuthorized { _ in finish(0, "answered") }

if done.wait(timeout: .now() + 15) == .timedOut { finish(3, "no answer within 15 seconds") }
connection.invalidate()
exit(status)
