import SwiftUI
import PhotosUI

struct ChatPhoto: Decodable, Identifiable, Sendable {
    struct Resource: Decodable, Sendable {
        let type: String
        let url: URL
        let expiresAt: Double
    }

    let mediaId: String
    let width: Int
    let height: Int
    let resourceList: [Resource]

    var id: String { mediaId }
    var aspect: Double { Double(max(1, width)) / Double(max(1, height)) }
    var original: URL? { resource("original") }
    var thumbnail: URL? { resource("medium") ?? resource("thumbnail") ?? resource("preview") ?? original }

    private func resource(_ type: String) -> URL? {
        resourceList.first { $0.type == type && $0.url.scheme == "https" }?.url
    }

    static func load(viewer: Int64, author: Int64, reference: String) async throws -> [ChatPhoto] {
        struct Response: Decodable { let attachments: [ChatPhoto] }
        guard author > 0, !reference.isEmpty, reference.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }) else { throw URLError(.badURL) }
        let response: Response = try await PlazaAPI.shared.request(
            uid: viewer, path: "v1/media/chat/\(author)/\(reference)"
        )
        return Array(response.attachments.filter { $0.original != nil }.prefix(9))
    }
}

/// The server signs and owns the object before the shared uploader streams the original.
@MainActor
@Observable
final class ChatPhotoDraft {
    private var photos: [PlazaAttachment] = []
    private var task: Task<Void, Never>?
    private let directory = URL.temporaryDirectory.appendingPathComponent("chat-photos-\(UUID())", isDirectory: true)
    private(set) var progress: (done: Int, total: Int)?
    private(set) var failure: String?
    var canRetry: Bool { !photos.isEmpty && progress == nil }

    func start(_ chosen: [PhotosPickerItem], uid: Int64, send: @escaping ([String]) async -> Bool) {
        guard !chosen.isEmpty, task == nil else { return }
        reset()
        progress = (0, chosen.count)
        task = Task {
            defer { finishTask() }
            do {
                var pending: [PlazaAttachment] = []
                for item in chosen.prefix(9) {
                    try Task.checkCancellation()
                    guard let file = try await item.loadTransferable(type: PlazaImportedFile.self) else { throw CocoaError(.fileReadUnknown) }
                    defer { try? FileManager.default.removeItem(at: file.url) }
                    let directory = directory
                    let attachment = try await Task.detached(priority: .userInitiated) {
                        try PlazaPhotoFiles.importFile(file.url, directory: directory, byteLimit: 30 * 1024 * 1024)
                    }.value
                    try Task.checkCancellation()
                    pending.append(attachment)
                }
                photos = pending
                try await upload(uid: uid, send: send)
            } catch {
                if photos.isEmpty { reset() }
                if !Task.isCancelled { failure = (error as? PlazaFailure)?.key ?? "generic_error" }
            }
        }
    }

    func retry(uid: Int64, send: @escaping ([String]) async -> Bool) {
        guard canRetry, task == nil else { return }
        failure = nil
        progress = (photos.filter { $0.mediaId != nil }.count, photos.count)
        task = Task {
            defer { finishTask() }
            do { try await upload(uid: uid, send: send) }
            catch { if !Task.isCancelled { failure = (error as? PlazaFailure)?.key ?? "generic_error" } }
        }
    }

    func cancel() {
        if let task { task.cancel() } else { reset() }
    }

    private func finishTask() {
        if Task.isCancelled { reset() }
        progress = nil
        task = nil
    }

    private func upload(uid: Int64, send: ([String]) async -> Bool) async throws {
        let uploader = PlazaMediaUploader()
        for index in photos.indices where photos[index].mediaId == nil {
            try Task.checkCancellation()
            guard plazaCurrentUID() == uid else { throw PlazaFailure(key: "account_changed") }
            let media = try await uploader.upload(
                photos[index], directory: directory, uid: uid,
                saveTicket: { [weak self] ticket in
                    guard plazaCurrentUID() == uid, ticket.objectKey.hasPrefix("users/\(uid)/") else {
                        throw PlazaFailure(key: "account_changed")
                    }
                    await self?.save(ticket, index: index)
                },
                progress: { _ in }
            )
            photos[index].mediaId = media.mediaId
            progress = (photos.filter { $0.mediaId != nil }.count, photos.count)
        }
        try Task.checkCancellation()
        guard plazaCurrentUID() == uid else { throw PlazaFailure(key: "account_changed") }
        let ids = photos.compactMap(\.mediaId)
        // From this point the chat store owns delivery and retry by message ID.
        guard await send(ids) else { throw PlazaFailure(key: "generic_error") }
        reset()
    }

    private func save(_ ticket: PlazaUploadTicket, index: Int) {
        if photos.indices.contains(index) { photos[index].ticket = ticket }
    }

    private func reset() {
        photos.removeAll()
        failure = nil
        try? FileManager.default.removeItem(at: directory)
    }
}

enum ChatAlbumLayout {
    static func rectangles(width: CGFloat, ratios: [Double], gap: CGFloat = 2) -> [CGRect] {
        guard width > gap * 2, !ratios.isEmpty else { return [] }
        let ratios = ratios.prefix(9).map { CGFloat(min(2.2, max(0.52, $0))) }
        if ratios.count == 3, ratios[0] < 1 {
            let available = width - gap
            let stacked = 1 / ratios[1] + 1 / ratios[2]
            let left = min(available * 0.64, max(available * 0.34,
                ((available * stacked + gap) * ratios[0] / (1 + stacked * ratios[0])).rounded()))
            let right = available - left
            let height = (left / ratios[0]).rounded()
            let top = ((height - gap) / ratios[1] / stacked).rounded()
            return [
                CGRect(x: 0, y: 0, width: left, height: height),
                CGRect(x: left + gap, y: 0, width: right, height: top),
                CGRect(x: left + gap, y: top + gap, width: right, height: height - gap - top)
            ]
        }

        let candidates: [[Int]]
        switch ratios.count {
        case 1: candidates = [[1]]
        case 2: candidates = [[2]]
        case 3: candidates = [[1, 2]]
        case 4: candidates = [[2, 2]]
        case 5: candidates = [[2, 3], [3, 2]]
        case 6: candidates = [[3, 3]]
        case 7: candidates = [[3, 2, 2], [2, 3, 2], [2, 2, 3]]
        case 8: candidates = [[2, 3, 3], [3, 2, 3], [3, 3, 2]]
        default: candidates = [[3, 3, 3]]
        }
        func imbalance(_ pattern: [Int]) -> CGFloat {
            var start = 0
            let heights = pattern.map { count in
                defer { start += count }
                return (width - gap * CGFloat(count - 1)) / ratios[start..<(start + count)].reduce(0, +)
            }
            return (heights.max() ?? 0) - (heights.min() ?? 0)
        }
        let rows = candidates.min { imbalance($0) < imbalance($1) } ?? candidates[0]
        var cells: [CGRect] = []
        var y: CGFloat = 0
        for count in rows {
            let row = ratios[cells.count..<(cells.count + count)]
            let available = width - gap * CGFloat(count - 1)
            let sum = row.reduce(0, +)
            let minTile = min(48, floor(available / CGFloat(count)))
            let natural = available / sum
            let preferred = ratios.count == 2 ? max(natural * 1.18, available * 0.55) : natural
            let floorForRow = count > 1 ? available * 0.8 / CGFloat(count) : minTile
            let height = min(width * 1.65, max(minTile, floorForRow.rounded(), preferred.rounded()))
            var offset: CGFloat = 0
            var weight: CGFloat = 0
            for (column, ratio) in row.enumerated() {
                weight += ratio
                let remaining = count - column - 1
                let end = remaining == 0 ? available : min(available - minTile * CGFloat(remaining),
                    max(offset + minTile, (available * weight / sum).rounded()))
                cells.append(CGRect(x: offset + gap * CGFloat(column), y: y, width: end - offset, height: height))
                offset = end
            }
            y += height + gap
        }
        return cells
    }
}

struct ChatAlbumView: View {
    let message: ChatMessage
    let viewer: Int64
    let width: CGFloat
    var retry: () -> Void
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.layoutDirection) private var direction
    @State private var photos: [ChatPhoto] = []
    @State private var failure = false
    @State private var selected: Selection?

    private struct Selection: Identifiable {
        let id: Int
    }

    var body: some View {
        let cells = ChatAlbumLayout.rectangles(width: width, ratios: photos.isEmpty ? [1.5] : photos.map(\.aspect))
        ZStack(alignment: .topLeading) {
            if photos.isEmpty {
                RoundedRectangle(cornerRadius: 16).fill(Theme.brand.opacity(0.10))
                Group {
                    if message.state == .failed || failure {
                        Button {
                            if message.state == .failed { retry() }
                            else { Task { await fetch() } }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .frame(width: 48, height: 48)
                        }
                        .accessibilityLabel(l10n.t(.chatImageRetry))
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                    let cell = cells[index]
                    PlazaRemoteImage(url: photo.thumbnail, refresh: { await fetch() })
                        .frame(width: cell.width, height: cell.height)
                        .clipped()
                        .contentShape(.rect)
                        .onTapGesture { selected = Selection(id: index) }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel(l10n.t(.chatImageMessage))
                        .accessibilityAction { selected = Selection(id: index) }
                        .offset(x: direction == .rightToLeft ? width - cell.maxX : cell.minX, y: cell.minY)
                }
            }
        }
        .frame(width: width, height: cells.map(\.maxY).max() ?? width / 1.5)
        .clipShape(.rect(cornerRadius: 16))
        .task(id: message.state) {
            if message.state == .delivered && photos.isEmpty { await fetch() }
        }
        .fullScreenCover(item: $selected) { selection in
            ChatAlbumViewer(photos: $photos, selected: selection.id, reload: fetch)
        }
    }

    private func fetch() async {
        guard let reference = message.clientMsgId else { failure = true; return }
        do {
            failure = false
            let result = try await ChatPhoto.load(viewer: viewer, author: message.uid, reference: reference)
            guard !Task.isCancelled, plazaCurrentUID() == viewer else { return }
            if !result.isEmpty { photos = result }
            failure = result.isEmpty
        } catch {
            if !Task.isCancelled { failure = true }
        }
    }
}

private struct ChatAlbumViewer: View {
    @Binding var photos: [ChatPhoto]
    @State var selected: Int
    var reload: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            TabView(selection: $selected) {
                ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                    PlazaZoomPage(url: photo.original, refresh: reload).tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 48, height: 48)
                        .background(.black.opacity(0.5), in: .circle)
                }
                .accessibilityLabel(l10n.t(.actionDone))
                Spacer()
                Text("\(selected + 1) / \(photos.count)").font(.caption.monospacedDigit())
                    .padding(10).background(.black.opacity(0.5), in: .capsule)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
        }
        .preferredColorScheme(.dark)
    }
}
