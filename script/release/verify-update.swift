// Checks a signed Notchyard update before it is published, using only the
// public key: the appcast's own signature verifies, it offers exactly this DMG
// at this version for this bundle identifier, and the DMG's signature verifies.
//
// Usage: xcrun swift script/release/verify-update.swift \
//          <appcast.xml> <update.dmg> <version> <bundle-id> <base64 public key>
//
// SPDX-License-Identifier: GPL-3.0-only

import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

let arguments = CommandLine.arguments
guard arguments.count == 6 else {
    fail("usage: verify-update.swift <appcast.xml> <update.dmg> <version> <bundle-id> <public-key>")
}
let appcastURL = URL(fileURLWithPath: arguments[1])
let dmgURL = URL(fileURLWithPath: arguments[2])
let version = arguments[3]
let bundleIdentifier = arguments[4]

guard let publicKeyData = Data(base64Encoded: arguments[5]),
      let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKeyData)
else { fail("the public key is not a base64 Ed25519 key") }

// The feed signature block Sparkle's generate_appcast appends (see Sparkle's
// SPUExtractSignedFeed.m): an Ed25519 signature over every byte before it.
guard let appcastData = try? Data(contentsOf: appcastURL) else { fail("cannot read the appcast") }
let signingPrefix = Data("<!-- sparkle-signatures:\n".utf8)
guard let prefixRange = appcastData.range(of: signingPrefix, options: .backwards),
      let suffixRange = appcastData.range(of: Data("-->".utf8), in: prefixRange.upperBound..<appcastData.endIndex),
      let signingBlock = String(data: appcastData[prefixRange.upperBound..<suffixRange.lowerBound], encoding: .utf8)
else { fail("the appcast itself is not signed (the app requires a signed feed)") }
let content = appcastData[appcastData.startIndex..<prefixRange.lowerBound]
var feedSignature: Data?
var feedLength: String?
for line in signingBlock.split(separator: "\n") {
    if line.hasPrefix("edSignature:") {
        feedSignature = Data(base64Encoded: line.dropFirst("edSignature:".count).trimmingCharacters(in: .whitespaces))
    } else if line.hasPrefix("length:") {
        feedLength = line.dropFirst("length:".count).trimmingCharacters(in: .whitespaces)
    }
}
guard let feedSignature, feedLength == String(content.count),
      publicKey.isValidSignature(feedSignature, for: content)
else { fail("the appcast signature does not verify with the public key") }

guard let document = try? XMLDocument(data: content, options: []),
      let channel = try? document.nodes(forXPath: "/rss/channel").first as? XMLElement
else { fail("cannot read the appcast") }

func text(_ element: XMLElement, _ name: String) -> String? {
    element.elements(forName: name).first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
}

guard text(channel, "sparkle:bundleIdentifier") == bundleIdentifier else {
    fail("the appcast is not bound to \(bundleIdentifier)")
}
let items = channel.elements(forName: "item")
guard items.count == 1, let item = items.first else {
    fail("the appcast must offer exactly one update, found \(items.count)")
}
guard text(item, "sparkle:version") == version, text(item, "sparkle:shortVersionString") == version else {
    fail("the appcast item is not version \(version)")
}
guard let enclosure = item.elements(forName: "enclosure").first,
      let url = enclosure.attribute(forName: "url")?.stringValue,
      let length = enclosure.attribute(forName: "length")?.stringValue,
      let signatureString = enclosure.attribute(forName: "sparkle:edSignature")?.stringValue,
      let signature = Data(base64Encoded: signatureString)
else { fail("the appcast item has no signed enclosure") }

guard url.hasPrefix("https://") || url.hasPrefix("http://127.0.0.1"),
      url.hasSuffix("/" + dmgURL.lastPathComponent)
else { fail("the enclosure URL \(url) does not point at \(dmgURL.lastPathComponent)") }

guard let dmg = try? Data(contentsOf: dmgURL, options: .mappedIfSafe) else { fail("cannot read the DMG") }
guard length == String(dmg.count) else { fail("the enclosure length \(length) is not the DMG size \(dmg.count)") }
guard publicKey.isValidSignature(signature, for: dmg) else {
    fail("the DMG signature does not verify with the public key")
}

print("Verified: \(dmgURL.lastPathComponent) \(version) is signed for \(bundleIdentifier) and offered by the appcast.")
