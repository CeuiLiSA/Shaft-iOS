import CryptoKit
import Foundation

struct QrLoginPayload: Codable, Sendable {
    let v: Int
    let account: PortablePixivAccount
    let autoCloudSync: Bool?
    let cloudSyncPending: Bool?
    let sourcePlatform: String?
    let sourceDeviceName: String?
}

struct QrLoginEncryptedBlob: Codable, Sendable, Equatable {
    let scannerPublicKey: String
    let ciphertext: String
    let iv: String
    let tag: String
}

enum QrLoginCryptoError: Error, Equatable {
    case invalidBase64Url
    case invalidPublicKey
    case invalidNonce
    case invalidTag
    case unsupportedVersion
    case uidMismatch
}

/// Parsed QR login payload `shaft-qr-login:1/<sessionId>/<sha256(targetPublicKey)>`.
struct QrLoginCode: Equatable, Sendable {
    static let protocolPrefix = QrLoginKeySession.protocolPrefix
    static let pinLength = 8
    private static let maxLength = 128

    let sessionId: String
    let targetKeyHash: Data

    static func decode(_ raw: String) -> QrLoginCode? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxLength else { return nil }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == protocolPrefix else { return nil }
        let sessionId = String(parts[1])
        let hashEncoded = String(parts[2])
        guard isValidSessionId(sessionId), hashEncoded.count == 43,
              let hash = QrLoginKeySession.decodeBase64Url(hashEncoded, expectedBytes: 32) else {
            return nil
        }
        return QrLoginCode(sessionId: sessionId, targetKeyHash: hash)
    }

    static func isValidSessionId(_ value: String) -> Bool {
        guard value.count == 32 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57) ||
            (scalar.value >= 65 && scalar.value <= 90) ||
            (scalar.value >= 97 && scalar.value <= 122) ||
            scalar == "-" || scalar == "_"
        }
    }

    static func normalizePinCode(_ raw: String) -> String? {
        let stripped = raw
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard stripped.count == pinLength,
              stripped.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }) else {
            return nil
        }
        return stripped
    }

    static func verifyTargetPublicKeyHash(targetPublicKeyBase64Url: String, expectedHash: Data) -> Bool {
        guard expectedHash.count == 32,
              let raw = QrLoginKeySession.decodeBase64Url(targetPublicKeyBase64Url, expectedBytes: 65),
              raw.first == 0x04 else {
            return false
        }
        let digest = Data(SHA256.hash(data: raw))
        return digest == expectedHash
    }
}

/// Cross-platform E2EE key session for QR / PIN login (NIST P-256 ECDH + RFC 5869 HKDF-SHA256 + AES-256-GCM).
/// Byte-compatible with Android `QrLoginCrypto`.
struct QrLoginKeySession: Sendable {
    static let protocolPrefix = "shaft-qr-login:1"

    let privateKey: P256.KeyAgreement.PrivateKey

    init(privateKey: P256.KeyAgreement.PrivateKey = P256.KeyAgreement.PrivateKey()) {
        self.privateKey = privateKey
    }

    /// 65-byte uncompressed X9.63 public key (`0x04 || X(32) || Y(32)`).
    var publicKeyRaw: Data {
        privateKey.publicKey.x963Representation
    }

    var publicKeyBase64Url: String {
        Self.encodeBase64Url(publicKeyRaw)
    }

    var publicKeyHashBase64Url: String {
        Self.encodeBase64Url(Data(SHA256.hash(data: publicKeyRaw)))
    }

    /// Builds `shaft-qr-login:1/<sessionId>/<sha256(targetPublicKey)>`.
    func qrCodeString(sessionId: String) -> String {
        "\(Self.protocolPrefix)/\(sessionId)/\(publicKeyHashBase64Url)"
    }

    func decryptPayload(sessionId: String, blob: QrLoginEncryptedBlob) throws -> QrLoginPayload {
        let plain = try decryptRaw(sessionId: sessionId, blob: blob)
        let payload = try JSONDecoder().decode(QrLoginPayload.self, from: plain)
        guard payload.v == 1 else { throw QrLoginCryptoError.unsupportedVersion }
        return payload
    }

    func decryptRaw(sessionId: String, blob: QrLoginEncryptedBlob) throws -> Data {
        guard let scannerPubRaw = Self.decodeBase64Url(blob.scannerPublicKey, expectedBytes: 65),
              scannerPubRaw.first == 0x04 else {
            throw QrLoginCryptoError.invalidPublicKey
        }
        guard let ivData = Self.decodeBase64Url(blob.iv, expectedBytes: 12) else {
            throw QrLoginCryptoError.invalidNonce
        }
        guard let tagData = Self.decodeBase64Url(blob.tag, expectedBytes: 16) else {
            throw QrLoginCryptoError.invalidTag
        }
        guard let ciphertextData = Self.decodeBase64Url(blob.ciphertext), !ciphertextData.isEmpty else {
            throw QrLoginCryptoError.invalidBase64Url
        }

        let scannerPublicKey = try P256.KeyAgreement.PublicKey(x963Representation: scannerPubRaw)
        let sharedSecret = try privateKey.sharedSecretFromKeyAgreement(with: scannerPublicKey)
        let aad = Self.aad(for: sessionId)
        let salt = Data(SHA256.hash(data: aad))
        var info = Data("\(Self.protocolPrefix):payload:".utf8)
        info.append(publicKeyRaw)
        info.append(scannerPubRaw)

        let aesKey = sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt,
            sharedInfo: info,
            outputByteCount: 32
        )
        let nonce = try AES.GCM.Nonce(data: ivData)
        let sealedBox = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertextData, tag: tagData)
        return try AES.GCM.open(sealedBox, using: aesKey, authenticating: aad)
    }

    /// Encrypts a structured `QrLoginPayload` for the target client's ephemeral P-256 public key.
    static func encryptPayload(
        sessionId: String,
        targetPublicKeyBase64Url: String,
        payload: QrLoginPayload,
        scannerPrivateKey: P256.KeyAgreement.PrivateKey = P256.KeyAgreement.PrivateKey(),
        nonceOverride: Data? = nil
    ) throws -> QrLoginEncryptedBlob {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let plaintext = try encoder.encode(payload)
        return try encryptRaw(
            sessionId: sessionId,
            targetPublicKeyBase64Url: targetPublicKeyBase64Url,
            plaintext: plaintext,
            scannerPrivateKey: scannerPrivateKey,
            nonceOverride: nonceOverride
        )
    }

    /// Encrypts plaintext to a target public key (used by logged-in scanner clients and round-trip tests).
    static func encryptRaw(
        sessionId: String,
        targetPublicKeyBase64Url: String,
        plaintext: Data,
        scannerPrivateKey: P256.KeyAgreement.PrivateKey = P256.KeyAgreement.PrivateKey(),
        nonceOverride: Data? = nil
    ) throws -> QrLoginEncryptedBlob {
        guard let targetPubRaw = decodeBase64Url(targetPublicKeyBase64Url, expectedBytes: 65),
              targetPubRaw.first == 0x04 else {
            throw QrLoginCryptoError.invalidPublicKey
        }
        let targetPublicKey = try P256.KeyAgreement.PublicKey(x963Representation: targetPubRaw)
        let scannerPubRaw = scannerPrivateKey.publicKey.x963Representation
        let sharedSecret = try scannerPrivateKey.sharedSecretFromKeyAgreement(with: targetPublicKey)

        let aad = aad(for: sessionId)
        let salt = Data(SHA256.hash(data: aad))
        var info = Data("\(protocolPrefix):payload:".utf8)
        info.append(targetPubRaw)
        info.append(scannerPubRaw)

        let aesKey = sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt,
            sharedInfo: info,
            outputByteCount: 32
        )
        let nonce: AES.GCM.Nonce = try nonceOverride.map { try AES.GCM.Nonce(data: $0) } ?? AES.GCM.Nonce()
        let sealed = try AES.GCM.seal(plaintext, using: aesKey, nonce: nonce, authenticating: aad)
        return QrLoginEncryptedBlob(
            scannerPublicKey: encodeBase64Url(scannerPubRaw),
            ciphertext: encodeBase64Url(sealed.ciphertext),
            iv: encodeBase64Url(Data(sealed.nonce)),
            tag: encodeBase64Url(sealed.tag)
        )
    }

    static func aad(for sessionId: String) -> Data {
        Data("\(protocolPrefix):\(sessionId)".utf8)
    }

    static func formatPin(_ pin: String) -> String {
        let digits = pin.filter { $0.isASCII && $0.isNumber }
        guard digits.count == 8 else { return digits }
        let mid = digits.index(digits.startIndex, offsetBy: 4)
        return "\(digits[..<mid]) \(digits[mid...])"
    }

    static func encodeBase64Url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decodeBase64Url(_ value: String, expectedBytes: Int? = nil) -> Data? {
        guard !value.isEmpty else { return nil }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        guard value.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        var standard = value
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = standard.utf8.count % 4
        if rem != 0 {
            standard += String(repeating: "=", count: 4 - rem)
        }
        guard let decoded = Data(base64Encoded: standard) else { return nil }
        if let expectedBytes, decoded.count != expectedBytes { return nil }
        guard encodeBase64Url(decoded) == value else { return nil }
        return decoded
    }
}
