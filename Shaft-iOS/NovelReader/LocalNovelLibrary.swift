import SwiftUI
import CryptoKit
import UniformTypeIdentifiers

struct LocalNovelEntry: Identifiable, Codable, Sendable {
    let id: Int64
    let title: String
    let fileName: String
    let importedAt: Date
}

actor LocalNovelLibrary {
    static let shared = LocalNovelLibrary()
    private let root: URL

    init(root: URL = URL.applicationSupportDirectory.appending(path: "LocalNovels", directoryHint: .isDirectory)) {
        self.root = root
    }

    func list() throws -> [LocalNovelEntry] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            .compactMap { try? readIndex($0) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func document(_ id: Int64) throws -> (LocalNovelEntry, String) {
        guard id < 0 else { throw CocoaError(.fileReadCorruptFile) }
        let folder = location(id)
        let entry = try readIndex(folder)
        let body = try String(contentsOf: folder.appending(path: "body.txt"), encoding: .utf8)
        return (entry, body)
    }

    func remove(_ id: Int64) throws {
        guard id < 0 else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.removeItem(at: location(id))
    }

    func importItems(_ urls: [URL]) throws -> (succeeded: Int, failed: Int) {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var added = 0
        var failed = 0
        for url in urls {
            try Task.checkCancellation()
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let values = try url.resourceValues(forKeys: [.isDirectoryKey])
                if values.isDirectory == true {
                    if let contents = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey],
                                                                      options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
                        for case let item as URL in contents where item.pathExtension.lowercased() == "txt" {
                            try Task.checkCancellation()
                            do { if try add(item) { added += 1 } } catch { failed += 1 }
                        }
                    }
                } else if try add(url) {
                    added += 1
                }
            } catch {
                try Task.checkCancellation()
                failed += 1
            }
        }
        return (added, failed)
    }

    private func add(_ url: URL) throws -> Bool {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let bytes = values.fileSize, (1...20 * 1024 * 1024).contains(bytes) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard let text = Self.decode(data), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        var hash = SHA256()
        hash.update(data: Data(url.lastPathComponent.utf8))
        hash.update(data: Data([0]))
        hash.update(data: data)
        let raw = hash.finalize().prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        let id = -Int64((raw & UInt64(Int64.max)) | 1)
        let target = location(id)
        if FileManager.default.fileExists(atPath: target.path) { return false }

        let staging = root.appending(path: ".\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: staging) }
        let entry = LocalNovelEntry(id: id, title: url.deletingPathExtension().lastPathComponent,
                                    fileName: url.lastPathComponent, importedAt: .now)
        try Data(text.utf8).write(to: staging.appending(path: "body.txt"), options: .atomic)
        try JSONEncoder().encode(entry).write(to: staging.appending(path: "index.json"), options: .atomic)
        try FileManager.default.moveItem(at: staging, to: target)
        return true
    }

    static func decode(_ data: Data) -> String? {
        if data.starts(with: [0xff, 0xfe, 0x00, 0x00]) || data.starts(with: [0x00, 0x00, 0xfe, 0xff]) {
            return String(data: data, encoding: .utf32)
        }
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
            return String(data: data, encoding: .utf16)
        }
        let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        ))
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: gb18030)
            ?? String(data: data, encoding: .shiftJIS)
    }

    private func location(_ id: Int64) -> URL { root.appending(path: "\(id)", directoryHint: .isDirectory) }

    private func readIndex(_ folder: URL) throws -> LocalNovelEntry {
        try JSONDecoder().decode(LocalNovelEntry.self, from: Data(contentsOf: folder.appending(path: "index.json")))
    }
}

struct LocalNovelLibraryView: View {
    @Environment(OnboardingStore.self) private var l10n
    @State private var entries: [LocalNovelEntry] = []
    @State private var loaded = false
    @State private var selecting = false
    @State private var importing = false
    @State private var query = ""
    @State private var message: String?
    @State private var pending: LocalNovelEntry?
    @State private var confirm = false

    private var visible: [LocalNovelEntry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? entries : entries.filter { $0.title.localizedStandardContains(term) }
    }

    var body: some View {
        List {
            if importing || !loaded { ProgressView() }
            if let message { Text(message).foregroundStyle(Theme.v3Text2) }
            if loaded, entries.isEmpty {
                ContentUnavailableView {
                    Label(l10n.t(.drawerLocalNovels), systemImage: "books.vertical")
                } description: {
                    Text(l10n.t(.drawerLocalNovelEmpty))
                } actions: {
                    Button(l10n.t(.drawerLocalNovelImport)) { selecting = true }
                }
            }
            ForEach(visible) { entry in
                NavigationLink(value: AppRoute.localNovel(entry.id)) {
                    Label(entry.title, systemImage: "doc.text")
                }
                .swipeActions {
                    Button(l10n.t(.snapshotDelete), role: .destructive) {
                        pending = entry
                        confirm = true
                    }
                }
            }
        }
        .searchable(text: $query)
        .navigationTitle(l10n.t(.drawerLocalNovels))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(l10n.t(.drawerLocalNovelImport), systemImage: "square.and.arrow.down") { selecting = true }
                    .disabled(importing)
            }
        }
        .task { await reload() }
        .fileImporter(isPresented: $selecting, allowedContentTypes: [.plainText, .folder], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                guard !urls.isEmpty else { return }
                importing = true
                message = nil
                Task {
                    defer { importing = false }
                    do {
                        let summary = try await LocalNovelLibrary.shared.importItems(urls)
                        await reload()
                        message = String(format: l10n.t(.snapshotImportResult), summary.succeeded, summary.failed)
                    } catch { message = l10n.t(.accountRequestFailed) }
                }
            case .failure: message = l10n.t(.accountRequestFailed)
            }
        }
        .confirmationDialog(pending?.title ?? "", isPresented: $confirm, titleVisibility: .visible) {
            Button(l10n.t(.snapshotDelete), role: .destructive) {
                guard let pending else { return }
                Task {
                    do { try await LocalNovelLibrary.shared.remove(pending.id); await reload() }
                    catch { message = l10n.t(.accountRequestFailed) }
                }
            }
        }
    }

    private func reload() async {
        do { entries = try await LocalNovelLibrary.shared.list() }
        catch { message = l10n.t(.accountRequestFailed) }
        loaded = true
    }
}
