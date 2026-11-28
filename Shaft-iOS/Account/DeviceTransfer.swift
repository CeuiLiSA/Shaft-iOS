import CryptoKit
import Foundation
import Network
import Security

struct DeviceTransferCode: Equatable, Sendable {
    let address: IPv4Address
    let port: UInt16
    let fingerprint: Data
    let nonce: Data

    init(address: IPv4Address, port: UInt16, fingerprint: Data, nonce: Data) {
        self.address = address
        self.port = port
        self.fingerprint = fingerprint
        self.nonce = nonce
    }

    init?(_ text: String) {
        guard text.utf8.count <= 160 else { return nil }
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 5, parts[0] == "shaft-transfer:2",
              let address = IPv4Address(String(parts[1])), address.debugDescription == parts[1],
              Self.usable(address), let port = UInt16(parts[2]), port > 0,
              let fingerprint = Self.base64(parts[3]), fingerprint.count == 32,
              let nonce = Self.base64(parts[4]), nonce.count == 16 else { return nil }
        self.init(address: address, port: port, fingerprint: fingerprint, nonce: nonce)
    }

    var text: String {
        "shaft-transfer:2/\(address)/\(port)/\(Self.base64URL(fingerprint))/\(Self.base64URL(nonce))"
    }

    static func usable(_ address: IPv4Address) -> Bool {
        let first = address.rawValue.first ?? 0
        return address != .any && first != 127 && !(224...239).contains(first)
    }

    private static func base64URL(_ bytes: Data) -> String {
        bytes.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    }

    private static func base64(_ text: Substring) -> Data? {
        var value = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        value += String(repeating: "=", count: (4 - value.utf8.count % 4) % 4)
        return Data(base64Encoded: value)
    }
}

enum DeviceTransferFailure: Error, Equatable {
    case network, account, expired, connection, restore, statusUnknown
}

enum DeviceTransfer {
    private static let queue = DispatchQueue(label: "com.shaft.transfer", qos: .userInitiated)
    private static let pairingTimeout: Duration = .seconds(120)
    private static let confirmationTimeout: Duration = .seconds(150)
    private static let transferTimeout: Duration = .seconds(15 * 60)
    private static let chunkSize = 64 * 1024

    private enum Message: UInt8 {
        case ready = 1, approved, restored, accountMismatch, restoreFailed, accepted, applyBackup
    }

    struct Hooks: Sendable {
        var code: @MainActor @Sendable (DeviceTransferCode) -> Void = { _ in }
        var pairing: @MainActor @Sendable (String) async throws -> Void = { _ in }
        var progress: @MainActor @Sendable (Int) -> Void = { _ in }
        var restoring: @MainActor @Sendable () -> Void = {}
    }

    static func send(uid: Int64, store: KeychainTokenStore = .shared, hooks: Hooks,
                     snapshot: @escaping @Sendable () async throws -> DeviceTransferBackup) async throws {
        try checkAccount(uid, store: store)
        guard let link = Interface.links().first else { throw DeviceTransferFailure.network }
        let identity = try TransferTLSIdentity()
        let nonce = try randomBytes(count: 16)
        let peer = try await pair(uid: uid, store: store, address: link.address, identity: identity, nonce: nonce, hooks: hooks)
        defer { peer.connection.cancel() }

        let number = UInt32.random(in: 0...999_999)
        try await withDeadline(confirmationTimeout) {
            try await peer.write(Data([Message.ready.rawValue]) + bytes(number))
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    guard try await peer.readByte() == Message.accepted.rawValue else { throw DeviceTransferFailure.connection }
                }
                group.addTask {
                    try await hooks.pairing(String(format: "%06d", number))
                    try checkAccount(uid, store: store)
                    try await peer.write(Data([Message.approved.rawValue]))
                }
                _ = try await group.next()
                _ = try await group.next()
            }
        }

        try await withDeadline(transferTimeout) {
            await hooks.progress(0)
            let backup = try await snapshot()
            try Task.checkCancellation()
            let payload = try backup.compressed()
            try checkAccount(uid, store: store)
            try await peer.write(bytes(UInt64(payload.count)))
            var offset = 0
            var previous = 0
            while offset < payload.count {
                try Task.checkCancellation()
                let end = min(offset + chunkSize, payload.count)
                try await peer.write(payload.subdata(in: offset..<end))
                offset = end
                let percent = offset * 100 / payload.count
                if percent != previous { await hooks.progress(percent); previous = percent }
            }
        }

        try checkAccount(uid, store: store)
        await hooks.restoring()
        let result: UInt8
        do {
            result = try await withDeadline(transferTimeout) {
                try await peer.write(Data([Message.applyBackup.rawValue]))
                return try await peer.readByte()
            }
        } catch {
            try Task.checkCancellation()
            throw DeviceTransferFailure.statusUnknown
        }
        switch result {
        case Message.restored.rawValue: return
        case Message.restoreFailed.rawValue: throw DeviceTransferFailure.restore
        default: throw DeviceTransferFailure.statusUnknown
        }
    }

    static func receive(uid: Int64, store: KeychainTokenStore = .shared, code: DeviceTransferCode, hooks: Hooks,
                        apply: @MainActor @Sendable (DeviceTransferBackup.Prepared) async throws -> Void) async throws {
        try checkAccount(uid, store: store)
        guard Interface.links().contains(where: { $0.reaches(code.address) }),
              let port = NWEndpoint.Port(rawValue: code.port) else { throw DeviceTransferFailure.network }
        let connection = NWConnection(host: .ipv4(code.address), port: port,
                                      using: parameters(fingerprint: code.fingerprint))
        let peer = Peer(connection: connection)
        connection.start(queue: queue)
        defer { connection.cancel() }
        try await withDeadline(.seconds(30)) {
            try await peer.write(code.nonce + bytes(UInt64(uid)))
            switch try await peer.readByte() {
            case Message.ready.rawValue:
                let number = integer(UInt32.self, try await peer.read(count: 4))
                guard number <= 999_999 else { throw DeviceTransferFailure.connection }
                try await hooks.pairing(String(format: "%06d", number))
            case Message.accountMismatch.rawValue: throw DeviceTransferFailure.account
            default: throw DeviceTransferFailure.connection
            }
        }
        try await withDeadline(confirmationTimeout) {
            guard try await peer.readByte() == Message.approved.rawValue else { throw DeviceTransferFailure.connection }
            try checkAccount(uid, store: store)
            try await peer.write(Data([Message.accepted.rawValue]))
        }

        let payload = try await withDeadline(transferTimeout) {
            let count = integer(UInt64.self, try await peer.read(count: 8))
            guard count > 0, count <= UInt64(ShaftBackupCodec.maxExpandedBytes) else { throw ShaftBackupError.tooLarge }
            var data = Data()
            await hooks.progress(0)
            var previous = 0
            while data.count < Int(count) {
                try Task.checkCancellation()
                let chunk = try await peer.read(count: min(chunkSize, Int(count) - data.count))
                data.append(chunk)
                let percent = data.count * 100 / Int(count)
                if percent != previous { await hooks.progress(percent); previous = percent }
            }
            guard try await peer.readByte() == Message.applyBackup.rawValue else { throw DeviceTransferFailure.connection }
            return data
        }
        await hooks.restoring()
        do {
            let prepared = try DeviceTransferBackup.prepare(payload, uid: uid)
            try checkAccount(uid, store: store)
            try await apply(prepared)
        } catch {
            try? await withDeadline(.seconds(5)) { try await peer.write(Data([Message.restoreFailed.rawValue])) }
            try Task.checkCancellation()
            throw DeviceTransferFailure.restore
        }
        try? await withDeadline(.seconds(5)) { try await peer.write(Data([Message.restored.rawValue])) }
    }

    private enum ListenerEvent: Sendable {
        case ready(UInt16), connection(NWConnection)
    }

    private static func pair(uid: Int64, store: KeychainTokenStore, address: IPv4Address, identity: TransferTLSIdentity, nonce: Data,
                             hooks: Hooks) async throws -> Peer {
        let params = parameters(identity: identity.identity)
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(address), port: .any)
        let listener = try NWListener(using: params)
        let (events, yield) = AsyncThrowingStream<ListenerEvent, any Error>.makeStream(bufferingPolicy: .bufferingOldest(2))
        listener.stateUpdateHandler = { [weak listener] state in
            switch state {
            case .ready:
                if let port = listener?.port { yield.yield(.ready(port.rawValue)) }
                else { yield.finish(throwing: DeviceTransferFailure.network) }
            case .failed(let error): yield.finish(throwing: error)
            case .cancelled: yield.finish()
            default: break
            }
        }
        listener.newConnectionHandler = { connection in
            switch yield.yield(.connection(connection)) {
            case .dropped(.connection(let dropped)): dropped.cancel()
            case .terminated: connection.cancel()
            default: break
            }
        }
        listener.start(queue: queue)
        defer { listener.cancel() }

        return try await withDeadline(pairingTimeout) {
            var iterator = events.makeAsyncIterator()
            while let event = try await iterator.next() {
                try Task.checkCancellation()
                try checkAccount(uid, store: store)
                switch event {
                case .ready(let port):
                    await hooks.code(DeviceTransferCode(address: address, port: port, fingerprint: identity.fingerprint, nonce: nonce))
                case .connection(let connection):
                    let peer = Peer(connection: connection)
                    connection.start(queue: queue)
                    do {
                        let claim = try await withDeadline(.seconds(5)) { try await peer.read(count: 24) }
                        guard sameBytes(claim.prefix(16), nonce) else { connection.cancel(); continue }
                        if integer(UInt64.self, claim.suffix(8)) == UInt64(uid) { return peer }
                        try? await withDeadline(.seconds(5)) { try await peer.write(Data([Message.accountMismatch.rawValue])) }
                    } catch {
                        connection.cancel()
                        try Task.checkCancellation()
                    }
                    connection.cancel()
                }
            }
            throw DeviceTransferFailure.connection
        }
    }

    private static func parameters(identity: sec_identity_t? = nil, fingerprint: Data? = nil) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        if let identity { sec_protocol_options_set_local_identity(tls.securityProtocolOptions, identity) }
        if let fingerprint {
            sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
                let server = sec_trust_copy_ref(trust).takeRetainedValue()
                guard let certificate = (SecTrustCopyCertificateChain(server) as? [SecCertificate])?.first else {
                    complete(false)
                    return
                }
                let hash = Data(SHA256.hash(data: SecCertificateCopyData(certificate) as Data))
                complete(sameBytes(hash, fingerprint))
            }, queue)
        }
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        #if !targetEnvironment(simulator)
        parameters.requiredInterfaceType = .wifi
        #endif
        return parameters
    }

    private struct Peer: Sendable {
        let connection: NWConnection

        func readByte() async throws -> UInt8 {
            guard let byte = try await read(count: 1).first else { throw DeviceTransferFailure.connection }
            return byte
        }

        func read(count: Int) async throws -> Data {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                        if let error { continuation.resume(throwing: error) }
                        else if let data, data.count == count { continuation.resume(returning: data) }
                        else { continuation.resume(throwing: DeviceTransferFailure.connection) }
                    }
                }
            } onCancel: { connection.cancel() }
        }

        func write(_ bytes: Data) async throws {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                    connection.send(content: bytes, completion: .contentProcessed { error in
                        if let error { continuation.resume(throwing: error) }
                        else { continuation.resume() }
                    })
                }
            } onCancel: { connection.cancel() }
        }
    }

    private struct Interface {
        let address: IPv4Address
        let mask: UInt32

        func reaches(_ peer: IPv4Address) -> Bool {
            integer(UInt32.self, address.rawValue) & mask == integer(UInt32.self, peer.rawValue) & mask
        }

        static func links() -> [Self] {
            var first: UnsafeMutablePointer<ifaddrs>?
            guard getifaddrs(&first) == 0, let first else { return [] }
            defer { freeifaddrs(first) }
            var matches: [Self] = []
            var next: UnsafeMutablePointer<ifaddrs>? = first
            while let entry = next?.pointee {
                next = entry.ifa_next
                guard let socket = entry.ifa_addr, socket.pointee.sa_family == AF_INET,
                      let netmask = entry.ifa_netmask,
                      (entry.ifa_flags & UInt32(IFF_UP)) != 0 else { continue }
                #if !targetEnvironment(simulator)
                guard String(cString: entry.ifa_name) == "en0" else { continue }
                #endif
                let ip = socket.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                let mask = netmask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                guard let address = IPv4Address(withUnsafeBytes(of: ip) { Data($0) }), DeviceTransferCode.usable(address),
                      mask != 0 else { continue }
                matches.append(Self(address: address, mask: UInt32(bigEndian: mask)))
            }
            return matches
        }
    }

    private static func checkAccount(_ uid: Int64, store: KeychainTokenStore) throws {
        guard uid > 0, store.load()?.user?.id == uid else { throw DeviceTransferFailure.account }
    }

    private static func withDeadline<T: Sendable>(_ duration: Duration, _ body: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask(operation: body)
            group.addTask {
                try await Task.sleep(for: duration)
                throw DeviceTransferFailure.expired
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else { throw CancellationError() }
            return result
        }
    }

    private static func bytes<T: FixedWidthInteger>(_ value: T) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    private static func integer<T: FixedWidthInteger>(_ type: T.Type, _ data: Data) -> T {
        data.withUnsafeBytes { T(bigEndian: $0.loadUnaligned(as: type)) }
    }

    private static func sameBytes(_ lhs: Data, _ rhs: Data) -> Bool {
        lhs.count == rhs.count && zip(lhs, rhs).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private static func randomBytes(count: Int) throws -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
        guard status == errSecSuccess else { throw DeviceTransferFailure.connection }
        return data
    }
}
