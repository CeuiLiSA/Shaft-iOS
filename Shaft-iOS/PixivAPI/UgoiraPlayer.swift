import SwiftUI
import UIKit
import zlib

// MARK: - Decoded animation

/// Decoded ugoira animation: ordered frames with their display durations.
struct UgoiraAnimation: Sendable {
    struct Frame: Sendable {
        let image: UIImage
        let duration: Double  // seconds
    }
    let frames: [Frame]
}

/// One decoded frame as raw bytes + delay — `Sendable` so the heavy
/// download/unzip work can run off the main actor before we make UIImages.
private struct UgoiraFrameData: Sendable {
    let data: Data
    let duration: Double
}

private struct UgoiraFrameRef: Sendable {
    let file: String
    let delayMs: Int
}

// MARK: - Loader

/// Loads + decodes a Pixiv ugoira: fetch the frame manifest, download the
/// zip, unpack each frame, and pair it with its delay. Mirrors Shaft's
/// `FragmentSingleUgora`. Ugoira zips store each frame as an individual image
/// (usually a JPEG stored without compression).
@MainActor
@Observable
final class UgoiraLoader {
    enum LoadState {
        case idle, loading, ready(UgoiraAnimation), failed(String)
    }
    private(set) var state: LoadState = .idle

    @ObservationIgnored private let loadAnimation: @MainActor () async throws -> UgoiraAnimation
    @ObservationIgnored private var loadID: UUID?
    @ObservationIgnored private var lastRequest: Int?

    convenience init(illustId: Int64) {
        let api = PixivAPI.make(tokenProvider: AuthTokenProvider.shared)
        self.init { try await Self.fetchAnimation(illustId: illustId, api: api) }
    }

    init(loadAnimation: @escaping @MainActor () async throws -> UgoiraAnimation) {
        self.loadAnimation = loadAnimation
    }

    func load(request: Int) async {
        guard !Task.isCancelled else { return }
        if case .ready = state { return }
        if case .failed = state, lastRequest == request { return }

        // The view task owns this request. A new appearance can start before
        // the cancelled task finishes unwinding, so only the latest load commits.
        let id = UUID()
        loadID = id
        lastRequest = request
        state = .loading
        do {
            let animation = try await loadAnimation()
            try Task.checkCancellation()
            guard loadID == id else { return }
            state = animation.frames.isEmpty ? .failed("No frames") : .ready(animation)
        } catch {
            guard loadID == id else { return }
            state = Task.isCancelled ? .idle : .failed(error.localizedDescription)
        }
    }

    private static func fetchAnimation(illustId: Int64, api: PixivAPI) async throws -> UgoiraAnimation {
        let meta = try await api.ugoiraMetadata(illustId).ugoiraMetadata
        try Task.checkCancellation()
        guard let zipString = meta.zipUrls?.medium ?? meta.zipUrls?.large ?? meta.zipUrls?.original,
              let zipURL = URL(string: zipString) else { throw URLError(.badURL) }
        let order = meta.frames.map { UgoiraFrameRef(file: $0.file ?? "", delayMs: $0.delay ?? 100) }
        // Pre-rasterize off the main actor so playback only swaps bitmaps.
        let decode = Task.detached(priority: .userInitiated) {
            let frameDatas = try await fetchAndUnpack(zipURL: zipURL, order: order)
            let frames = try frameDatas.compactMap { frame -> UgoiraAnimation.Frame? in
                try Task.checkCancellation()
                guard let image = UIImage(data: frame.data) else { return nil }
                return .init(image: image.preparingForDisplay() ?? image, duration: frame.duration)
            }
            return UgoiraAnimation(frames: frames)
        }
        return try await withTaskCancellationHandler {
            try await decode.value
        } onCancel: {
            decode.cancel()
        }
    }

    /// Download the zip and unpack the frames named in `order`, off the main
    /// actor. Returns frames in playback order.
    private nonisolated static func fetchAndUnpack(zipURL: URL, order: [UgoiraFrameRef]) async throws -> [UgoiraFrameData] {
        let (data, _) = try await DirectConnection.data(
            for: .pixivImage(zipURL), using: DirectConnection.shared,
            directConnect: DirectConnection.imageDirectConnectAtLaunch)
        try Task.checkCancellation()
        let files = try ZipReader.unpackAll(data)
        return order.compactMap { ref in
            guard let bytes = files[ref.file] else { return nil }
            return UgoiraFrameData(data: bytes, duration: Double(max(ref.delayMs, 10)) / 1000.0)
        }
    }
}

// MARK: - Minimal in-memory ZIP reader (stored + deflate)

/// Parses a ZIP archive entirely in memory. Reads the central directory once,
/// then slices each entry's data from the local headers. Supports the only
/// two methods ugoira archives use: stored (0) and deflate (8).
enum ZipReader {
    enum ZipError: Error { case notZip, corrupt, tooLarge }

    static func unpackAll(_ data: Data) throws -> [String: Data] {
        var result: [String: Data] = [:]
        try forEachFile(in: data) { name, bytes in result[name] = bytes }
        return result
    }

    /// Visits one decompressed entry at a time. Sizes and CRCs are verified
    /// before a caller writes any entry to disk.
    static func forEachFile(in data: Data, totalLimit: Int = 512 * 1024 * 1024,
                            _ visit: (String, Data) throws -> Void) throws {
        guard data.count >= 22 else { throw ZipError.notZip }
        let start = data.startIndex
        func u16(_ i: Int) -> Int { Int(data[start + i]) | (Int(data[start + i + 1]) << 8) }
        func u32(_ i: Int) -> Int { u16(i) | (u16(i + 2) << 16) }
        func member(_ offset: Int, _ count: Int) -> Data {
            data[(start + offset)..<(start + offset + count)]
        }
        let end = stride(from: data.count - 22, through: max(0, data.count - 65_557), by: -1).first {
            u32($0) == 0x06054b50 && $0 + 22 + u16($0 + 20) == data.count
        }
        guard let end, u16(end + 4) == 0, u16(end + 6) == 0,
              u16(end + 8) == u16(end + 10) else { throw ZipError.notZip }
        let count = u16(end + 10)
        var cursor = u32(end + 16)
        guard count < 16_384, cursor + u32(end + 12) == end else { throw ZipError.tooLarge }
        let centralStart = cursor
        var total = 0
        var names = Set<String>()
        for _ in 0..<count {
            try Task.checkCancellation()
            guard cursor + 46 <= end, u32(cursor) == 0x02014b50 else { throw ZipError.corrupt }
            let flags = u16(cursor + 8)
            let method = u16(cursor + 10)
            let checksum = u32(cursor + 16)
            let compressed = u32(cursor + 20)
            let size = u32(cursor + 24)
            let nameLength = u16(cursor + 28)
            let offset = u32(cursor + 42)
            let nameStart = cursor + 46
            cursor = nameStart + nameLength + u16(cursor + 30) + u16(cursor + 32)
            guard cursor <= end, flags & 1 == 0, method == 0 || method == 8,
                  let name = String(data: member(nameStart, nameLength), encoding: .utf8),
                  names.insert(name).inserted,
                  offset + 30 <= centralStart, u32(offset) == 0x04034b50,
                  u16(offset + 8) == method, nameLength == u16(offset + 26) else { throw ZipError.corrupt }
            let dataStart = offset + 30 + nameLength + u16(offset + 28)
            guard dataStart + compressed <= centralStart,
                  member(offset + 30, nameLength) == member(nameStart, nameLength) else { throw ZipError.corrupt }
            total += size
            guard size <= 128 * 1024 * 1024, total <= totalLimit else { throw ZipError.tooLarge }
            let payload = member(dataStart, compressed)
            let bytes = method == 0 ? payload : try inflate(payload, size: size)
            guard bytes.count == size, Self.checksum(bytes) == UInt32(checksum) else { throw ZipError.corrupt }
            if !name.hasSuffix("/") { try visit(name, bytes) }
        }
        guard cursor == end else { throw ZipError.corrupt }
    }

    static func checksum(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { UInt32(crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt(data.count))) }
    }

    private static func inflate(_ input: Data, size: Int) throws -> Data {
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw ZipError.corrupt
        }
        defer { inflateEnd(&stream) }
        // One extra byte lets zlib consume the end marker and exposes a stream
        // that expands beyond the size its central directory declared.
        let capacity = size + 1
        var output = Data(count: capacity)
        let status = input.withUnsafeBytes { source in
            output.withUnsafeMutableBytes { destination in
                stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(input.count)
                stream.next_out = destination.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(capacity)
                return zlib.inflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END, stream.total_out == size, stream.avail_in == 0 else { throw ZipError.corrupt }
        output.removeLast()
        return output
    }
}

// MARK: - Views

/// Loops the decoded frames respecting each frame's delay. Cancels its driver
/// task automatically when it leaves the hierarchy.
struct AnimatedUgoiraView: View {
    let animation: UgoiraAnimation
    var contentMode: ContentMode = .fit

    @State private var index = 0

    var body: some View {
        Image(uiImage: animation.frames[min(index, animation.frames.count - 1)].image)
            .resizable()
            .aspectRatio(contentMode: contentMode)
            .task {
                guard animation.frames.count > 1 else { return }
                // Absolute deadlines, not sleep-per-frame: per-frame sleep
                // error would accumulate and slow the loop over time.
                let clock = ContinuousClock()
                var deadline = clock.now
                while !Task.isCancelled {
                    let dur = animation.frames[min(index, animation.frames.count - 1)].duration
                    deadline = deadline.advanced(by: .seconds(max(dur, 0.01)))
                    try? await clock.sleep(until: deadline, tolerance: .milliseconds(2))
                    if Task.isCancelled { break }
                    index = (index + 1) % animation.frames.count
                }
            }
    }
}

/// Drop-in animated ugoira surface. Shows the static fallback frame while the
/// zip downloads/decodes, then swaps to the looping animation. Falls back to
/// the static image if the manifest or zip can't be loaded.
struct UgoiraView: View {
    let illustId: Int64
    let fallbackURL: URL?
    var contentMode: ContentMode = .fit
    let scale: CGFloat
    let offset: CGSize
    let onTap: (() -> Void)?

    @Environment(OnboardingStore.self) private var l10n
    @State private var settings = AppSettingsStore.shared
    @State private var loader: UgoiraLoader
    @State private var playRequest = 0

    init(
        illustId: Int64,
        fallbackURL: URL?,
        contentMode: ContentMode = .fit,
        scale: CGFloat = 1,
        offset: CGSize = .zero,
        onTap: (() -> Void)? = nil
    ) {
        self.illustId = illustId
        self.fallbackURL = fallbackURL
        self.contentMode = contentMode
        self.scale = scale
        self.offset = offset
        self.onTap = onTap
        _loader = State(wrappedValue: UgoiraLoader(illustId: illustId))
    }

    var body: some View {
        let autoPlay = settings.autoPlayUgoira
        let request = autoPlay || playRequest > 0 ? playRequest : nil
        let alignment: Alignment = settings.ugoiraPlayButtonPosition == 1 ? .bottom : .center
        ZStack {
            Group {
                switch loader.state {
                case .ready(let anim):
                    AnimatedUgoiraView(animation: anim, contentMode: contentMode)
                default:
                    PixivAsyncImage(url: fallbackURL, contentMode: contentMode)
                }
            }
            .scaleEffect(scale)
            .offset(offset)
            .allowsHitTesting(false)

            switch loader.state {
            case .loading:
                ProgressView()
                    .padding(8)
                    .background(.black.opacity(0.35), in: .circle)
                    .allowsHitTesting(false)
            case .idle where !autoPlay, .failed:
                playButton(alignment) { playRequest += 1 }
            default:
                EmptyView()
            }
        }
        .contentShape(.rect)
        .gesture(TapGesture().onEnded { onTap?() }, including: onTap == nil ? .none : .all)
        .task(id: request) {
            if let request { await loader.load(request: request) }
        }
    }

    private func playButton(_ alignment: Alignment, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "play.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(.black.opacity(0.6), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(l10n.t(.slideshowPlay))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .padding(.bottom, alignment == .bottom ? 24 : 0)
    }
}
