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
}
