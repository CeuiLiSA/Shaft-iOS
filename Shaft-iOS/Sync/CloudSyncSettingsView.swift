import SwiftUI

/// Cross-Platform Cloud Sync V2 Settings screen (Android ↔ iOS, free & open, standard Bearer).
struct CloudSyncSettingsView: View {
    @State private var manager = CloudSyncManager.shared
    @State private var confirmSwitchOwner = false
    @State private var confirmLegacyImport = false
    @State private var notice: String? = nil
    @Environment(OnboardingStore.self) private var l10n

    private var isSyncing: Bool {
        if case .syncing = manager.syncState { return true }
        return false
    }

    private var mismatchInfo: (owner: Int64, current: Int64)? {
        if case .accountMismatch(let owner, let current, _) = manager.syncState {
            return (owner, current)
        }
        return nil
    }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(l10n.t(.cloudSyncHeroTitle))
                            .font(.headline)
                            .foregroundStyle(Theme.v3Text1)
                        Spacer()
                        Text(statusBadge)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.brand)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Theme.brand.opacity(0.12), in: Capsule())
                    }

                    Text(l10n.t(.cloudSyncHeroSubtitle))
                        .font(.subheadline)
                        .foregroundStyle(Theme.v3Text2)

                    Text(accountMetaLine)
                        .font(.caption)
                        .foregroundStyle(Theme.v3Text2)
                        .monospacedDigit()
                }
                .padding(.vertical, 4)

                Toggle(
                    l10n.t(.cloudSyncMasterToggle),
                    isOn: Binding(
                        get: { manager.enabled },
                        set: { next in
                            if next && manager.currentUid <= 0 {
                                notice = l10n.t(.cloudSyncLoginRequired)
                            } else {
                                manager.setEnabled(next)
                            }
                        }
                    )
                )

                Button {
                    manager.syncNow(forcePull: true)
                } label: {
                    HStack {
                        Text(l10n.t(.cloudSyncNow))
                        Spacer()
                        if isSyncing { ProgressView() }
                    }
                }
                .disabled(!manager.enabled || manager.enabledCollections.isEmpty || isSyncing || manager.currentUid <= 0 || mismatchInfo != nil)
            }

            if let mismatch = mismatchInfo {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(l10n.t(.cloudSyncMismatchDesc, String(mismatch.owner), String(mismatch.current)))
                            .font(.subheadline)
                            .foregroundStyle(Theme.v3Text1)
                        Button(l10n.t(.cloudSyncSwitchOwnerAction)) {
                            confirmSwitchOwner = true
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    .padding(.vertical, 4)
                }
            }

            Section(header: Text(l10n.t(.cloudSyncCollectionsSection))) {
                ForEach(SyncCollectionID.allCases) { col in
                    collectionRow(col)
                }
            }

            Section(
                header: Text(l10n.t(.cloudSyncLegacySection)),
                footer: Text(l10n.t(.cloudSyncPrivacyFooter))
            ) {
                Text(l10n.t(.cloudSyncLegacyHint))
                    .font(.caption)
                    .foregroundStyle(Theme.v3Text2)
                Button {
                    confirmLegacyImport = true
                } label: {
                    HStack {
                        Text(l10n.t(.cloudSyncImportLegacyAction))
                        Spacer()
                        if manager.importingLegacy { ProgressView() }
                    }
                }
                .disabled(manager.importingLegacy || manager.currentUid <= 0 || mismatchInfo != nil)
            }

            if let notice {
                Section {
                    Text(notice)
                        .font(.subheadline)
                        .foregroundStyle(Theme.v3Text2)
                }
            }
        }
        .tint(Theme.brand)
        .scrollContentBackground(.hidden)
        .background(Theme.v3Bg)
        .navigationTitle(l10n.t(.cloudSyncTitle))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await manager.refreshSnapshot(includeCounts: true)
        }
        .alert(l10n.t(.cloudSyncSwitchOwnerTitle), isPresented: $confirmSwitchOwner) {
            Button(l10n.t(.actionCancel), role: .cancel) {}
            Button(l10n.t(.stSure), role: .destructive) {
                manager.switchOwnerToCurrentAccount()
            }
        } message: {
            Text(l10n.t(.cloudSyncSwitchOwnerMessage, String(manager.currentUid)))
        }
        .alert(l10n.t(.cloudSyncImportLegacyTitle), isPresented: $confirmLegacyImport) {
            Button(l10n.t(.actionCancel), role: .cancel) {}
            Button(l10n.t(.stSure)) {
                Task {
                    let result = await manager.importFromLegacyMoonSync()
                    notice = formatImportResult(result)
                }
            }
        } message: {
            Text(l10n.t(.cloudSyncImportLegacyMessage))
        }
    }

    @ViewBuilder
    private func collectionRow(_ col: SyncCollectionID) -> some View {
        Toggle(
            isOn: Binding(
                get: { manager.enabledCollections.contains(col) },
                set: { manager.setCollectionEnabled(col, $0) }
            )
        ) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(collectionTitle(col))
                        .foregroundStyle(Theme.v3Text1)
                    if let count = manager.localCounts[col] {
                        Text(String(format: l10n.t(.cloudSyncLocalCount), count))
                            .font(.caption)
                            .foregroundStyle(Theme.v3Text2)
                            .monospacedDigit()
                    }
                }
                Text(collectionDesc(col))
                    .font(.caption)
                    .foregroundStyle(Theme.v3Text2)
            }
        }
        .disabled(!manager.enabled)
    }

    private var statusBadge: String {
        if manager.currentUid <= 0 { return l10n.t(.cloudSyncStatusLoggedOut) }
        if !manager.enabled { return l10n.t(.cloudSyncStatusOff) }
        switch manager.syncState {
        case .syncing(_, let phase, _):
            switch phase {
            case .checkingMeta: return l10n.t(.cloudSyncStatusChecking)
            case .pulling: return l10n.t(.cloudSyncStatusPulling)
            case .pushing: return l10n.t(.cloudSyncStatusPushing)
            }
        case .synced(_, _, let pending):
            return pending > 0 ? String(format: l10n.t(.cloudSyncStatusPending), pending) : l10n.t(.cloudSyncStatusSynced)
        case .disabled:
            return l10n.t(.cloudSyncStatusServerUnavailable)
        case .accountMismatch:
            return l10n.t(.cloudSyncStatusMismatch)
        case .error(_, let msg, _, _):
            return l10n.t(.cloudSyncStatusError, msg)
        case .idle:
            return manager.pendingCount > 0 ? String(format: l10n.t(.cloudSyncStatusPending), manager.pendingCount) : l10n.t(.cloudSyncStatusReady)
        }
    }

    private var accountMetaLine: String {
        guard manager.currentUid > 0 else { return l10n.t(.cloudSyncLoginRequired) }
        let uidLine = l10n.t(.cloudSyncAccountUID, String(manager.currentUid))
        let timeLine: String
        if manager.lastSyncAt > 0 {
            let formatted = Date(timeIntervalSince1970: Double(manager.lastSyncAt) / 1000.0)
                .formatted(date: .abbreviated, time: .shortened)
            timeLine = l10n.t(.cloudSyncLastTime, formatted)
        } else {
            timeLine = l10n.t(.cloudSyncNeverSynced)
        }
        if manager.pendingCount > 0 {
            return "\(uidLine) · \(timeLine) · \(String(format: l10n.t(.cloudSyncPendingShort), manager.pendingCount))"
        }
        return "\(uidLine) · \(timeLine)"
    }

    private func collectionTitle(_ col: SyncCollectionID) -> String {
        switch col {
        case .mutes: return l10n.t(.cloudSyncColMutes)
        case .pinned: return l10n.t(.cloudSyncColPinned)
        case .watchLater: return l10n.t(.cloudSyncColWatchLater)
        case .readingProgress: return l10n.t(.cloudSyncColReadingProgress)
        case .readingMarks: return l10n.t(.cloudSyncColReadingMarks)
        case .preferences: return l10n.t(.cloudSyncColPreferences)
        }
    }

    private func collectionDesc(_ col: SyncCollectionID) -> String {
        switch col {
        case .mutes: return l10n.t(.cloudSyncColMutesDesc)
        case .pinned: return l10n.t(.cloudSyncColPinnedDesc)
        case .watchLater: return l10n.t(.cloudSyncColWatchLaterDesc)
        case .readingProgress: return l10n.t(.cloudSyncColReadingProgressDesc)
        case .readingMarks: return l10n.t(.cloudSyncColReadingMarksDesc)
        case .preferences: return l10n.t(.cloudSyncColPreferencesDesc)
        }
    }

    private func formatImportResult(_ result: CloudSyncLegacyImportResult) -> String {
        switch result {
        case .imported(let mutes, let authors, let version):
            return String(format: l10n.t(.cloudSyncImportLegacySuccess), version, mutes, authors)
        case .notFound:
            return PlazaCopy(tag: l10n.activeTag).text("moon_sync_no_remote")
        case .notLoggedIn:
            return l10n.t(.cloudSyncLoginRequired)
        case .accountMismatch(let owner, let current):
            return l10n.t(.cloudSyncMismatchDesc, String(owner), String(current))
        case .failed(let msg):
            return l10n.t(.cloudSyncImportLegacyFailed, msg)
        }
    }
}
