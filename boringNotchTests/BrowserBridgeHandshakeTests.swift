//
//  BrowserBridgeHandshakeTests.swift
//  boringNotchTests
//

import XCTest
@testable import boringNotch

final class BrowserBridgeHandshakeTests: XCTestCase {
    private func request(target: String, origin: String? = "chrome-extension://abcdef") -> Data {
        var lines = [
            "GET \(target) HTTP/1.1",
            "Host: 127.0.0.1:26539",
            "Upgrade: websocket",
            "Connection: Upgrade",
            "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==",
            "Sec-WebSocket-Version: 13",
        ]
        if let origin { lines.append("Origin: \(origin)") }
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }

    func testTokenIsReadFromThePercentEncodedRequestTarget() throws {
        let parsed = try XCTUnwrap(BrowserBridgeHandshake.parse(request(target: "/?token=a%2Bb%26c")))
        XCTAssertEqual(parsed.request.token, "a+b&c")
        XCTAssertEqual(parsed.request.originIdentifier, "abcdef")
    }

    func testRequestWithoutTokenParsesWithNoToken() throws {
        let parsed = try XCTUnwrap(BrowserBridgeHandshake.parse(request(target: "/")))
        XCTAssertNil(parsed.request.token)
    }

    func testAbsoluteRequestTargetIsRejected() {
        XCTAssertThrowsError(try BrowserBridgeHandshake.parse(request(target: "http://evil/?token=x")))
    }

    func testOnlyExtensionOriginsAreAllowed() {
        XCTAssertTrue(BrowserBridgeHandshake.isAllowedOrigin("chrome-extension://abcdef"))
        XCTAssertFalse(BrowserBridgeHandshake.isAllowedOrigin("https://music.youtube.com"))
        XCTAssertFalse(BrowserBridgeHandshake.isAllowedOrigin("null"))
        XCTAssertFalse(BrowserBridgeHandshake.isAllowedOrigin(nil))
    }

    func testTokenMatchRequiresTheExactToken() {
        let token = "0123456789abcdef"
        XCTAssertTrue(BrowserBridgePairing.matches(token, token))
        XCTAssertFalse(BrowserBridgePairing.matches("0123456789abcdeF", token))
        XCTAssertFalse(BrowserBridgePairing.matches("0123456789abcde", token))
        XCTAssertFalse(BrowserBridgePairing.matches(token + "0", token))
        XCTAssertFalse(BrowserBridgePairing.matches(nil, token))
        XCTAssertFalse(BrowserBridgePairing.matches("", ""))
    }

    func testInvalidStoredPortFallsBackToDefault() {
        XCTAssertEqual(BrowserBridgeConfiguration.validPort(80), BrowserBridgeConfiguration.defaultPort)
        XCTAssertEqual(BrowserBridgeConfiguration.validPort(70000), BrowserBridgeConfiguration.defaultPort)
        XCTAssertEqual(BrowserBridgeConfiguration.validPort(30000), 30000)
    }
}
