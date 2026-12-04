import XCTest

extension StillPointAppUITests {
    @MainActor
    func testJournalReflectionRequiresConsentAndClearsOnClose() throws {
        let app = launchJournalReflections(fails: false)
        let create = app.buttons["journalInsights.create"]
        let note = app.switches["journalInsights.select.11111111-1111-4111-8111-111111111111"]
        revealJournalControl(note, in: app)
        tapSwitch(note, in: app)
        let consent = app.switches["journalInsights.consent"]
        revealJournalControl(consent, in: app)
        revealJournalControl(create, in: app)
        XCTAssertFalse(create.isEnabled)
        revealJournalControl(consent, in: app, towardTop: true)
        tapSwitch(consent, in: app)
        revealJournalControl(create, in: app)
        XCTAssertTrue(create.isEnabled)
        tapByStableCenter(create, in: app)
        XCTAssertTrue(app.staticTexts["journalInsights.result"].waitForExistence(timeout: 10))
        let sources = app.buttons["journalInsights.sources.0"]
        revealJournalControl(sources, in: app)
        tapByStableCenter(sources, in: app)
        XCTAssertEqual(sources.value as? String, "Expanded")
        revealJournalControl(app.staticTexts["journalInsights.source.1"], in: app)
        XCTAssertTrue(app.staticTexts["journalInsights.source.1"].exists)
        XCTAssertTrue(app.staticTexts["journalInsights.source.1"].label.contains("I keep planning tomorrow"))
        XCTAssertFalse(app.staticTexts["journalInsights.source.2"].exists)
        tapByStableCenter(app.buttons["journalInsights.close"], in: app)
        let open = app.buttons["journalInsights.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 8))
        tapByStableCenter(open, in: app)
        XCTAssertFalse(app.staticTexts["journalInsights.result"].exists)
        let newConsent = app.switches["journalInsights.consent"]
        revealJournalControl(newConsent, in: app)
        XCTAssertEqual(newConsent.value as? String, "0")
        revealJournalControl(app.buttons["journalInsights.create"], in: app)
        XCTAssertFalse(app.buttons["journalInsights.create"].isEnabled)
    }

    @MainActor
    func testJournalReflectionFailureRetainsSelectionAndRequiresFreshConsent() throws {
        let app = launchJournalReflections(fails: true)
        let note = app.switches["journalInsights.select.11111111-1111-4111-8111-111111111111"]
        revealJournalControl(note, in: app)
        tapSwitch(note, in: app)
        let consent = app.switches["journalInsights.consent"]
        revealJournalControl(consent, in: app)
        tapSwitch(consent, in: app)
        let create = app.buttons["journalInsights.create"]
        revealJournalControl(create, in: app)
        tapByStableCenter(create, in: app)
        XCTAssertTrue(app.staticTexts["journalInsights.error"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["journalInsights.remaining"].label.contains("2 of 3"))
        XCTAssertEqual(consent.value as? String, "0")
        revealJournalControl(note, in: app, towardTop: true)
        XCTAssertEqual(note.value as? String, "1")
        revealJournalControl(create, in: app)
        XCTAssertFalse(create.isEnabled)
    }

    /// Form rows can be virtualized; reveal each action before looking at its
    /// frame, and allow returning to a preceding row after an async result.
    private func revealJournalControl(_ element: XCUIElement, in app: XCUIApplication, towardTop: Bool = false) {
        for _ in 0..<10 {
            if element.exists {
                let nav = app.navigationBars.firstMatch
                let tabs = app.tabBars.firstMatch
                let top = nav.exists ? nav.frame.maxY + 8 : app.frame.minY + 24
                let bottom = tabs.exists ? tabs.frame.minY - 8 : app.frame.maxY - 24
                let frame = element.frame
                if frame.minY >= top, frame.maxY <= bottom, frame.width > 1 { return }
                if frame.minY < top { app.swipeDown() } else { app.swipeUp() }
            } else if towardTop { app.swipeDown() }
            else { app.swipeUp() }
        }
        XCTFail("Could not reveal journal control: \(element)")
    }

    @MainActor
    private func launchJournalReflections(fails: Bool) -> XCUIApplication {
        let app = makeApp(seedAuthenticated: true, resetStore: true)
        app.launchEnvironment["SP_UI_TEST_JOURNAL_INSIGHTS"] = "1"
        app.launchEnvironment["SP_UI_TEST_JOURNAL_INSIGHTS_FAILURE"] = fails ? "1" : "0"
        app.launch()
        waitForRoot("home", in: app, failureMessage: "Home did not appear")
        openTab(identifier: "tab.journal", in: app, waitingFor: app.staticTexts["journal.title"])
        let open = app.buttons["journalInsights.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        scrollElementAboveTabBar(open, in: app)
        tapByStableCenter(open, in: app)
        XCTAssertTrue(app.buttons["journalInsights.close"].waitForExistence(timeout: 8))
        return app
    }
}
