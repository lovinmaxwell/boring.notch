import Darwin
import XCTest
@testable import boringNotch

/// `kill <pid>` (SIGTERM, also what logout and `launchctl` send) has to end the app. Code
/// loaded into the app must not take the signal over: the MediaRemote adapter framework
/// installs a SIGTERM handler for its own process, so the app embeds it for the adapter
/// script without linking it.
final class AppTerminationTests: XCTestCase {
    func testSIGTERMKeepsItsDefaultAction() {
        var action = sigaction()
        XCTAssertEqual(sigaction(SIGTERM, nil, &action), 0)
        let handler = unsafeBitCast(action.__sigaction_u.__sa_handler, to: Int.self)
        XCTAssertEqual(handler, 0, "something in the app replaced SIGTERM's default action")
    }

    func testMediaRemoteAdapterIsNotLoadedIntoTheApp() {
        let loaded = (0..<_dyld_image_count()).compactMap { _dyld_get_image_name($0).map { String(cString: $0) } }
        XCTAssertFalse(loaded.contains { $0.contains("MediaRemoteAdapter.framework") })
    }
}
