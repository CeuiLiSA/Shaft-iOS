import Foundation

/// HTTP transport for `https://pixshaft.com/v2/sync/*` using standard Auth V2 Bearer (`ReferralSession`).
struct CloudSyncTransport: SyncTransport, Sendable {
    private static let defaultBaseURL = URL(string: "https://pixshaft.com")!
    private static let defaultSession = URLSession(configuration: .ephemeral)

    private let baseURL: URL
    private let send: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private let tokenProvider: @Sendable (Int64, String?) async throws -> String
    private let currentUidProvider: @Sendable () -> Int64

    init(
        baseURL: URL = CloudSyncTransport.defaultBaseURL,
        send: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse) = {
            try await CloudSyncTransport.defaultSession.data(for: $0)
        },
        tokenProvider: @escaping @Sendable (Int64, String?) async throws -> String = { uid, rejected in
            try await ReferralSession.shared.token(uid: uid, rejected: rejected)
        },
        currentUidProvider: @escaping @Sendable () -> Int64 = {
            KeychainTokenStore.shared.load()?.user?.id ?? 0
        }
    ) {
        self.baseURL = baseURL
        self.send = send
        self.tokenProvider = tokenProvider
        self.currentUidProvider = currentUidProvider
    }

    // MARK: - Wire DTOs

    private struct MetaDTO: Decodable {
        let enabled: Bool?
        let generation: String?
        let tombstoneRetentionDays: Int?
        let maxBatchSize: Int?
        let serverTime: Int64?
        let collections: [String: Int64]?
    }

    private struct RecordDTO: Decodable {
        let collection: String?
        let entityKey: String?
        let deleted: Bool?
        let rev: Int64?
        let seq: Int64?
        let updatedAt: Int64?
        let payload: SyncJSONValue?

        func toDomain() -> SyncRecord? {
            let col = collection?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let key = entityKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !col.isEmpty, !key.isEmpty else { return nil }
            let isDeleted = deleted ?? false
            let payloadJSON: String?
            if isDeleted || payload == nil || payload == .null {
                payloadJSON = nil
            } else {
                payloadJSON = payload?.canonicalJSONString()
            }
            return SyncRecord(
                collection: col,
                entityKey: key,
                deleted: isDeleted,
                rev: rev ?? 0,
                seq: seq ?? 0,
                updatedAt: updatedAt ?? 0,
                payloadJSON: payloadJSON
            )
        }
    }

    private struct ChangesDTO: Decodable {
        let generation: String?
        let fromSeq: Int64?
        let throughSeq: Int64?
        let hasMore: Bool?
        let resetRequired: Bool?
        let serverTime: Int64?
        let items: [RecordDTO]?
    }

    private struct MutationItemDTO: Encodable {
        let opId: String
        let collection: String
        let entityKey: String
        let deleted: Bool
        let clientUpdatedAt: Int64
        let baseRev: Int64
        let payload: SyncJSONValue?
    }

    private struct MutationsRequestDTO: Encodable {
        let deviceId: String
        let clientTime: Int64
        let mutations: [MutationItemDTO]
    }

    private struct MutationResultDTO: Decodable {
        let opId: String?
        let collection: String?
        let entityKey: String?
        let status: String?
        let rev: Int64?
        let seq: Int64?
        let item: RecordDTO?
    }

    private struct MutationsResponseDTO: Decodable {
        let generation: String?
        let throughSeq: Int64?
        let serverTime: Int64?
        let results: [MutationResultDTO]?
    }

    // MARK: - SyncTransport

    func fetchMeta(uid: Int64) async throws -> SyncMeta {
        let (status, data, _) = try await perform(uid: uid, path: "v2/sync/meta", method: "GET")
        if status == 404 || status == 501 {
            return SyncMeta(enabled: false, generation: "")
        }
        guard (200..<300).contains(status) else {
            throw SyncHTTPFailure(statusCode: status)
        }
        let dto = try JSONDecoder().decode(MetaDTO.self, from: data)
        return SyncMeta(
            enabled: dto.enabled ?? false,
            generation: dto.generation ?? "",
            tombstoneRetentionDays: min(max(dto.tombstoneRetentionDays ?? 90, 1), 3650),
            maxBatchSize: min(max(dto.maxBatchSize ?? 50, 1), 100),
            serverTime: dto.serverTime ?? 0,
            collections: dto.collections ?? [:]
        )
    }

    func fetchChanges(
        uid: Int64,
        collections: Set<String>,
        afterSeq: Int64,
        limit: Int,
        generation: String?
    ) async throws -> SyncChangesPage {
        var query: [URLQueryItem] = [
            .init(name: "collections", value: collections.sorted().joined(separator: ",")),
            .init(name: "after", value: String(afterSeq)),
            .init(name: "limit", value: String(limit)),
        ]
        if let generation, !generation.isEmpty {
            query.append(.init(name: "generation", value: generation))
        }
        let (status, data, retryAfter) = try await perform(uid: uid, path: "v2/sync/changes", method: "GET", query: query)
        guard (200..<300).contains(status) else {
            throw SyncHTTPFailure(statusCode: status, retryAfterSeconds: retryAfter)
        }
        let dto = try JSONDecoder().decode(ChangesDTO.self, from: data)
        return SyncChangesPage(
            generation: dto.generation ?? "",
            fromSeq: dto.fromSeq ?? afterSeq,
            throughSeq: dto.throughSeq ?? afterSeq,
            hasMore: dto.hasMore ?? false,
            resetRequired: dto.resetRequired ?? false,
            serverTime: dto.serverTime ?? 0,
            items: (dto.items ?? []).compactMap { $0.toDomain() }
        )
    }

    func pushMutations(
        uid: Int64,
        deviceId: String,
        clientTimeMs: Int64,
        mutations: [SyncMutationInput]
    ) async throws -> SyncMutationBatchResponse {
        let reqDTO = MutationsRequestDTO(
            deviceId: deviceId,
            clientTime: clientTimeMs,
            mutations: mutations.map { m in
                MutationItemDTO(
                    opId: m.opId,
                    collection: m.collection,
                    entityKey: m.entityKey,
                    deleted: m.deleted,
                    clientUpdatedAt: m.clientUpdatedAt,
                    baseRev: m.baseRev,
                    payload: m.deleted ? nil : SyncJSONValue.parse(m.payloadJSON)
                )
            }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let body = try encoder.encode(reqDTO)
        let (status, data, retryAfter) = try await perform(uid: uid, path: "v2/sync/mutations", method: "POST", body: body)
        guard (200..<300).contains(status) else {
            throw SyncHTTPFailure(statusCode: status, retryAfterSeconds: retryAfter)
        }
        let dto = try JSONDecoder().decode(MutationsResponseDTO.self, from: data)
        let parsedResults: [SyncMutationResult] = (dto.results ?? []).compactMap { r in
            let col = r.collection?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let key = r.entityKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            // Unknown status strings are omitted (retried with backoff by engine) instead of mapped to .invalid.
            guard !col.isEmpty, !key.isEmpty, let status = parseStatus(r.status) else { return nil }
            return SyncMutationResult(
                opId: r.opId ?? "",
                collection: col,
                entityKey: key,
                status: status,
                rev: r.rev ?? 0,
                seq: r.seq ?? 0,
                authoritativeItem: r.item?.toDomain()
            )
        }
        return SyncMutationBatchResponse(
            generation: dto.generation ?? "",
            throughSeq: dto.throughSeq ?? 0,
            serverTime: dto.serverTime ?? 0,
            results: parsedResults
        )
    }

    private func perform(
        uid: Int64,
        path: String,
        method: String,
        query: [URLQueryItem] = [],
        body: Data? = nil
    ) async throws -> (Int, Data, Int64?) {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("2", forHTTPHeaderField: "X-Pixshaft-Auth-Version")
        request.setValue("ios", forHTTPHeaderField: "X-Shaft-Flavor")
        if body != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        guard currentUidProvider() == uid else { throw CancellationError() }
        var token = try await tokenProvider(uid, nil)
        for attempt in 0...1 {
            try Task.checkCancellation()
            guard currentUidProvider() == uid else { throw CancellationError() }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await send(request)
            guard currentUidProvider() == uid else { throw CancellationError() }
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            if status == 401, attempt == 0 {
                token = try await tokenProvider(uid, token)
                continue
            }
            let retryAfter = http?.value(forHTTPHeaderField: "Retry-After").flatMap(Int64.init)
            return (status, data, retryAfter)
        }
        throw SyncHTTPFailure(statusCode: 401, message: "unauthorized")
    }

    private func parseStatus(_ raw: String?) -> SyncMutationStatus? {
        guard let normalized = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        return SyncMutationStatus(rawValue: normalized)
    }
}
