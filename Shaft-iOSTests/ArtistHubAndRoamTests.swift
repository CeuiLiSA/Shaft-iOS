import SwiftUI
import XCTest
@testable import Shaft_iOS

@MainActor
final class ArtistHubAndRoamTests: XCTestCase {
    func testArtistHubQueryGatingAndParameters() {
        let base = ArtistHubQuery()
        XCTAssertTrue(base.allowsFirstPagePreview)
        XCTAssertFalse(base.hasActiveExploreFilters)

        let baseParams = Dictionary(uniqueKeysWithValues: base.queryItems(r18: 0, limit: 30, cursor: nil).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(baseParams, ["tab": "all", "kind": "all", "sort": "popular", "r18": "0", "limit": "30"])

        var filtered = base
        filtered.acceptRequest = true
        filtered.hasProfile = true
        filtered.excludeAI = true
        filtered.tag = "オリジナル"
        filtered.tool = "csp"
        XCTAssertTrue(filtered.hasActiveExploreFilters)
        XCTAssertFalse(filtered.allowsFirstPagePreview)

        let filteredParams = Dictionary(uniqueKeysWithValues: filtered.queryItems(r18: 2, limit: 30, cursor: "next_1").map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(filteredParams["accept_request"], "1")
        XCTAssertEqual(filteredParams["has_profile"], "1")
        XCTAssertEqual(filteredParams["ai"], "exclude")
        XCTAssertEqual(filteredParams["tag"], "オリジナル")
        XCTAssertEqual(filteredParams["tool"], "csp")
        XCTAssertEqual(filteredParams["cursor"], "next_1")
        XCTAssertNotEqual(base.mountKey(uid: 1, r18: 0), filtered.mountKey(uid: 1, r18: 0))
    }

    func testArtistHubRulesAndMetricsSummary() throws {
        XCTAssertTrue(ArtistHubRules.shouldResetTagsOnRatingChange(previousR18: 2, nextR18: 0))
        XCTAssertFalse(ArtistHubRules.shouldResetTagsOnRatingChange(previousR18: 0, nextR18: 2))
        XCTAssertFalse(ArtistHubRules.shouldResetTagsOnRatingChange(previousR18: 2, nextR18: 2))

        XCTAssertEqual(ArtistHubRules.formatCompactBookmark(499), "499")
        XCTAssertEqual(ArtistHubRules.formatCompactBookmark(6800), "6.8K")
        XCTAssertEqual(ArtistHubRules.formatCompactBookmark(1_250_000), "1.2M")
        XCTAssertEqual(ArtistHubRules.formatCompactBookmark(-1), "—")

        XCTAssertEqual(
            ArtistHubRules.nextCursor(serverNext: nil, preview: true, itemCount: 30, resumed: false),
            ArtistHubRules.resumeCursor
        )
        XCTAssertNil(ArtistHubRules.nextCursor(serverNext: nil, preview: true, itemCount: 30, resumed: true))
        XCTAssertEqual(
            ArtistHubRules.nextCursor(serverNext: "cursor_2", preview: true, itemCount: 30, resumed: false),
            "cursor_2"
        )

        let copy = VaultCopy(tag: "en")
        let user = PixivUser(id: 1001, name: "Mika", account: "mika_art", profileImageUrls: nil, isFollowed: false, isAcceptRequest: true)
        let profile = ArtistHubProfile(
            hasProfile: true, isAcceptRequest: true, isPremium: false,
            backgroundImageUrl: "https://i.pximg.net/bg.jpg", commentSnippet: "Bio",
            twitterUrl: nil, webpage: nil, tool: "Clip Studio Paint", toolGroup: "csp", tablet: nil,
            totalIllusts: 120, totalManga: 10, totalNovels: 5, totalFollowUsers: 50,
            illustSeries: 2, novelSeries: 0
        )
        let stats = ArtistHubArtistStats(
            corpusWorks: 42, corpusIllusts: 42, corpusNovels: 0,
            totalBookmarks: 120_000, p50Bookmarks: 6800, maxBookmarks: 25_000, latestWorkAt: nil
        )
        let item = ArtistHubItem(user: user, illusts: [], novels: [], profile: profile, stats: stats, topTags: ["scenery"], badgeText: nil)
        let summary = try XCTUnwrap(ArtistHubRules.formatMetricsSummary(item: item, copy: copy))
        XCTAssertTrue(summary.contains("6.8K"))
        XCTAssertTrue(summary.contains("42/135"))
        XCTAssertTrue(summary.contains(copy("artist_hub_metric_series")))
    }

    func testArtistHubDecodingAndRankTickets() throws {
        let statsJSON = Data(#"""
        {
          "ok": true,
          "built_at": "1798081526076",
          "total_artists": 64777,
          "profiled_artists": 4777,
          "accept_request_artists": 379,
          "hero_banners": ["https://i.pximg.net/hero.jpg"],
          "tool_buckets": [{"key": "csp", "label": "Clip Studio Paint", "count": 182}],
          "hot_tags": [{"name": "オリジナル", "artist_count": 5120, "request_count": 88}]
        }
        """#.utf8)
        let stats = try JSONDecoder().decode(ArtistHubStatsResponse.self, from: statsJSON)
        XCTAssertTrue(stats.ok)
        XCTAssertEqual(stats.totalArtists, 64_777)
        XCTAssertEqual(stats.toolBuckets.first?.key, "csp")
        XCTAssertEqual(stats.hotTags.first?.requestCount, 88)

        let dirJSON = Data(#"""
        {
          "total": 120,
          "next_cursor": "cur_next",
          "preview": true,
          "artists": [
            {
              "user": {"id": 9001, "name": "Sensei", "account": "sensei", "is_accept_request": true},
              "illusts": [{"id": 777, "title": "Sky", "type": "illust", "is_bookmarked": true, "x_restrict": 0, "image_urls": {"square_medium": "https://i.pximg.net/a.jpg"}}],
              "novels": [{"id": 888, "title": "Story", "image_urls": {"medium": "https://i.pximg.net/novel.jpg"}}, {"id": 889, "title": "Default", "image_urls": {"medium": "https://s.pximg.net/common/images/novel_thumb/default.jpg"}}],
              "profile": {"has_profile": true, "is_accept_request": true, "background_image_url": "https://i.pximg.net/banner.jpg", "tool": "Procreate", "total_illusts": 80},
              "stats": {"corpus_works": 18, "p50_bookmarks": 3200},
              "top_tags": ["風景", "青空"]
            },
            {
              "user": {"id": 0, "name": "Invalid"}
            }
          ]
        }
        """#.utf8)
        let page = try ShaftApiV2Client.decodeArtistHubPage(dirJSON)
        XCTAssertEqual(page.total, 120)
        XCTAssertEqual(page.nextCursor, "cur_next")
        XCTAssertTrue(page.preview)
        XCTAssertEqual(page.artists.count, 1)
        let artist = try XCTUnwrap(page.artists.first)
        XCTAssertEqual(artist.id, 9001)
        XCTAssertEqual(artist.illusts.first?.isBookmarked, false)
        XCTAssertEqual(artist.displayablePreviewNovels().map(\.id), [888])
        XCTAssertEqual(artist.topTags, ["風景", "青空"])
        XCTAssertEqual(artist.heroFallbackURL()?.absoluteString, "https://i.pximg.net/banner.jpg")

        XCTAssertEqual(ShaftApiV2Client.requiredRankTier(URL(string: "https://pixshaft.com/v1/artists/directory")!), .max)
        XCTAssertEqual(ShaftApiV2Client.requiredRankTier(URL(string: "https://pixshaft.com/v1/artists/search?q=mika")!), .max)
        XCTAssertNil(ShaftApiV2Client.requiredRankTier(URL(string: "https://pixshaft.com/v1/artists/stats?r18=0")!))

        let spec = try XCTUnwrap(RankAccessSpec(.artistHub()))
        XCTAssertEqual(spec.tier, .max)
        XCTAssertEqual(spec.benefit, "artist_hub")
        XCTAssertEqual(spec.limit, 30)
    }

    func testVaultRoamSortAndSeedRules() {
        let firstSeed = VaultRoamSeed.next(previous: nil)
        let secondSeed = VaultRoamSeed.next(previous: firstSeed)
        XCTAssertGreaterThan(firstSeed, 0)
        XCTAssertGreaterThan(secondSeed, 0)
        XCTAssertNotEqual(firstSeed, secondSeed)

        let allDefault = VaultFilters.defaultFilters(for: .all)
        XCTAssertEqual(allDefault.sort, "roam")
        XCTAssertTrue(allDefault.previewable(for: .all))

        let tagDefault = VaultFilters.defaultFilters(for: .tag("風景"))
        XCTAssertEqual(tagDefault.sort, "popular")
        XCTAssertEqual(allDefault.effectiveSort(for: .tag("風景")), "popular")
        XCTAssertEqual(allDefault.effectiveSort(for: .artist(42)), "popular")
        XCTAssertEqual(allDefault.effectiveSort(for: .keyword("sky")), "popular")

        let roamPage1 = VaultQuery.corpus(.all, allDefault).parameters(r18: 0, cursor: nil, seed: 12345)
        XCTAssertEqual(roamPage1["sort"], "roam")
        XCTAssertEqual(roamPage1["seed"], "12345")

        let roamPage2 = VaultQuery.corpus(.all, allDefault).parameters(r18: 0, cursor: "cur_2", seed: 12345)
        XCTAssertEqual(roamPage2["sort"], "roam")
        XCTAssertNil(roamPage2["seed"])

        let popularPage1 = VaultQuery.corpus(.all, VaultFilters(sort: "popular")).parameters(r18: 0, cursor: nil, seed: 12345)
        XCTAssertEqual(popularPage1["sort"], "popular")
        XCTAssertNil(popularPage1["seed"])

        let tagRoam = VaultQuery.corpus(.tag("風景"), allDefault).parameters(r18: 0, cursor: nil, seed: 12345)
        XCTAssertEqual(tagRoam["sort"], "popular")
        XCTAssertNil(tagRoam["seed"])
    }

    func testArtistHubAndRoamLocalizationCoverage() {
        let keys = [
            "artist_hub_title", "artist_hub_eyebrow", "artist_hub_subtitle",
            "artist_hub_tab_explore", "artist_hub_tab_request", "artist_hub_tab_tags", "artist_hub_tab_archive",
            "artist_hub_badge_request", "artist_hub_search_hint", "artist_hub_action_corpus_works",
            "discover_rank_desc_artist_hub", "rank_gate_benefit_artist_hub",
            "corpus_sort_roam", "corpus_sort_short_roam",
        ]
        for lang in ["zh-Hans", "zh-Hant", "en", "ja", "ko", "ru", "tr"] {
            let copy = VaultCopy(tag: lang)
            for key in keys {
                XCTAssertNotEqual(copy(key), key, "Missing \(key) in \(lang)")
            }
        }
    }

    func testArtistHubCardAndHubLayouts() async throws {
        AppFonts.register()
        let l10n = OnboardingStore()
        l10n.chosenTag = "zh-Hans"
        let auth = AuthViewModel(restoresSession: false)

        let user = PixivUser(id: 9001, name: "MikaSensei", account: "mika_art", profileImageUrls: nil, isFollowed: false, isAcceptRequest: true)
        let profile = ArtistHubProfile(
            hasProfile: true, isAcceptRequest: true, isPremium: true,
            backgroundImageUrl: nil, commentSnippet: "插画与漫画创作，欢迎通过 Pixiv Request 约稿。",
            twitterUrl: nil, webpage: nil, tool: "Clip Studio Paint", toolGroup: "csp", tablet: nil,
            totalIllusts: 185, totalManga: 0, totalNovels: 0, totalFollowUsers: 80,
            illustSeries: 2, novelSeries: 0
        )
        let stats = ArtistHubArtistStats(
            corpusWorks: 42, corpusIllusts: 42, corpusNovels: 0,
            totalBookmarks: 200_000, p50Bookmarks: 6800, maxBookmarks: 40_000, latestWorkAt: nil
        )
        let sampleItem = ArtistHubItem(
            user: user, illusts: [], novels: [], profile: profile, stats: stats,
            topTags: ["オリジナル", "風景", "女の子"], badgeText: nil
        )

        let cases: [(String, ColorScheme, AnyView)] = [
            ("artist-hub-card-light", .light, AnyView(
                ArtistHubCard(item: sampleItem, mirroredFollow: false, onSelectTag: { _ in })
                    .padding(16)
                    .background(Theme.v3Bg)
            )),
            ("artist-hub-card-dark", .dark, AnyView(
                ArtistHubCard(item: sampleItem, mirroredFollow: true, onSelectTag: { _ in })
                    .padding(16)
                    .background(Theme.v3Bg)
            )),
            ("artist-hub-screen", .light, AnyView(
                NavigationStack { ArtistHubView() }
            )),
            ("artist-hub-search", .dark, AnyView(
                ArtistHubSearchSheet(r18: 0, onSelectTag: { _ in })
            )),
        ]

        for (name, scheme, content) in cases {
            let view = content
                .environment(l10n)
                .environment(auth)
                .environment(\.colorScheme, scheme)
            let host = UIHostingController(rootView: view)
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
            window.rootViewController = host
            window.isHidden = false
            defer { window.isHidden = true }
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(name == "artist-hub-screen" ? 2000 : 350))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                host.view.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            XCTAssertEqual(image.size.width, 390)
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
