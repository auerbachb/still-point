import XCTest

extension StillPointAppUITests {
    @MainActor
    func testIntentionsCreateSelectNoteAndBegin() throws {
        let app = try prepareIntention(failNotes: false)
        let note = app.textViews["intentionStart.note"]
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        note.tapAndType("Pause before snapping", in: app)
        hideIntentionKeyboard("intentionStart.hideKeyboard", in: app)
        let begin = app.buttons["intentionStart.begin"]
        scrollElementAboveKeyboard(begin, in: app)
        scrollElementIntoVisibleFrame(begin, in: app)
        tap(begin, thenWaitForRoot: "session", in: app)
    }

    @MainActor
    func testIntentionsFailedNoteCanBeginWithoutSaving() throws {
        let app = try prepareIntention(failNotes: true)
        let note = app.textViews["intentionStart.note"]
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        note.tapAndType("A note to retry", in: app)
        hideIntentionKeyboard("intentionStart.hideKeyboard", in: app)
        let save = app.buttons["intentionStart.begin"]
        scrollElementAboveKeyboard(save, in: app)
        scrollElementIntoVisibleFrame(save, in: app)
        tapByStableCenter(save, in: app)
        XCTAssertTrue(app.staticTexts["intentionStart.error"].waitForExistence(timeout: 8))
        XCTAssertEqual(note.value as? String, "A note to retry")
        let skip = app.buttons["intentionStart.skipNote"]
        scrollElementAboveKeyboard(skip, in: app)
        scrollElementIntoVisibleFrame(skip, in: app)
        tap(skip, thenWaitForRoot: "session", in: app)
    }

    private func hideIntentionKeyboard(_ identifier: String, in app: XCUIApplication) {
        let keyboard = app.keyboards.firstMatch
        guard keyboard.exists else { return }
        let hide = app.buttons[identifier]
        XCTAssertTrue(hide.waitForExistence(timeout: 5))
        tapByStableCenter(hide, in: app)
        // UIKit can retain a keyboard accessibility element after dismissal.
        // The caller checks the actual action's position above that keyboard.
    }

    @MainActor
    private func prepareIntention(failNotes: Bool) throws -> XCUIApplication {
        let app = makeApp(seedAuthenticated: true, resetStore: true, sessionSeconds: 600, timerMultiplier: 0.05)
        app.launchEnvironment["SP_UI_TEST_INTENTION_NOTE_FAILURE"] = failNotes ? "1" : "0"
        app.launch()
        waitForRoot("home", in: app, failureMessage: "Home did not open")
        let intentions = app.buttons["home.intentionsButton"]
        scrollElementAboveTabBar(intentions, in: app)
        tapByStableCenter(intentions, in: app)
        let title = app.textFields["intentions.title"]
        // An axis-enabled TextField may be exposed as a text view by iOS.
        let titleEditor = title.waitForExistence(timeout: 5) ? title : app.textViews["intentions.title"]
        XCTAssertTrue(titleEditor.waitForExistence(timeout: 5))
        titleEditor.tapAndType("Build self-control", in: app)
        hideIntentionKeyboard("intentions.hideKeyboard", in: app)
        let save = app.buttons["intentions.save"]
        scrollElementAboveKeyboard(save, in: app)
        scrollElementIntoVisibleFrame(save, in: app)
        tapByStableCenter(save, in: app)
        let select = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "intentions.select.")).firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 8))
        scrollElementAboveKeyboard(select, in: app)
        scrollElementIntoVisibleFrame(select, in: app)
        tapByStableCenter(select, in: app)
        XCTAssertTrue(app.buttons["Shown on Home"].waitForExistence(timeout: 8))
        tapByStableCenter(app.buttons["intentions.close"], in: app)
        XCTAssertTrue(app.otherElements["home.intentionBanner"].waitForExistence(timeout: 8))
        for _ in 0..<5 {
            let begin = app.buttons["home.beginButton"]
            if begin.isHittable, begin.frame.maxY < app.tabBars.firstMatch.frame.minY {
                tapByStableCenter(begin, in: app)
                return app
            }
            app.swipeDown()
        }
        XCTFail("Begin did not become visible")
        return app
    }
}
