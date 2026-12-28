import SwiftUI

// MARK: - Artist Hub Instant Search Sheet (1:1 ArtistHubSearchDialog.kt)

struct ArtistHubSearchSheet: View {
    let r18: Int
    let onSelectTag: (String) -> Void

    @State private var input = ""
    @State private var activeQuery = ""
    @State private var acceptRequestOnly = false
    @State private var excludeAI = false
    @State private var feed = ArtistHubFeedModel()
    @State private var debounceTask: Task<Void, Never>?
    @State private var searchPath = NavigationPath()
    @FocusState private var searchFocused: Bool

    @Environment(AuthViewModel.self) private var auth
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.dismiss) private var dismiss

    private var copy: VaultCopy { .init(tag: l10n.activeTag) }
    private var uid: Int64 { RankEntitlements.shared.owner }

    var body: some View {
        NavigationStack(path: $searchPath) {
            VStack(spacing: 0) {
                searchHeader
                quickTogglesRow
                Divider()
                ScrollView {
                    if activeQuery.isEmpty {
                        emptyPrompt
                    } else {
                        ArtistHubFeedList(
                            source: .search(
                                query: activeQuery,
                                acceptRequest: acceptRequestOnly,
                                excludeAI: excludeAI
                            ),
                            r18: r18,
                            uid: uid,
                            feed: feed,
                            emptyTitle: copy("artist_hub_search_no_results", activeQuery),
                            onSelectTag: onSelectTag
                        )
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .refreshable {
                    if !activeQuery.isEmpty { await feed.refresh() }
                }
            }
            .background(Theme.v3Bg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .onAppear {
                if activeQuery.isEmpty {
                    Task {
                        try? await Task.sleep(nanoseconds: 120_000_000)
                        if !Task.isCancelled { searchFocused = true }
                    }
                }
            }
            .onDisappear { debounceTask?.cancel() }
            .onChange(of: input) { _, next in
                if next.count > ArtistHubRules.searchMaxLength {
                    input = String(next.prefix(ArtistHubRules.searchMaxLength))
                    return
                }
                scheduleDebouncedSearch(next)
            }
            .registerRoutes(auth: auth)
        }
        .environment(\.pushRoute, RoutePusher { searchPath.append($0) })
        .presentationDragIndicator(.hidden)
    }

    private var searchHeader: some View {
        HStack(spacing: 8) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.v3Text1)
                    .frame(width: 40, height: 40)
                    .contentShape(.circle)
            }
            .buttonStyle(PlazaPressStyle())
            .accessibilityLabel(l10n.t(.actionCancel))

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.v3Text2)
                TextField(copy("artist_hub_search_hint"), text: $input)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.v3Text1)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($searchFocused)
                    .onSubmit {
                        debounceTask?.cancel()
                        submitImmediately(input)
                        searchFocused = false
                    }
                if !input.isEmpty {
                    Button {
                        debounceTask?.cancel()
                        input = ""
                        activeQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(Theme.v3Text2)
                            .frame(width: 34, height: 34)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .frame(minHeight: 42)
            .background(ArtlistPalette.card, in: Capsule())
            .overlay { Capsule().strokeBorder(ArtlistPalette.hairline, lineWidth: 0.5) }
        }
        .padding(.leading, 8)
        .padding(.trailing, 14)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private var quickTogglesRow: some View {
        HStack(spacing: 8) {
            ArtistFilterPill(
                title: copy("artist_hub_filter_request_only"),
                selected: acceptRequestOnly,
                emerald: true
            ) {
                acceptRequestOnly.toggle()
                debounceTask?.cancel()
                submitImmediately(input)
            }
            ArtistFilterPill(
                title: copy("artist_hub_filter_exclude_ai"),
                selected: excludeAI,
                emerald: false
            ) {
                excludeAI.toggle()
                debounceTask?.cancel()
                submitImmediately(input)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .padding(.bottom, 10)
    }

    private var emptyPrompt: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.text.rectangle")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(ArtlistPalette.accent)
                .frame(width: 60, height: 60)
                .background(ArtlistPalette.primary.opacity(0.12), in: .rect(cornerRadius: 18))
            Text(copy("artist_hub_search_empty_prompt"))
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Theme.v3Text2)
                .lineSpacing(5)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 32)
        .padding(.top, 64)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
    }

    private func scheduleDebouncedSearch(_ raw: String) {
        debounceTask?.cancel()
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            activeQuery = ""
            return
        }
        debounceTask = Task {
            try? await Task.sleep(nanoseconds: ArtistHubRules.searchDebounceNanoseconds)
            guard !Task.isCancelled else { return }
            activeQuery = trimmed
        }
    }

    private func submitImmediately(_ raw: String) {
        activeQuery = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
