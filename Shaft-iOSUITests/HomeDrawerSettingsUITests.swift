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
