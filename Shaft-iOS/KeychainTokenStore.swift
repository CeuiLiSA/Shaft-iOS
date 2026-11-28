import Foundation
import Security

final class KeychainTokenStore: @unchecked Sendable {
    static let shared = KeychainTokenStore()

    private struct Accounts: Codable {
        var activeID: Int64?
        var tokens: [PixivOAuthResponse] = []

        var active: PixivOAuthResponse? {
            tokens.first { $0.user?.id == activeID }
        }

        mutating func update(_ token: PixivOAuthResponse) {
            if let index = tokens.firstIndex(where: { $0.user?.id == token.user?.id }) {
                tokens[index] = token
            } else {
                tokens.append(token)
            }
        }
    }

    private let lock = NSLock()
    private let service: String
    private let account = "accounts-v1"
    private let legacy = "default"

    init(service: String = "com.shaft.ShaftiOS.pixiv-token") {
        self.service = service
    }

    func load() -> PixivOAuthResponse? {
        lock.withLock { (try? readAccounts())?.active }
    }

    func savedUsers() -> [PixivOAuthUser] {
        lock.withLock { (try? readAccounts().tokens.compactMap(\.user)) ?? [] }
    }

    func save(_ response: PixivOAuthResponse) throws {
        guard let uid = response.user?.id, uid > 0, !response.refreshToken.isEmpty,
              !response.accessToken.isEmpty else { throw StoreError.invalidAccount }
        try lock.withLock {
            var accounts = try readAccounts()
            accounts.update(response)
            accounts.activeID = uid
            try writeAccounts(accounts)
        }
    }

    func select(_ uid: Int64) throws -> PixivOAuthResponse {
        try lock.withLock {
            var accounts = try readAccounts()
            guard let token = accounts.tokens.first(where: { $0.user?.id == uid }) else {
                throw StoreError.invalidAccount
            }
            accounts.activeID = uid
            try writeAccounts(accounts)
            return token
        }
    }

    func remove(_ uid: Int64) throws -> PixivOAuthResponse? {
        try lock.withLock {
            var accounts = try readAccounts()
            accounts.tokens.removeAll { $0.user?.id == uid }
            if accounts.activeID == uid { accounts.activeID = nil }
            try writeAccounts(accounts)
            return accounts.active
        }
    }

    /// Compare and replace under the same lock as account selection. A refresh
    /// can update its own saved account even if the user switched away mid-flight.
    func replace(_ old: PixivOAuthResponse, with replacement: PixivOAuthResponse) throws -> Bool {
        guard let uid = old.user?.id, replacement.user?.id == uid else { return false }
        return try lock.withLock {
            var accounts = try readAccounts()
            guard accounts.tokens.contains(where: {
                $0.user?.id == uid && $0.refreshToken == old.refreshToken && $0.accessToken == old.accessToken
            }) else { return false }
            accounts.update(replacement)
            try writeAccounts(accounts)
            return accounts.activeID == uid
        }
    }

    func transferAccounts(activeUID: Int64) throws -> [PixivOAuthResponse] {
        try lock.withLock {
            let accounts = try readAccounts()
            guard accounts.activeID == activeUID else { throw StoreError.invalidAccount }
            return accounts.tokens
        }
    }

    func merge(_ incoming: [PixivOAuthResponse], activeUID: Int64) throws {
        try lock.withLock {
            var accounts = try readAccounts()
            guard accounts.activeID == activeUID else { throw StoreError.invalidAccount }
            let localIDs = Set(accounts.tokens.compactMap { $0.user?.id })
            for token in incoming where token.user.map({ !localIDs.contains($0.id) }) == true {
                accounts.update(token)
            }
            if accounts.tokens.count != localIDs.count { try writeAccounts(accounts) }
        }
    }

    private func readAccounts() throws -> Accounts {
        if let data = try read(account) { return try JSONDecoder().decode(Accounts.self, from: data) }
        guard let data = try read(legacy) else { return Accounts() }
        let session = try JSONDecoder().decode(PixivOAuthResponse.self, from: data)
        guard let uid = session.user?.id, uid > 0 else { return Accounts() }
        return Accounts(activeID: uid, tokens: [session])
    }

    private func writeAccounts(_ accounts: Accounts) throws {
        let data = try JSONEncoder().encode(accounts)
        let query = keychainQuery(account)
        let values = [kSecValueData: data]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData] = data
            item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        if status == errSecSuccess {
            SecItemDelete(keychainQuery(legacy) as CFDictionary)
            #if targetEnvironment(simulator)
            try? FileManager.default.removeItem(at: fallbackURL(for: account))
            try? FileManager.default.removeItem(at: fallbackURL(for: legacy))
            #endif
            return
        }
        #if targetEnvironment(simulator)
        if status == errSecMissingEntitlement || status == errSecNotAvailable {
            var url = fallbackURL(for: account)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
            try? FileManager.default.removeItem(at: fallbackURL(for: legacy))
            return
        }
        #endif
        throw StoreError.osStatus(status)
    }

    private func read(_ name: String) throws -> Data? {
        var query = keychainQuery(name)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess: return item as? Data
        case errSecItemNotFound, errSecMissingEntitlement, errSecNotAvailable:
            #if targetEnvironment(simulator)
            do { return try Data(contentsOf: fallbackURL(for: name)) }
            catch CocoaError.fileReadNoSuchFile {}
            #endif
            if status == errSecItemNotFound { return nil }
            #if targetEnvironment(simulator)
            return nil
            #else
            throw StoreError.osStatus(status)
            #endif
        default: throw StoreError.osStatus(status)
        }
    }

    private func keychainQuery(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name]
    }

    #if targetEnvironment(simulator)
    private func fallbackURL(for name: String) -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let file = name == legacy ? "pixiv-token.json" : "pixiv-accounts.json"
        return dir.appendingPathComponent(service == "com.shaft.ShaftiOS.pixiv-token" ? file : "\(service)-\(file)")
    }
    #endif

    enum StoreError: LocalizedError {
        case osStatus(OSStatus), invalidAccount
        var errorDescription: String? {
            switch self {
            case .osStatus(let status): return SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error"
            case .invalidAccount: return "Invalid Pixiv session"
            }
        }
    }
}
