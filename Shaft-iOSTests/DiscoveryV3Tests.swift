import SwiftUI
import XCTest
@testable import Shaft_iOS

@MainActor
final class DiscoveryV3Tests: XCTestCase {
    func testAllowedTagsOverrideOnlyTagMutes() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let mute = MuteStore(defaults: defaults)
        mute.setHideR18(true)
        XCTAssertTrue(mute.isTagNameMuted("R-18"))
        mute.mutedTags = ["X"]
        mute.mutedUserIDs = [77]
        mute.applyAllowedTag("y", effective: true)
        XCTAssertFalse(mute.isTagNameMuted("Y"))
        let works = try JSONDecoder().decode([Illust].self, from: Data(#"""
        [{"id":1,"tags":[{"name":"X"}]},
         {"id":2,"tags":[{"name":"X"},{"name":"Y"}]},
         {"id":3,"tags":[{"name":"Y"}],"x_restrict":1},
         {"id":4,"tags":[{"name":"Y"}],"user":{"id":77}},
         {"id":5,"tags":[{"name":"Y"}],"illust_ai_type":2}]
        """#.utf8))
        XCTAssertEqual(mute.filter(works, hideAI: true).map(\.id), [2])
        let adapter = MutesSyncAdapter(muteStore: mute, defaults: defaults)
        let records = await adapter.readAllLocal()
        XCTAssertTrue(records.contains { $0.entityKey == "allow:y" })
        await adapter.applyRemote([SyncRecord(collection: "mutes", entityKey: "allow:y", deleted: false,
            payloadJSON: #"{"kind":"tag_allow","name":"y","effective":false,"regex":false}"#)])
        XCTAssertTrue(mute.filter(works, hideAI: true).isEmpty)
        XCTAssertEqual(MuteStore(defaults: defaults).pausedAllowedTags, ["y"])
        mute.mergeBackup(users: [], tags: [], allowed: ["Y"], illusts: [], novels: [])
        XCTAssertEqual(mute.allowedTags, ["Y"])
        XCTAssertTrue(mute.pausedAllowedTags.isEmpty)
        let mergedRecords = await adapter.readAllLocal().filter { $0.entityKey == "allow:y" }
        XCTAssertEqual(mergedRecords.count, 1)
        XCTAssertEqual(SyncJSONValue.parse(mergedRecords.first?.payloadJSON)?.objectValue?["effective"]?.boolValue, true)
        await adapter.applyRemote([SyncRecord(collection: "mutes", entityKey: "allow:y", deleted: true, payloadJSON: nil)])
        XCTAssertTrue(MuteStore(defaults: defaults).pausedAllowedTags.isEmpty)
        XCTAssertTrue(MuteStore(defaults: defaults).allowedTags.isEmpty)
    }

    func testAndroidAllowedTagsAndHapticsImport() throws {
        let data = Data(#"""
        {"settings":{"hapticControlsEnable":false,"hapticGesturesEnable":true},
         "muteEntityList":[{"id":1,"type":5,"tagJson":"{\"name\":\"猫\"}"},
                           {"id":2,"type":5,"tagJson":"{\"name\":\"犬\",\"effective\":false}"}]}
        """#.utf8)
        let prepared = try ShaftBackupBridge.prepare(ShaftBackupCodec.decode(data))
        XCTAssertEqual(prepared.allowedTags, ["猫"])
        XCTAssertEqual(prepared.nativeSettings["st_hapticControlsEnable"], .bool(false))
        XCTAssertEqual(prepared.nativeSettings["st_hapticGesturesEnable"], .bool(true))
    }

    func testVaultFiltersAndEntitlements() throws {
        let filter = VaultFilters(kind: "novel", sort: "shelf", minimum: 5000, excludeAI: true)
        XCTAssertTrue(VaultFilters().previewable)
        XCTAssertFalse(filter.previewable)
        let artist = VaultQuery.corpus(.artist(42), filter).parameters(r18: 0, cursor: "a+b")
        XCTAssertEqual(artist, ["kind":"novel", "sort":"popular", "artist":"42", "min_bookmarks":"5000",
                                "limit":"30", "ai":"exclude", "r18":"0", "cursor":"a+b"])
        XCTAssertEqual(VaultQuery.corpus(.keyword("blue sky"), filter).parameters(r18: 0, cursor: nil)["sort"], "shelf")
        var options = VaultSearchFilters(kind: "novel", rating: "r18", ai: "only", length: "long")
        XCTAssertNil(options.parameters["ai"])
        XCTAssertEqual(options.required, .pro)
        options.kind = "manga"
        XCTAssertNil(options.parameters["length"])
        XCTAssertEqual(options.required, .free)
        options.time = "year"
        XCTAssertEqual(options.required, .max)
        options.time = "month"
        XCTAssertEqual(options.required, .pro)
        XCTAssertEqual(VaultQuery.works("q", options).parameters(r18: 0, cursor: nil)["restrict"], "sfw")
        XCTAssertEqual(RankAccessSpec(.vaultSearch())?.tier, .pro)
        for board in DiscoveryRank.allCases {
            let spec = try XCTUnwrap(RankAccessSpec(.discoveryRank(board)))
            XCTAssertEqual(spec.tier, .max)
            XCTAssertEqual(spec.limit, 30)
        }
    }

    func testPagingAndTicketOrigin() {
        let query = VaultQuery.artists("q", average: false)
        let base = ShaftEventsConfig.baseURL.absoluteString
        let good = base + query.path + "?offset=30"
        XCTAssertEqual(query.validNext(good), good)
        for bad in ["https://other.example" + query.path + "?offset=30", good + "&offset=60",
                    base + "/wrong?offset=30", base + query.path + "?offset=10001", base + query.path + "?offset=-1"] {
            XCTAssertNil(query.validNext(bad))
        }
        XCTAssertEqual(ShaftApiV2Client.requiredRankTier(URL(string: "https://pixshaft.com/v1/corpus/works")!), .max)
        XCTAssertTrue(ShaftApiV2Client.requiresRankTicket(URL(string: "https://pixshaft.com/v1/corpus/works")!))
        XCTAssertFalse(ShaftApiV2Client.requiresRankTicket(URL(string: "https://pixshaft.com:9000/v1/corpus/works")!))
        XCTAssertFalse(ShaftApiV2Client.requiresRankTicket(URL(string: "https://pixshaft.com/v1/discover/rank-covers")!))
        XCTAssertNil(ShaftApiV2Client.requiredRankTier(URL(string: good)!))
        XCTAssertEqual(ShaftApiV2Client.requiredRankTier(URL(string: good + "&sort=avg")!), .max)
        XCTAssertEqual(ShaftApiV2Client.requiredRankTier(URL(string: base + "/api/v1/discover/most-bookmarked?month=2026-01")!), .pro)
        XCTAssertEqual(ShaftApiV2Client.requiredRankTier(URL(string: base + "/api/v1/discover/most-bookmarked?year=2026")!), .max)
        XCTAssertEqual(ShaftApiV2Client.requiredRankTier(URL(string: base + "/api/v1/discover/wallpapers")!), .pro)
        XCTAssertNil(ShaftApiV2Client.requiredRankTier(URL(string: base + "/api/v1/discover/most-bookmarked?q=sky")!))
    }

    func testMixedPageAndDeduplication() throws {
        let data = Data(#"{"illusts":[{"id":12,"is_bookmarked":true},{"id":12},{"id":0}],"preview":true,"next_cursor":"abc"}"#.utf8)
        let raw = try ShaftApiV2Client.decodeVault(data, query: .corpus(.all, .init()))
        var page = VaultPage()
        page.append(raw)
        page.append(raw)
        XCTAssertEqual(page.illusts.map(\.id), [12])
        XCTAssertEqual(page.illusts.first?.isBookmarked, false)
        XCTAssertTrue(page.preview)
        XCTAssertEqual(page.next, "abc")
        let rank = try ShaftApiV2Client.decodeVault(Data(#"{"items":[{"bean":{"id":9},"badge_text":"82%"}]}"#.utf8),
                                                   query: .rank(.conversion, "gem"))
        XCTAssertEqual(rank.badges[9], "82%")
    }

    func testChannelsKeepSpacesAndSeparateUsers() throws {
        XCTAssertFalse(VaultPolicy.terms.isEmpty)
        XCTAssertFalse(VaultQuery.validText("x\u{7f}", limit: 128))
        XCTAssertFalse(VaultQuery.validText(String(repeating: "😀", count: 33), limit: 64))
        let suite = "test-vault-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var uid: Int64 = 9
        let store = VaultChannelStore(defaults: defaults, uid: { uid })
        let channel = VaultChannel(tags: ["  blue sky  ", "blue sky", ""] + (1...15).map { "flower\($0)" })
        XCTAssertTrue(store.save(channel))
        XCTAssertEqual(store.items.first?.tags.count, 12)
        XCTAssertEqual(store.items.first?.name, "blue sky")
        uid = 42
        XCTAssertFalse(store.save(channel))
        store.reload()
        XCTAssertTrue(store.items.isEmpty)
        uid = 9
        store.reload()
        XCTAssertEqual(store.items.first?.id, channel.id)
        store.delete(channel)
        XCTAssertTrue(store.items.isEmpty)
    }

    func testRankCoverSelectionAndCatalog() {
        let candidates = ["https://a.example/a", "https://a.example/b", "http://a.example/c", "https://a.example/limit_x.png"]
            .enumerated().map { RankCover(id: Int64($0.offset + 1), user_id: nil, ai_type: 0, square_medium: $0.element) }
        let result = RankCover.resolve(["a":candidates, "b":candidates, "c":Array(candidates.suffix(2))],
                                       order: ["a","b","c"], allowed: { _, _ in true })
        XCTAssertEqual(result["a"], candidates[0].url)
        XCTAssertEqual(result["b"], candidates[1].url)
        XCTAssertNil(result["c"])
        XCTAssertEqual(DiscoveryRanks.catalog.map(\.count), [4, 5, 5, 5, 3])
        XCTAssertEqual(Set(DiscoveryRanks.catalog.flatMap { $0.map(\.id) }).count, 22)
        XCTAssertEqual(DiscoveryRanks.catalog[3].first?.route, .tagConstellation())
        XCTAssertEqual(DiscoveryRanks.catalog[2].first?.id, "artist_hub")
    }

    func testArtlistFiltersAndTranslations() throws {
        let filter = ArtlistBrowseFilter(text: "A #1", group: 0, rating: "sfw", sort: "recent")
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: filter.query.map { ($0.name, $0.value ?? "") }),
                       ["q":"A #1", "groupId":"0", "rating":"sfw", "sort":"recent"])
        let page = try JSONDecoder().decode(ArtlistPage.self, from: Data(#"{"items":[],"nextOffset":30,"totalCount":44}"#.utf8))
        XCTAssertEqual(page.nextOffset, 30)
        XCTAssertEqual(page.totalCount, 44)
        for language in ["zh-Hans","zh-Hant","en","ja","ko","ru","tr"] {
            let copy = VaultCopy(tag: language)
            for key in ["corpus_hub_title","rank_gate_benefit_daily_recommendations","discover_rank_tab_artists",
                        "corpus_search_gate_title","drawer_section_contact_developer"] {
                XCTAssertNotEqual(copy(key), key)
            }
            for rank in DiscoveryRank.allCases {
                for key in rank.options.map({ rank.rawValue + "_tab_" + $0 }) {
                    XCTAssertNotEqual(copy(key), key)
                }
            }
        }
    }

    func testShowcaseLayouts() async throws {
        let language = OnboardingStore()
        language.chosenTag = "zh-Hans"
        let screens: [(String, AnyView)] = [
            ("rank-novel", AnyView(DiscoveryRankPage(rank: .novel))),
            ("rank-series", AnyView(DiscoveryRankPage(rank: .series))),
            ("vault", AnyView(VaultHub())),
            ("vaultsearch", AnyView(VaultSearch(initial: "", artists: false))),
            ("vaultstats", AnyView(VaultPanorama(stats: VaultStats(windows: [
                "week": .init(total_events: 761000, active_clients: 19000),
                "month": .init(total_events: 3297000, active_clients: 50000),
                "day": .init(total_events: 105000, active_clients: 3000)
            ], last_aggregate_at: nil), failed: false, channels: 2, tagCount: 200, create: {}, retry: {}))),
            ("artlist", AnyView(ArtlistCatalogView(isMine: false))),
            ("artist", AnyView(VaultHub(selector: .artist(42), name: "A very long display name · 插画家"))),
            ("channel", AnyView(VaultChannelEditor(store: VaultChannelStore(),
                                                   channel: VaultChannel(name: "Illustration", tags: ["blue sky", "風景"]),
                                                   suggestions: ["光", "山", "海", "夜景"])))
        ]
        for (name, content) in screens {
            let width: CGFloat = ["artist", "rank-novel"].contains(name) ? 320 : 390
            let height: CGFloat = 844
            let view = NavigationStack { content }.environment(language)
                .environment(\.colorScheme, ["artist", "channel", "rank-series"].contains(name) ? .dark : .light)
            let host = UIHostingController(rootView: view)
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: height))
            window.rootViewController = host
            window.isHidden = false
            defer { window.isHidden = true }
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(name == "vault" || name.hasPrefix("rank-") ? 2400 : 1000))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                host.view.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            XCTAssertEqual(image.size.width, width)
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testDiscoveryLayouts() async throws {
        AppFonts.register()
        let language = OnboardingStore()
        language.chosenTag = "zh-Hans"
        for width: CGFloat in [320, 390, 768] {
            let dark = width == 320
            let view = DiscoveryRanks(artworks: [], refresh: 0)
                .frame(width: width, height: 942, alignment: .top).background(Theme.v3Bg)
                .environment(language).environment(\.colorScheme, dark ? .dark : .light)
                .environment(\.dynamicTypeSize, dark ? .xxLarge : .large).ignoresSafeArea()
            let host = UIHostingController(rootView: view)
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 942))
            window.rootViewController = host
            window.isHidden = false
            defer { window.isHidden = true }
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(350))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                host.view.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            XCTAssertEqual(image.size.width, width)
            let attachment = XCTAttachment(image: image)
            attachment.name = "discovery-\(Int(width))"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

extension DiscoveryV3Tests {
    func testHarvestCatalogAndFilters() throws {
        XCTAssertEqual(DiscoveryRanks.catalog[0].map(\.route), [
            .discoveryRank(.conversion), .discoveryRank(.ugoira), .discoveryRank(.series), .discoveryRank(.novel)
        ])
        XCTAssertEqual(DiscoveryRanks.catalog[3].suffix(2).map(\.route), [.discoveryRank(.single), .discoveryRank(.gallery)])
        XCTAssertEqual(DiscoveryRanks.catalog[4].first?.route, .discoveryRank(.rising))
        let cases: [(DiscoveryRank, String, String, [String])] = [
            (.rising, "rising-works", "window", ["30d", "90d"]),
            (.ugoira, "ugoira-works", "scope", ["all", "recent"]),
            (.series, "series-works", "kind", ["manga", "novel"]),
            (.novel, "novel-works", "length", ["all", "short", "medium", "long"])
        ]
        for (board, path, key, options) in cases {
            XCTAssertEqual(board.options, options)
            XCTAssertTrue(board.hasHero)
            for option in options {
                for sort in ["popular", "recent"] {
                    let query = VaultQuery.rank(board, option, sort: sort)
                    XCTAssertEqual(query.path, "/v1/discover/" + path)
                    let url = try XCTUnwrap(URL(string: "https://pixshaft.com" + query.path))
                    XCTAssertEqual(ShaftApiV2Client.requiredRankTier(url), .max)
                    var expected = ["limit":"30", "r18":"2", "cursor":"a+b", key:option]
                    if board == .series || board == .novel { expected["sort"] = sort }
                    XCTAssertEqual(query.parameters(r18: 2, cursor: "a+b"), expected)
                }
            }
        }
        for language in ["zh-Hans","zh-Hant","en","ja","ko","ru","tr"] {
            let copy = VaultCopy(tag: language)
            XCTAssertTrue(copy("harvest_rank_total_count", "55").contains("55"))
            XCTAssertTrue(copy("tag_constellation_hud_telemetry", "1", "2", "3").contains("1/2"))
            for rank in DiscoveryRank.allCases where rank.hasHero {
                for key in [rank.rawValue + "_rank", "discover_rank_desc_" + rank.rawValue, "rank_gate_benefit_" + rank.rawValue] {
                    XCTAssertNotEqual(copy(key), key)
                }
            }
        }
    }

    func testHarvestSeriesAndSafeHero() throws {
        let data = Data(#"""
        {"total":121,"preview":true,"items":[
          {"series_id":0},
          {"series_id":1,"bean":{"image_urls":{"medium":"https://example.org/missing"}}},
          {"series_id":2,"bean":{"x_restrict":1,"image_urls":{"medium":"https://example.org/adult"}}},
          {"series_id":3,"bean":{"x_restrict":0,"tags":[{"name":"r-18g"}],"image_urls":{"large":"https://example.org/hidden"}}},
          {"series_id":4,"bean":{"x_restrict":false,"image_urls":{"medium":"https://example.org/boolean"}}},
          {"series_id":"12345678910","kind":"novel","title":"N","position":9,"work_count":12,"total_bookmarks":875,
           "user":{"id":11,"name":"A","profile_image_urls":{"medium":"https://example.org/author"}},
           "bean":{"x_restrict":0,"image_urls":{"medium":"https://example.org/safe","large":"https://example.org/large"}}}
        ]}
        """#.utf8)
        let page = try ShaftApiV2Client.decodeVault(data, query: .rank(.series, "manga"))
        XCTAssertEqual(page.count, 5)
        XCTAssertEqual(page.safeCover?.absoluteString, "https://example.org/safe")
        XCTAssertTrue(page.preview)
        let last = try XCTUnwrap(page.series.last)
        XCTAssertTrue(last.novel)
        XCTAssertEqual(last.item.rank, 9)
        XCTAssertEqual(last.item.userId, 11)
        XCTAssertEqual(last.item.workCount, 12)
        XCTAssertEqual(last.item.totalBookmarks, 875)
        var merged = VaultPage()
        merged.append(page)
        merged.append(page)
        XCTAssertEqual(merged.count, 5)
        XCTAssertEqual(merged.total, 121)
    }

    func testSeriesHeroRejectsMalformedRatingsAndPaddedAdultTags() throws {
        let data = Data(#"""
        {"items":[
          {"series_id":1,"bean":{"x_restrict":0.5,"image_urls":{"medium":"https://example.org/bad-rating"}}},
          {"series_id":2,"bean":{"x_restrict":0,"tags":[{"name":" R-18G "}],"image_urls":{"medium":"https://example.org/adult"}}},
          {"series_id":3,"bean":{"x_restrict":"1","image_urls":{"medium":"https://example.org/adult-2"}}}
        ]}
        """#.utf8)
        let page = try ShaftApiV2Client.decodeVault(data, query: .rank(.series, "manga"))
        XCTAssertNil(page.safeCover)
        XCTAssertEqual(page.series.last?.muteXRestrict, 1)
        XCTAssertTrue(page.series[1].muteTags?.contains("R-18G") == true)
    }

    func testHarvestWorkTypesAndBookmarks() throws {
        let data = Data(#"""
        {"next_cursor":"next","items":[{"bean":null},{"badge_text":"rank",
          "bean":{"id":19,"type":"ugoira","is_bookmarked":true,"x_restrict":0,"image_urls":{"medium":"https://example.org/work"}}}]}
        """#.utf8)
        let novels = try ShaftApiV2Client.decodeVault(data, query: .rank(.novel, "short"))
        XCTAssertEqual(novels.novels.map(\.id), [19])
        XCTAssertEqual(novels.novels.first?.isBookmarked, false)
        XCTAssertTrue(novels.illusts.isEmpty)
        for board in [DiscoveryRank.rising, .ugoira] {
            let page = try ShaftApiV2Client.decodeVault(data, query: .rank(board, board.options[0]))
            XCTAssertEqual(page.illusts.map(\.id), [19])
            XCTAssertEqual(page.illusts.first?.isBookmarked, false)
            XCTAssertEqual(page.badges[19], "rank")
            XCTAssertEqual(page.next, "next")
            XCTAssertEqual(page.safeCover, novels.safeCover)
        }
    }
}
