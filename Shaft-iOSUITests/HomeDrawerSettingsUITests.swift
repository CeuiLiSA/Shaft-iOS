import XCTest

final class HomeDrawerSettingsUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launchArguments = ["--home-shell-preview", "-app_locale_chosen_tag", "zh-Hans",
                               "-st_navigationInitPosition", "1", "-st_autoPlayUgoira", "YES",
                               "-st_ugoiraPlayButtonPosition", "0"]
        app.launch()
        XCTAssertTrue(app.buttons["home-open-drawer"].waitForExistence(timeout: 10))
    }

    func testHomeRankingSeeMoreOpensDailyIllustrationRanking() {
        app.terminate()
        app.launchArguments.append("--home-ranking-preview")
        app.launch()

        let more = app.buttons["recommended-ranking-see-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        XCTAssertTrue(more.isHittable)
        XCTAssertEqual(more.label, "查看更多")
        XCTAssertTrue(app.staticTexts["Ranking work 1"].exists)
        XCTAssertGreaterThan(more.frame.midX, app.frame.midX)
        capture("home-ranking-see-more")
        more.tap()

        XCTAssertTrue(app.navigationBars["排行榜"].waitForExistence(timeout: 8))
        let kinds = app.segmentedControls.firstMatch
        XCTAssertTrue(kinds.buttons["插画"].isSelected)
        let daily = app.buttons["日榜"]
        XCTAssertTrue(daily.waitForExistence(timeout: 5))
        capture("ranking-illustration-tabs")
        XCTAssertLessThanOrEqual(kinds.frame.maxY, daily.frame.minY)
        XCTAssertTrue(daily.isHittable)

        let modes = app.scrollViews.containing(.button, identifier: "日榜").firstMatch
        let original = app.buttons["原创周榜"]
        XCTAssertTrue(modes.exists)
        let modesFrame = modes.frame
        for _ in 0..<3 {
            let frame = original.frame
            if !frame.isEmpty && modesFrame.contains(frame) { break }
            modes.swipeLeft(velocity: .slow)
        }
        XCTAssertTrue(original.isHittable)
        original.tap()

        kinds.buttons["漫画"].tap()
        let mangaDaily = app.buttons["日榜 · 漫画"]
        XCTAssertTrue(mangaDaily.waitForExistence(timeout: 5))
        XCTAssertTrue(kinds.buttons["漫画"].isSelected)
        XCTAssertLessThanOrEqual(kinds.frame.maxY, mangaDaily.frame.minY)

        kinds.buttons["小说"].tap()
        XCTAssertTrue(daily.waitForExistence(timeout: 5))
        XCTAssertTrue(kinds.buttons["小说"].isSelected)
        XCTAssertLessThanOrEqual(kinds.frame.maxY, daily.frame.minY)
    }

    func testNewDrawerUtilitiesOpenTheirOwnScreens() {
        let checks = [
            ("drawer-highlights", "精华列"),
            ("drawer-snapshots", "离线快照"),
            ("drawer-enhance", "画质提升"),
            ("drawer-reverse", "以图搜源"),
            ("drawer-local-novels", "本地小说"),
            ("drawer-network-test", "网络测试")
        ]
        for (id, title) in checks {
            let open = app.buttons["home-open-drawer"]
            XCTAssertTrue(open.waitForExistence(timeout: 5))
            open.tap()
            let drawer = app.scrollViews["home-drawer"]
            XCTAssertTrue(drawer.waitForExistence(timeout: 5))
            let row = drawer.buttons.matching(identifier: id).firstMatch
            for _ in 0..<5 where !row.isHittable { drawer.swipeUp(velocity: .fast) }
            XCTAssertTrue(row.isHittable, title)
            row.tap()
            let navigation = app.navigationBars[title]
            XCTAssertTrue(navigation.waitForExistence(timeout: 6), title)
            if id == "drawer-snapshots" {
                XCTAssertTrue(navigation.buttons["offline-snapshot-import"].isHittable)
            }
            navigation.buttons.element(boundBy: 0).tap()
        }
    }

    func testDrawerOpensLocalMangaWithoutRequiringAnOnlineWork() {
        app.buttons["home-open-drawer"].tap()
        let drawer = app.scrollViews["home-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 5))
        let localManga = app.buttons["drawer-local-manga"]
        for _ in 0..<3 where !localManga.isHittable { drawer.swipeUp() }
        XCTAssertTrue(localManga.isHittable)
        localManga.tap()

        XCTAssertTrue(app.navigationBars["本地漫画翻译"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["localMangaChoosePhotos"].isHittable)
        XCTAssertTrue(app.buttons["local-manga-options"].isHittable)
    }

    func testDrawerDismissalAndAccountRoute() {
        let open = app.buttons["home-open-drawer"]
        open.tap()
        let profile = app.buttons["drawer-profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 5))
        let drawer = app.scrollViews["home-drawer"]
        XCTAssertEqual(drawer.frame.width, 304, accuracy: 1)
        XCTAssertTrue(app.buttons["drawer-illust"].isHittable)
        XCTAssertTrue(app.buttons["drawer-novel"].isHittable)
        capture("drawer")

        app.coordinate(withNormalizedOffset: .init(dx: 0.93, dy: 0.4)).tap()
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        XCTAssertFalse(profile.exists)

        let left = app.coordinate(withNormalizedOffset: .init(dx: 16 / app.frame.width, dy: 0.45))
        let middle = app.coordinate(withNormalizedOffset: .init(dx: 0.55, dy: 0.45))
        left.press(forDuration: 0.03, thenDragTo: middle)
        XCTAssertTrue(profile.waitForExistence(timeout: 5))

        let dragStart = drawer.coordinate(withNormalizedOffset: .init(dx: 0.8, dy: 0.45))
        let dragEnd = drawer.coordinate(withNormalizedOffset: .init(dx: 0.2, dy: 0.45))
        dragStart.press(forDuration: 0.03, thenDragTo: dragEnd)
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.tap()

        app.buttons["drawer-account"].tap()
        XCTAssertTrue(app.staticTexts["账号管理"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["添加账号"].exists)
        capture("account-management")
        app.buttons["局域网换机迁移"].tap()
        XCTAssertTrue(app.buttons["从旧设备发送"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["输入配对码"].exists)
        app.buttons["settings-back"].tap()
        XCTAssertTrue(app.staticTexts["账号管理"].waitForExistence(timeout: 5))
        app.buttons["settings-back"].tap()
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        XCTAssertFalse(profile.exists)
    }

    func testSettingsSearchFindsAutoplayAndRevealsPlaybackPosition() {
        app.buttons["home-open-drawer"].tap()
        let drawer = app.scrollViews["home-drawer"]
        XCTAssertTrue(drawer.waitForExistence(timeout: 5))
        let settings = app.buttons["drawer-settings"]
        for _ in 0..<8 {
            if settings.isHittable { break }
            drawer.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(settings.isHittable)
        settings.tap()

        let search = app.textFields["settings-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        capture("settings-hub")
        search.tap()
        search.typeText("autoplay")
        let result = app.buttons["settings-result-ugoiraAutoPlay"]
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        result.tap()

        let autoplay = app.switches["setting-ugoiraAutoPlay"]
        XCTAssertTrue(autoplay.waitForExistence(timeout: 5))
        XCTAssertTrue(autoplay.isHittable)
        XCTAssertEqual(autoplay.value as? String, "1")
        autoplay.tap()
        XCTAssertEqual(autoplay.value as? String, "0")
        let position = app.buttons["setting-ugoiraPlayPosition"]
        XCTAssertTrue(position.waitForExistence(timeout: 5))
        position.tap()
        let bottom = app.buttons["靠下"]
        XCTAssertTrue(bottom.waitForExistence(timeout: 5))
        bottom.tap()
        XCTAssertEqual(position.value as? String, "靠下")
        XCTAssertGreaterThan(position.staticTexts["靠下"].frame.width, 0)
        capture("settings-viewing")

        app.buttons["settings-back"].tap()
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertEqual(search.value as? String, "autoplay")
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
