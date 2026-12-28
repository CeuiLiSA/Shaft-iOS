import SwiftUI

struct VaultSearchEntry: View {
    let query: String
    var fallback = false
    @Environment(OnboardingStore.self) private var language
    var body: some View {
        let copy = VaultCopy(tag: language.activeTag)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "bolt.fill").foregroundStyle(ArtlistPalette.accent)
                    .frame(width: 44, height: 44).background(ArtlistPalette.primary.opacity(0.12), in: .rect(cornerRadius: 15))
                VStack(alignment: .leading, spacing: 4) {
                    PlazaText(value: copy(fallback ? "corpus_search_user_fallback_title" : "corpus_search_entry_title"),
                              size: 15, weight: 700)
                    PlazaText(value: copy(fallback ? "corpus_search_user_fallback_desc" : "corpus_search_entry_subtitle", query),
                              size: 12, color: Theme.v3Text2)
                }
            }
            FlowLayout(spacing: 8) {
                NavigationLink(copy(fallback ? "corpus_search_user_fallback_cta" : "corpus_search_entry_action_search"),
                               value: AppRoute.vaultSearch(query: query, artists: fallback)).buttonStyle(.borderedProminent)
                if !fallback {
                    NavigationLink(copy("corpus_search_entry_action_hub"), value: AppRoute.corpusLibrary).buttonStyle(.bordered)
                }
            }.font(.subheadline.bold()).buttonBorderShape(.capsule)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
                .background(ArtlistPalette.primary.opacity(0.06), in: .rect(cornerRadius: 22)).vaultCard()
    }
}

struct VaultSearch: View {
    @State private var feed = VaultFeed()
    @State private var input: String
    @State private var submitted = ""
    @State private var tab: Int
    @State private var filter = VaultSearchFilters()
    @State private var corpus = VaultFilters()
    @State private var exact = false
    @State private var average = false
    @State private var editing = false
    @State private var error = ""
    @State private var suggestions: [String] = []
    @State private var upgrade: RankMembership?
    @FocusState private var focused: Bool
    @Environment(OnboardingStore.self) private var language
    @Environment(\.rankPreview) private var preview
    private var copy: VaultCopy { .init(tag: language.activeTag) }
    private var limit: Int { tab == 2 ? 128 : 64 }
    private var scope: String { ["works", "artists", "corpus"][tab] }
    private var hasMax: Bool { !preview.maxGated }

    init(initial: String, artists: Bool) {
        _input = State(initialValue: initial)
        _tab = State(initialValue: artists ? 1 : 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                    TextField(copy("corpus_search_hint_" + scope), text: $input)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focused).submitLabel(.search).onSubmit(submit)
                    if !input.isEmpty {
                        Button { input = ""; submitted = ""; error = "" } label: { Image(systemName: "xmark.circle.fill") }
                    }
                }.font(.subheadline).padding(.horizontal, 14).frame(minHeight: 44).background(ArtlistPalette.card, in: Capsule())
                Button(copy("corpus_search_submit"), action: submit).buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            }.padding(.horizontal, 16)
            VaultTabs(titles: ["works","artists","corpus"].map { copy("corpus_search_tab_" + $0) }, index: $tab, compact: true)
                .overlay(alignment: .bottom) { Divider() }
            controls
            if !error.isEmpty { Text(error).font(.footnote).foregroundStyle(.red).padding(8) }
            ScrollView {
                if submitted.isEmpty {
                    landing
                } else if tab == 2 {
                    VaultResults(query: .corpus(exact ? .tag(submitted) : .keyword(submitted), corpus), feed: feed)
                        .environment(\.rankPreview, preview.vault)
                } else if tab == 1 {
                    VaultResults(query: .artists(submitted, average: average), feed: feed)
                } else {
                    VaultResults(query: .works(submitted, filter), feed: feed)
                }
            }.scrollDismissesKeyboard(.interactively)
                .refreshable { if !submitted.isEmpty { await feed.refresh() } }
        }.background(Theme.v3Bg).navigationBarTitleDisplayMode(.inline)
            .navigationTitle(copy("corpus_search_landing_title"))
            .onChange(of: tab) {
                error = ""
                if submitted.utf16.count > limit { submitted = ""; error = copy("corpus_search_error_too_long", String(limit)) }
            }
            .onChange(of: hasMax) { _, allowed in
                if !allowed { average = false; corpus = .init(); if filter.required == .max { filter = .init() } }
            }
            .onChange(of: preview.gated) { _, locked in if locked && filter.required > .free { filter = .init() } }
            .sheet(isPresented: $editing, onDismiss: {
                if let tier = upgrade { requestUpgrade(tier); upgrade = nil }
            }) {
                VaultAdvancedFilters(filter: filter) { next in
                    if next.required == .max && !hasMax { upgrade = .max }
                    else if next.required == .pro && preview.gated { upgrade = .pro }
                    else { filter = next }
                    editing = false
                }
            }
            .task {
                if submitted.isEmpty {
                    if input.isEmpty { focused = true } else { submit() }
                }
                if suggestions.isEmpty {
                    let local = VaultChannelStore.suggestions
                    if !local.isEmpty {
                        suggestions = local
                    } else {
                        let hot = (try? await ShaftApiV2Client.shared.corpusTags()) ?? []
                        if !Task.isCancelled { suggestions = VaultChannelStore.clean(hot.map(\.name)) }
                    }
                }
            }
    }

    private func requestUpgrade(_ tier: RankMembership) {
        if tier == .pro { preview.open(.picker) }
        else { preview.requestMax(.picker) }
    }

    @ViewBuilder private var controls: some View {
        if tab == 2 {
            Picker("", selection: $exact) {
                Text(copy("corpus_search_corpus_mode_keyword")).tag(false)
                Text(copy("corpus_search_corpus_mode_tag")).tag(true)
            }.pickerStyle(.segmented).padding(.horizontal, 16).padding(.top, 8)
                .onChange(of: exact) { if exact && corpus.sort == "shelf" { corpus.sort = "popular" } }
            VaultFilterBar(filter: $corpus, selector: exact ? .tag(submitted) : .keyword(submitted), shelf: !exact).environment(\.rankPreview, preview.vault)
        } else if tab == 1 {
            Picker("", selection: Binding(get: { average }, set: { value in
                if value && !hasMax { requestUpgrade(.max) } else { average = value }
            })) {
                Text(copy("corpus_search_artist_sort_total")).tag(false)
                Text(copy("corpus_search_artist_sort_avg")).tag(true)
            }.pickerStyle(.segmented).padding(.horizontal, 16).padding(.top, 8)
            Text(copy("corpus_search_artist_alias_note")).font(.caption).foregroundStyle(.secondary).padding(8)
        } else {
            VaultControlRow {
                Picker("", selection: $filter.kind) {
                    Text(copy("corpus_kind_illust")).tag("illust")
                    Text(language.t(.discoverTypeManga)).tag("manga")
                    Text(copy("corpus_kind_novel")).tag("novel")
                }.pickerStyle(.segmented).fixedSize()
                Spacer(minLength: 0)
                let safe = MuteStore.shared.hideR18
                Menu {
                    ForEach(safe ? ["sfw"] : ["","sfw","r18"], id: \.self) { key in
                        Button(copy("corpus_search_restrict_" + (key.isEmpty ? "all" : key))) { filter.rating = key }
                    }
                } label: {
                    Text(copy("corpus_search_restrict_" + (safe ? "sfw" : filter.rating.isEmpty ? "all" : filter.rating)))
                }
                Button { editing = true } label: {
                    Label(copy("corpus_search_more_filters"), systemImage: "slider.horizontal.3")
                }
            }.buttonStyle(.bordered).buttonBorderShape(.capsule).font(.caption.bold())
        }
    }

    private var landing: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                PlazaText(value: copy("corpus_search_landing_title"), size: 17, weight: 700)
                PlazaText(value: copy("corpus_search_landing_desc"), size: 14, color: Theme.v3Text2, lineHeight: 22)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
                .background(ArtlistPalette.primary.opacity(0.06), in: .rect(cornerRadius: 22)).vaultCard()
            if !suggestions.isEmpty {
                VaultSectionTitle(title: copy("corpus_search_landing_suggestions")).padding(.top, 6)
                FlowLayout(spacing: 8) {
                    ForEach(suggestions.filter { !MuteStore.shared.isTagNameMuted($0) }, id: \.self) { text in
                        Button(text) { input = text; submit() }
                            .font(.subheadline.weight(.medium)).foregroundStyle(Theme.v3Text1)
                            .buttonStyle(.bordered).buttonBorderShape(.capsule)
                    }
                }
            }
        }.padding(16).frame(maxWidth: 720)
    }

    private func submit() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { error = copy("corpus_search_error_empty") }
        else if text.utf16.count > limit { error = copy("corpus_search_error_too_long", String(limit)) }
        else if !VaultQuery.validText(text, limit: limit) { error = copy("corpus_search_error_invalid") }
        else if VaultPolicy.withheld(text) { error = copy("search_results_withheld_notice", text) }
        else { error = ""; submitted = text; focused = false }
    }
}

private struct VaultAdvancedFilters: View {
    @State var filter: VaultSearchFilters
    let apply: (VaultSearchFilters) -> Void
    @Environment(OnboardingStore.self) private var language
    @Environment(\.dismiss) private var dismiss
    private var copy: VaultCopy { .init(tag: language.activeTag) }

    var body: some View {
        NavigationStack {
            Form {
                if filter.kind == "novel" {
                    Section(copy("corpus_search_filter_section_length")) {
                        options(["", "short", "medium", "long"], prefix: "length", value: $filter.length)
                    }
                } else {
                    Section(copy("corpus_search_filter_section_ai")) {
                        options(["", "exclude", "only"], prefix: "ai", value: $filter.ai)
                    }
                }
                Section(copy("corpus_search_filter_section_tag")) {
                    TextField(copy("corpus_search_filter_tag_hint"), text: $filter.tag)
                }
                Section(copy("corpus_search_filter_section_time")) {
                    Picker("", selection: $filter.time) {
                        ForEach(["","month","year"], id: \.self) { text in
                            Text(copy("corpus_search_filter_time_" + (text.isEmpty ? "any" : text)))
                        }
                    }.pickerStyle(.segmented)
                    if !filter.time.isEmpty {
                        Stepper(String(filter.year), value: $filter.year, in: 2007...Calendar.current.component(.year, from: Date()))
                        if filter.time == "month" { Stepper(String(filter.month), value: $filter.month, in: 1...12) }
                    }
                }
                Button(copy("corpus_filter_reset")) { filter = .init(kind: filter.kind, rating: filter.rating) }
            }.navigationTitle(copy("corpus_search_filter_sheet_title")).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(language.t(.actionCancel)) { dismiss() } } }
                .safeAreaInset(edge: .bottom) {
                    Button { filter.tag = filter.tag.trimmingCharacters(in: .whitespacesAndNewlines); apply(filter) } label: {
                        Text(copy("corpus_search_filter_apply")).frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).controlSize(.large).buttonBorderShape(.capsule).padding()
                        .disabled(!filter.tag.isEmpty && (!VaultQuery.validText(filter.tag, limit: 64) || VaultPolicy.withheld(filter.tag)))
                }
        }
    }

    private func options(_ keys: [String], prefix: String, value: Binding<String>) -> some View {
        ForEach(keys, id: \.self) { key in
            Button { value.wrappedValue = key } label: {
                HStack {
                    Text(copy("corpus_search_" + prefix + "_" + (key.isEmpty ? "all" : key)))
                    Spacer()
                    if value.wrappedValue == key { Image(systemName: "checkmark") }
                }
            }
        }
    }
}
