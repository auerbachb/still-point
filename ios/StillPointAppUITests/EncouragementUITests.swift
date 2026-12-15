import XCTest

extension StillPointAppUITests {
    @MainActor
    private func createEncouragementPreview(mode: String) -> XCUIApplication {
        let app = makeApp(seedAuthenticated: true, resetStore: true, sessionSeconds: 600)
        app.launchEnvironment["SP_UI_TEST_ENCOURAGEMENT"] = mode
        app.launch()
        waitForRoot("home", in: app, failureMessage: "Expected an authenticated account")
        openSettings(in: app)

        let message = app.textFields["encouragement.message"]
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        scrollElementAboveTabBar(message, in: app, maxSwipes: 14)
        message.tapAndType("Begin again\n", in: app)
        let consent = app.switches["encouragement.consent"]
        let create = app.buttons["encouragement.create"]
        XCTAssertFalse(create.isEnabled)
        scrollElementAboveTabBar(consent, in: app)
        tapSwitch(consent, in: app)
        waitForAccessibilityValue(consent, "1", timeout: 5)
        scrollElementAboveTabBar(create, in: app)
        XCTAssertTrue(create.isEnabled)
        tapByStableCenter(create, in: app)
        return app
    }

    @MainActor
    func testEncouragementPreservesDraftWhenPreviewAndQuotaRefreshFail() {
        let app = createEncouragementPreview(mode: "retry")
        let retry = app.buttons["encouragement.retryStatus"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        let message = app.textFields["encouragement.message"]
        XCTAssertEqual(message.value as? String, "Begin again")
        scrollElementAboveTabBar(retry, in: app)
        tapByStableCenter(retry, in: app)
        let left = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "2 of 3 previews")).firstMatch
        XCTAssertTrue(left.waitForExistence(timeout: 8))
        waitForAccessibilityValue(app.switches["encouragement.consent"], "0", timeout: 5)
        XCTAssertFalse(app.buttons["encouragement.create"].isEnabled)
    }

    @MainActor
    func testEncouragementRequiresConsentPersistsLocallyAndStopsOnPause() {
        let app = createEncouragementPreview(mode: "1")
        let nickname = app.textFields["encouragement.nickname"]
        XCTAssertTrue(nickname.waitForExistence(timeout: 10))
        nickname.tapAndType("Gentle\n", in: app)
        let save = app.buttons["encouragement.save"]
        scrollElementAboveTabBar(save, in: app)
        tapByStableCenter(save, in: app)
        let play = app.buttons.matching(NSPredicate(format: "label == %@", "Play Gentle")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 8))

        // Generation is unavailable after relaunch. The timer reads only the
        // device-local file, and pausing removes its player and controls.
        app.terminate()
        app.launchEnvironment["SP_UI_TEST_ENCOURAGEMENT"] = "0"
        app.launchEnvironment["SP_UI_TEST_RESET_STORE"] = "0"
        app.launchEnvironment["SP_UI_TEST_FORCE_START_SESSION"] = "1"
        app.launch()
        waitForRoot("session", in: app, failureMessage: "Expected a solo session")
        XCTAssertTrue(play.waitForExistence(timeout: 8))
        play.tap()
        let pause = app.buttons["session.pauseResumeButton"]
        pause.tap()
        let controls = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "encouragement.play."))
        let hidden = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: controls.firstMatch)
        wait(for: [hidden], timeout: 5)
    }
}
