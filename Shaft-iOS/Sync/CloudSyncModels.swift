import CryptoKit
import Foundation

enum SyncCollectionID: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case mutes = "mutes"
    case pinned = "pinned"
    case watchLater = "watch_later"
    case readingProgress = "reading_progress"
    case readingMarks = "reading_marks"
    case preferences = "preferences"

    var id: String { rawValue }
}

/// Canonical, Sendable JSON value used for deterministic cross-platform payload hashing
/// (sorted keys + omitted nulls, identical to Android `CloudSyncJson.canonicalize`).
enum SyncJSONValue: Hashable, Sendable, Codable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([SyncJSONValue])
    case object([String: SyncJSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int64.self) {
            self = .int(i)
        } else if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let a = try? container.decode([SyncJSONValue].self) {
            self = .array(a)
        } else if let o = try? container.decode([String: SyncJSONValue].self) {
            self = .object(o)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported SyncJSONValue")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let b): try container.encode(b)
        case .int(let i): try container.encode(i)
        case .double(let d): try container.encode(d)
        case .string(let s): try container.encode(s)
        case .array(let a): try container.encode(a)
        case .object(let o): try container.encode(o)
        }
    }

    var objectValue: [String: SyncJSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }

    var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    var int64Value: Int64? {
        switch self {
        case .int(let i): return i
        case .double(let d) where d.isFinite && d.rounded() == d: return Int64(d)
        default: return nil
        }
    }

    var intValue: Int? {
        int64Value.flatMap { Int(exactly: $0) }
    }

    /// Recursively strips null object properties so Android Gson & Swift Codable produce identical JSON.
    func normalized() -> SyncJSONValue {
        switch self {
        case .object(let map):
            var cleaned: [String: SyncJSONValue] = [:]
            cleaned.reserveCapacity(map.count)
            for (k, v) in map {
                if case .null = v { continue }
                cleaned[k] = v.normalized()
            }
            return .object(cleaned)
        case .array(let items):
            return .array(items.map { $0.normalized() })
        default:
            return self
        }
    }

    func canonicalJSONString() -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(normalized()) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func canonicalizeJSON(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8),
              let parsed = try? JSONDecoder().decode(SyncJSONValue.self, from: data) else {
            return raw
        }
        return parsed.canonicalJSONString() ?? raw
    }

    static func parse(_ raw: String?) -> SyncJSONValue? {
        guard let raw, let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(SyncJSONValue.self, from: data)
    }
}

enum SyncHasher {
    static func hashRecord(deleted: Bool, canonicalPayloadJSON: String?) -> String {
        let seed = deleted ? "D" : "A:\(canonicalPayloadJSON ?? "")"
        let digest = SHA256.hash(data: Data(seed.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

struct SyncRecord: Codable, Equatable, Sendable {
    var collection: String
    var entityKey: String
    var deleted: Bool
    var rev: Int64 = 0
    var seq: Int64 = 0
    var updatedAt: Int64 = 0
    var payloadJSON: String? = nil
}

struct SyncAccountState: Codable, Equatable, Sendable {
    var uid: Int64
    var generation: String = ""
    var cursorSeq: Int64 = 0
    var lastSyncAt: Int64 = 0
    var lastServerHeadSeq: Int64 = 0
    var bootstrapped: Bool = false
}

struct SyncCollectionState: Codable, Equatable, Sendable {
    var uid: Int64
    var collection: String
    var generation: String = ""
    var cursorSeq: Int64 = 0
    var bootstrapped: Bool = false
}

struct SyncRecordState: Codable, Equatable, Sendable {
    var uid: Int64
    var collection: String
    var entityKey: String
    var rev: Int64
    var deleted: Bool
    var localHash: String
    var updatedAt: Int64
}

struct SyncOutboxItem: Codable, Equatable, Sendable {
    var uid: Int64
    var collection: String
    var entityKey: String
    var opId: String
    var deleted: Bool
    var clientUpdatedAt: Int64
    var baseRev: Int64
    var payloadJSON: String?
    var enqueuedAt: Int64
    var attempts: Int = 0
    var nextRetryAt: Int64 = 0
}

struct SyncMeta: Equatable, Sendable {
    var enabled: Bool
    var generation: String
    var tombstoneRetentionDays: Int = 90
    var maxBatchSize: Int = 50
    var serverTime: Int64 = 0
    var collections: [String: Int64] = [:]

    func maxHeadSeq(for selected: Set<String>) -> Int64 {
        selected.compactMap { collections[$0] }.max() ?? 0
    }
}

struct SyncChangesPage: Equatable, Sendable {
    var generation: String
    var fromSeq: Int64
    var throughSeq: Int64
    var hasMore: Bool
    var resetRequired: Bool
    var serverTime: Int64 = 0
    var items: [SyncRecord] = []
}

struct SyncMutationInput: Equatable, Sendable {
    var opId: String
    var collection: String
    var entityKey: String
    var deleted: Bool
    var clientUpdatedAt: Int64
    var baseRev: Int64
    var payloadJSON: String?
}

enum SyncMutationStatus: String, Equatable, Sendable {
    case applied
    case merged
    case staleIgnored = "stale_ignored"
    case invalid
}

struct SyncMutationResult: Equatable, Sendable {
    var opId: String
    var collection: String
    var entityKey: String
    var status: SyncMutationStatus
    var rev: Int64 = 0
    var seq: Int64 = 0
    var authoritativeItem: SyncRecord? = nil
}

struct SyncMutationBatchResponse: Equatable, Sendable {
    var generation: String
    var throughSeq: Int64
    var serverTime: Int64 = 0
    var results: [SyncMutationResult] = []
}

struct SyncHTTPFailure: Error, Equatable, Sendable {
    let statusCode: Int
    let retryAfterSeconds: Int64?
    let message: String

    init(statusCode: Int, retryAfterSeconds: Int64? = nil, message: String? = nil) {
        self.statusCode = statusCode
        self.retryAfterSeconds = retryAfterSeconds
        self.message = message ?? "Sync HTTP \(statusCode)"
    }
}

struct SyncPolicy: Sendable {
    var debounceMs: Int64 = 2_500
    var pageLimit: Int = 200
    var baseRetryMs: Int64 = 5_000
    var maxRetryMs: Int64 = 300_000
    var maxPagesPerCycle: Int = 200

    func retryDelayMs(attempts: Int, retryAfterSeconds: Int64? = nil) -> Int64 {
        if let retryAfterSeconds, retryAfterSeconds > 0 {
            return min(retryAfterSeconds * 1_000, maxRetryMs)
        }
        let shift = min(max(attempts, 0), 10)
        let raw = baseRetryMs * (Int64(1) << shift)
        return min(max(raw, baseRetryMs), maxRetryMs)
    }
}

enum SyncPhase: Equatable, Sendable {
    case checkingMeta
    case pulling
    case pushing
}

enum SyncState: Equatable, Sendable {
    case idle(uid: Int64, lastSyncAt: Int64, pendingCount: Int)
    case disabled(uid: Int64, reason: String, pendingCount: Int)
    case syncing(uid: Int64, phase: SyncPhase, pendingCount: Int)
    case synced(uid: Int64, lastSyncAt: Int64, pendingCount: Int)
    case accountMismatch(ownerUid: Int64, currentUid: Int64, pendingCount: Int)
    case error(uid: Int64, message: String, retryAtMs: Int64?, pendingCount: Int)

    var pendingCount: Int {
        switch self {
        case .idle(_, _, let p), .disabled(_, _, let p), .syncing(_, _, let p),
             .synced(_, _, let p), .accountMismatch(_, _, let p), .error(_, _, _, let p):
            return p
        }
    }
}

protocol SyncTransport: Sendable {
    func fetchMeta(uid: Int64) async throws -> SyncMeta
    func fetchChanges(
        uid: Int64,
        collections: Set<String>,
        afterSeq: Int64,
        limit: Int,
        generation: String?
    ) async throws -> SyncChangesPage
    func pushMutations(
        uid: Int64,
        deviceId: String,
        clientTimeMs: Int64,
        mutations: [SyncMutationInput]
    ) async throws -> SyncMutationBatchResponse
}

protocol SyncCollectionAdapter: Sendable {
    var collection: String { get }
    /// Returns false for cross-platform record keys this platform does not natively manage
    /// (e.g. Android regex mutes on iOS) so local diffing never emits deletes for them.
    func supportsEntityKey(_ entityKey: String) -> Bool
    func readAllLocal() async -> [SyncRecord]
    func canonicalizePayload(_ payloadJSON: String?) -> String?
    /// Canonical projection of fields natively persisted on this platform, used solely for
    /// local-vs-remote diff hashing so richer cross-platform metadata from Android never causes
    /// ping-pong overwrites when iOS stores a thinner representation.
    func diffCanonicalPayload(_ payloadJSON: String?) -> String?
    func applyRemote(_ records: [SyncRecord]) async
    func reconcileReset(activeRemote: [SyncRecord], preservedOutboxKeys: Set<String>) async
}

extension SyncCollectionAdapter {
    func supportsEntityKey(_ entityKey: String) -> Bool { true }
    func canonicalizePayload(_ payloadJSON: String?) -> String? {
        SyncJSONValue.canonicalizeJSON(payloadJSON)
    }
    func diffCanonicalPayload(_ payloadJSON: String?) -> String? {
        canonicalizePayload(payloadJSON)
    }
}

protocol SyncStateStore: Sendable {
    func getOwnerUid() async -> Int64?
    func setOwnerUid(_ uid: Int64?) async
    func getOrCreateDeviceId() async -> String

    func getAccountState(uid: Int64) async -> SyncAccountState?
    func upsertAccountState(_ state: SyncAccountState) async

    func getCollectionStates(uid: Int64, collections: Set<String>) async -> [SyncCollectionState]
    func upsertCollectionStates(_ states: [SyncCollectionState]) async

    func getRecordState(uid: Int64, collection: String, entityKey: String) async -> SyncRecordState?
    func getRecordStates(uid: Int64, collections: Set<String>) async -> [SyncRecordState]
    func upsertRecordStates(_ states: [SyncRecordState]) async
    func deleteRecordStates(uid: Int64, collections: Set<String>) async

    func upsertOutbox(_ item: SyncOutboxItem) async
    func upsertOutboxBatch(_ items: [SyncOutboxItem]) async
    func getOutboxItem(uid: Int64, collection: String, entityKey: String) async -> SyncOutboxItem?
    func getPendingOutbox(uid: Int64, collections: Set<String>, nowMs: Int64, limit: Int) async -> [SyncOutboxItem]
    func getAllOutboxKeys(uid: Int64, collection: String) async -> Set<String>
    func countOutbox(uid: Int64, collections: Set<String>?) async -> Int
    func deleteOutbox(uid: Int64, collection: String, entityKey: String) async
    func updateOutboxRetry(uid: Int64, collection: String, entityKey: String, attempts: Int, nextRetryAt: Int64) async

    func clearAccount(uid: Int64) async
}
