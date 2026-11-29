#if !KOMET_APPSTORE
// Komet — Copyright (C) 2026 inukaasith. GPL-3.0, see LICENSE.
// Ported from TwinDesk ios/TwinDesk/Core/Signer.swift (SignerSeal).
import CryptoKit
import Foundation

final class KometSignerSeal {
    static let protocolVersion = 1
    static let phoneToHelper = "Komet iOS signing 1: phone to helper"
    static let helperToPhone = "Komet iOS signing 1: helper to phone"

    private let outKey: SymmetricKey
    private let inKey: SymmetricKey
    private var sent: UInt64 = 0
    private var received: UInt64 = 0
    let publicKey: String

    init?(helperKey: String) {
        guard let theirs = Data(base64Encoded: helperKey), theirs.count == 32,
              let their = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: theirs) else { return nil }
        let mine = Curve25519.KeyAgreement.PrivateKey()
        guard let shared = try? mine.sharedSecretFromKeyAgreement(with: their) else { return nil }
        let ours = mine.publicKey.rawRepresentation
        let salt = theirs + ours
        func key(_ info: String) -> SymmetricKey {
            shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt,
                                           sharedInfo: Data(info.utf8), outputByteCount: 32)
        }
        outKey = key(KometSignerSeal.phoneToHelper)
        inKey = key(KometSignerSeal.helperToPhone)
        publicKey = ours.base64EncodedString()
    }

    private static func nonce(_ count: UInt64) -> ChaChaPoly.Nonce? {
        var bytes = Data(count: 4)
        withUnsafeBytes(of: count.bigEndian) { bytes.append(contentsOf: $0) }
        return try? ChaChaPoly.Nonce(data: bytes)
    }

    func seal(data: Data) -> String? {
        guard let nonce = Self.nonce(sent),
              let box = try? ChaChaPoly.seal(data, using: outKey, nonce: nonce) else { return nil }
        sent += 1
        return (box.ciphertext + box.tag).base64EncodedString()
    }

    func seal(_ message: [String: Any]) -> String? {
        guard let plain = try? JSONSerialization.data(withJSONObject: message) else { return nil }
        return seal(data: plain)
    }

    func first(_ request: [String: Any]) -> [String: Any]? {
        guard let box = seal(request) else { return nil }
        return ["pub": publicKey, "box": box]
    }

    func answer(_ message: [String: Any]) -> [String: Any]? {
        seal(message).map { ["box": $0] }
    }

    func open(box: String) -> Data? {
        guard let data = Data(base64Encoded: box), data.count >= 16,
              let nonce = Self.nonce(received) else { return nil }
        received += 1
        guard let sealed = try? ChaChaPoly.SealedBox(nonce: nonce, ciphertext: data.dropLast(16),
                                                     tag: data.suffix(16)),
              let plain = try? ChaChaPoly.open(sealed, using: inKey) else { return nil }
        return plain
    }

    func open(state box: String) -> [String: String]? {
        guard let plain = open(box: box) else { return nil }
        return try? JSONDecoder().decode([String: String].self, from: plain)
    }
}

final class KometSignerSession {
    static let pairingSalt = "komet-signer-pair"
    static let pairingRounds = 20000
    static let phoneToDesktop = "Komet iOS signing 1: phone to desktop"
    static let desktopToPhone = "Komet iOS signing 1: desktop to phone"

    private let privateKey = Curve25519.KeyAgreement.PrivateKey()
    private var outKey: SymmetricKey?
    private var inKey: SymmetricKey?
    private var sent: UInt64 = 0
    private var received: UInt64 = 0
    let publicKey: Data
    let publicKeyBase64: String

    init() {
        let key = privateKey.publicKey.rawRepresentation
        publicKey = key
        publicKeyBase64 = key.base64EncodedString()
    }

    private static func pairingProof(code: String, publicKey: Data) -> Data {
        var value = Data(SHA256.hash(data: Data(code.utf8) + publicKey + Data(pairingSalt.utf8)))
        for round in 0..<pairingRounds {
            var index = UInt32(round).bigEndian
            let counter = withUnsafeBytes(of: &index) { Data($0) }
            value = Data(SHA256.hash(data: value + publicKey + counter))
        }
        return value
    }

    func proof(code: String) -> String {
        Self.pairingProof(code: code, publicKey: publicKey).base64EncodedString()
    }

    func accept(desktopKey: String, proof: String, code: String) -> Bool {
        guard let theirs = Data(base64Encoded: desktopKey), theirs.count == 32,
              let their = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: theirs),
              let shared = try? privateKey.sharedSecretFromKeyAgreement(with: their),
              let given = Data(base64Encoded: proof) else { return false }
        let expected = Self.pairingProof(code: code, publicKey: theirs)
        guard Self.equal(given, expected) else { return false }
        let salt = theirs + publicKey
        outKey = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt,
                                               sharedInfo: Data(Self.phoneToDesktop.utf8), outputByteCount: 32)
        inKey = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt,
                                              sharedInfo: Data(Self.desktopToPhone.utf8), outputByteCount: 32)
        return true
    }

    private static func equal(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for (x, y) in zip(a, b) { diff |= x ^ y }
        return diff == 0
    }

    private static func nonce(_ count: UInt64) -> ChaChaPoly.Nonce? {
        var bytes = Data(count: 4)
        withUnsafeBytes(of: count.bigEndian) { bytes.append(contentsOf: $0) }
        return try? ChaChaPoly.Nonce(data: bytes)
    }

    func seal(_ message: [String: Any]) -> String? {
        guard let outKey = outKey,
              let plain = try? JSONSerialization.data(withJSONObject: message),
              let nonce = Self.nonce(sent),
              let box = try? ChaChaPoly.seal(plain, using: outKey, nonce: nonce) else { return nil }
        sent += 1
        return (box.ciphertext + box.tag).base64EncodedString()
    }

    func open(box: String) -> [String: Any]? {
        guard let inKey = inKey,
              let data = Data(base64Encoded: box), data.count >= 16,
              let nonce = Self.nonce(received) else { return nil }
        received += 1
        guard let sealed = try? ChaChaPoly.SealedBox(nonce: nonce, ciphertext: data.dropLast(16),
                                                     tag: data.suffix(16)),
              let plain = try? ChaChaPoly.open(sealed, using: inKey) else { return nil }
        return (try? JSONSerialization.jsonObject(with: plain)) as? [String: Any]
    }
}
#endif
