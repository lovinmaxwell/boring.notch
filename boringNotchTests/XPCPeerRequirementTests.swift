import XCTest
@testable import boringNotch

final class XPCPeerRequirementTests: XCTestCase {
    func testTeamSignedRequiresSameTeamAndIdentifier() {
        let own = XPCPeerRequirement.SigningInfo(identifier: XPCPeerRequirement.appIdentifier, teamIdentifier: "ABCDE12345")
        let requirement = XPCPeerRequirement.requirement(
            forPeer: XPCPeerRequirement.helperIdentifier, own: own, ownExpectedIdentifier: XPCPeerRequirement.appIdentifier)
        XCTAssertEqual(
            requirement,
            #"identifier "dev.lovinmaxwell.notchyard.XPCHelper" and anchor apple generic and certificate leaf[subject.OU] = "ABCDE12345""#)
        var parsed: SecRequirement?
        XCTAssertEqual(SecRequirementCreateWithString(requirement! as CFString, [], &parsed), errSecSuccess)
    }

    func testUnquotableTeamFailsClosed() {
        let own = XPCPeerRequirement.SigningInfo(identifier: "x", teamIdentifier: #"AB" or true"#)
        let requirement = XPCPeerRequirement.requirement(forPeer: "peer", own: own, ownExpectedIdentifier: "x")
        XCTAssertEqual(requirement, #"identifier "dev.lovinmaxwell.notchyard.invalid" and anchor apple"#)
    }

    func testLocallySignedRequiresIdentifierOnly() {
        let own = XPCPeerRequirement.SigningInfo(identifier: XPCPeerRequirement.helperIdentifier, teamIdentifier: nil)
        XCTAssertEqual(
            XPCPeerRequirement.requirement(
                forPeer: XPCPeerRequirement.appIdentifier, own: own, ownExpectedIdentifier: XPCPeerRequirement.helperIdentifier),
            #"identifier "dev.lovinmaxwell.notchyard""#)
    }

    func testLinkerSignedOrUnsignedHasNoRequirement() {
        let linker = XPCPeerRequirement.SigningInfo(identifier: "Notchyard", teamIdentifier: nil)
        XCTAssertNil(XPCPeerRequirement.requirement(forPeer: "p", own: linker, ownExpectedIdentifier: XPCPeerRequirement.appIdentifier))
        XCTAssertNil(XPCPeerRequirement.requirement(forPeer: "p", own: nil, ownExpectedIdentifier: XPCPeerRequirement.appIdentifier))
    }

    func testPolicyRequiresPeerIdentityInSignedBuilds() {
        let adHoc = XPCPeerRequirement.SigningInfo(identifier: XPCPeerRequirement.helperIdentifier, teamIdentifier: nil)
        XCTAssertEqual(
            XPCPeerRequirement.peerPolicy(
                forPeer: XPCPeerRequirement.appIdentifier, own: adHoc, ownExpectedIdentifier: XPCPeerRequirement.helperIdentifier),
            .require(#"identifier "dev.lovinmaxwell.notchyard""#))
    }

    func testPolicyRefusesWhenOwnSignatureIsUnusable() {
        let renamed = XPCPeerRequirement.SigningInfo(identifier: "something.else", teamIdentifier: nil)
        XCTAssertEqual(
            XPCPeerRequirement.peerPolicy(
                forPeer: XPCPeerRequirement.appIdentifier, own: renamed, ownExpectedIdentifier: XPCPeerRequirement.helperIdentifier),
            .refuse)
        XCTAssertEqual(
            XPCPeerRequirement.peerPolicy(
                forPeer: XPCPeerRequirement.appIdentifier, own: nil, ownExpectedIdentifier: XPCPeerRequirement.helperIdentifier),
            .refuse)
    }

    func testPolicyLeavesLinkerSignedDevelopmentBuildsToTheOtherChecks() {
        let linker = XPCPeerRequirement.SigningInfo(identifier: "BoringNotchXPCHelper", teamIdentifier: nil, isLinkerSigned: true)
        XCTAssertEqual(
            XPCPeerRequirement.peerPolicy(
                forPeer: XPCPeerRequirement.appIdentifier, own: linker, ownExpectedIdentifier: XPCPeerRequirement.helperIdentifier),
            .linkerSignedBuild)
    }

    /// The app sets "never" on its helper connection when it must refuse; an unparsable
    /// requirement would raise instead of refusing.
    func testRefusalRequirementParses() {
        var parsed: SecRequirement?
        XCTAssertEqual(SecRequirementCreateWithString("never" as CFString, [], &parsed), errSecSuccess)
    }

    func testHelperAcceptsOnlyItsOwnHostApp() {
        let helper = URL(fileURLWithPath: "/Applications/Notchyard.app/Contents/XPCServices/H.xpc/Contents/MacOS/H")
        let host = URL(fileURLWithPath: "/Applications/Notchyard.app/Contents/MacOS/Notchyard")
        let other = URL(fileURLWithPath: "/Applications/Other.app/Contents/MacOS/Notchyard")
        let lookalike = URL(fileURLWithPath: "/Applications/Notchyard.app.evil/Contents/MacOS/Notchyard")
        let loose = URL(fileURLWithPath: "/tmp/Notchyard")
        XCTAssertTrue(XPCPeerRequirement.isSameAppBundle(peerExecutable: host, ownExecutable: helper))
        XCTAssertFalse(XPCPeerRequirement.isSameAppBundle(peerExecutable: other, ownExecutable: helper))
        XCTAssertFalse(XPCPeerRequirement.isSameAppBundle(peerExecutable: lookalike, ownExecutable: helper))
        XCTAssertFalse(XPCPeerRequirement.isSameAppBundle(peerExecutable: loose, ownExecutable: helper))
    }

    /// End to end: the test host is the real app with the helper embedded, so a reply here
    /// proves the helper's caller checks accept its own host app.
    /// It waits for an actual reply on its own connection, so a helper that dies at launch
    /// or turns its own app away fails here instead of passing before the error arrives.
    @MainActor
    func testHostAppReachesEmbeddedHelper() async throws {
        let connection = NSXPCConnection(serviceName: XPCPeerRequirement.helperIdentifier)
        connection.remoteObjectInterface = NSXPCInterface(with: (any BoringNotchXPCHelperProtocol).self)
        connection.resume()
        defer { connection.invalidate() }

        let answered = expectation(description: "the helper answered")
        let proxy = connection.remoteObjectProxyWithErrorHandler { error in
            XCTFail("The helper did not answer: \(error)")
            answered.fulfill()
        }
        let helper = try XCTUnwrap(proxy as? any BoringNotchXPCHelperProtocol)
        helper.isAccessibilityAuthorized { _ in answered.fulfill() }
        await fulfillment(of: [answered], timeout: 30)
    }

    func testNestedAppUsesOutermostBundle() {
        let nested = URL(fileURLWithPath: "/Applications/Notchyard.app/Contents/Helpers/Inner.app/Contents/MacOS/Inner")
        XCTAssertEqual(XPCPeerRequirement.outermostAppBundle(containing: nested)?.path, "/Applications/Notchyard.app")
    }
}
