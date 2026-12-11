import SwiftUI
import Observation
import UniformTypeIdentifiers

struct PinnedAuthor: Codable, Hashable, Identifiable, Sendable {
    let user: PixivUser
    let pinnedAt: Date
    var id: Int64 { user.id }

    init(user: PixivUser, pinnedAt: Date) {
        self.user = user
        self.pinnedAt = pinnedAt
    }

    init?(backup value: BackupValue) {
        guard let row = value.object, let json = row["json"]?.text,
              let user = try? JSONDecoder().decode(PixivUser.self, from: Data(json.utf8)),
              user.id > 0, row["id"]?.number == user.id,
              row["recordType"]?.number == 9 else { return nil }
        self.init(user: user, pinnedAt: Date(timeIntervalSince1970: Double(row["updatedTime"]?.number ?? 0) / 1000))
    }

    func backupRow() throws -> BackupValue {
        let json = String(decoding: try JSONEncoder().encode(user), as: UTF8.self)
        return .object([
            "id": .integer(id), "json": .string(json), "recordType": .integer(9),
            "entityType": .integer(2), "updatedTime": .integer(ShaftBackupBridge.milliseconds(pinnedAt))
        ])
    }
}

@MainActor
@Observable
final class PinnedAuthorsStore {
    static let shared = PinnedAuthorsStore()
    private let key = "pinned_authors_v1"
    private(set) var authors: [PinnedAuthor] = []

    init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: key), let saved = try? JSONDecoder().decode([PinnedAuthor].self, from: data) {
            authors = saved
        } else if let data = defaults.data(forKey: ShaftBackupBridge.retainedAuthorsKey),
                  let retained = try? JSONDecoder().decode([BackupValue].self, from: data) {
            merge(retained.compactMap(PinnedAuthor.init(backup:)))
        }
    }

    func contains(_ id: Int64) -> Bool { authors.contains { $0.id == id } }
    func pin(_ user: PixivUser) {
        merge([PinnedAuthor(user: user, pinnedAt: Date())])
        CloudSyncManager.shared.notifyLocalChange(.pinned)
    }

    func remove(_ id: Int64) {
        authors.removeAll { $0.id == id }
        save()
        CloudSyncManager.shared.notifyLocalChange(.pinned)
    }

    func clear() {
        authors.removeAll()
        save()
        CloudSyncManager.shared.notifyLocalChange(.pinned)
    }

    func applySyncAuthor(_ author: PinnedAuthor) {
        if let existing = authors.first(where: { $0.id == author.id }) {
            let mergedUser = PixivUser(
                id: author.id,
                name: (author.user.name?.isEmpty == false ? author.user.name : nil) ?? existing.user.name,
                account: (author.user.account?.isEmpty == false ? author.user.account : nil) ?? existing.user.account,
                profileImageUrls: author.user.profileImageUrls ?? existing.user.profileImageUrls,
                isFollowed: existing.user.isFollowed,
                comment: existing.user.comment,
                isPremium: existing.user.isPremium,
                isAcceptRequest: existing.user.isAcceptRequest
            )
            authors.removeAll { $0.id == author.id }
            authors.append(PinnedAuthor(user: mergedUser, pinnedAt: author.pinnedAt))
        } else {
            authors.append(author)
        }
        authors.sort { $0.pinnedAt > $1.pinnedAt }
        save()
    }

    func merge(_ imported: [PinnedAuthor]) {
        let merged = Dictionary((authors + imported).map { ($0.id, $0) },
                                uniquingKeysWith: { $0.pinnedAt >= $1.pinnedAt ? $0 : $1 })
        authors = merged.values.sorted { $0.pinnedAt > $1.pinnedAt }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(authors) { UserDefaults.standard.set(data, forKey: key) }
    }
}

enum PinnedSection: String, CaseIterable, Identifiable, Sendable {
    case tags, users, history
    var id: Self { self }

    var title: LocalizedKey {
        switch self {
        case .tags: .pinnedTagsTitle
        case .users: .pinnedUsers
        case .history: .searchHistoryTitle
        }
    }

    var prompt: LocalizedKey {
        switch self {
        case .tags: .pinnedSearchHintTags
        case .users: .pinnedSearchHintUsers
        case .history: .pinnedSearchHintHistory
        }
    }
}

enum PinnedSearchMatcher {
    static func normalize(_ value: String) -> String {
        let canonical = value.precomposedStringWithCompatibilityMapping.lowercased()
        let folded = canonical.unicodeScalars.map { scalar -> Unicode.Scalar in
            switch scalar.value {
            case 0x30A1...0x30F6, 0x30FD...0x30FE: Unicode.Scalar(scalar.value - 0x60) ?? scalar
            default: scalar
            }
        }
        return String(String.UnicodeScalarView(folded))
    }

    static func matches(_ terms: [String], in fields: String?...) -> Bool {
        let index = fields.compactMap { $0.map(normalize) }
        return terms.allSatisfy { term in index.contains { $0.contains(term) } }
    }
}

struct PinnedSnapshot: Equatable, Sendable {
    let tags: [PinnedTag]
    let users: [PinnedAuthor]
    let history: [SearchHistoryEntry]
    static let empty = PinnedSnapshot(tags: [], users: [], history: [])

    subscript(section: PinnedSection) -> Int {
        switch section {
        case .tags: tags.count
        case .users: users.count
        case .history: history.count
        }
    }

    func matching(_ terms: [String]) -> PinnedSnapshot {
        guard !terms.isEmpty else { return self }
        return PinnedSnapshot(
            tags: tags.filter { PinnedSearchMatcher.matches(terms, in: $0.name, $0.translatedName) },
            users: users.filter { PinnedSearchMatcher.matches(terms, in: $0.user.name, $0.user.account, String($0.id)) },
            history: history.filter { PinnedSearchMatcher.matches(terms, in: $0.keyword, $0.translatedName) }
        )
    }
}

struct PinnedTagsView: View {
    @State private var section: PinnedSection
    @State private var tags = PinnedTagsStore.shared
    @State private var authors = PinnedAuthorsStore.shared
    @State private var history = SearchHistoryStore.shared
    @State private var query = ""
    @State private var confirmClear = false
    @State private var entryToDelete: SearchHistoryEntry?
    @State private var showExport = false
    @State private var searchResult: (request: SearchRequest, matched: PinnedSnapshot)?
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.pushRoute) private var pushRoute

    private struct SearchRequest: Equatable, Sendable {
        let snapshot: PinnedSnapshot
        let terms: [String]
    }

    init(initialSection: PinnedSection = .tags) {
        _section = State(initialValue: initialSection)
    }

    var body: some View {
        let all = PinnedSnapshot(tags: tags.tags, users: authors.authors, history: history.entries)
        let terms = PinnedSearchMatcher.normalize(query).split(whereSeparator: \.isWhitespace).map(String.init)
        let request = SearchRequest(snapshot: all, terms: terms)
        let searching = !terms.isEmpty
        let filtering = searching && searchResult?.request != request
        let matched = searching ? (searchResult?.matched ?? .empty) : all
        let updateTags = Array(tags.tags.lazy.compactMap { Self.updateTag($0.name) }.prefix(12))

        ScrollView {
            LazyVStack(spacing: 10) {
                if filtering && matched[section] == 0 {
                    ProgressView().padding(.top, 48)
                } else if matched[section] == 0 {
                    ContentUnavailableView(
                        searching ? l10n.t(.pinnedSearchEmpty, query) : l10n.t(section == .history ? .pinnedHistoryEmpty : .nothingHere),
                        systemImage: searching ? "magnifyingglass" : "pin"
                    )
                    .padding(.top, 48)
                } else {
                    switch section {
                    case .tags:
                        ForEach(matched.tags) { tag in tagRow(tag) }
                    case .users:
                        ForEach(matched.users) { author in authorRow(author) }
                    case .history:
                        ForEach(matched.history) { entry in historyRow(entry) }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .nativeScrollBar(.top) {
            VStack(spacing: 4) {
                Picker("", selection: $section) {
                    ForEach(PinnedSection.allCases) { item in
                        let count = searching && !filtering ? "\(matched[item])/\(all[item])" : "\(all[item])"
                        Text("\(l10n.t(item.title)) \(count)").tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("pinned-section")
                searchField
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.v3Bg)
        .task(id: request) {
            guard !request.terms.isEmpty else { searchResult = nil; return }
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            let result = await Task.detached(priority: .userInitiated) {
                request.snapshot.matching(request.terms)
            }.value
            guard !Task.isCancelled else { return }
            searchResult = (request, result)
        }
        .navigationTitle(l10n.t(.pinnedContent))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if section == .tags, !updateTags.isEmpty {
                        Button { pushRoute(.corpusTopicUpdates(tags: updateTags)) } label: {
                            Label(l10n.t(.corpusTopicUpdates), systemImage: "sparkles")
                        }
                    }
                    Button { showExport = true } label: {
                        Label(l10n.t(.pinnedExportAction), systemImage: "square.and.arrow.up")
                    }
                    .disabled(filtering || PinnedSection.allCases.allSatisfy { all[$0] == 0 })
                    Button(role: .destructive) { confirmClear = true } label: {
                        Label(l10n.t(.actionClear), systemImage: "trash")
                    }
                    .disabled(all[section] == 0)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showExport) {
            PinnedExportSheet(all: all, matched: matched, searching: searching, section: section)
        }
        .confirmationDialog(l10n.t(clearMessage), isPresented: $confirmClear, titleVisibility: .visible) {
            Button(l10n.t(.actionClear), role: .destructive) {
                switch section {
                case .tags: tags.clear()
                case .users: authors.clear()
                case .history: history.clear()
                }
            }
        }
        .alert(l10n.t(.actionDelete), isPresented: Binding(
            get: { entryToDelete != nil }, set: { if !$0 { entryToDelete = nil } }
        ), presenting: entryToDelete) { entry in
            Button(l10n.t(.actionCancel), role: .cancel) {}
            Button(l10n.t(.actionDelete), role: .destructive) { history.remove(entry) }
        } message: { entry in
            Text(l10n.t(.searchHistoryDeleteConfirm, entry.keyword))
        }
    }

    private static func updateTag(_ value: String) -> String? {
        let terms = SearchTerms.split(value)
        guard terms.count == 1, terms[0].utf16.count <= 128 else { return nil }
        return terms[0]
    }

    private var clearMessage: LocalizedKey {
        switch section {
        case .tags: .pinnedClearMessage
        case .users: .pinnedClearUsers
        case .history: .searchClearHistoryMessage
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.v3Text2)
                .accessibilityHidden(true)
            TextField(l10n.t(section.prompt), text: $query)
                .font(.montserratMedium(14))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("pinned-search")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(l10n.t(.actionClear))
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, query.isEmpty ? 14 : 2)
        .frame(minHeight: 48)
        .background(Theme.v3Surface2, in: .capsule)
    }

    private func tagRow(_ tag: PinnedTag) -> some View {
        NavigationLink(value: AppRoute.searchResults(word: tag.name)) {
            PinnedTagCard(tag: tag) { tags.unpin(tag.name) }
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let name = Self.updateTag(tag.name) {
                Button { pushRoute(.corpusTopicUpdates(tags: [name])) } label: {
                    Label(l10n.t(.corpusTopicUpdates), systemImage: "sparkles")
                }
            }
            Button(role: .destructive) { tags.unpin(tag.name) } label: {
                Label(l10n.t(.actionUnpinTag), systemImage: "pin.slash")
            }
        }
    }

    private func authorRow(_ author: PinnedAuthor) -> some View {
        NavigationLink(value: AppRoute.userProfile(author.id)) {
            HStack(spacing: 12) {
                PixivAsyncImage(url: author.user.profileImageUrls?.medium.flatMap(URL.init(string:)), showsProgress: false)
                    .frame(width: 44, height: 44)
                    .clipShape(.circle)
                VStack(alignment: .leading, spacing: 4) {
                    Text(author.user.name ?? String(author.id)).font(.montserratSemiBold(16))
                    if let account = author.user.account, !account.isEmpty {
                        Text("@\(account)").font(.montserratMedium(13)).foregroundStyle(Theme.v3Text2)
                    }
                }
                Spacer()
                Image(systemName: "chevron.forward").foregroundStyle(Theme.v3Text2)
            }
            .padding(12)
            .background(Theme.v3CardFill, in: .rect(cornerRadius: 22))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) { authors.remove(author.id) } label: {
                Label(l10n.t(.unpinUser), systemImage: "pin.slash")
            }
        }
    }

    private func historyRow(_ entry: SearchHistoryEntry) -> some View {
        Button {
            guard let route = entry.replayRoute else { return }
            history.record(entry.keyword, kind: entry.kind)
            pushRoute(route)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: entry.kind.icon)
                    .foregroundStyle(Theme.v3TextAccent)
                    .frame(width: 38, height: 38)
                    .background(Theme.brand.opacity(0.12), in: .rect(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.keyword).font(.montserratSemiBold(16))
                    Text(l10n.t(entry.kind.label))
                        .font(.montserratMedium(13))
                        .foregroundStyle(Theme.v3Text2)
                }
                Spacer(minLength: 0)
                Text(entry.searchTime, format: .dateTime.month().day().hour().minute())
                    .font(.caption)
                    .foregroundStyle(Theme.v3Text2)
            }
            .padding(12)
            .background(Theme.v3CardFill, in: .rect(cornerRadius: 22))
        }
        .buttonStyle(.plain)
        .contextMenu {
            if entry.kind == .keyword {
                Button {
                    tags.pin(name: entry.keyword, translatedName: entry.translatedName)
                    history.remove(entry)
                } label: {
                    Label(l10n.t(.actionPinTag), systemImage: "pin")
                }
            }
            Button(role: .destructive) { entryToDelete = entry } label: {
                Label(l10n.t(.actionDelete), systemImage: "trash")
            }
        }
    }
}

extension SearchHistoryEntry {
    var replayRoute: AppRoute? {
        switch kind {
        case .keyword, .userKeyword: return .searchResults(word: keyword)
        case .illustId: return positiveID.map(AppRoute.illustDetail)
        case .userId: return positiveID.map(AppRoute.userProfile)
        case .novelId: return positiveID.map(AppRoute.novelDetail)
        case .url: return PixivLinkParser.shortcuts(for: keyword).first?.route ?? .webArticle(url: keyword)
        }
    }

    private var positiveID: Int64? {
        guard let id = Int64(keyword), id > 0 else { return nil }
        return id
    }
}

private extension SearchHistoryKind {
    var icon: String {
        switch self {
        case .illustId: "photo"
        case .userId: "person"
        case .novelId: "book"
        case .url: "link"
        case .keyword, .userKeyword: "magnifyingglass"
        }
    }

    var label: LocalizedKey {
        switch self {
        case .illustId: .searchTypeIllustId
        case .userId: .searchTypeUserId
        case .novelId: .searchTypeNovelId
        case .url: .searchTypeUrl
        case .keyword, .userKeyword: .searchTypeKeyword
        }
    }

    var xmlName: String {
        switch self {
        case .keyword: "keyword"
        case .illustId: "illust_id"
        case .userKeyword: "user_keyword"
        case .userId: "user_id"
        case .novelId: "novel_id"
        case .url: "url"
        }
    }
}

enum PinnedExportFormat: String, CaseIterable, Sendable {
    case txt, xml

    var contentType: UTType { self == .txt ? .plainText : .xml }
}

enum PinnedExportFormatter {
    static func format(_ snapshot: PinnedSnapshot, as format: PinnedExportFormat,
                       sections: Set<PinnedSection>, language: String, date: Date = Date()) -> String {
        let ordered = PinnedSection.allCases.filter(sections.contains)
        switch format {
        case .txt:
            return ordered.compactMap { section in
                guard snapshot[section] > 0 else { return nil }
                let rows: [String]
                switch section {
                case .tags:
                    rows = snapshot.tags.map {
                        let key = singleLine($0.name)
                        let translated = singleLine($0.translatedName ?? "")
                        return !translated.isEmpty && translated != key && SearchTerms.split(key).count == 1 ? "\(key)  (\(translated))" : key
                    }
                case .users:
                    rows = snapshot.users.map {
                        let name = singleLine($0.user.name ?? "")
                        let account = singleLine($0.user.account ?? "").drop(while: { $0 == "@" })
                        let id = "UID: \($0.id)"
                        return account.isEmpty ? "\(name)  (\(id))" : "\(name)  (@\(account), \(id))"
                    }
                case .history:
                    rows = snapshot.history.map {
                        let keyword = singleLine($0.keyword)
                        return $0.kind == .keyword ? keyword : "\(keyword)  [\(LocalizedStrings.string(for: $0.kind.label, tag: language))]"
                    }
                }
                let title = LocalizedStrings.string(for: section.title, tag: language)
                let header = ordered.count > 1 ? ["[\(title) (\(rows.count))]"] : []
                return (header + rows).joined(separator: "\n")
            }.joined(separator: "\n\n")
        case .xml:
            let clock = ISO8601DateFormatter()
            var output = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<pixiv_shaft_export exported_at=\"\(clock.string(from: date))\">\n"
            for section in ordered {
                let name: String
                let rows: [String]
                switch section {
                case .tags:
                    name = "pinned_tags"
                    rows = snapshot.tags.map { tag in
                        var fields = "keyword=\"\(escape(tag.name))\""
                        if SearchTerms.split(tag.name).count > 1 { fields += " combo=\"true\"" }
                        else if let t = tag.translatedName, !t.isEmpty, t != tag.name { fields += " translated_name=\"\(escape(t))\"" }
                        if tag.pinnedAt.timeIntervalSince1970 > 0 { fields += " updated_at=\"\(clock.string(from: tag.pinnedAt))\"" }
                        return "<tag \(fields) />"
                    }
                case .users:
                    name = "pinned_users"
                    rows = snapshot.users.map { author in
                        var fields = "id=\"\(author.id)\" name=\"\(escape(author.user.name ?? ""))\""
                        let account = singleLine(author.user.account ?? "").drop(while: { $0 == "@" })
                        if !account.isEmpty { fields += " account=\"\(escape(String(account)))\"" }
                        return "<user \(fields) />"
                    }
                case .history:
                    name = "search_history"
                    rows = snapshot.history.map { entry in
                        var fields = "keyword=\"\(escape(entry.keyword))\" type=\"\(entry.kind.xmlName)\""
                        if entry.searchTime.timeIntervalSince1970 > 0 {
                            fields += " searched_at=\"\(clock.string(from: entry.searchTime))\""
                        }
                        return "<entry \(fields) />"
                    }
                }
                output += "  <\(name) count=\"\(rows.count)\">\n"
                for row in rows { output += "    \(row)\n" }
                output += "  </\(name)>\n"
            }
            return output + "</pixiv_shaft_export>\n"
        }
    }

    private static func singleLine(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func escape(_ value: String) -> String {
        value.unicodeScalars.reduce(into: "") { output, scalar in
            switch scalar {
            case "&": output += "&amp;"
            case "<": output += "&lt;"
            case ">": output += "&gt;"
            case "\"": output += "&quot;"
            case "'": output += "&apos;"
            case "\t": output += "&#9;"
            case "\n": output += "&#10;"
            case "\r": output += "&#13;"
            default:
                if scalar.value >= 0x20 && scalar.value != 0xFFFE && scalar.value != 0xFFFF { output.unicodeScalars.append(scalar) }
            }
        }
    }
}

private struct PinnedExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.plainText, .xml]
    let data: Data

    init(text: String) { data = Data(text.utf8) }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct PinnedExportSheet: View {
    let all: PinnedSnapshot
    let matched: PinnedSnapshot
    let searching: Bool
    @State private var sections: Set<PinnedSection>
    @State private var filtered: Bool
    @State private var format: PinnedExportFormat = .txt
    @State private var document: PinnedExportDocument?
    @State private var showFiles = false
    @State private var exporting = false
    @State private var notice: String?
    @State private var shareItem: ShareTarget?
    @State private var exportURL: URL?
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.dismiss) private var dismiss

    init(all: PinnedSnapshot, matched: PinnedSnapshot, searching: Bool, section: PinnedSection) {
        self.all = all
        self.matched = matched
        self.searching = searching
        _sections = State(initialValue: all[section] > 0 ? [section] : Set(PinnedSection.allCases.filter { all[$0] > 0 }))
        _filtered = State(initialValue: searching)
    }

    private var count: Int { sections.reduce(0) { $0 + (filtered ? matched[$1] : all[$1]) } }

    private enum Destination { case files, share, clipboard }

    var body: some View {
        NavigationStack {
            Form {
                Section(l10n.t(.pinnedExportCategories)) {
                    ForEach(PinnedSection.allCases) { item in
                        Toggle("\(l10n.t(item.title)) (\((filtered ? matched : all)[item]))", isOn: Binding(
                            get: { sections.contains(item) },
                            set: { pick in
                                if pick { sections.insert(item) }
                                else { sections.remove(item) }
                            }
                        ))
                    }
                }
                if searching {
                    Picker(l10n.t(.pinnedExportScope), selection: $filtered) {
                        Text(l10n.t(.pinnedExportFiltered)).tag(true)
                        Text(l10n.t(.pinnedExportAll)).tag(false)
                    }
                }
                Picker(l10n.t(.pinnedExportFormat), selection: $format) {
                    Text(l10n.t(.pinnedExportText)).tag(PinnedExportFormat.txt)
                    Text(l10n.t(.pinnedExportXML)).tag(PinnedExportFormat.xml)
                }
                Section {
                    Button(l10n.t(.pinnedExportSave)) { prepare(.files) }
                    Button(l10n.t(.pinnedExportShare)) { prepare(.share) }
                    Button(l10n.t(.pinnedExportCopy)) { prepare(.clipboard) }
                }
                .disabled(count == 0 || exporting)
            }
            .disabled(exporting)
            .navigationTitle(l10n.t(.pinnedExportAction))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n.t(.actionCancel)) { dismiss() }
                }
            }
        }
        .fileExporter(isPresented: $showFiles, document: document, contentType: format.contentType,
                      defaultFilename: "pixiv-shaft-pinned." + format.rawValue) { result in
            if case .failure(let error) = result { notice = l10n.t(.pinnedExportFailed, error.localizedDescription) }
        }
        .sheet(item: $shareItem, onDismiss: {
            if let exportURL { try? FileManager.default.removeItem(at: exportURL) }
            exportURL = nil
        }) { item in
            V3ShareSheet(items: item.items)
        }
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button(l10n.t(.actionDone), role: .cancel) {}
        }
    }

    private func prepare(_ destination: Destination) {
        let snapshot = filtered ? matched : all
        let selected = sections
        let format = format
        let language = l10n.activeTag
        let count = count
        exporting = true
        Task {
            defer { exporting = false }
            let text = await Task.detached(priority: .userInitiated) {
                PinnedExportFormatter.format(snapshot, as: format, sections: selected, language: language)
            }.value
            switch destination {
            case .clipboard:
                UIPasteboard.general.string = text
                notice = String(format: l10n.t(.pinnedExportCopied), count)
            case .files:
                document = PinnedExportDocument(text: text)
                showFiles = true
            case .share:
                do {
                    let url = try await Task.detached(priority: .userInitiated) {
                        let folder = URL.temporaryDirectory.appendingPathComponent("shaft-pinned-export", isDirectory: true)
                        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        let url = folder.appendingPathComponent("pixiv-shaft-pinned." + format.rawValue)
                        try Data(text.utf8).write(to: url, options: .atomic)
                        return url
                    }.value
                    exportURL = url
                    shareItem = ShareTarget(url: url)
                } catch {
                    notice = l10n.t(.pinnedExportFailed, error.localizedDescription)
                }
            }
        }
    }
}
