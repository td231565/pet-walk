import XCTest

final class WardrobeUITests: XCTestCase {
    @MainActor
    func testTryOnCancelApplyAndRestoreAcrossLaunches() {
        let app = XCUIApplication()
        continueAfterFailure = false
        app.launchEnvironment["PETWALK_UI_TEST_SKIP_HEALTH_SYNC"] = "1"
        // An argument-domain value exercises the upgrade fallback and is removed before testing persistence.
        app.launchArguments = ["-equippedOutfitID", "unrecognized-test-outfit"]
        app.launch()

        let entry = app.buttons["btn_walk_tools"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        openWardrobe(in: app)
        let green = app.buttons["wardrobe_outfit_sageGreen"]
        let pink = app.buttons["wardrobe_outfit_dustyRose"]
        let apply = app.buttons["wardrobe_apply"]
        XCTAssertEqual(pink.value as? String, "已穿著")
        XCTAssertFalse(apply.isEnabled)
        attachScreen(app, named: "wardrobe-dustyRose")

        green.tap()
        XCTAssertEqual(green.value as? String, "試穿中")
        XCTAssertEqual(pink.value as? String, "已穿著")
        XCTAssertTrue(apply.isEnabled)
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertEqual(green.value as? String, "試穿中")
        app.buttons["wardrobe_close"].tap()

        openWardrobe(in: app)
        XCTAssertEqual(pink.value as? String, "已穿著")
        XCTAssertFalse(apply.isEnabled)
        green.tap()
        apply.tap()
        XCTAssertEqual(green.value as? String, "已穿著")
        XCTAssertFalse(apply.isEnabled)
        attachScreen(app, named: "wardrobe-sageGreen")
        app.buttons["wardrobe_close"].tap()

        app.terminate()
        app.launchArguments = []
        app.launch()
        openWardrobe(in: app)
        XCTAssertEqual(green.value as? String, "已穿著")
        pink.tap()
        apply.tap()
        XCTAssertEqual(pink.value as? String, "已穿著")
        app.buttons["wardrobe_close"].tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["btn_switch_pet"].exists)
        XCTAssertTrue(app.buttons["btn_settings"].exists)
    }

    @MainActor
    func testRepeatedEntryTapsPresentOneWardrobe() {
        let app = XCUIApplication()
        continueAfterFailure = false
        app.launchEnvironment["PETWALK_UI_TEST_SKIP_HEALTH_SYNC"] = "1"
        app.launch()
        let entry = app.buttons["btn_walk_tools"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        entry.doubleTap()
        XCTAssertTrue(app.staticTexts["wardrobe_title"].waitForExistence(timeout: 5))
        app.buttons["wardrobe_close"].tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["wardrobe_title"].exists)
        openWardrobe(in: app)
    }

    @MainActor
    private func openWardrobe(in app: XCUIApplication) {
        let entry = app.buttons["btn_walk_tools"]
        XCTAssertTrue(entry.waitForExistence(timeout: 5))
        entry.tap()
        XCTAssertTrue(app.staticTexts["wardrobe_title"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func attachScreen(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
