import Foundation

/// LAN-only sections are kept out of ShaftBackup so ordinary file and WebDAV
/// exports cannot include Pixiv sessions.
struct DeviceTransferBackup: Codable, Sendable {
    private static let androidThemes = ["DEFAULT_MODE", "LIGHT_MODE", "DARK_MODE"]

    struct AccountRow: Codable, Sendable {
        let userID: Int64
        let userGson: String
        let loginTime: Int64?
    }

    struct Record: Codable, Sendable {
        let id: Int64
        let json: String
        let entityType: Int
        let recordType: Int
        let updatedTime: Int64
    }

    struct Records: Codable, Sendable {
        let records: [Record]
        let synonyms: String?
    }

    var backup: ShaftBackup
    var userEntityList: [AccountRow]
    var transferRecords: Records

    private enum CodingKeys: String, CodingKey { case userEntityList, transferRecords }

    init(backup: ShaftBackup, userEntityList: [AccountRow], transferRecords: Records) {
        self.backup = backup
        self.userEntityList = userEntityList
        self.transferRecords = transferRecords
    }

    init(from decoder: Decoder) throws {
        backup = try ShaftBackup(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        userEntityList = try container.decodeIfPresent([AccountRow].self, forKey: .userEntityList) ?? []
        transferRecords = try container.decode(Records.self, forKey: .transferRecords)
        guard backup.settings != nil, (backup.shaftIOS?.version ?? 1) <= 1 else { throw ShaftBackupError.invalid }
    }

    func encode(to encoder: Encoder) throws {
        try backup.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(userEntityList, forKey: .userEntityList)
        try container.encode(transferRecords, forKey: .transferRecords)
    }

    static func snapshot(uid: Int64) async throws -> Self {
        let encoder = ShaftBackupCodec.encoder()
        let accounts = try KeychainTokenStore.shared.transferAccounts(activeUID: uid)
        let rows = try accounts.compactMap { token -> AccountRow? in
            guard let id = token.user?.id, id != uid else { return nil }
            return AccountRow(userID: id, userGson: String(decoding: try encoder.encode(PortablePixivAccount(token)), as: UTF8.self),
                              loginTime: ShaftBackupBridge.milliseconds(token.issuedAt))
        }
        let (backup, userHistory, works, novels) = try await MainActor.run {
            var backup = try ShaftBackupBridge.snapshot(includeHistory: true)
            let theme = AppSettingsStore.shared.themeType
            if androidThemes.indices.contains(theme) {
                backup.settings?["themeType"] = .string(androidThemes[theme])
            }
            return (backup, HistoryStore.shared.entries.filter { $0.kind == .user },
                    WatchLaterStore.shared.items, WatchLaterStore.shared.novelItems)
        }
        let history = backup.illustHistoryEntityList ?? []
        var records = history.compactMap { row -> Record? in
            guard let json = row.illustJson else { return nil }
            let novel = row.type == 1
            return Record(id: row.illustID, json: json, entityType: novel ? 3 : 1,
                          recordType: novel ? 2 : 1, updatedTime: row.time ?? 0)
        }
        for entry in userHistory {
            let user: [String: BackupValue] = [
                "id": .integer(entry.id), "name": .string(entry.title),
                "account": .string(String(entry.subtitle.drop(while: { $0 == "@" }))),
                "profile_image_urls": .object(["medium": .string(entry.imageURL ?? "")])
            ]
            records.append(Record(id: entry.id, json: String(decoding: try encoder.encode(user), as: UTF8.self),
                                  entityType: 2, recordType: 3, updatedTime: ShaftBackupBridge.milliseconds(entry.viewedAt)))
        }
        // iOS Watch Later stores an ordered list without per-row dates. Use
        // ascending placeholder times so Android keeps newer copies it already has.
        records += try works.enumerated().map { index, work in
            try Task.checkCancellation()
            return Record(id: work.id, json: String(decoding: try encoder.encode(work), as: UTF8.self),
                          entityType: 1, recordType: 7, updatedTime: Int64(works.count - index))
        }
        records += try novels.enumerated().map { index, novel in
            try Task.checkCancellation()
            return Record(id: novel.id, json: String(decoding: try encoder.encode(novel), as: UTF8.self),
                          entityType: 3, recordType: 8, updatedTime: Int64(novels.count - index))
        }
        return Self(backup: backup, userEntityList: rows, transferRecords: Records(records: records, synonyms: nil))
    }

    func compressed() throws -> Data {
        try ShaftBackupCodec.compressed(ShaftBackupCodec.encoder().encode(self))
    }

    struct Prepared: Sendable {
        let backup: ShaftBackupBridge.Prepared
        let accounts: [PixivOAuthResponse]
        let watchLater: [Illust]
        let watchLaterNovels: [Novel]

        @MainActor func apply(uid: Int64) async throws {
            try Task.checkCancellation()
            try KeychainTokenStore.shared.merge(accounts, activeUID: uid)
            ShaftBackupBridge.apply(backup)
            WatchLaterStore.shared.merge(illusts: watchLater, novels: watchLaterNovels)
            await HistoryStore.shared.waitForPersistence()
            await WatchLaterStore.shared.waitForPersistence()
        }
    }

    static func prepare(_ payload: Data, uid: Int64) throws -> Prepared {
        let decoder = JSONDecoder()
        let decoded = try decoder.decode(Self.self, from: ShaftBackupCodec.decompressed(payload))
        var backup = try ShaftBackupBridge.prepare(decoded.backup)
        // Android's migration leaves the recipient's cloud sync choice in place.
        backup.nativeSettings.removeValue(forKey: "st_cloudHistorySync")
        if backup.nativeSettings["st_themeType"] == nil, let theme = decoded.backup.settings?["themeType"]?.text,
           let index = androidThemes.firstIndex(of: theme.isEmpty ? "DEFAULT_MODE" : theme) {
            backup.nativeSettings["st_themeType"] = .integer(Int64(index))
        }
        let accounts = decoded.userEntityList.compactMap { row -> PixivOAuthResponse? in
            guard row.userID > 0, row.userID != uid,
                  let portable = try? decoder.decode(PortablePixivAccount.self, from: Data(row.userGson.utf8)) else { return nil }
            return try? portable.session(expectedUID: row.userID)
        }
        var works: [Illust] = []
        var novels: [Novel] = []
        for record in decoded.transferRecords.records.sorted(by: { $0.updatedTime > $1.updatedTime }) {
            try Task.checkCancellation()
            guard record.id > 0 else { continue }
            let json = Data(record.json.utf8)
            let viewedAt = Date(timeIntervalSince1970: Double(record.updatedTime) / 1000)
            switch record.recordType {
            case 1:
                if let work = try? decoder.decode(Illust.self, from: json), work.id == record.id {
                    backup.history.append(.init(kind: .illust, id: work.id, title: work.title ?? "",
                                                subtitle: work.user?.name ?? "", imageURL: work.imageUrls?.squareMedium ?? work.imageUrls?.medium,
                                                viewedAt: viewedAt, sourceJSON: record.json))
                }
            case 2:
                if let novel = try? decoder.decode(Novel.self, from: json), novel.id == record.id {
                    backup.history.append(.init(kind: .novel, id: novel.id, title: novel.title ?? "",
                                                subtitle: novel.user?.name ?? "", imageURL: novel.imageUrls?.medium ?? novel.imageUrls?.squareMedium,
                                                viewedAt: viewedAt, sourceJSON: record.json))
                }
            case 3:
                if let user = try? decoder.decode(PixivUser.self, from: json), user.id == record.id {
                    backup.history.append(.init(kind: .user, id: user.id, title: user.name ?? "",
                                                subtitle: user.account.map { "@" + $0 } ?? "",
                                                imageURL: user.profileImageUrls?.medium, viewedAt: viewedAt, sourceJSON: record.json))
                }
            case 4: backup.mutedIllusts.insert(record.id)
            case 5: backup.mutedNovels.insert(record.id)
            case 6: backup.mutedUsers.insert(record.id)
            case 7:
                if let work = try? decoder.decode(Illust.self, from: json), work.id == record.id { works.append(work) }
            case 8:
                if let novel = try? decoder.decode(Novel.self, from: json), novel.id == record.id { novels.append(novel) }
            default: continue
            }
        }
        return Prepared(backup: backup, accounts: accounts, watchLater: works, watchLaterNovels: novels)
    }
}
