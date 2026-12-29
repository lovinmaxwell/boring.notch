//
//  XPCPeerRequirement.swift
//  Notchyard
//
//  Caller authentication for the app <-> helper XPC connection, applied on both ends.
//  launchd already limits an embedded XPC service to its host app; these checks are
//  defense in depth, because the helper runs outside the App Sandbox and can start
//  processes for the agent, terminal and Shortcuts features.
//

import Foundation
import Security

enum XPCPeerRequirement {
    static let appIdentifier = "dev.lovinmaxwell.notchyard"
    static let helperIdentifier = "dev.lovinmaxwell.notchyard.XPCHelper"

    struct SigningInfo: Equatable {
        let identifier: String?
        let teamIdentifier: String?
        /// Signed only by the linker (`CODE_SIGNING_ALLOWED=NO` development builds).
        var isLinkerSigned = false
    }

    /// What one side demands of the other before a connection is used.
    enum PeerPolicy: Equatable {
        /// Set this code-signing requirement on the connection before resuming it.
        case require(String)
        /// A linker-signed development build: no requirement can be expressed, so only
        /// launchd's per-app scoping and the helper's user and location checks apply.
        case linkerSignedBuild
        /// Our own signature is unusable or the requirement does not parse: refuse.
        case refuse
    }

    /// `kSecCodeSignatureLinkerSigned` from <Security/CSCommon.h>.
    private static let linkerSignedFlag: UInt32 = 0x20000

    /// The signing identity of the running process, or nil when it has none.
    static func ownSigningInfo() -> SigningInfo? {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf(SecCSFlags(), &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, SecCSFlags(), &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [CFString: Any]
        else { return nil }
        let flags = (dictionary[kSecCodeInfoFlags] as? NSNumber)?.uint32Value ?? 0
        return SigningInfo(
            identifier: dictionary[kSecCodeInfoIdentifier] as? String,
            teamIdentifier: dictionary[kSecCodeInfoTeamIdentifier] as? String,
            isLinkerSigned: flags & linkerSignedFlag != 0
        )
    }

    /// The policy for a connection to `peerIdentifier`, from our own signature. Fails closed:
    /// a real signature that yields no parseable requirement means refuse.
    static func peerPolicy(forPeer peerIdentifier: String, own: SigningInfo?, ownExpectedIdentifier: String) -> PeerPolicy {
        guard let own else { return .refuse }
        if own.isLinkerSigned, own.teamIdentifier?.isEmpty ?? true { return .linkerSignedBuild }
        guard let requirement = requirement(forPeer: peerIdentifier, own: own, ownExpectedIdentifier: ownExpectedIdentifier)
        else { return .refuse }
        var parsed: SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString, [], &parsed) == errSecSuccess else { return .refuse }
        return .require(requirement)
    }

    /// The code-signing requirement the peer must satisfy, built from our own signature:
    /// - signed with a team: same team, Apple-issued certificate chain, expected identifier;
    /// - signed locally without a team ("Sign to Run Locally"): expected identifier;
    /// - unsigned or linker-signed test builds: nil (no requirement can be expressed;
    ///   the helper still checks the caller's user and executable location).
    static func requirement(forPeer peerIdentifier: String, own: SigningInfo?, ownExpectedIdentifier: String) -> String? {
        guard let own else { return nil }
        if let team = own.teamIdentifier, !team.isEmpty {
            guard team.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
                // Fail closed on a team ID we cannot quote safely.
                return #"identifier "dev.lovinmaxwell.notchyard.invalid" and anchor apple"#
            }
            return #"identifier "\#(peerIdentifier)" and anchor apple generic and certificate leaf[subject.OU] = "\#(team)""#
        }
        if own.identifier == ownExpectedIdentifier {
            return #"identifier "\#(peerIdentifier)""#
        }
        return nil
    }

    /// The `.app` bundle that contains `url`, walking outwards (the helper lives in
    /// `Notchyard.app/Contents/XPCServices/…xpc`).
    static func outermostAppBundle(containing url: URL) -> URL? {
        var found: URL?
        var current = url.standardizedFileURL
        while current.path != "/" {
            if current.pathExtension == "app" { found = current }
            current = current.deletingLastPathComponent()
        }
        return found
    }

    /// Whether the executable at `peerExecutable` belongs to the same app bundle as `ownExecutable`.
    static func isSameAppBundle(peerExecutable: URL, ownExecutable: URL) -> Bool {
        guard let own = outermostAppBundle(containing: ownExecutable),
              let peer = outermostAppBundle(containing: peerExecutable)
        else { return false }
        return own.resolvingSymlinksInPath().path == peer.resolvingSymlinksInPath().path
    }
}
