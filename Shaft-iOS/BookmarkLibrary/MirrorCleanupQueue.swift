import Foundation
import Observation

@MainActor
@Observable
final class MirrorCleanupQueue {
    static let shared = MirrorCleanupQueue()
    static let gapSeconds = 5

    enum State: Equatable {
        case idle
        case running
        case cooling
        case suspended
        case finished(failed: Int)
    }

    private struct Batch: Codable {
        let shelf: BookmarkShelf
        let ids: [Int64]
        var cursor = 0
        var failed = 0
        var nextAttempt = Date.distantPast
    }

    private(set) var state: State = .idle
    private(set) var remaining = 0
    private(set) var shelf: BookmarkShelf?
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var accountID: Int64?
    @ObservationIgnored private var batch: Batch?
    @ObservationIgnored private var nextMutation = Date.distantPast

    func useAccount(_ uid: Int64?) {
        guard accountID != uid else { return }
        accountID = uid
        batch = uid.flatMap(load)
        shelf = batch?.shelf
        remaining = batch.map { $0.ids.count - $0.cursor } ?? 0
        state = remaining > 0 ? .running : .idle
        startIfNeeded()
    }

    @discardableResult
    func enqueue(shelf: BookmarkShelf, ids: [Int64]) -> Bool {
        guard accountID == shelf.ownerUid, BookmarkMirrorService.loggedInUid() == shelf.ownerUid,
              remaining == 0 else { return false }
        var seen = Set<Int64>()
        let ids = ids.filter { $0 > 0 && seen.insert($0).inserted }
        guard !ids.isEmpty else { return false }
        save(Batch(shelf: shelf, ids: ids))
        state = .running
        startIfNeeded()
        return true
    }

    func clearOutcome() {
        if case .finished = state { state = .idle }
    }

    private func startIfNeeded() {
        guard worker == nil, let uid = accountID, remaining > 0 else { return }
        worker = Task {
            await run(uid: uid)
            worker = nil
            startIfNeeded()
        }
    }

    private func run(uid: Int64) async {
        let api = PixivAPI.make(tokenProvider: CleanupTokenProvider(uid: uid))
        while accountID == uid, var current = batch, current.cursor < current.ids.count {
            guard BookmarkMirrorService.loggedInUid() == uid, NetworkState.shared.isOnline else {
                state = .suspended
                try? await Task.sleep(for: .seconds(5))
                continue
            }
            let delay = max(nextMutation, current.nextAttempt).timeIntervalSinceNow
            if delay > 0 {
                try? await Task.sleep(for: .seconds(min(delay, 5)))
                continue
            }
            state = .running
            let id = current.ids[current.cursor]
            do {
                let availableToClean = try await BookmarkMirrorDatabase.shared.isUnavailable(in: current.shelf, id: id)
                guard accountID == uid else { break }
                if availableToClean {
                    nextMutation = .now.addingTimeInterval(Double(Self.gapSeconds))
                    current.nextAttempt = nextMutation
                    save(current)
                    let removed = try await InteractionStore.shared.removeUnavailable(id: id, from: current.shelf, api: api)
                    if !removed { continue }
                }
            } catch {
                let delay: Double
                switch error {
                case PixivAPI.APIError.http(429, _):
                    delay = 60
                    if accountID == uid { state = .cooling }
                case PixivAPI.APIError.noToken,
                     PixivAPI.APIError.http(401, _),
                     is URLError,
                     is BookmarkMirrorDatabase.DatabaseError:
                    delay = 15
                    if accountID == uid { state = .suspended }
                case PixivAPI.APIError.http(let code, _) where code == 408 || (500...599).contains(code):
                    delay = 15
                    if accountID == uid { state = .suspended }
                default:
                    delay = 0
                    current.failed += 1
                }
                if delay > 0 {
                    current.nextAttempt = .now.addingTimeInterval(delay)
                    save(current)
                    continue
                }
            }
            current.cursor += 1
            save(current)
        }
    }

    private func key(_ uid: Int64) -> String { "mirror_cleanup_\(uid)" }

    private func load(_ uid: Int64) -> Batch? {
        guard let data = UserDefaults.standard.data(forKey: key(uid)),
              let stored = try? JSONDecoder().decode(Batch.self, from: data),
              stored.shelf.ownerUid == uid, stored.cursor >= 0, stored.cursor < stored.ids.count else { return nil }
        return stored
    }

    private func save(_ current: Batch) {
        let uid = current.shelf.ownerUid
        let remaining = current.ids.count - current.cursor
        if remaining > 0, let data = try? JSONEncoder().encode(current) {
            UserDefaults.standard.set(data, forKey: key(uid))
        } else {
            UserDefaults.standard.removeObject(forKey: key(uid))
        }
        guard accountID == uid else { return }
        shelf = current.shelf
        self.remaining = remaining
        batch = remaining > 0 ? current : nil
        if remaining == 0 { state = .finished(failed: current.failed) }
    }
}

private struct CleanupTokenProvider: PixivTokenProvider {
    let uid: Int64

    func currentAccessToken() async -> String? {
        guard let account = KeychainTokenStore.shared.load(), account.user?.id == uid else { return nil }
        return account.accessToken
    }

    func refreshAccessToken() async -> String? {
        guard await currentAccessToken() != nil,
              let refreshed = await AuthTokenProvider.shared.refreshAccessToken(),
              refreshed == (await currentAccessToken()) else { return nil }
        return refreshed
    }
}
