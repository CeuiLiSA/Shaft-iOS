import SwiftUI

struct MoonSettingsRevision: Codable, Sendable, Equatable {
    let uid: Int64
    let version: Int
    let updatedAt: Int64

    func isNewer(than previous: Self?) -> Bool {
        guard let previous else { return version > 0 }
        guard uid == previous.uid else { return false }
        if updatedAt > 0, previous.updatedAt > 0, updatedAt != previous.updatedAt {
            return updatedAt > previous.updatedAt
        }
        return version > previous.version
    }
}

private struct MoonSettingsEnvelope: Decodable {
    let uid: Int64
    let version: Int
    let updatedAt: Int64
    let payload: ShaftBackup

    var revision: MoonSettingsRevision { .init(uid: uid, version: version, updatedAt: updatedAt) }
}

actor MoonSettingsService {
    static let shared = MoonSettingsService()
    private var busy = false

    func upload(owner: Int64) async throws -> MoonSettingsRevision {
        guard !busy else { throw URLError(.resourceUnavailable) }
        busy = true
        defer { busy = false }
        try plazaCheckAccount(owner)
        var backup = try await ShaftBackupBridge.snapshot(includeHistory: false)
        backup.deviceLocalSettings = nil
        backup.searchEntityList = nil
        let reply: MoonSettingsRevision = try await ArtlistAPI().request("v1/settings/\(owner)", uid: owner,
            method: "PUT", body: ShaftBackupCodec.encode(backup), appendMutationUID: false)
        guard reply.uid == owner, reply.version > 0, reply.updatedAt > 0 else { throw ShaftBackupError.invalid }
        try plazaCheckAccount(owner)
        setRevision(reply)
        return reply
    }

    func prepare(owner: Int64) async throws -> (MoonSettingsRevision, ShaftBackupBridge.Prepared)? {
        let remote: MoonSettingsEnvelope
        do {
            remote = try await ArtlistAPI().request("v1/settings/\(owner)", uid: owner)
        } catch let error as ArtlistFailure where error.message == .artlistNotFound {
            return nil
        }
        try plazaCheckAccount(owner)
        guard remote.uid == owner, remote.version > 0, remote.updatedAt > 0, remote.payload.hasPayload else {
            throw ShaftBackupError.invalid
        }
        return (remote.revision, try ShaftBackupBridge.prepare(remote.payload))
    }

    @discardableResult
    func apply(_ payload: ShaftBackupBridge.Prepared, revision: MoonSettingsRevision) async throws -> Bool {
        guard !busy else { throw URLError(.resourceUnavailable) }
        busy = true
        defer { busy = false }
        guard revision.isNewer(than: current(owner: revision.uid)) else { return false }
        try await MainActor.run {
            try plazaCheckAccount(revision.uid)
            try Task.checkCancellation()
            ShaftBackupBridge.apply(payload)
        }
        try plazaCheckAccount(revision.uid)
        setRevision(revision)
        return true
    }

    func current(owner: Int64) -> MoonSettingsRevision? {
        UserDefaults.standard.data(forKey: "moon.revision.\(owner)")
            .flatMap { try? JSONDecoder().decode(MoonSettingsRevision.self, from: $0) }
    }

    private func setRevision(_ revision: MoonSettingsRevision) {
        UserDefaults.standard.set(try? JSONEncoder().encode(revision), forKey: "moon.revision.\(revision.uid)")
    }
}

struct MoonSettingsView: View {
    enum Mode { case upload, download }
    let mode: Mode
    @State private var pending: (MoonSettingsRevision, ShaftBackupBridge.Prepared)?
    @State private var busy = false
    @State private var notice: String?
    @State private var confirm = false
    @Environment(OnboardingStore.self) private var l10n
    private var copy: PlazaCopy { .init(tag: l10n.activeTag) }
    private var owner: Int64 { plazaCurrentUID() }
    private var title: String {
        copy.text(mode == .upload ? "moon_upload_title" : "moon_manual_sync_title")
    }

    var body: some View {
        Form {
            if owner > 0 {
                Section {
                    Button(title) {
                        if mode == .upload { confirm = true } else { requestBackup() }
                    }.disabled(busy)
                    if busy { ProgressView() }
                } footer: {
                    if mode == .upload { Text(l10n.t(.webdavIntroBody)) }
                }
            } else {
                Text(copy.text("moon_login_required"))
            }
            if let notice { Text(notice) }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .alert(title, isPresented: $confirm) {
            Button(l10n.t(.actionCancel), role: .cancel) {}
            Button(l10n.t(.stSure)) {
                let owner = owner
                run {
                    let revision = try await MoonSettingsService.shared.upload(owner: owner)
                    notice = copy.format("moon_upload_success", String(revision.version))
                }
            }
        } message: {
            Text(l10n.t(.webdavIntroBody))
        }
        .alert(copy.text("moon_sync_title"), isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { item in
            Button(l10n.t(.actionCancel), role: .cancel) {}
            Button(copy.text("moon_sync_apply_action")) {
                run {
                    if try await MoonSettingsService.shared.apply(item.1, revision: item.0) {
                        notice = l10n.t(.webdavRestoreSuccessMessage)
                    } else {
                        notice = copy.format("moon_sync_already_latest", String(item.0.version))
                    }
                }
            }
        } message: { item in
            Text("v\(item.0.version) · \(Date(timeIntervalSince1970: Double(item.0.updatedAt) / 1000).formatted())")
        }
    }

    private func requestBackup() {
        let owner = owner
        run {
            if let item = try await MoonSettingsService.shared.prepare(owner: owner) {
                let previous = await MoonSettingsService.shared.current(owner: owner)
                if item.0.isNewer(than: previous) { pending = item }
                else { notice = copy.format("moon_sync_already_latest", String(previous?.version ?? item.0.version)) }
            } else {
                notice = copy.text("moon_sync_no_remote")
            }
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        notice = nil
        Task {
            defer { busy = false }
            do { try await operation() }
            catch {
                if !isCancellation(error) {
                    notice = copy.format(mode == .upload ? "moon_upload_failed_other" : "moon_sync_fetch_error", copy.text("network_error"))
                }
            }
        }
    }
}
