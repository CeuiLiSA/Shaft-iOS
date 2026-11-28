import Foundation

actor AuthTokenProvider: PixivTokenProvider {
    static let shared = AuthTokenProvider()

    private let store: KeychainTokenStore
    private let oauth = PixivOAuthClient(config: .pixivAndroid)
    private var refreshes: [Int64: Task<String?, Never>] = [:]

    init(store: KeychainTokenStore = .shared) {
        self.store = store
    }

    nonisolated func currentSession() -> PixivOAuthResponse? { store.load() }

    func currentAccessToken() async -> String? { currentSession()?.accessToken }

    func refreshAccessToken() async -> String? {
        guard let current = store.load() else { return nil }
        return await refreshAccessToken(rejected: current.accessToken, uid: current.user?.id)
    }

    func refreshAccessToken(rejected: String, uid: Int64?) async -> String? {
        guard !Task.isCancelled, let uid, let current = store.load(), current.user?.id == uid else { return nil }
        if current.accessToken != rejected { return current.accessToken }

        let task: Task<String?, Never>
        if let existing = refreshes[uid] {
            task = existing
        } else {
            task = Task { [oauth, store] in
                defer { refreshes[uid] = nil }
                let result = await oauth.refreshToken(current.refreshToken)
                guard case .success(let response, _) = result else { return nil }
                var user = response.user ?? current.user
                if user?.isPremium == nil { user?.isPremium = current.user?.isPremium }
                if user?.xRestrict == nil { user?.xRestrict = current.user?.xRestrict }
                if user?.mailAddress == nil { user?.mailAddress = current.user?.mailAddress }
                let updated = PixivOAuthResponse(
                    accessToken: response.accessToken, refreshToken: response.refreshToken,
                    expiresIn: response.expiresIn, tokenType: response.tokenType, scope: response.scope,
                    user: user, issuedAt: response.issuedAt
                )
                guard (try? store.replace(current, with: updated)) == true else { return nil }
                return updated.accessToken
            }
            refreshes[uid] = task
        }
        guard let value = try? await CancellableTaskWaiter<String?>().value(of: task),
              let latest = store.load(), latest.user?.id == uid,
              latest.accessToken == value else { return nil }
        return value
    }
}
