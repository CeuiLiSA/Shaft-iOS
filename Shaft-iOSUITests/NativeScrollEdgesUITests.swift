import XCTest

final class NativeScrollEdgesUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testArtworkAndArtistScrollWithTheirTopControls() {
        app.launchArguments = ["--scroll-edge-preview"]
        app.launch()

        app.buttons["Artwork"].tap()
        let artwork = app.staticTexts["Preview Artwork"]
        XCTAssertTrue(artwork.waitForExistence(timeout: 5))
        capture("artwork-top")
        app.swipeUp(velocity: .slow)
        XCTAssertTrue(artwork.exists)
        capture("artwork-scrolled")
        returnFromDetail()

        app.buttons["Artist"].tap()
        XCTAssertTrue(app.staticTexts["Preview Artist"].waitForExistence(timeout: 5))
        capture("artist-top")
        app.swipeUp(velocity: .slow)
        capture("artist-pinned")
        app.swipeDown(velocity: .slow)
        capture("artist-returned-to-top")
        returnFromDetail()
    }

    func testNativeNavigationListScrollsInDarkMode() {
        app.launchArguments = ["--scroll-edge-preview", "--scroll-edge-dark"]
        app.launch()
        XCTAssertTrue(app.buttons["Artwork"].waitForExistence(timeout: 5))
        app.swipeUp(velocity: .slow)
        XCTAssertTrue(app.navigationBars["Scroll edge"].exists)
        capture("native-list-scrolled-dark")
        app.swipeDown(velocity: .slow)
        XCTAssertTrue(app.buttons["Artwork"].isHittable)
    }

    private func returnFromDetail() {
        let back = app.buttons["detail-back"]
        XCTAssertTrue(back.isHittable)
        back.tap()
        XCTAssertTrue(app.buttons["Artist"].waitForExistence(timeout: 5))
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testLeftEdgeSwipeBackPopsInsteadOfPagingWhileMidScreenSwipePages() {
        app.launchArguments = ["--scroll-edge-preview"]
        app.launch()

        let edgeStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        let edgeEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        let midRightStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5))
        let midRightEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5))
        let midLeftStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        let midLeftEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5))

        // 1. Paged TabView (e.g. Search/History/Latest): left-edge swipe pops instead of flipping page.
        app.buttons["TabPager"].tap()
        XCTAssertTrue(app.staticTexts["Pager Work 2"].waitForExistence(timeout: 5))
        edgeStart.press(forDuration: 0.01, thenDragTo: edgeEnd)
        XCTAssertTrue(app.buttons["TabPager"].waitForExistence(timeout: 4), "Left-edge swipe on TabView(.page) must pop back")

        // 2. IllustDetailPagerView (Artlist + waterfalls): left-edge swipe pops directly without flipping to Work 1.
        app.buttons["DetailPager"].tap()
        XCTAssertTrue(app.staticTexts["Pager Work 2"].waitForExistence(timeout: 5))
        capture("detail-pager-idle")
        edgeStart.press(forDuration: 0.01, thenDragTo: edgeEnd)
        XCTAssertTrue(app.buttons["DetailPager"].waitForExistence(timeout: 4), "Left-edge swipe on IllustDetailPagerView must pop back")

        // 3. IllustDetailPagerView: mid-screen horizontal swipe still flips to adjacent artworks, and vertical scroll still works.
        app.buttons["DetailPager"].tap()
        XCTAssertTrue(app.staticTexts["Pager Work 2"].waitForExistence(timeout: 5))
        app.swipeUp(velocity: .slow)
        XCTAssertTrue(app.staticTexts["Pager Work 2"].exists, "Vertical scroll must stay on current artwork")

        midRightStart.press(forDuration: 0.01, thenDragTo: midRightEnd)
        XCTAssertTrue(app.staticTexts["Pager Work 1"].waitForExistence(timeout: 4), "Mid-screen swipe right must flip to previous artwork")
        capture("detail-pager-after-swipe")

        midLeftStart.press(forDuration: 0.01, thenDragTo: midLeftEnd)
        XCTAssertTrue(app.staticTexts["Pager Work 2"].waitForExistence(timeout: 4), "Mid-screen swipe left must flip back to Work 2")

        // Left-edge swipe still pops cleanly after flipping pages.
        edgeStart.press(forDuration: 0.01, thenDragTo: edgeEnd)
        XCTAssertTrue(app.buttons["DetailPager"].waitForExistence(timeout: 4), "Left-edge swipe after paging must pop back")
    }
}
