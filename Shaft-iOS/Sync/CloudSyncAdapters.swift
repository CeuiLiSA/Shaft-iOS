import Foundation

// MARK: - Shared Helpers

private func encodeCanonicalPayload(_ obj: [String: SyncJSONValue]) -> String {
    SyncJSONValue.object(obj).canonicalJSONString() ?? "{}"
}

private func msFromSeconds(_ seconds: Double) -> Int64 {
    let raw = seconds * 1000.0
    guard raw.isFinite, raw > 0, raw < Double(Int64.max) else { return 0 }
    return Int64(raw.rounded())
}

private func secondsFromMs(_ ms: Int64) -> Double {
    guard ms > 0 else { return Date().timeIntervalSince1970 }
    return Double(ms) / 1000.0
}

// MARK: - 1. MutesSyncAdapter

@MainActor
final class MutesSyncAdapter: SyncCollectionAdapter {
    nonisolated let collection = SyncCollectionID.mutes.rawValue
    private static let pausedTagsKey = "sync_paused_mute_tags_v1"

    private let muteStore: MuteStore
    private let settingsStore: AppSettingsStore
    private let defaults: UserDefaults

    init(
        muteStore: MuteStore = .shared,
        settingsStore: AppSettingsStore = .shared,
        defaults: UserDefaults = .standard
    ) {
        self.muteStore = muteStore
        self.settingsStore = settingsStore
        self.defaults = defaults
    }

    nonisolated func supportsEntityKey(_ entityKey: String) -> Bool {
        entityKey.hasPrefix("tag:") ||
            entityKey.hasPrefix("user:") ||
            entityKey.hasPrefix("illust:") ||
            entityKey.hasPrefix("novel:") ||
            entityKey.hasPrefix("ai_exempt:")
    }

    nonisolated func diffCanonicalPayload(_ payloadJSON: String?) -> String? {
        guard let obj = SyncJSONValue.parse(payloadJSON)?.objectValue,
              let kind = obj["kind"]?.stringValue else {
            return SyncJSONValue.canonicalizeJSON(payloadJSON)
        }
        switch kind {
        case "tag":
            let name = obj["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let regex = obj["regex"]?.boolValue ?? false
            let effective = obj["effective"]?.boolValue ?? true
            return encodeCanonicalPayload([
                "kind": .string("tag"),
                "name": .string(name),
                "regex": .bool(regex),
                "effective": .bool(effective),
            ])
        case "user":
            guard let uid = obj["userId"]?.int64Value else { return SyncJSONValue.canonicalizeJSON(payloadJSON) }
            return encodeCanonicalPayload(["kind": .string("user"), "userId": .int(uid)])
        case "illust", "novel":
            guard let workId = obj["workId"]?.int64Value else { return SyncJSONValue.canonicalizeJSON(payloadJSON) }
            return encodeCanonicalPayload(["kind": .string(kind), "workId": .int(workId)])
        case "ai_exempt":
            guard let uid = obj["userId"]?.int64Value else { return SyncJSONValue.canonicalizeJSON(payloadJSON) }
            let enabled = obj["enabled"]?.boolValue ?? true
            return encodeCanonicalPayload(["kind": .string("ai_exempt"), "userId": .int(uid), "enabled": .bool(enabled)])
        default:
            return SyncJSONValue.canonicalizeJSON(payloadJSON)
        }
    }

    private func loadPausedTags() -> [String: String] {
        defaults.dictionary(forKey: Self.pausedTagsKey) as? [String: String] ?? [:]
    }

    private func savePausedTags(_ map: [String: String]) {
        if map.isEmpty {
            defaults.removeObject(forKey: Self.pausedTagsKey)
        } else {
            defaults.set(map, forKey: Self.pausedTagsKey)
        }
    }

    func readAllLocal() async -> [SyncRecord] {
        var out: [String: SyncRecord] = [:]
        var paused = loadPausedTags()
        var pausedDirty = false

        for rawTag in muteStore.mutedTags {
            let trimmed = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let norm = trimmed.lowercased()
            if paused.removeValue(forKey: norm) != nil {
                pausedDirty = true
            }
            let key = "tag:\(norm)"
            let payload: [String: SyncJSONValue] = [
                "kind": .string("tag"),
                "name": .string(trimmed),
                "regex": .bool(false),
                "effective": .bool(true),
            ]
            out[key] = SyncRecord(
                collection: collection,
                entityKey: key,
                deleted: false,
                payloadJSON: encodeCanonicalPayload(payload)
            )
        }

        if pausedDirty {
            savePausedTags(paused)
        }

        // Preserve Android paused mute tags (effective=false) so iOS honors them without emitting a delete tombstone.
        for (norm, originalName) in paused {
            let key = "tag:\(norm)"
            guard out[key] == nil else { continue }
            let trimmed = originalName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let payload: [String: SyncJSONValue] = [
                "kind": .string("tag"),
                "name": .string(trimmed),
                "regex": .bool(false),
                "effective": .bool(false),
            ]
            out[key] = SyncRecord(
                collection: collection,
                entityKey: key,
                deleted: false,
                payloadJSON: encodeCanonicalPayload(payload)
            )
        }

        for uid in muteStore.mutedUserIDs where uid > 0 {
            let key = "user:\(uid)"
            out[key] = SyncRecord(
                collection: collection,
                entityKey: key,
                deleted: false,
                payloadJSON: encodeCanonicalPayload([
                    "kind": .string("user"),
                    "userId": .int(uid),
                ])
            )
        }

        for id in muteStore.mutedIllustIDs where id > 0 {
            let key = "illust:\(id)"
            out[key] = SyncRecord(
                collection: collection,
                entityKey: key,
                deleted: false,
                payloadJSON: encodeCanonicalPayload([
                    "kind": .string("illust"),
                    "workId": .int(id),
                ])
            )
        }

        for id in muteStore.mutedNovelIDs where id > 0 {
            let key = "novel:\(id)"
            out[key] = SyncRecord(
                collection: collection,
                entityKey: key,
                deleted: false,
                payloadJSON: encodeCanonicalPayload([
                    "kind": .string("novel"),
                    "workId": .int(id),
                ])
            )
        }

        let disabledExempt = settingsStore.aiBlockExemptDisabledIds
        for uid in settingsStore.aiBlockExemptAuthorIds where uid > 0 {
            let key = "ai_exempt:\(uid)"
            out[key] = SyncRecord(
                collection: collection,
                entityKey: key,
                deleted: false,
                payloadJSON: encodeCanonicalPayload([
                    "kind": .string("ai_exempt"),
                    "userId": .int(uid),
                    "enabled": .bool(!disabledExempt.contains(uid)),
                ])
            )
        }

        return Array(out.values)
    }

    func applyRemote(_ records: [SyncRecord]) async {
        guard !records.isEmpty else { return }
        var nextExemptIds = settingsStore.aiBlockExemptAuthorIds
        var nextExemptDisabled = settingsStore.aiBlockExemptDisabledIds
        var exemptChanged = false
        var paused = loadPausedTags()
        var pausedDirty = false

        for record in records {
            let key = record.entityKey
            if record.deleted {
                if key.hasPrefix("tag:") {
                    let norm = String(key.dropFirst(4))
                    muteStore.removeSyncTag(normalizedLowercase: norm)
                    if paused.removeValue(forKey: norm) != nil { pausedDirty = true }
                } else if key.hasPrefix("user:"), let uid = Int64(key.dropFirst(5)) {
                    muteStore.setUserMuted(uid, false)
                } else if key.hasPrefix("illust:"), let id = Int64(key.dropFirst(7)) {
                    muteStore.setIllustMuted(id, false)
                } else if key.hasPrefix("novel:"), let id = Int64(key.dropFirst(6)) {
                    muteStore.setNovelMuted(id, false)
                } else if key.hasPrefix("ai_exempt:"), let uid = Int64(key.dropFirst(10)) {
                    let before = nextExemptIds.count
                    nextExemptIds.removeAll { $0 == uid }
                    let removedDisabled = nextExemptDisabled.remove(uid) != nil
                    if nextExemptIds.count != before || removedDisabled { exemptChanged = true }
                }
                continue
            }

            guard let obj = SyncJSONValue.parse(record.payloadJSON)?.objectValue,
                  let kind = obj["kind"]?.stringValue else { continue }
            switch kind {
            case "tag":
                // iOS MuteStore doesn't support regex tags yet; ignore them without erasing Android's data.
                if obj["regex"]?.boolValue == true { continue }
                let name = obj["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !name.isEmpty else { continue }
                let norm = name.lowercased()
                if obj["effective"]?.boolValue == false {
                    muteStore.removeSyncTag(normalizedLowercase: norm)
                    if paused[norm] != name {
                        paused[norm] = name
                        pausedDirty = true
                    }
                } else {
                    muteStore.applySyncTag(name)
                    if paused.removeValue(forKey: norm) != nil { pausedDirty = true }
                }
            case "user":
                let uid = obj["userId"]?.int64Value ?? Int64(key.dropFirst(5))
                if let uid, uid > 0 { muteStore.setUserMuted(uid, true) }
            case "illust":
                let id = obj["workId"]?.int64Value ?? Int64(key.dropFirst(7))
                if let id, id > 0 { muteStore.setIllustMuted(id, true) }
            case "novel":
                let id = obj["workId"]?.int64Value ?? Int64(key.dropFirst(6))
                if let id, id > 0 { muteStore.setNovelMuted(id, true) }
            case "ai_exempt":
                let uid = obj["userId"]?.int64Value ?? Int64(key.dropFirst(10))
                guard let uid, uid > 0 else { continue }
                if !nextExemptIds.contains(uid) { nextExemptIds.append(uid) }
                if obj["enabled"]?.boolValue == false {
                    nextExemptDisabled.insert(uid)
                } else {
                    nextExemptDisabled.remove(uid)
                }
                exemptChanged = true
            default:
                break
            }
        }

        if pausedDirty {
            savePausedTags(paused)
        }
        if exemptChanged {
            settingsStore.aiBlockExemptAuthorIds = AIExemptAuthors.normalized(nextExemptIds)
            settingsStore.aiBlockExemptDisabledIds = nextExemptDisabled.intersection(settingsStore.aiBlockExemptAuthorIds)
        }
    }

    func reconcileReset(activeRemote: [SyncRecord], preservedOutboxKeys: Set<String>) async {
        let remoteKeys = Set(activeRemote.map(\.entityKey))
        let deletes = (await readAllLocal())
            .filter { !remoteKeys.contains($0.entityKey) && !preservedOutboxKeys.contains($0.entityKey) }
            .map { SyncRecord(collection: collection, entityKey: $0.entityKey, deleted: true) }
        let upserts = activeRemote.filter { !preservedOutboxKeys.contains($0.entityKey) }
        await applyRemote(deletes + upserts)
    }
}

// MARK: - 2. PinnedSyncAdapter

@MainActor
final class PinnedSyncAdapter: SyncCollectionAdapter {
    nonisolated let collection = SyncCollectionID.pinned.rawValue

    private let authorsStore: PinnedAuthorsStore
    private let tagsStore: PinnedTagsStore

    init(authorsStore: PinnedAuthorsStore = .shared, tagsStore: PinnedTagsStore = .shared) {
        self.authorsStore = authorsStore
        self.tagsStore = tagsStore
    }

    nonisolated func supportsEntityKey(_ entityKey: String) -> Bool {
        entityKey.hasPrefix("user:") || entityKey.hasPrefix("tag:0:")
    }

    nonisolated func diffCanonicalPayload(_ payloadJSON: String?) -> String? {
        guard let obj = SyncJSONValue.parse(payloadJSON)?.objectValue,
              let kind = obj["kind"]?.stringValue else {
            return SyncJSONValue.canonicalizeJSON(payloadJSON)
        }
        switch kind {
        case "user":
            guard let uid = obj["userId"]?.int64Value else { return SyncJSONValue.canonicalizeJSON(payloadJSON) }
            return encodeCanonicalPayload(["kind": .string("user"), "userId": .int(uid)])
        case "tag":
            let keyword = obj["keyword"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let searchType = obj["searchType"]?.int64Value ?? 0
            return encodeCanonicalPayload([
                "kind": .string("tag"),
                "keyword": .string(keyword),
                "searchType": .int(searchType),
            ])
        default:
            return SyncJSONValue.canonicalizeJSON(payloadJSON)
        }
    }

    func readAllLocal() async -> [SyncRecord] {
        var out: [String: SyncRecord] = [:]

        for pinned in authorsStore.authors where pinned.id > 0 {
            let key = "user:\(pinned.id)"
            let pinnedMs = msFromSeconds(pinned.pinnedAt.timeIntervalSince1970)
            var payload: [String: SyncJSONValue] = [
                "kind": .string("user"),
                "userId": .int(pinned.id),
            ]
            if let name = pinned.user.name, !name.isEmpty { payload["name"] = .string(name) }
            if let account = pinned.user.account, !account.isEmpty { payload["account"] = .string(account) }
            if let avatar = pinned.user.profileImageUrls?.medium ?? pinned.user.profileImageUrls?.large ?? pinned.user.profileImageUrls?.px170x170,
               !avatar.isEmpty {
                payload["avatarUrl"] = .string(avatar)
            }
            if pinnedMs > 0 { payload["pinnedAt"] = .int(pinnedMs) }
            out[key] = SyncRecord(
                collection: collection,
                entityKey: key,
                deleted: false,
                updatedAt: pinnedMs,
                payloadJSON: encodeCanonicalPayload(payload)
            )
        }

        for tag in tagsStore.tags {
            let trimmed = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let norm = PinnedTagsStore.canonicalTagKey(trimmed)
            let key = "tag:0:\(norm)"
            let pinnedMs = msFromSeconds(tag.pinnedAt.timeIntervalSince1970)
            var payload: [String: SyncJSONValue] = [
                "kind": .string("tag"),
                "keyword": .string(trimmed),
                "searchType": .int(0),
            ]
            if pinnedMs > 0 { payload["pinnedAt"] = .int(pinnedMs) }
            out[key] = SyncRecord(
                collection: collection,
                entityKey: key,
                deleted: false,
                updatedAt: pinnedMs,
                payloadJSON: encodeCanonicalPayload(payload)
            )
        }

        return Array(out.values)
    }

    func applyRemote(_ records: [SyncRecord]) async {
        guard !records.isEmpty else { return }
        for record in records {
            let key = record.entityKey
            if record.deleted {
                if key.hasPrefix("user:"), let uid = Int64(key.dropFirst(5)) {
                    authorsStore.remove(uid)
                } else if key.hasPrefix("tag:0:") {
                    tagsStore.removeSyncPin(canonicalKey: String(key.dropFirst(6)))
                }
                continue
            }

            guard let obj = SyncJSONValue.parse(record.payloadJSON)?.objectValue,
                  let kind = obj["kind"]?.stringValue else { continue }
            switch kind {
            case "user":
                let uid = obj["userId"]?.int64Value ?? Int64(key.dropFirst(5))
                guard let uid, uid > 0 else { continue }
                let avatarUrl = obj["avatarUrl"]?.stringValue
                let avatarImages = avatarUrl.flatMap { $0.isEmpty ? nil : ImageUrls(url: nil, large: nil, medium: $0, original: nil, small: nil, squareMedium: $0, px170x170: $0, px50x50: nil) }
                let user = PixivUser(
                    id: uid,
                    name: obj["name"]?.stringValue,
                    account: obj["account"]?.stringValue,
                    profileImageUrls: avatarImages,
                    isFollowed: nil
                )
                let pinnedMs = obj["pinnedAt"]?.int64Value ?? record.updatedAt
                authorsStore.applySyncAuthor(PinnedAuthor(user: user, pinnedAt: Date(timeIntervalSince1970: secondsFromMs(pinnedMs))))
            case "tag":
                let searchType = obj["searchType"]?.intValue ?? 0
                guard searchType == 0 else { continue }
                let keyword = obj["keyword"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !keyword.isEmpty else { continue }
                let pinnedMs = obj["pinnedAt"]?.int64Value ?? record.updatedAt
                tagsStore.applySyncPin(keyword: keyword, pinnedAt: Date(timeIntervalSince1970: secondsFromMs(pinnedMs)))
            default:
                break
            }
        }
    }

    func reconcileReset(activeRemote: [SyncRecord], preservedOutboxKeys: Set<String>) async {
        let remoteKeys = Set(activeRemote.map(\.entityKey))
        let deletes = (await readAllLocal())
            .filter { !remoteKeys.contains($0.entityKey) && !preservedOutboxKeys.contains($0.entityKey) }
            .map { SyncRecord(collection: collection, entityKey: $0.entityKey, deleted: true) }
        let upserts = activeRemote.filter { !preservedOutboxKeys.contains($0.entityKey) }
        await applyRemote(deletes + upserts)
    }
}

// MARK: - 3. WatchLaterSyncAdapter

@MainActor
final class WatchLaterSyncAdapter: SyncCollectionAdapter {
    nonisolated let collection = SyncCollectionID.watchLater.rawValue

    private let store: WatchLaterStore

    init(store: WatchLaterStore = .shared) {
        self.store = store
    }

    nonisolated func diffCanonicalPayload(_ payloadJSON: String?) -> String? {
        guard let obj = SyncJSONValue.parse(payloadJSON)?.objectValue,
              let kind = obj["kind"]?.stringValue,
              (kind == "illust" || kind == "novel"),
              let workId = obj["workId"]?.int64Value else {
            return SyncJSONValue.canonicalizeJSON(payloadJSON)
        }
        return encodeCanonicalPayload(["kind": .string(kind), "workId": .int(workId)])
    }

    func readAllLocal() async -> [SyncRecord] {
        var out: [String: SyncRecord] = [:]

        for illust in store.items where illust.id > 0 {
            let key = "illust:\(illust.id)"
            var payload: [String: SyncJSONValue] = [
                "kind": .string("illust"),
                "workId": .int(illust.id),
            ]
            if let title = illust.title, !title.isEmpty { payload["title"] = .string(title) }
            if let uid = illust.user?.id, uid > 0 { payload["authorId"] = .int(uid) }
            if let name = illust.user?.name, !name.isEmpty { payload["authorName"] = .string(name) }
            if let avatar = illust.user?.profileImageUrls?.medium ?? illust.user?.profileImageUrls?.px170x170,
               !avatar.isEmpty {
                payload["authorAvatarUrl"] = .string(avatar)
            }
            if let thumb = illust.imageUrls?.squareMedium ?? illust.imageUrls?.medium, !thumb.isEmpty {
                payload["thumbUrl"] = .string(thumb)
            }
            if let pageCount = illust.pageCount, pageCount > 0 { payload["pageCount"] = .int(Int64(pageCount)) }
            if let width = illust.width, width > 0 { payload["width"] = .int(Int64(width)) }
            if let height = illust.height, height > 0 { payload["height"] = .int(Int64(height)) }
            if let xr = illust.xRestrict { payload["xRestrict"] = .int(Int64(xr)) }
            if let ai = illust.illustAIType { payload["aiType"] = .int(Int64(ai)) }
            out[key] = SyncRecord(
                collection: collection,
                entityKey: key,
                deleted: false,
                payloadJSON: encodeCanonicalPayload(payload)
            )
        }

        for novel in store.novelItems where novel.id > 0 {
            let key = "novel:\(novel.id)"
            var payload: [String: SyncJSONValue] = [
                "kind": .string("novel"),
                "workId": .int(novel.id),
            ]
            if let title = novel.title, !title.isEmpty { payload["title"] = .string(title) }
            if let caption = novel.caption, !caption.isEmpty { payload["caption"] = .string(String(caption.prefix(240))) }
            if let uid = novel.user?.id, uid > 0 { payload["authorId"] = .int(uid) }
            if let name = novel.user?.name, !name.isEmpty { payload["authorName"] = .string(name) }
            if let thumb = novel.imageUrls?.squareMedium ?? novel.imageUrls?.medium, !thumb.isEmpty {
                payload["thumbUrl"] = .string(thumb)
            }
            if let textLength = novel.textLength, textLength > 0 { payload["textLength"] = .int(Int64(textLength)) }
            if let xr = novel.xRestrict { payload["xRestrict"] = .int(Int64(xr)) }
            if let ai = novel.novelAIType { payload["aiType"] = .int(Int64(ai)) }
            out[key] = SyncRecord(
                collection: collection,
                entityKey: key,
                deleted: false,
                payloadJSON: encodeCanonicalPayload(payload)
            )
        }

        return Array(out.values)
    }

    func applyRemote(_ records: [SyncRecord]) async {
        guard !records.isEmpty else { return }
        for record in records {
            let key = record.entityKey
            if record.deleted {
                if key.hasPrefix("illust:"), let id = Int64(key.dropFirst(7)) {
                    store.remove(id)
                } else if key.hasPrefix("novel:"), let id = Int64(key.dropFirst(6)) {
                    store.removeNovel(id)
                }
                continue
            }

            guard let obj = SyncJSONValue.parse(record.payloadJSON)?.objectValue,
                  let kind = obj["kind"]?.stringValue else { continue }
            switch kind {
            case "illust":
                let id = obj["workId"]?.int64Value ?? Int64(key.dropFirst(7))
                guard let id, id > 0 else { continue }
                let thumb = obj["thumbUrl"]?.stringValue
                let images = thumb.flatMap { $0.isEmpty ? nil : ImageUrls(url: nil, large: $0, medium: $0, original: nil, small: nil, squareMedium: $0, px170x170: nil, px50x50: nil) }
                let authorAvatar = obj["authorAvatarUrl"]?.stringValue
                let avatarImgs = authorAvatar.flatMap { $0.isEmpty ? nil : ImageUrls(url: nil, large: nil, medium: $0, original: nil, small: nil, squareMedium: nil, px170x170: $0, px50x50: nil) }
                let user = obj["authorId"]?.int64Value.flatMap { uid -> PixivUser? in
                    guard uid > 0 else { return nil }
                    return PixivUser(id: uid, name: obj["authorName"]?.stringValue, account: nil, profileImageUrls: avatarImgs, isFollowed: nil)
                }
                let thin = Illust(
                    id: id,
                    title: obj["title"]?.stringValue,
                    caption: nil,
                    type: "illust",
                    imageUrls: images,
                    user: user,
                    tags: nil,
                    pageCount: obj["pageCount"]?.intValue ?? 1,
                    width: obj["width"]?.intValue,
                    height: obj["height"]?.intValue,
                    totalBookmarks: nil,
                    totalView: nil,
                    isBookmarked: nil,
                    createDate: nil,
                    metaSinglePage: nil,
                    metaPages: nil,
                    series: nil,
                    xRestrict: obj["xRestrict"]?.intValue ?? 0,
                    illustAIType: obj["aiType"]?.intValue ?? 1
                )
                store.applySyncIllust(thin)
            case "novel":
                let id = obj["workId"]?.int64Value ?? Int64(key.dropFirst(6))
                guard let id, id > 0 else { continue }
                let thumb = obj["thumbUrl"]?.stringValue
                let images = thumb.flatMap { $0.isEmpty ? nil : ImageUrls(url: nil, large: $0, medium: $0, original: nil, small: nil, squareMedium: $0, px170x170: nil, px50x50: nil) }
                let user = obj["authorId"]?.int64Value.flatMap { uid -> PixivUser? in
                    guard uid > 0 else { return nil }
                    return PixivUser(id: uid, name: obj["authorName"]?.stringValue, account: nil, profileImageUrls: nil, isFollowed: nil)
                }
                let thin = Novel(
                    id: id,
                    title: obj["title"]?.stringValue,
                    caption: obj["caption"]?.stringValue,
                    imageUrls: images,
                    user: user,
                    tags: nil,
                    pageCount: nil,
                    textLength: obj["textLength"]?.intValue,
                    isBookmarked: nil,
                    totalBookmarks: nil,
                    totalView: nil,
                    createDate: nil,
                    series: nil,
                    xRestrict: obj["xRestrict"]?.intValue ?? 0,
                    novelAIType: obj["aiType"]?.intValue ?? 1
                )
                store.applySyncNovel(thin)
            default:
                break
            }
        }
    }

    func reconcileReset(activeRemote: [SyncRecord], preservedOutboxKeys: Set<String>) async {
        let remoteKeys = Set(activeRemote.map(\.entityKey))
        let deletes = (await readAllLocal())
            .filter { !remoteKeys.contains($0.entityKey) && !preservedOutboxKeys.contains($0.entityKey) }
            .map { SyncRecord(collection: collection, entityKey: $0.entityKey, deleted: true) }
        let upserts = activeRemote.filter { !preservedOutboxKeys.contains($0.entityKey) }
        await applyRemote(deletes + upserts)
    }
}

// MARK: - 4. ReadingProgressSyncAdapter

@MainActor
final class ReadingProgressSyncAdapter: SyncCollectionAdapter {
    nonisolated let collection = SyncCollectionID.readingProgress.rawValue

    private let novelProgressStore: ReaderProgressStore
    private let comicLocalStore: ComicReaderLocalStore

    init(
        novelProgressStore: ReaderProgressStore = .shared,
        comicLocalStore: ComicReaderLocalStore = .shared
    ) {
        self.novelProgressStore = novelProgressStore
        self.comicLocalStore = comicLocalStore
    }

    nonisolated func diffCanonicalPayload(_ payloadJSON: String?) -> String? {
        guard let obj = SyncJSONValue.parse(payloadJSON)?.objectValue,
              let kind = obj["kind"]?.stringValue else {
            return SyncJSONValue.canonicalizeJSON(payloadJSON)
        }
        switch kind {
        case "novel":
            guard let novelId = obj["novelId"]?.int64Value else { return SyncJSONValue.canonicalizeJSON(payloadJSON) }
            let charIndex = max(0, obj["charIndex"]?.int64Value ?? 0)
            let rawScroll = obj["scrollPercent"]?.int64Value ?? -1
            let scrollPercent: Int64 = rawScroll >= 0 ? min(max(rawScroll, 0), 100) : -1
            let completed = obj["completed"]?.boolValue ?? false
            return encodeCanonicalPayload([
                "kind": .string("novel"),
                "novelId": .int(novelId),
                "charIndex": .int(charIndex),
                "scrollPercent": .int(scrollPercent),
                "completed": .bool(completed),
            ])
        case "comic":
            guard let illustId = obj["illustId"]?.int64Value else { return SyncJSONValue.canonicalizeJSON(payloadJSON) }
            let pageIndex = max(0, obj["pageIndex"]?.int64Value ?? 0)
            let totalPages = max(0, obj["totalPages"]?.int64Value ?? 0)
            let completed = obj["completed"]?.boolValue ?? false
            return encodeCanonicalPayload([
                "kind": .string("comic"),
                "illustId": .int(illustId),
                "pageIndex": .int(pageIndex),
                "totalPages": .int(totalPages),
                "completed": .bool(completed),
            ])
        default:
            return SyncJSONValue.canonicalizeJSON(payloadJSON)
        }
    }

    func readAllLocal() async -> [SyncRecord] {
        var out: [String: SyncRecord] = [:]

        let novels = await novelProgressStore.allRecords()
        for (novelId, progress) in novels where novelId > 0 {
            let key = "novel:\(novelId)"
            let lastRead = progress.lastReadTime ?? 0
            let completed = progress.completed ?? false
            let scrollPct = progress.scrollPercent ?? -1
            let payload: [String: SyncJSONValue] = [
                "kind": .string("novel"),
                "novelId": .int(novelId),
                "charIndex": .int(Int64(max(0, progress.charIndex))),
                "scrollPercent": .int(Int64(scrollPct)),
                "lastReadTime": .int(lastRead),
                "completed": .bool(completed),
            ]
            out[key] = SyncRecord(
                collection: collection,
                entityKey: key,
                deleted: false,
                updatedAt: lastRead,
                payloadJSON: encodeCanonicalPayload(payload)
            )
        }

        let comicPages = ComicReaderProgressStore.allEntries()
        let comicStats = comicLocalStore.stats
        let allComicIds = Set(comicPages.keys).union(comicStats.keys)
        for illustId in allComicIds where illustId > 0 {
            let pageEntry = comicPages[illustId]
            let stat = comicStats[illustId]
            let pageMs = msFromSeconds(pageEntry?.lastReadTimeSec ?? 0)
            let statMs = msFromSeconds(stat?.lastReadTime ?? 0)
            let useStat = statMs > pageMs
            let pageIndex = useStat ? (stat?.lastPageIndex ?? 0) : (pageEntry?.pageIndex ?? stat?.lastPageIndex ?? 0)
            let totalPages = max(pageEntry?.totalPages ?? 0, stat?.totalPageCount ?? 0)
            let lastRead = max(pageMs, statMs)
            let completed = stat?.completed ?? false
            let key = "comic:\(illustId)"
            let payload: [String: SyncJSONValue] = [
                "kind": .string("comic"),
                "illustId": .int(illustId),
                "pageIndex": .int(Int64(max(0, pageIndex))),
                "totalPages": .int(Int64(max(0, totalPages))),
                "lastReadTime": .int(lastRead),
                "completed": .bool(completed),
            ]
            out[key] = SyncRecord(
                collection: collection,
                entityKey: key,
                deleted: false,
                updatedAt: lastRead,
                payloadJSON: encodeCanonicalPayload(payload)
            )
        }

        return Array(out.values)
    }

    func applyRemote(_ records: [SyncRecord]) async {
        guard !records.isEmpty else { return }
        for record in records {
            let key = record.entityKey
            if record.deleted {
                if key.hasPrefix("novel:"), let id = Int64(key.dropFirst(6)) {
                    novelProgressStore.clear(novelId: id)
                } else if key.hasPrefix("comic:"), let id = Int64(key.dropFirst(6)) {
                    ComicReaderProgressStore.clear(illustId: id)
                    comicLocalStore.clearSyncStats(illustId: id)
                }
                continue
            }

            guard let obj = SyncJSONValue.parse(record.payloadJSON)?.objectValue,
                  let kind = obj["kind"]?.stringValue else { continue }
            switch kind {
            case "novel":
                let novelId = obj["novelId"]?.int64Value ?? Int64(key.dropFirst(6))
                guard let novelId, novelId > 0 else { continue }
                let charIndex = obj["charIndex"]?.intValue ?? 0
                let rawScroll = obj["scrollPercent"]?.intValue ?? -1
                let scrollPercent: Int? = rawScroll >= 0 ? min(max(rawScroll, 0), 100) : nil
                let lastReadTime = obj["lastReadTime"]?.int64Value ?? record.updatedAt
                let completed = obj["completed"]?.boolValue ?? false
                await novelProgressStore.applyRemoteProgress(
                    novelId: novelId,
                    charIndex: charIndex,
                    scrollPercent: scrollPercent,
                    lastReadTime: lastReadTime,
                    completed: completed
                )
            case "comic":
                let illustId = obj["illustId"]?.int64Value ?? Int64(key.dropFirst(6))
                guard let illustId, illustId > 0 else { continue }
                let pageIndex = obj["pageIndex"]?.intValue ?? 0
                let totalPages = obj["totalPages"]?.intValue ?? 0
                let lastReadMs = obj["lastReadTime"]?.int64Value ?? record.updatedAt
                let lastReadSec = secondsFromMs(lastReadMs)
                let completed = obj["completed"]?.boolValue ?? false
                ComicReaderProgressStore.applyRemotePage(
                    illustId: illustId,
                    pageIndex: pageIndex,
                    totalPages: totalPages,
                    lastReadTimeSec: lastReadSec
                )
                comicLocalStore.applySyncStats(
                    illustId: illustId,
                    pageIndex: pageIndex,
                    totalPages: totalPages,
                    lastReadTimeSec: lastReadSec,
                    completed: completed
                )
            default:
                break
            }
        }
    }

    func reconcileReset(activeRemote: [SyncRecord], preservedOutboxKeys: Set<String>) async {
        let upserts = activeRemote.filter { !preservedOutboxKeys.contains($0.entityKey) }
        await applyRemote(upserts)
    }
}

// MARK: - 5. ReadingMarksSyncAdapter

@MainActor
final class ReadingMarksSyncAdapter: SyncCollectionAdapter {
    nonisolated let collection = SyncCollectionID.readingMarks.rawValue

    private let novelLocalStore: NovelReaderLocalStore
    private let comicLocalStore: ComicReaderLocalStore

    init(
        novelLocalStore: NovelReaderLocalStore = .shared,
        comicLocalStore: ComicReaderLocalStore = .shared
    ) {
        self.novelLocalStore = novelLocalStore
        self.comicLocalStore = comicLocalStore
    }

    nonisolated func diffCanonicalPayload(_ payloadJSON: String?) -> String? {
        guard let obj = SyncJSONValue.parse(payloadJSON)?.objectValue,
              let kind = obj["kind"]?.stringValue else {
            return SyncJSONValue.canonicalizeJSON(payloadJSON)
        }
        switch kind {
        case "novel_bookmark":
            guard let novelId = obj["novelId"]?.int64Value,
                  let charIndex = obj["charIndex"]?.int64Value else {
                return SyncJSONValue.canonicalizeJSON(payloadJSON)
            }
            return encodeCanonicalPayload([
                "kind": .string("novel_bookmark"),
                "novelId": .int(novelId),
                "charIndex": .int(charIndex),
                "preview": .string(obj["preview"]?.stringValue ?? ""),
            ])
        case "novel_highlight":
            guard let novelId = obj["novelId"]?.int64Value,
                  let charStart = obj["charStart"]?.int64Value,
                  let charEnd = obj["charEnd"]?.int64Value else {
                return SyncJSONValue.canonicalizeJSON(payloadJSON)
            }
            let signedColor = Int64(Int32(truncatingIfNeeded: obj["color"]?.int64Value ?? 0))
            return encodeCanonicalPayload([
                "kind": .string("novel_highlight"),
                "novelId": .int(novelId),
                "charStart": .int(charStart),
                "charEnd": .int(charEnd),
                "color": .int(signedColor),
            ])
        case "novel_note":
            guard let novelId = obj["novelId"]?.int64Value,
                  let charStart = obj["charStart"]?.int64Value,
                  let charEnd = obj["charEnd"]?.int64Value else {
                return SyncJSONValue.canonicalizeJSON(payloadJSON)
            }
            let signedColor = Int64(Int32(truncatingIfNeeded: obj["color"]?.int64Value ?? 0))
            return encodeCanonicalPayload([
                "kind": .string("novel_note"),
                "novelId": .int(novelId),
                "charStart": .int(charStart),
                "charEnd": .int(charEnd),
                "note": .string(obj["note"]?.stringValue ?? ""),
                "color": .int(signedColor),
            ])
        case "comic_bookmark":
            guard let illustId = obj["illustId"]?.int64Value,
                  let pageIndex = obj["pageIndex"]?.int64Value else {
                return SyncJSONValue.canonicalizeJSON(payloadJSON)
            }
            return encodeCanonicalPayload([
                "kind": .string("comic_bookmark"),
                "illustId": .int(illustId),
                "pageIndex": .int(pageIndex),
                "note": .string(obj["note"]?.stringValue ?? ""),
            ])
        default:
            return SyncJSONValue.canonicalizeJSON(payloadJSON)
        }
    }

    func readAllLocal() async -> [SyncRecord] {
        var out: [String: SyncRecord] = [:]

        for bm in novelLocalStore.bookmarks where bm.novelId > 0 {
            let key = "novel_bm:\(bm.novelId):\(bm.charIndex)"
            let createdMs = msFromSeconds(bm.createdTime)
            let payload: [String: SyncJSONValue] = [
                "kind": .string("novel_bookmark"),
                "novelId": .int(bm.novelId),
                "charIndex": .int(Int64(bm.charIndex)),
                "preview": .string(bm.preview),
                "createdTime": .int(createdMs),
            ]
            out[key] = SyncRecord(
                collection: collection,
                entityKey: key,
                deleted: false,
                updatedAt: createdMs,
                payloadJSON: encodeCanonicalPayload(payload)
            )
        }

        for ann in novelLocalStore.annotations where ann.novelId > 0 {
            let isHighlight = ann.kind == NovelAnnotation.kindHighlight
            let createdMs = msFromSeconds(ann.effectiveCreatedTime)
            let updatedMs = msFromSeconds(ann.updatedTime)
            let signedColor = Int64(Int32(bitPattern: ann.colorARGB))
            let key = isHighlight
                ? "novel_hl:\(ann.novelId):\(ann.charStart):\(ann.charEnd)"
                : "novel_note:\(ann.novelId):\(ann.charStart):\(ann.charEnd):\(createdMs)"
            var payload: [String: SyncJSONValue] = [
                "kind": .string(isHighlight ? "novel_highlight" : "novel_note"),
                "novelId": .int(ann.novelId),
                "charStart": .int(Int64(ann.charStart)),
                "charEnd": .int(Int64(ann.charEnd)),
                "excerpt": .string(ann.excerpt),
                "color": .int(signedColor),
                "createdTime": .int(createdMs),
                "updatedTime": .int(updatedMs),
            ]
            if !isHighlight, !ann.note.isEmpty {
                payload["note"] = .string(ann.note)
            }
            out[key] = SyncRecord(
                collection: collection,
                entityKey: key,
                deleted: false,
                updatedAt: max(createdMs, updatedMs),
                payloadJSON: encodeCanonicalPayload(payload)
            )
        }

        for cbm in comicLocalStore.bookmarks where cbm.illustId > 0 {
            let key = "comic_bm:\(cbm.illustId):\(cbm.pageIndex)"
            let createdMs = msFromSeconds(cbm.createdTime)
            var payload: [String: SyncJSONValue] = [
                "kind": .string("comic_bookmark"),
                "illustId": .int(cbm.illustId),
                "pageIndex": .int(Int64(cbm.pageIndex)),
                "createdTime": .int(createdMs),
            ]
            if cbm.totalPages > 0 { payload["totalPages"] = .int(Int64(cbm.totalPages)) }
            if !cbm.previewUrl.isEmpty { payload["previewUrl"] = .string(cbm.previewUrl) }
            if !cbm.note.isEmpty { payload["note"] = .string(cbm.note) }
            out[key] = SyncRecord(
                collection: collection,
                entityKey: key,
                deleted: false,
                updatedAt: createdMs,
                payloadJSON: encodeCanonicalPayload(payload)
            )
        }

        return Array(out.values)
    }

    func applyRemote(_ records: [SyncRecord]) async {
        guard !records.isEmpty else { return }
        for record in records {
            let key = record.entityKey
            if record.deleted {
                deleteByKey(key)
                continue
            }

            guard let obj = SyncJSONValue.parse(record.payloadJSON)?.objectValue,
                  let kind = obj["kind"]?.stringValue else { continue }
            switch kind {
            case "novel_bookmark":
                guard let novelId = obj["novelId"]?.int64Value, novelId > 0,
                      let charIndex = obj["charIndex"]?.intValue else { continue }
                let createdMs = obj["createdTime"]?.int64Value ?? record.updatedAt
                novelLocalStore.applySyncBookmark(
                    novelId: novelId,
                    charIndex: charIndex,
                    preview: obj["preview"]?.stringValue ?? "",
                    createdTime: secondsFromMs(createdMs)
                )
            case "novel_highlight":
                guard let novelId = obj["novelId"]?.int64Value, novelId > 0,
                      let start = obj["charStart"]?.intValue,
                      let end = obj["charEnd"]?.intValue, end >= start else { continue }
                let rawColor = obj["color"]?.int64Value ?? 0
                let argb = UInt32(bitPattern: Int32(truncatingIfNeeded: rawColor))
                let createdMs = obj["createdTime"]?.int64Value ?? record.updatedAt
                let updatedMs = obj["updatedTime"]?.int64Value ?? record.updatedAt
                novelLocalStore.applySyncHighlight(
                    novelId: novelId,
                    charStart: start,
                    charEnd: end,
                    excerpt: obj["excerpt"]?.stringValue ?? "",
                    colorARGB: argb,
                    createdTime: secondsFromMs(createdMs),
                    updatedTime: secondsFromMs(updatedMs)
                )
            case "novel_note":
                guard let novelId = obj["novelId"]?.int64Value, novelId > 0,
                      let start = obj["charStart"]?.intValue,
                      let end = obj["charEnd"]?.intValue, end >= start,
                      let createdMs = obj["createdTime"]?.int64Value else { continue }
                let rawColor = obj["color"]?.int64Value ?? 0
                let argb = UInt32(bitPattern: Int32(truncatingIfNeeded: rawColor))
                let updatedMs = obj["updatedTime"]?.int64Value ?? record.updatedAt
                novelLocalStore.applySyncNote(
                    novelId: novelId,
                    charStart: start,
                    charEnd: end,
                    excerpt: obj["excerpt"]?.stringValue ?? "",
                    note: obj["note"]?.stringValue ?? "",
                    colorARGB: argb,
                    createdTimeMs: createdMs,
                    updatedTime: secondsFromMs(updatedMs)
                )
            case "comic_bookmark":
                guard let illustId = obj["illustId"]?.int64Value, illustId > 0,
                      let pageIndex = obj["pageIndex"]?.intValue, pageIndex >= 0 else { continue }
                let createdMs = obj["createdTime"]?.int64Value ?? record.updatedAt
                comicLocalStore.applySyncBookmark(
                    illustId: illustId,
                    pageIndex: pageIndex,
                    totalPages: obj["totalPages"]?.intValue ?? 0,
                    previewUrl: obj["previewUrl"]?.stringValue ?? "",
                    note: obj["note"]?.stringValue ?? "",
                    createdTime: secondsFromMs(createdMs)
                )
            default:
                break
            }
        }
    }

    func reconcileReset(activeRemote: [SyncRecord], preservedOutboxKeys: Set<String>) async {
        let remoteKeys = Set(activeRemote.map(\.entityKey))
        let deletes = (await readAllLocal())
            .filter { !remoteKeys.contains($0.entityKey) && !preservedOutboxKeys.contains($0.entityKey) }
            .map { SyncRecord(collection: collection, entityKey: $0.entityKey, deleted: true) }
        let upserts = activeRemote.filter { !preservedOutboxKeys.contains($0.entityKey) }
        await applyRemote(deletes + upserts)
    }

    private func deleteByKey(_ key: String) {
        let parts = key.split(separator: ":")
        switch parts.first {
        case "novel_bm":
            guard parts.count == 3, let nid = Int64(parts[1]), let ch = Int(parts[2]) else { return }
            novelLocalStore.deleteSyncBookmark(novelId: nid, charIndex: ch)
        case "novel_hl":
            guard parts.count == 4, let nid = Int64(parts[1]), let s = Int(parts[2]), let e = Int(parts[3]) else { return }
            novelLocalStore.deleteSyncHighlight(novelId: nid, charStart: s, charEnd: e)
        case "novel_note":
            guard parts.count == 5, let nid = Int64(parts[1]), let s = Int(parts[2]), let e = Int(parts[3]), let c = Int64(parts[4]) else { return }
            novelLocalStore.deleteSyncNote(novelId: nid, charStart: s, charEnd: e, createdTimeMs: c)
        case "comic_bm":
            guard parts.count == 3, let iid = Int64(parts[1]), let p = Int(parts[2]) else { return }
            comicLocalStore.deleteSyncBookmark(illustId: iid, pageIndex: p)
        default:
            break
        }
    }
}

// MARK: - 6. PreferencesSyncAdapter

@MainActor
final class PreferencesSyncAdapter: SyncCollectionAdapter {
    nonisolated let collection = SyncCollectionID.preferences.rawValue

    static let keyR18Default = "filter.r18_default"
    static let keyAIExclude = "filter.ai_exclude"
    static let keyNovelMinLength = "filter.novel_min_length"
    static let keyNovelMaxLength = "filter.novel_max_length"
    static let keyNovelMaxTagLength = "filter.novel_max_tag_length"
    static let keyTranslateTargetLang = "translate.target_lang"
    static let keyDisplayLineCount = "display.line_count"
    static let keyDisplayShowLikeButton = "display.show_like_button"

    static let supportedKeys: Set<String> = [
        keyR18Default,
        keyAIExclude,
        keyNovelMinLength,
        keyNovelMaxLength,
        keyNovelMaxTagLength,
        keyTranslateTargetLang,
        keyDisplayLineCount,
        keyDisplayShowLikeButton,
    ]

    private let settingsStore: AppSettingsStore
    private let muteStore: MuteStore

    init(settingsStore: AppSettingsStore = .shared, muteStore: MuteStore = .shared) {
        self.settingsStore = settingsStore
        self.muteStore = muteStore
    }

    nonisolated func supportsEntityKey(_ entityKey: String) -> Bool {
        Self.supportedKeys.contains(entityKey)
    }

    func readAllLocal() async -> [SyncRecord] {
        [
            boolRecord(Self.keyR18Default, muteStore.defaultHideR18),
            boolRecord(Self.keyAIExclude, settingsStore.deleteAIIllust),
            intRecord(Self.keyNovelMinLength, settingsStore.novelFilterMinTextLength),
            intRecord(Self.keyNovelMaxLength, settingsStore.novelFilterMaxTextLength),
            intRecord(Self.keyNovelMaxTagLength, settingsStore.novelFilterMaxTagNameLength),
            stringRecord(Self.keyTranslateTargetLang, settingsStore.translateTargetLanguage),
            intRecord(Self.keyDisplayLineCount, muteStore.waterfallColumns),
            boolRecord(Self.keyDisplayShowLikeButton, settingsStore.showIllustCardBookmarkButton),
        ]
    }

    func applyRemote(_ records: [SyncRecord]) async {
        guard !records.isEmpty else { return }
        for record in records where !record.deleted {
            guard let obj = SyncJSONValue.parse(record.payloadJSON)?.objectValue else { continue }
            switch record.entityKey {
            case Self.keyR18Default:
                if let b = obj["boolValue"]?.boolValue, muteStore.defaultHideR18 != b {
                    muteStore.setHideR18(b)
                }
            case Self.keyAIExclude:
                if let b = obj["boolValue"]?.boolValue, settingsStore.deleteAIIllust != b {
                    settingsStore.deleteAIIllust = b
                }
            case Self.keyNovelMinLength:
                if let v = obj["intValue"]?.intValue {
                    let safe = max(0, v)
                    if settingsStore.novelFilterMinTextLength != safe {
                        settingsStore.novelFilterMinTextLength = safe
                    }
                }
            case Self.keyNovelMaxLength:
                if let v = obj["intValue"]?.intValue {
                    let safe = max(0, v)
                    if settingsStore.novelFilterMaxTextLength != safe {
                        settingsStore.novelFilterMaxTextLength = safe
                    }
                }
            case Self.keyNovelMaxTagLength:
                if let v = obj["intValue"]?.intValue {
                    let safe = max(0, v)
                    if settingsStore.novelFilterMaxTagNameLength != safe {
                        settingsStore.novelFilterMaxTagNameLength = safe
                    }
                }
            case Self.keyTranslateTargetLang:
                if let s = obj["stringValue"]?.stringValue {
                    let norm = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    if settingsStore.translateTargetLanguage != norm {
                        settingsStore.translateTargetLanguage = norm
                    }
                }
            case Self.keyDisplayLineCount:
                if let v = obj["intValue"]?.intValue {
                    let clamped = min(max(v, 1), 4)
                    if muteStore.waterfallColumns != clamped {
                        muteStore.setWaterfallColumns(clamped)
                    }
                }
            case Self.keyDisplayShowLikeButton:
                if let b = obj["boolValue"]?.boolValue, settingsStore.showIllustCardBookmarkButton != b {
                    settingsStore.showIllustCardBookmarkButton = b
                }
            default:
                break
            }
        }
    }

    func reconcileReset(activeRemote: [SyncRecord], preservedOutboxKeys: Set<String>) async {
        let upserts = activeRemote.filter { !preservedOutboxKeys.contains($0.entityKey) }
        await applyRemote(upserts)
    }

    private func boolRecord(_ key: String, _ value: Bool) -> SyncRecord {
        SyncRecord(
            collection: collection,
            entityKey: key,
            deleted: false,
            payloadJSON: encodeCanonicalPayload(["type": .string("bool"), "boolValue": .bool(value)])
        )
    }

    private func intRecord(_ key: String, _ value: Int) -> SyncRecord {
        SyncRecord(
            collection: collection,
            entityKey: key,
            deleted: false,
            payloadJSON: encodeCanonicalPayload(["type": .string("int"), "intValue": .int(Int64(value))])
        )
    }

    private func stringRecord(_ key: String, _ value: String) -> SyncRecord {
        SyncRecord(
            collection: collection,
            entityKey: key,
            deleted: false,
            payloadJSON: encodeCanonicalPayload(["type": .string("string"), "stringValue": .string(value)])
        )
    }
}
