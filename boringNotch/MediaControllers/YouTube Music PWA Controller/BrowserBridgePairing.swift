//
//  BrowserBridgePairing.swift
//  boringNotch
//
//  Per-install pairing token for the browser bridge. The extension must present it in
//  the WebSocket handshake; without it the loopback listener refuses every client, so
//  another extension (or a native process that forges an extension Origin) cannot drive
//  playback or read what is playing.
//

import Foundation
import Security

enum BrowserBridgePairing {
    private static let store = KeychainStore(feature: "browserBridge")
    private static let account = "pairingToken"

    /// The stored token, minting and storing one on first use. Nil only when the
    /// Keychain or the random generator fails, in which case the bridge stays closed.
    static func token() -> String? {
        if let existing = store.string(for: account), !existing.isEmpty {
            return existing
        }
        return regenerate()
    }

    /// Replaces the token; an already-paired extension must be given the new one.
    @discardableResult
    static func regenerate() -> String? {
        var bytes = [UInt8](repeating: 0, count: 24)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            return nil
        }
        let token = bytes.map { String(format: "%02x", $0) }.joined()
        do {
            try store.set(token, for: account)
            return token
        } catch {
            return nil
        }
    }

    /// Compares without an early exit so response timing does not reveal a prefix.
    static func matches(_ candidate: String?, _ expected: String) -> Bool {
        guard let candidate, !expected.isEmpty else { return false }
        let lhs = Array(candidate.utf8)
        let rhs = Array(expected.utf8)
        guard lhs.count == rhs.count else { return false }
        var difference: UInt8 = 0
        for index in lhs.indices {
            difference |= lhs[index] ^ rhs[index]
        }
        return difference == 0
    }
}
