//
//  OpenPGPSignature.swift
//  Notchyard
//
//  Verifies a detached OpenPGP signature (RFC 4880, version 4, RSA with
//  SHA-256/384/512) against one pinned public key, using the Security
//  framework. Enough to check yt-dlp's signed SHA2-256SUMS without a gpg
//  binary on the Mac.
//
//  SPDX-License-Identifier: GPL-3.0-only
//

import CryptoKit
import Foundation
import Security

enum OpenPGPError: Error, Equatable {
    case malformed(String)
    case unsupported(String)
    case wrongKey
    case badSignature
}

/// An RSA public key from an OpenPGP key block.
struct OpenPGPRSAPublicKey: Equatable {
    let modulus: Data
    let exponent: Data
    /// Version 4 fingerprint (SHA-1 of the key packet), upper-case hex.
    let fingerprint: String

    /// Reads the primary key of an ASCII-armored public key block.
    static func parse(armored: String) throws -> OpenPGPRSAPublicKey {
        let packets = try OpenPGPPacket.parseAll(try OpenPGPArmor.decode(armored))
        guard let primary = packets.first(where: { $0.tag == 6 }) else { throw OpenPGPError.malformed("no public key packet") }
        return try parse(keyPacketBody: primary.body)
    }

    static func parse(keyPacketBody body: Data) throws -> OpenPGPRSAPublicKey {
        var reader = OpenPGPReader(body)
        guard try reader.byte() == 4 else { throw OpenPGPError.unsupported("key version") }
        _ = try reader.bytes(4) // creation time
        let algorithm = try reader.byte()
        guard algorithm == 1 || algorithm == 3 else { throw OpenPGPError.unsupported("key algorithm \(algorithm)") }
        let modulus = try reader.mpi()
        let exponent = try reader.mpi()
        var hashed = Data([0x99, UInt8(body.count >> 8), UInt8(body.count & 0xFF)])
        hashed.append(body)
        let fingerprint = Insecure.SHA1.hash(data: hashed).map { String(format: "%02X", $0) }.joined()
        return OpenPGPRSAPublicKey(modulus: modulus, exponent: exponent, fingerprint: fingerprint)
    }

    /// PKCS#1 RSAPublicKey DER, the form SecKeyCreateWithData takes.
    var pkcs1DER: Data {
        func integer(_ value: Data) -> Data {
            var bytes = Data(value.drop(while: { $0 == 0 }))
            if bytes.isEmpty { bytes = Data([0]) }
            if bytes.first! & 0x80 != 0 { bytes.insert(0, at: 0) }
            return Data([0x02]) + derLength(bytes.count) + bytes
        }
        let body = integer(modulus) + integer(exponent)
        return Data([0x30]) + derLength(body.count) + body
    }

    private func derLength(_ length: Int) -> Data {
        if length < 0x80 { return Data([UInt8(length)]) }
        var bytes: [UInt8] = []
        var value = length
        while value > 0 { bytes.insert(UInt8(value & 0xFF), at: 0); value >>= 8 }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }
}

/// A version 4 signature packet.
struct OpenPGPSignature {
    let signatureType: UInt8
    let publicKeyAlgorithm: UInt8
    let hashAlgorithm: UInt8
    /// Version through the end of the hashed subpackets: the part the signature covers.
    let hashedPortion: Data
    let issuerFingerprint: String?
    let issuerKeyID: String?
    let leftHashBits: Data
    let value: Data

    static func parse(binary: Data) throws -> OpenPGPSignature {
        guard let packet = try OpenPGPPacket.parseAll(binary).first(where: { $0.tag == 2 }) else {
            throw OpenPGPError.malformed("no signature packet")
        }
        var reader = OpenPGPReader(packet.body)
        guard try reader.byte() == 4 else { throw OpenPGPError.unsupported("signature version") }
        let type = try reader.byte()
        let publicKeyAlgorithm = try reader.byte()
        let hashAlgorithm = try reader.byte()
        let hashedLength = Int(try reader.uint16())
        let hashedSubpackets = try reader.bytes(hashedLength)
        let unhashedLength = Int(try reader.uint16())
        let unhashedSubpackets = try reader.bytes(unhashedLength)
        let left = try reader.bytes(2)
        let value = try reader.mpi()

        var fingerprint: String?
        var keyID: String?
        for subpacket in try subpackets(hashedSubpackets) + subpackets(unhashedSubpackets) {
            switch subpacket.type {
            case 33 where subpacket.body.count == 21 && subpacket.body.first == 4:
                fingerprint = subpacket.body.dropFirst().map { String(format: "%02X", $0) }.joined()
            case 16 where subpacket.body.count == 8:
                keyID = subpacket.body.map { String(format: "%02X", $0) }.joined()
            default:
                break
            }
        }
        return OpenPGPSignature(
            signatureType: type,
            publicKeyAlgorithm: publicKeyAlgorithm,
            hashAlgorithm: hashAlgorithm,
            hashedPortion: packet.body.prefix(6 + hashedLength),
            issuerFingerprint: fingerprint,
            issuerKeyID: keyID,
            leftHashBits: left,
            value: value
        )
    }

    private static func subpackets(_ data: Data) throws -> [(type: UInt8, body: Data)] {
        var reader = OpenPGPReader(data)
        var result: [(UInt8, Data)] = []
        while !reader.isAtEnd {
            let first = Int(try reader.byte())
            let length: Int
            if first < 192 {
                length = first
            } else if first < 255 {
                length = ((first - 192) << 8) + Int(try reader.byte()) + 192
            } else {
                length = Int(try reader.uint32())
            }
            guard length >= 1 else { throw OpenPGPError.malformed("empty subpacket") }
            let type = try reader.byte() & 0x7F
            result.append((type, try reader.bytes(length - 1)))
        }
        return result
    }

    /// Checks that this signature, made by `key`, covers `data` exactly.
    func verify(_ data: Data, with key: OpenPGPRSAPublicKey) throws {
        // Binary documents only; a text signature would need line-ending canonicalisation.
        guard signatureType == 0x00 else { throw OpenPGPError.unsupported("signature type \(signatureType)") }
        guard publicKeyAlgorithm == 1 || publicKeyAlgorithm == 3 else { throw OpenPGPError.unsupported("signature algorithm") }
        if let issuerFingerprint {
            guard issuerFingerprint == key.fingerprint else { throw OpenPGPError.wrongKey }
        } else if let issuerKeyID {
            guard key.fingerprint.hasSuffix(issuerKeyID) else { throw OpenPGPError.wrongKey }
        } else {
            throw OpenPGPError.wrongKey
        }

        var trailer = Data([0x04, 0xFF])
        let count = UInt32(hashedPortion.count)
        trailer.append(contentsOf: [UInt8(count >> 24), UInt8((count >> 16) & 0xFF), UInt8((count >> 8) & 0xFF), UInt8(count & 0xFF)])
        let digest: Data
        let algorithm: SecKeyAlgorithm
        switch hashAlgorithm {
        case 8:
            var hasher = SHA256(); hasher.update(data: data); hasher.update(data: hashedPortion); hasher.update(data: trailer)
            digest = Data(hasher.finalize()); algorithm = .rsaSignatureDigestPKCS1v15SHA256
        case 9:
            var hasher = SHA384(); hasher.update(data: data); hasher.update(data: hashedPortion); hasher.update(data: trailer)
            digest = Data(hasher.finalize()); algorithm = .rsaSignatureDigestPKCS1v15SHA384
        case 10:
            var hasher = SHA512(); hasher.update(data: data); hasher.update(data: hashedPortion); hasher.update(data: trailer)
            digest = Data(hasher.finalize()); algorithm = .rsaSignatureDigestPKCS1v15SHA512
        default:
            throw OpenPGPError.unsupported("hash algorithm \(hashAlgorithm)")
        }
        guard digest.prefix(2) == leftHashBits else { throw OpenPGPError.badSignature }

        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        guard let secKey = SecKeyCreateWithData(key.pkcs1DER as CFData, attributes as CFDictionary, nil) else {
            throw OpenPGPError.malformed("public key")
        }
        let modulusLength = key.modulus.drop(while: { $0 == 0 }).count
        var signature = Data(value.drop(while: { $0 == 0 }))
        guard signature.count <= modulusLength else { throw OpenPGPError.badSignature }
        signature.insert(contentsOf: [UInt8](repeating: 0, count: modulusLength - signature.count), at: 0)
        guard SecKeyVerifySignature(secKey, algorithm, digest as CFData, signature as CFData, nil) else {
            throw OpenPGPError.badSignature
        }
    }
}

enum OpenPGPArmor {
    static func decode(_ armored: String) throws -> Data {
        var inBody = false
        var base64 = ""
        for rawLine in armored.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("-----BEGIN PGP") { inBody = true; continue }
            if line.hasPrefix("-----END PGP") { break }
            guard inBody else { continue }
            // Header lines ("Version: …") end at the first blank line; the CRC line starts with "=".
            if line.contains(": ") || line.isEmpty || line.hasPrefix("=") { continue }
            base64 += line
        }
        guard let data = Data(base64Encoded: base64), !data.isEmpty else { throw OpenPGPError.malformed("armor") }
        return data
    }
}

struct OpenPGPPacket {
    let tag: UInt8
    let body: Data

    static func parseAll(_ data: Data) throws -> [OpenPGPPacket] {
        var reader = OpenPGPReader(data)
        var packets: [OpenPGPPacket] = []
        while !reader.isAtEnd {
            let header = try reader.byte()
            guard header & 0x80 != 0 else { throw OpenPGPError.malformed("packet header") }
            let tag: UInt8
            let length: Int
            if header & 0x40 != 0 {
                tag = header & 0x3F
                let first = Int(try reader.byte())
                if first < 192 {
                    length = first
                } else if first < 224 {
                    length = ((first - 192) << 8) + Int(try reader.byte()) + 192
                } else if first == 255 {
                    length = Int(try reader.uint32())
                } else {
                    throw OpenPGPError.unsupported("partial body length")
                }
            } else {
                tag = (header >> 2) & 0x0F
                switch header & 0x03 {
                case 0: length = Int(try reader.byte())
                case 1: length = Int(try reader.uint16())
                case 2: length = Int(try reader.uint32())
                default: throw OpenPGPError.unsupported("indeterminate length")
                }
            }
            packets.append(OpenPGPPacket(tag: tag, body: try reader.bytes(length)))
        }
        return packets
    }
}

struct OpenPGPReader {
    private let data: Data
    private var offset: Int

    init(_ data: Data) {
        self.data = Data(data)
        offset = 0
    }

    var isAtEnd: Bool { offset >= data.count }

    mutating func byte() throws -> UInt8 {
        guard offset < data.count else { throw OpenPGPError.malformed("truncated") }
        defer { offset += 1 }
        return data[offset]
    }

    mutating func bytes(_ count: Int) throws -> Data {
        guard count >= 0, offset + count <= data.count else { throw OpenPGPError.malformed("truncated") }
        defer { offset += count }
        return data.subdata(in: offset..<(offset + count))
    }

    mutating func uint16() throws -> UInt16 {
        let value = try bytes(2)
        return UInt16(value[value.startIndex]) << 8 | UInt16(value[value.startIndex + 1])
    }

    mutating func uint32() throws -> UInt32 {
        let value = try bytes(4)
        return value.reduce(0) { $0 << 8 | UInt32($1) }
    }

    mutating func mpi() throws -> Data {
        let bits = Int(try uint16())
        return try bytes((bits + 7) / 8)
    }
}

/// yt-dlp's release signing key, pinned: https://github.com/yt-dlp/yt-dlp/blob/master/public.key
enum YtDlpSigningKey {
    static let fingerprint = "AC0CBBE6848D6A873464AF4E57CF65933B5A7581"

    static let armored = """
-----BEGIN PGP PUBLIC KEY BLOCK-----

mQINBGP78C4BEAD0rF9zjGPAt0thlt5C1ebzccAVX7Nb1v+eqQjk+WEZdTETVCg3
WAM5ngArlHdm/fZqzUgO+pAYrB60GKeg7ffUDf+S0XFKEZdeRLYeAaqqKhSibVal
DjvOBOztu3W607HLETQAqA7wTPuIt2WqmpL60NIcyr27LxqmgdN3mNvZ2iLO+bP0
nKR/C+PgE9H4ytywDa12zMx6PmZCnVOOOu6XZEFmdUxxdQ9fFDqd9LcBKY2LDOcS
Yo1saY0YWiZWHtzVoZu1kOzjnS5Fjq/yBHJLImDH7pNxHm7s/PnaurpmQFtDFruk
t+2lhDnpKUmGr/I/3IHqH/X+9nPoS4uiqQ5HpblB8BK+4WfpaiEg75LnvuOPfZIP
KYyXa/0A7QojMwgOrD88ozT+VCkKkkJ+ijXZ7gHNjmcBaUdKK7fDIEOYI63Lyc6Q
WkGQTigFffSUXWHDCO9aXNhP3ejqFWgGMtCUsrbkcJkWuWY7q5ARy/05HbSM3K4D
U9eqtnxmiV1WQ8nXuI9JgJQRvh5PTkny5LtxqzcmqvWO9TjHBbrs14BPEO9fcXxK
L/CFBbzXDSvvAgArdqqlMoncQ/yicTlfL6qzJ8EKFiqW14QMTdAn6SuuZTodXCTi
InwoT7WjjuFPKKdvfH1GP4bnqdzTnzLxCSDIEtfyfPsIX+9GI7Jkk/zZjQARAQAB
tDdTaW1vbiBTYXdpY2tpICh5dC1kbHAgc2lnbmluZyBrZXkpIDxjb250YWN0QGdy
dWI0ay54eXo+iQJOBBMBCgA4FiEErAy75oSNaoc0ZK9OV89lkztadYEFAmP78C4C
GwMFCwkIBwIGFQoJCAsCBBYCAwECHgECF4AACgkQV89lkztadYEVqQ//cW7TxhXg
7Xbh2EZQzXml0egn6j8QaV9KzGragMiShrlvTO2zXfLXqyizrFP4AspgjSn/4NrI
8mluom+Yi+qr7DXT4BjQqIM9y3AjwZPdywe912Lxcw52NNoPZCm24I9T7ySc8lmR
FQvZC0w4H/VTNj/2lgJ1dwMflpwvNRiWa5YzcFGlCUeDIPskLx9++AJE+xwU3LYm
jQQsPBqpHHiTBEJzMLl+rfd9Fg4N+QNzpFkTDW3EPerLuvJniSBBwZthqxeAtw4M
UiAXh6JvCc2hJkKCoygRfM281MeolvmsGNyQm+axlB0vyldiPP6BnaRgZlx+l6MU
cPqgHblb7RW5j9lfr6OYL7SceBIHNv0CFrt1OnkGo/tVMwcs8LH3Ae4a7UJlIceL
V54aRxSsZU7w4iX+PB79BWkEsQzwKrUuJVOeL4UDwWajp75OFaUqbS/slDDVXvK5
OIeuth3mA/adjdvgjPxhRQjA3l69rRWIJDrqBSHldmRsnX6cvXTDy8wSXZgy51lP
m4IVLHnCy9m4SaGGoAsfTZS0cC9FgjUIyTyrq9M67wOMpUxnuB0aRZgJE1DsI23E
qdvcSNVlO+39xM/KPWUEh6b83wMn88QeW+DCVGWACQq5N3YdPnAJa50617fGbY6I
gXIoRHXkDqe23PZ/jURYCv0sjVtjPoVC+bg=
=bJkn
-----END PGP PUBLIC KEY BLOCK-----
"""

    /// The pinned key, checked against its fingerprint.
    static func load() throws -> OpenPGPRSAPublicKey {
        let key = try OpenPGPRSAPublicKey.parse(armored: armored)
        guard key.fingerprint == fingerprint else { throw OpenPGPError.wrongKey }
        return key
    }

    /// Throws unless `signature` is a valid signature of `sums` by the pinned key.
    static func verify(sums: Data, signature: Data) throws {
        try OpenPGPSignature.parse(binary: signature).verify(sums, with: try load())
    }
}
