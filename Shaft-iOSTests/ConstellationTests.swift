import SwiftUI
import MetalKit
import XCTest
import simd
@testable import Shaft_iOS

private actor FusionFixture: FusionSource {
    var attempts: [Bool] = []
    let rows: [Illust]
    init(_ rows: [Illust]) { self.rows = rows }

    func corpus(cursor: String?, excludeAI: Bool) async throws -> CorpusWorksPage {
        attempts.append(excludeAI)
        if excludeAI { throw ShaftApiError.http(403) }
        switch cursor {
        case nil: return .init(illusts: [rows[0], rows[1], rows[2]], nextCursor: "one")
        case "one": return .init(illusts: [rows[3], rows[0]], nextCursor: "two")
        default: return .init(illusts: [rows[4]], nextCursor: nil)
        }
    }

    func pixiv(next: String?, partial: Bool) async throws -> IllustResponse {
        if partial { return .init(illusts: [rows[1], rows[5]], nextUrl: nil) }
        return .init(illusts: next == nil ? [rows[0]] : [rows[6]],
                     nextUrl: next == nil ? "https://app-api.pixiv.net/v1/search/illust?offset=30" : nil)
    }
    func supplement() async throws -> [Illust] { [rows[7]] }
}

private actor FusionReplay: FusionSource {
    let snapshot: [Illust]
    let exact: [Illust]
    let partial: [Illust]
    private var offline = false
    private(set) var calls: [String?] = []

    init(snapshot: [Illust], exact: [Illust] = [], partial: [Illust] = []) {
        self.snapshot = snapshot
        self.exact = exact
        self.partial = partial
    }

    func setOffline(_ value: Bool) { offline = value }

    func corpus(cursor: String?, excludeAI: Bool) async throws -> CorpusWorksPage {
        calls.append(cursor)
        if offline { throw URLError(.notConnectedToInternet) }
        return .init(illusts: snapshot, nextCursor: nil)
    }

    func pixiv(next: String?, partial: Bool) async throws -> IllustResponse {
        if offline { throw URLError(.notConnectedToInternet) }
        return .init(illusts: partial ? self.partial : exact, nextUrl: nil)
    }

    func supplement() async throws -> [Illust] {
        if offline { throw URLError(.notConnectedToInternet) }
        return []
    }
}

@MainActor
final class ConstellationTests: XCTestCase {
    private let scope = ConstellationStore.Scope(uid: 0, r18: 0, excludeAI: true)
    private let names = ["星空","水彩","夜景","夕暮れ","雲","幻想","青空","月","透明感","海","水面","花火","宇宙","雪","银河","光"]

    private func chart(_ count: Int = 12) -> StarChart {
        var taste = StarTaste()
        taste.visit([TagStar(tag: "水彩"), TagStar(tag: "雲")], ageDays: 1)
        taste.explored.formUnion(["夜景","海","星空"])
        let stars = names.prefix(count).enumerated().map { i, name in
            TagStar(tag: name, works: 3400 + i * 1150, co: 900 - i * 26, score: Double(20 - i))
        }
        return StarChart(core: TagStar(tag: "風景", translation: "风景", works: 142100), related: stars, taste: taste)
    }

    func testGraphAliasesAndConnectionDeduplication() throws {
        let json = Data(#"""
        {"ok":true,"resolved_tag":"星空","work_count":100,"related":[
          {"name":"星空"},{"name":"海","preview":["http://invalid","https://i.pximg.net/sea"],"score":2.1},
          {"name":"夜景","aliases":["night"],"co_count":87},{"name":" 夜景 "},{"name":"雲"}]}
        """#.utf8)
        let response = try JSONDecoder().decode(StarResponse.self, from: json)
        let nodes = try XCTUnwrap(response.related).compactMap(\.star)
        var taste = StarTaste()
        taste.explored.insert("night")
        var chart = StarChart(core: nodes[0], related: nodes, taste: taste)
        XCTAssertEqual(chart.core.preview?.scheme, "https")
        XCTAssertEqual(chart.nodes.map(\.tag), ["星空","海","夜景","雲"])
        XCTAssertEqual(chart.lit, 1)
        XCTAssertEqual(chart.fog, 2)
        chart.connect(["海": [nodes[2], nodes[2]], "夜景": [nodes[1]]])
        XCTAssertEqual(chart.edges.count, 4)
        XCTAssertTrue(TagStar.isNoise("10000users入り"))
        XCTAssertEqual(TagStar.count(11250), "1.1万")
        XCTAssertEqual(RankAccessSpec(.tagConstellation())?.tier, .max)
        for (resource, tier) in [("related", RankMembership.max), ("suggest", .pro)] {
            let url = try XCTUnwrap(URL(string: "https://pixshaft.com/v1/tags/" + resource))
            XCTAssertEqual(ShaftApiV2Client.requiredRankTier(url), tier)
        }
    }

    func testExplorationAndLocalChartStayScoped() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let star = TagStar(tag: " 夜景 ", translation: "Night")
        let store = StarDiscoveries(uid: 22, defaults: defaults)
        store.save(star)
        store.save(star)
        XCTAssertEqual(store.keys, ["夜景","night"])
        XCTAssertTrue(StarDiscoveries(uid: 23, defaults: defaults).keys.isEmpty)
        var taste = StarTaste()
        taste.visit([star, star, TagStar(tag: "星空"), TagStar(tag: "illust")], ageDays: 1)
        taste.bookmark(TagStar(tag: "海"), count: 30)
        XCTAssertEqual(taste.souls.first?.tag, "海")
        let local = try XCTUnwrap(taste.fallback(star))
        XCTAssertTrue(local.local)
        XCTAssertEqual(local.nodes.count, 2)
        XCTAssertEqual(local.nodes.last?.co, 1)
        var trail: [TagStar] = []
        for name in names { trail = ConstellationStore.nextTrail(trail, TagStar(tag: name)) }
        XCTAssertEqual(trail.count, 8)
        XCTAssertEqual(ConstellationStore.nextTrail(trail, trail[2]), Array(trail.prefix(3)))
    }

    func testCameraAndFusionContact() throws {
        let graph = chart(16)
        let sim = StarOrbits()
        sim.bind(graph)
        XCTAssertEqual(sim.zoom, 0.56)
        let p = SIMD2<Double>(64, -123)
        let world = sim.world(p)
        sim.pinch(1.6, at: p)
        XCTAssertLessThan(distance(sim.screen(world), p), 0.0001)
        sim.pan(SIMD2<Double>(70, -45))
        let before = sim.screen(sim.bodies[1].p)
        XCTAssertEqual(sim.hit(before), 1)
        let hop = StarChart(core: graph.nodes[1], related: [graph.core], taste: StarTaste())
        sim.bind(hop)
        XCTAssertLessThan(distance(sim.screen(sim.bodies[0].p), before), 0.0001)
        for _ in 0..<150 { sim.step(1 / 60) }
        sim.drag(1, to: sim.screen(.zero))
        for _ in 0..<18 { sim.step(1 / 60) }
        let contact = try XCTUnwrap(sim.release())
        XCTAssertEqual(contact.to, 0)
        XCTAssertNil(sim.release())
        sim.burst(contact)
        XCTAssertFalse(sim.waves.isEmpty)
        for _ in 0..<120 { sim.step(1 / 60) }
        XCTAssertTrue(sim.waves.isEmpty)
        sim.pinch(99, at: .zero)
        XCTAssertEqual(sim.zoom, 2.15)
        sim.pinch(0.001, at: .zero)
        XCTAssertEqual(sim.zoom, 0.4)
    }

    func testFusionPreservesBothCursorsAndFiltersFallback() async throws {
        let data = Data(#"""
        [{"id":1,"tags":[{"name":"A"},{"name":"B"}],"total_bookmarks":5},
         {"id":2,"tags":[{"name":"A"},{"name":"B"}],"x_restrict":1},
         {"id":3,"tags":[{"name":"A"}]},
         {"id":4,"tags":[{"name":"A"},{"name":"blue"}],"total_bookmarks":20},
         {"id":5,"tags":[{"name":"A"},{"name":"B"}]},
         {"id":6,"illust_ai_type":2},{"id":7},{"id":8}]
        """#.utf8)
        let source = FusionFixture(try JSONDecoder().decode([Illust].self, from: data))
        let pair = StarPair(a: TagStar(tag: "A", works: 5000), b: TagStar(tag: "B", aliases: ["Blue"], works: 32))
        XCTAssertEqual(pair.drive.0.tag, "B")
        let fusion = StarFusion(pair: pair, scope: .init(uid: 1, r18: 0, excludeAI: true), source: source)
        await fusion.load()
        XCTAssertEqual(fusion.works.map(\.id), [4,1])
        XCTAssertTrue(fusion.hasMore)
        await fusion.load()
        let attempts = await source.attempts
        XCTAssertEqual(attempts, [true,false,false,false])
        XCTAssertEqual(Set(fusion.works.map(\.id)), [1,4,5,7])
        XCTAssertEqual(fusion.exactCount, 4)
        XCTAssertFalse(fusion.hasMore)
        XCTAssertNil(StarFusion.validNext("https://example.org/v1/search/illust"))
        XCTAssertNil(StarFusion.validNext("https://app-api.pixiv.net/v1/other"))
    }

    func testFailedRefreshCanRetryAfterLastPage() async throws {
        let rows = try JSONDecoder().decode([Illust].self, from: Data(
            #"[{"id":23,"tags":[{"name":"海"},{"name":"空"}]}]"#.utf8))
        let source = FusionReplay(snapshot: rows)
        let pair = StarPair(a: TagStar(tag: "海"), b: TagStar(tag: "空"))
        let fusion = StarFusion(pair: pair, scope: scope, source: source)
        await fusion.load()
        XCTAssertFalse(fusion.hasMore)
        await source.setOffline(true)
        await fusion.load(reset: true)
        XCTAssertTrue(fusion.failed)
        XCTAssertEqual(fusion.works.map(\.id), [23])
        await source.setOffline(false)
        await fusion.load()
        let calls = await source.calls
        XCTAssertEqual(calls, [nil, nil, nil])
        XCTAssertFalse(fusion.failed)
        XCTAssertEqual(fusion.page, 2)
    }

    func testFusionUsesAccountStateAndCountsOnlyTrueIntersections() async throws {
        let rows = try JSONDecoder().decode([Illust].self, from: Data(#"""
        [{"id":1,"tags":[{"name":"海"},{"name":"空"}],"is_bookmarked":false},
         {"id":1,"tags":[{"name":"海"},{"name":"空"}],"is_bookmarked":true},
         {"id":2,"tags":[{"name":"深海"},{"name":"星空"}]},
         {"id":3,"tags":[{"name":"海"},{"name":"sky"}]}]
        """#.utf8))
        let source = FusionReplay(snapshot: [rows[0]], exact: [rows[1]], partial: [rows[2], rows[3]])
        let pair = StarPair(a: TagStar(tag: "海"), b: TagStar(tag: "空", aliases: ["sky"]))
        let fusion = StarFusion(pair: pair, scope: .init(uid: 88, r18: 0, excludeAI: false), source: source)
        await fusion.load()
        XCTAssertEqual(fusion.works.count, 3)
        XCTAssertEqual(fusion.works.first { $0.id == 1 }?.isBookmarked, true)
        XCTAssertEqual(fusion.exactCount, 2)
    }

    func testWarpCannotSelectAnOldSatelliteDuringTransition() {
        let graph = chart()
        let store = ConstellationStore(scope: scope, chart: graph)
        store.select(graph.nodes[1])
        XCTAssertNotNil(store.focused)
        store.warp(graph.core)
        store.select(graph.nodes[1])
        XCTAssertNil(store.focused)
    }

    func testSavedChannelKeepsBothTagsAndOwner() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = VaultChannelStore(defaults: defaults, uid: { 88 })
        let pair = StarPair(a: TagStar(tag: "星空"), b: TagStar(tag: "風景"))
        let other = StarFusion(pair: pair, scope: scope, source: FusionFixture([]))
        other.save(to: store)
        XCTAssertTrue(other.saveFailed)
        XCTAssertTrue(store.items.isEmpty)
        let fusion = StarFusion(pair: pair, scope: .init(uid: 88, r18: 0, excludeAI: true), source: FusionFixture([]))
        fusion.save(to: store)
        XCTAssertEqual(fusion.savedName, pair.title)
        store.reload()
        XCTAssertEqual(store.items.first?.tags, ["星空","風景"])
        XCTAssertEqual(store.items.first?.excludeAI, true)
    }

    func testOrbitFramePacingDuringDrag() async throws {
        let orbits = StarOrbits()
        let graph = chart(16)
        let canvas = ConstellationCanvas(graph: graph, orbits: orbits, focused: nil, sonar: false,
                                         paused: false, copy: .init(tag: "zh-Hans"), contact: .constant(nil),
                                         tap: { _ in }, fuse: { _, _ in })
        let host = UIHostingController(rootView: canvas.ignoresSafeArea())
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .normal + 1
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(800))
        func surface(in view: UIView) -> MTKView? {
            if let metal = view as? MTKView { return metal }
            for child in view.subviews {
                if let metal = surface(in: child) { return metal }
            }
            return nil
        }
        let view = try XCTUnwrap(surface(in: host.view))
        let renderer = try XCTUnwrap(view.delegate)
        let replay = OrbitDragReplay(orbits: orbits, renderer: renderer)
        view.delegate = replay
        defer { view.delegate = renderer }
        let link = CADisplayLink(target: replay, selector: #selector(OrbitDragReplay.update))
        link.preferredFramesPerSecond = window.screen.maximumFramesPerSecond
        link.add(to: .main, forMode: .common)
        defer { link.invalidate() }
        try await Task.sleep(for: .seconds(3))
        link.invalidate()
        view.delegate = renderer
        try await Task.sleep(for: .milliseconds(100))
        let samples = replay.frameIntervals.sorted()
        XCTAssertFalse(samples.isEmpty)
        guard let worst = samples.last else { return }
        print("ORBIT_DRAG frames=\(samples.count) p95_ms=\(samples[samples.count * 95 / 100]) worst_ms=\(worst)")
        let times = replay.presentations.sorted()
        #if !targetEnvironment(simulator)
        XCTAssertGreaterThan(times.count, 1, "Expected on-screen Metal drawables")
        #endif
        guard let first = times.first, let last = times.last, last > first else { return }
        let gaps = zip(times.dropFirst(), times).map { ($0 - $1) * 1000 }.sorted()
        let fps = Double(gaps.count) / (last - first)
        print("ORBIT_PRESENT count=\(times.count) duration=\(last-first) fps=\(fps) maxHz=\(window.screen.maximumFramesPerSecond) p95_ms=\(gaps[gaps.count * 95 / 100]) worst_ms=\(gaps.last ?? 0)")
    }

    func testStarLayouts() async throws {
        let graph = chart()
        try await snapshot("constellation", ConstellationScreen(scope: scope, initialTag: nil, chart: graph))
        let fusion = StarFusion(pair: .init(a: graph.core, b: graph.nodes[1]), scope: scope, source: FusionFixture([]))
        try await snapshot("fusion", ZStack {
            StarInk.midnight.ignoresSafeArea()
            FusionCard(fusion: fusion, copy: VaultCopy(tag: "zh-Hans"), open: {}, close: {})
        }.foregroundStyle(.white), delay: 1450)
    }

    private func snapshot(_ name: String, _ screen: some View, width: CGFloat = 390, delay: Int = 650) async throws {
        AppFonts.register()
        let language = OnboardingStore()
        language.chosenTag = "zh-Hans"
        let root = NavigationStack { screen }.environment(language).environment(\.scenePhase, .active)
        let host = UIHostingController(rootView: root)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 844))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(delay))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
            host.view.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

@MainActor private final class OrbitDragReplay: NSObject, MTKViewDelegate {
    let orbits: StarOrbits
    private let renderer: MTKViewDelegate
    private(set) var presentations: [CFTimeInterval] = []
    private var last: CFTimeInterval?
    private var time = 0.0
    var frameIntervals: [Double] = []
    init(orbits: StarOrbits, renderer: MTKViewDelegate) {
        self.orbits = orbits
        self.renderer = renderer
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        renderer.mtkView(view, drawableSizeWillChange: size)
    }

    func draw(in view: MTKView) {
        // The simulator SDK only exposes the display-link timing, not presentation callbacks.
        #if !targetEnvironment(simulator)
        view.currentDrawable?.addPresentedHandler { [weak self] drawable in
            let time = drawable.presentedTime
            if time > 0 { Task { @MainActor in self?.presentations.append(time) } }
        }
        #endif
        renderer.draw(in: view)
    }

    @objc func update(_ link: CADisplayLink) {
        let t = link.timestamp
        orbits.drag(2, to: .init(120 * sin(t * 4), 160 * cos(t * 5)))
        if time != orbits.time {
            if let last { frameIntervals.append((t - last) * 1000) }
            last = t
            time = orbits.time
        }
    }
}
