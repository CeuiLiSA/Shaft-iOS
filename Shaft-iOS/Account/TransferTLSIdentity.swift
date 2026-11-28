import CryptoKit
import Foundation
@preconcurrency import Security

/// A short-lived, self-signed P-256 certificate. The client authenticates the
/// exact DER certificate via the SHA-256 pin in the QR, as Android does.
struct TransferTLSIdentity: Sendable {
    let identity: sec_identity_t
    let fingerprint: Data

    init(now: Date = Date()) throws {
        let key = P256.Signing.PrivateKey()
        let parameters: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            kSecAttrKeySizeInBits: 256
        ]
        guard let privateKey = SecKeyCreateWithData(key.x963Representation as CFData, parameters as CFDictionary, nil) else {
            throw DeviceTransferFailure.connection
        }

        let algorithm = DER.sequence(DER.value(0x06, [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x02]))
        let name = DER.sequence(DER.node(0x31, DER.sequence(
            DER.value(0x06, [0x55, 0x04, 0x03]), DER.node(0x0c, Data("Shaft transfer".utf8))
        )))
        let publicKeyAlgorithm = DER.sequence(
            DER.value(0x06, [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01]),
            DER.value(0x06, [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07])
        )
        let publicKey = DER.sequence(publicKeyAlgorithm, DER.bitString(key.publicKey.x963Representation))
        let serial = DER.value(0x02, [1] + (0..<15).map { _ in UInt8.random(in: .min ... .max) })
        let validity = DER.sequence(DER.time(now.addingTimeInterval(-300)), DER.time(now.addingTimeInterval(86_400)))
        let tbs = DER.sequence(DER.node(0xa0, DER.value(0x02, [2])), serial, algorithm, name, validity, name, publicKey)
        let signature = try key.signature(for: tbs)
        let encoded = DER.sequence(tbs, algorithm, DER.bitString(signature.derRepresentation))

        guard let certificate = SecCertificateCreateWithData(nil, encoded as CFData),
              let secIdentity = SecIdentityCreate(nil, certificate, privateKey),
              let identity = sec_identity_create(secIdentity) else { throw DeviceTransferFailure.connection }
        self.identity = identity
        fingerprint = Data(SHA256.hash(data: encoded))
    }

    private enum DER {
        static func sequence(_ nodes: Data...) -> Data { node(0x30, nodes.reduce(into: Data()) { $0.append($1) }) }
        static func value(_ tag: UInt8, _ bytes: [UInt8]) -> Data { node(tag, Data(bytes)) }
        static func bitString(_ bytes: Data) -> Data { node(0x03, Data([0]) + bytes) }

        static func time(_ date: Date) -> Data {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = .gmt
            formatter.dateFormat = "yyyyMMddHHmmss'Z'"
            let formatted = formatter.string(from: date)
            let year = Int(formatted.prefix(4)) ?? 0
            if (1950..<2050).contains(year) { return node(0x17, Data(formatted.dropFirst(2).utf8)) }
            return node(0x18, Data(formatted.utf8))
        }

        static func node(_ tag: UInt8, _ bytes: Data) -> Data {
            var size = bytes.count
            if size < 128 { return Data([tag, UInt8(size)]) + bytes }
            var length: [UInt8] = []
            while size > 0 {
                length.append(UInt8(truncatingIfNeeded: size))
                size >>= 8
            }
            return Data([tag, 0x80 | UInt8(length.count)] + length.reversed()) + bytes
        }
    }
}
