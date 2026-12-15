import XCTest

/// Tap-dependent verification checks that used to be manual owner checklists (#1215).
///
/// Each test names the source issue it covers (`testIssue1201_...`) and attaches a
/// screenshot at every asserted state. They live in `StillPointAppUITests` so they share
/// its helpers, but no CI lane lists them: `scripts/e2e/run-ios-tests.sh` runs explicit
/// test names, so these run only when asked for by name (see the PR for the command).
extension StillPointAppUITests {
    // MARK: - Issue #787

    @MainActor
    func testIssue787_completionAutosavesAndSurvivesRelaunch() throws {
        let app = finishSitToCompletion(forceCreateSessionFailure: false)
        XCTAssertTrue(app.buttons["completion.addPhotoButton"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.sliders.count, 0, "Legacy sliders were retired under #766")

        let calm = app.buttons["completion.moodMatrix.calm.after.3"]
        XCTAssertTrue(calm.waitForExistence(timeout: 10))
        scrollElementAboveTabBar(calm, in: app)
        XCTAssertTrue(tapByStableCenter(calm, in: app))
        XCTAssertTrue(app.staticTexts["completion.moodMatrixSavedIndicator"].waitForExistence(timeout: 10))

        let note = app.textViews["completion.endNoteEditor"]
        scrollElementIntoVisibleFrame(note, in: app, maxSwipes: 8)
        note.tapAndType("A quiet moment after the sit", in: app)
        XCTAssertTrue(app.staticTexts["completion.savedIndicator"].waitForExistence(timeout: 10))
        let returnButton = app.buttons["completion.returnButton"]
        XCTAssertEqual(returnButton.label, "save and return to home")
        scrollElementIntoVisibleFrame(returnButton, in: app, maxSwipes: 8)
        scrollElementAboveKeyboard(returnButton, in: app)
        XCTAssertTrue(tapByStableCenter(returnButton, in: app, timeout: 12))
        waitForRoot("home", in: app, failureMessage: "Return did not reach Home")
        attachScreenshot("787-autosaved-and-returned", of: app)
        terminateAppReliably(app)

        let relaunched = makeApp(seedAuthenticated: true, resetStore: false, forceProgressTab: true)
        relaunched.launch()
        XCTAssertTrue(relaunched.staticTexts["history.title"].waitForExistence(timeout: 30))
        openHistoryJourneyView(in: relaunched)
        let row = relaunched.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "history.session.")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertTrue((row.value as? String ?? "").contains("calm:nil/3"), "Saved mood missing after relaunch: \(String(describing: row.value))")
        scrollElementAboveTabBar(row, in: relaunched)
        XCTAssertTrue(tapByStableCenter(row, in: relaunched))
        XCTAssertTrue(relaunched.staticTexts["A quiet moment after the sit"].waitForExistence(timeout: 10))
        attachScreenshot("787-note-and-mood-reloaded", of: relaunched)
    }

    // MARK: - Shared steps

    private func attachScreenshot(_ name: String, of app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Looks up a Settings session-screen toggle, scrolled clear of the tab bar.
    private func sessionScreenToggle(_ slug: String, in app: XCUIApplication) -> XCUIElement {
        let toggle = app.switches["settings.sessionScreen.\(slug)Toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 8), "Missing \(slug) toggle")
        scrollIntoMiddleBand(toggle, in: app)
        return toggle
    }

    /// Scrolls in small steps, up or down, until the element sits below the top safe
    /// area and above the tab bar. `scrollElementAboveTabBar` only swipes up, which
    /// pushes an earlier toggle off the top once a later one has been scrolled to.
    private func scrollIntoMiddleBand(_ element: XCUIElement, in app: XCUIApplication, maxSteps: Int = 14) {
        let tabBar = app.tabBars.firstMatch
        let bottomLimit = tabBar.exists ? tabBar.frame.minY - 8 : app.frame.maxY - 8
        let topLimit = app.frame.minY + 90
        for _ in 0..<maxSteps {
            let frame = element.frame
            let tooHigh = frame.minY < topLimit
            let tooLow = frame.maxY > bottomLimit
            if !tooHigh && !tooLow { return }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: tooLow ? 0.62 : 0.4))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: tooLow ? 0.42 : 0.6))
            from.press(forDuration: 0.05, thenDragTo: to)
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        }
        XCTFail("Could not scroll \(element) into view")
    }

    private func isOn(_ toggle: XCUIElement) -> Bool {
        (toggle.value as? String) == "1"
    }

    /// Flips a toggle and waits for its value to follow.
    private func setSessionScreenToggle(_ slug: String, on: Bool, in app: XCUIApplication) {
        let toggle = sessionScreenToggle(slug, in: app)
        if isOn(toggle) != on {
            tapSwitch(toggle, in: app)
        }
        waitForAccessibilityValue(toggle, on ? "1" : "0", timeout: 5)
        XCTAssertEqual(isOn(toggle), on, "\(slug) toggle did not turn \(on ? "on" : "off")")
    }

    /// Launches a signed-in account on Settings. `reset` wipes the store and the
    /// persisted toggles, so only the first launch of a persistence test passes `true`.
    @MainActor
    private func launchSettings(reset: Bool) -> XCUIApplication {
        let app = makeApp(
            seedAuthenticated: true,
            resetStore: reset,
            sessionSeconds: 600,
            timerMultiplier: 0.05,
            forceSettingsTab: true
        )
        app.launch()
        XCTAssertTrue(app.staticTexts["settings.title"].waitForExistence(timeout: 30), "Settings did not open")
        return app
    }

    /// Opens Home from Settings and begins a sit, waiting for the session screen.
    @MainActor
    private func beginSitFromSettings(in app: XCUIApplication) {
        let homeTab = app.tabBars.buttons["tab.home"]
        if homeTab.waitForExistence(timeout: 5) {
            tapByStableCenter(homeTab, in: app)
        } else {
            tapByStableCenter(app.tabBars.buttons.element(boundBy: 0), in: app)
        }
        let beginButton = app.buttons["home.beginButton"]
        XCTAssertTrue(beginButton.waitForExistence(timeout: 10), "Home did not open")
        tap(beginButton, thenWaitForRoot: "session", in: app)
    }

    /// The components the session screen reports as shown, from the UI-test marker.
    private func shownComponents(in app: XCUIApplication) -> String {
        let marker = app.otherElements["session.screenComponentsMarker"]
        XCTAssertTrue(marker.waitForExistence(timeout: 10), "Session screen components marker missing")
        return (marker.value as? String) ?? ""
    }

    // MARK: - Issue #1201

    /// Issue #1201 (iOS boxes 4 and 6): Settings > SESSION SCREEN toggles hide and
    /// restore the components during a sit, the countdown and end control stay, and the
    /// choice persists across an app relaunch.
    @MainActor
    func testIssue1201_sessionScreenTogglesHideRestoreAndPersistAcrossRelaunch() throws {
        // 1. Hide everything in Settings, then start a sit.
        let first = launchSettings(reset: true)
        for slug in ["blockGrid", "progressBar", "mindStateBar", "statusLabel"] {
            setSessionScreenToggle(slug, on: true, in: first)
        }
        attachScreenshot("1201-settings-all-on", of: first)
        for slug in ["blockGrid", "progressBar", "mindStateBar", "statusLabel"] {
            setSessionScreenToggle(slug, on: false, in: first)
        }
        attachScreenshot("1201-settings-all-off", of: first)

        beginSitFromSettings(in: first)
        XCTAssertEqual(shownComponents(in: first), "none", "All four components should be hidden")
        XCTAssertFalse(first.staticTexts["session.statusLabel"].exists, "Status label should be gone")
        XCTAssertTrue(first.staticTexts["session.timerLabel"].exists, "Countdown must stay visible")
        XCTAssertTrue(first.buttons["session.endEarlyButton"].waitForExistence(timeout: 8), "End control must stay")
        attachScreenshot("1201-session-all-hidden", of: first)

        // 2. Relaunch without a reset: the toggles are still off.
        terminateAppReliably(first)
        let second = launchSettings(reset: false)
        for slug in ["blockGrid", "progressBar", "mindStateBar", "statusLabel"] {
            XCTAssertFalse(isOn(sessionScreenToggle(slug, in: second)), "\(slug) came back on after relaunch")
        }
        attachScreenshot("1201-settings-after-relaunch-all-off", of: second)

        // 3. Restore two of them; the sit shows exactly those two, and they persist too.
        setSessionScreenToggle("blockGrid", on: true, in: second)
        setSessionScreenToggle("statusLabel", on: true, in: second)
        beginSitFromSettings(in: second)
        XCTAssertEqual(shownComponents(in: second), "blockGrid,statusLabel")
        XCTAssertTrue(second.staticTexts["session.statusLabel"].waitForExistence(timeout: 5), "Status label should return")
        XCTAssertTrue(second.staticTexts["session.timerLabel"].exists)
        attachScreenshot("1201-session-grid-and-status-restored", of: second)

        terminateAppReliably(second)
        let third = launchSettings(reset: false)
        XCTAssertTrue(isOn(sessionScreenToggle("blockGrid", in: third)))
        XCTAssertFalse(isOn(sessionScreenToggle("progressBar", in: third)))
        XCTAssertFalse(isOn(sessionScreenToggle("mindStateBar", in: third)))
        XCTAssertTrue(isOn(sessionScreenToggle("statusLabel", in: third)))
        attachScreenshot("1201-settings-after-second-relaunch", of: third)
    }

    /// Issue #1201 (iOS box 5, kept honest): with minimal view on, nothing optional shows
    /// whatever the toggles say, and turning minimal view off restores the saved layout.
    @MainActor
    func testIssue1201_minimalViewHidesEverythingThenRestoresSavedLayout() throws {
        let app = launchSettings(reset: true)
        setSessionScreenToggle("progressBar", on: false, in: app)
        beginSitFromSettings(in: app)
        XCTAssertEqual(shownComponents(in: app), "blockGrid,mindStateBar,statusLabel")
        attachScreenshot("1201-session-before-minimal", of: app)

        let minimalToggle = app.buttons["session.minimalViewToggle"]
        XCTAssertTrue(minimalToggle.waitForExistence(timeout: 8))
        tapByStableCenter(minimalToggle, in: app)
        XCTAssertTrue(app.staticTexts["session.minimalViewHint"].waitForExistence(timeout: 5))
        XCTAssertEqual(shownComponents(in: app), "none", "Minimal view must hide every optional component")
        XCTAssertFalse(app.staticTexts["session.statusLabel"].exists)
        XCTAssertTrue(app.staticTexts["session.timerLabel"].exists)
        attachScreenshot("1201-session-minimal", of: app)

        // Tap anywhere to come back: the saved layout (progress bar off) returns.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        let restored = NSPredicate(format: "value == %@", "blockGrid,mindStateBar,statusLabel")
        expectation(for: restored, evaluatedWith: app.otherElements["session.screenComponentsMarker"])
        waitForExpectations(timeout: 8)
        XCTAssertTrue(app.staticTexts["session.statusLabel"].waitForExistence(timeout: 5))
        attachScreenshot("1201-session-after-minimal-exit", of: app)
    }

    // MARK: - Foreground authentication (#1059, #1068)

    /// Start from Home so a reset to the fixture's initial route cannot
    /// masquerade as a successful return to a running sit.
    @MainActor
    private func beginSitBeforeAuthRefresh(secondAccount: Bool) -> XCUIApplication {
        let app = makeApp(
            seedAuthenticated: true, resetStore: true, sessionSeconds: 600,
            holdMeSeconds: 2, secondAccount: secondAccount
        )
        app.launch()
        waitForRoot("home", in: app, failureMessage: "Missing signed-in Home")
        tap(app.buttons["home.beginButton"], thenWaitForRoot: "session", in: app)
        XCTAssertTrue(app.staticTexts["session.timerLabel"].waitForExistence(timeout: 8))
        return app
    }

    @MainActor
    func testIssue1059_sameAccountForegroundKeepsTheSitRunning() throws {
        let app = beginSitBeforeAuthRefresh(secondAccount: false)
        let root = app.otherElements["root.currentView.session"]
        let previousRead = try XCTUnwrap(root.value as? String)
        let timer = app.staticTexts["session.timerLabel"]
        let previousTime = timer.label
        backgroundAndReactivate(app)
        // The held read changes the auth-check metric when the response lands.
        // Checking the route immediately after activation would race that read.
        let refreshed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND value != %@ AND value != %@",
                                   previousRead, "coldStartAuthCheckMs=unknown"),
            object: root
        )
        XCTAssertEqual(XCTWaiter().wait(for: [refreshed], timeout: 20), .completed)
        XCTAssertTrue(timer.exists)
        XCTAssertNotEqual(timer.label, previousTime)
        attachScreenshot("1059-running-after-foreground-auth", of: app)
    }

    /// Simulate the result another window's login would produce on revalidation.
    /// This uses one scene and a held fixture read, without real iPad multitasking.
    @MainActor
    func testIssue1068_differentAccountForegroundClosesThePreviousSit() throws {
        let app = beginSitBeforeAuthRefresh(secondAccount: true)
        backgroundAndReactivate(app)
        waitForRoot("home", in: app, timeout: 25, failureMessage: "Old account's sit remained open")
        XCTAssertFalse(app.staticTexts["session.timerLabel"].exists)
        openSettings(in: app)
        let username = app.staticTexts["settings.usernameDisplay"]
        XCTAssertTrue(username.waitForExistence(timeout: 8))
        XCTAssertEqual(username.label, "ios_second")
        attachScreenshot("1068-adopted-account-after-sit", of: app)
    }

    // MARK: - Issue #1076

    /// Launches a seeded account on Home. `env` adds the #1199 state-seed flags.
    @MainActor
    private func launchHome(seeds env: [String: String]) -> XCUIApplication {
        let app = makeApp(
            seedAuthenticated: true,
            resetStore: true,
            sessionSeconds: 10,
            timerMultiplier: 2.0
        )
        for (key, value) in env { app.launchEnvironment[key] = value }
        app.launch()
        waitForRoot("home", in: app, failureMessage: "Home screen did not appear", assertColdStart: false)
        return app
    }

    /// The big day numbers on Home (one per track card), in screen order.
    private func homeDayNumbers(in app: XCUIApplication) -> [String] {
        app.staticTexts
            .matching(NSPredicate(format: "label MATCHES %@", "^[0-9]+$"))
            .allElementsBoundByIndex
            .map(\.label)
    }

    private func doneTodayBadgeCount(in app: XCUIApplication) -> Int {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "DONE TODAY")).count
    }

    /// Issue #1076 scenario 1: with both tracks due the Combine action sits under Track
    /// Two; "Keep them separate" starts nothing; "Combine anyway" starts one sit that,
    /// when finished, credits both tracks, removes the action and shows "Combined" in History.
    @MainActor
    func testIssue1076_combineHappyPathCreditsBothTracksAndShowsCombinedInHistory() throws {
        let app = launchHome(seeds: ["SP_UI_TEST_DUAL_TRACK": "1"])
        let combineButton = app.buttons["home.combineButton"]
        scrollElementIntoVisibleFrame(combineButton, in: app)
        XCTAssertTrue(combineButton.waitForExistence(timeout: 10), "Combine action should be offered with both tracks due")
        XCTAssertEqual(doneTodayBadgeCount(in: app), 0)
        let dayNumbersBefore = homeDayNumbers(in: app)
        XCTAssertEqual(dayNumbersBefore.count, 2, "Expected a day number per track card: \(dayNumbersBefore)")
        attachScreenshot("1076-home-combine-offered", of: app)

        // Keep them separate: the confirmation closes and nothing starts.
        tapByStableCenter(combineButton, in: app)
        let keepSeparate = app.alerts.firstMatch.buttons["Keep them separate"].firstMatch
        XCTAssertTrue(keepSeparate.waitForExistence(timeout: 5), "Confirmation should open")
        attachScreenshot("1076-combine-confirmation", of: app)
        tapByStableCenter(keepSeparate, in: app)
        XCTAssertTrue(combineButton.waitForExistence(timeout: 5), "Action should remain after keeping them separate")
        XCTAssertFalse(app.otherElements["root.currentView.session"].exists, "Keep separate must start nothing")

        // Combine anyway: one sit starts, and finishing it credits both tracks.
        tapByStableCenter(combineButton, in: app)
        let confirm = app.alerts.firstMatch.buttons["Combine anyway"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        tapByStableCenter(confirm, in: app)
        waitForRoot("session", in: app, failureMessage: "Combined sit did not start", assertColdStart: false)

        // The sit runs to its natural end. Never fall back to End Early: that would credit
        // neither track and fail the both-track assertions below for the wrong reason.
        let completionRoot = app.otherElements["root.currentView.completion"]
        XCTAssertTrue(completionRoot.waitForExistence(timeout: 90), "Combined sit did not reach its natural completion")
        attachScreenshot("1076-combined-completion", of: app)
        let returnButton = app.buttons["completion.returnButton"]
        XCTAssertTrue(returnButton.waitForExistence(timeout: 8))
        scrollElementIntoVisibleFrame(returnButton, in: app)
        tap(returnButton, thenWaitForRoot: "home", in: app)

        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "DONE TODAY")).firstMatch.waitForExistence(timeout: 10)
        )
        XCTAssertEqual(doneTodayBadgeCount(in: app), 2, "Both tracks should show done today")
        let dayNumbersAfter = homeDayNumbers(in: app)
        XCTAssertEqual(dayNumbersAfter.count, 2)
        for (before, after) in zip(dayNumbersBefore, dayNumbersAfter) {
            XCTAssertEqual(Int(after), (Int(before) ?? -2) + 1, "Each day number should be up by one")
        }
        XCTAssertFalse(app.buttons["home.combineButton"].exists, "Action should be gone once both tracks are done")
        attachScreenshot("1076-home-after-combined", of: app)

        openTab(identifier: "tab.progress", in: app, waitingFor: app.staticTexts["history.title"])
        openHistoryJourneyView(in: app)
        let combinedLabel = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@", "history.session.", "Combined")
        ).firstMatch
        XCTAssertTrue(combinedLabel.waitForExistence(timeout: 10), "History should label the sit Combined")
        attachScreenshot("1076-history-combined", of: app)
    }

    /// Issue #1076 scenario 2: no Combine action with one track done, during a recovery
    /// ramp, or on a single-track account.
    @MainActor
    func testIssue1076_combineNotOfferedWhenOneTrackDoneInRecoveryOrSingleTrack() throws {
        let primaryDone = launchHome(seeds: ["SP_UI_TEST_DUAL_TRACK_PRIMARY_DONE": "1"])
        XCTAssertEqual(doneTodayBadgeCount(in: primaryDone), 1, "Track One should read done today")
        XCTAssertFalse(primaryDone.buttons["home.combineButton"].waitForExistence(timeout: 3))
        attachScreenshot("1076-no-combine-one-track-done", of: primaryDone)
        terminateAppReliably(primaryDone)

        let recovery = launchHome(seeds: ["SP_UI_TEST_DUAL_TRACK": "1", "SP_UI_TEST_RECOVERY_RAMP": "1"])
        XCTAssertTrue(recovery.descendants(matching: .any).matching(identifier: "home.trackTwo").firstMatch.waitForExistence(timeout: 10), "Expected a dual-track Home")
        XCTAssertFalse(recovery.buttons["home.combineButton"].waitForExistence(timeout: 3))
        attachScreenshot("1076-no-combine-during-recovery", of: recovery)
        terminateAppReliably(recovery)

        let single = launchHome(seeds: [:])
        XCTAssertTrue(single.buttons["home.beginButton"].waitForExistence(timeout: 10))
        XCTAssertFalse(single.buttons["home.combineButton"].waitForExistence(timeout: 3))
        attachScreenshot("1076-no-combine-single-track", of: single)
    }

    /// Starts a combined sit from Home (both tracks due) and returns the day numbers
    /// Home showed before it.
    @MainActor
    private func startCombinedSitAndReturnDayNumbers(_ app: XCUIApplication) -> [String] {
        waitForRoot("home", in: app, failureMessage: "Home screen did not appear", assertColdStart: false)
        let combineButton = app.buttons["home.combineButton"]
        scrollElementIntoVisibleFrame(combineButton, in: app)
        XCTAssertTrue(combineButton.waitForExistence(timeout: 10))
        let dayNumbersBefore = homeDayNumbers(in: app)
        tapByStableCenter(combineButton, in: app)
        let confirm = app.alerts.firstMatch.buttons["Combine anyway"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        tapByStableCenter(confirm, in: app)
        waitForRoot("session", in: app, failureMessage: "Combined sit did not start", assertColdStart: false)
        return dayNumbersBefore
    }

    private func assertNothingCreditedAndCombineOfferedAgain(
        in app: XCUIApplication,
        dayNumbersBefore: [String],
        screenshot: String
    ) {
        XCTAssertEqual(doneTodayBadgeCount(in: app), 0, "Nothing should be credited")
        XCTAssertEqual(homeDayNumbers(in: app), dayNumbersBefore, "Day numbers should be unchanged")
        let offeredAgain = app.buttons["home.combineButton"]
        scrollElementIntoVisibleFrame(offeredAgain, in: app)
        XCTAssertTrue(offeredAgain.waitForExistence(timeout: 10), "The Combine action should be offered again")
        attachScreenshot(screenshot, of: app)
    }

    /// Issue #1076 scenario 2: End Early on a combined sit credits nothing, leaves the day
    /// numbers alone and offers the action again.
    @MainActor
    func testIssue1076_endEarlyOnCombinedSitCreditsNothing() throws {
        let app = makeApp(seedAuthenticated: true, resetStore: true, sessionSeconds: 600, timerMultiplier: 0.05)
        app.launchEnvironment["SP_UI_TEST_DUAL_TRACK"] = "1"
        app.launch()
        let dayNumbersBefore = startCombinedSitAndReturnDayNumbers(app)

        let endEarly = app.buttons["session.endEarlyButton"]
        XCTAssertTrue(endEarly.waitForExistence(timeout: 8), "End Early control should show during the sit")
        attachScreenshot("1076-combined-sit-running", of: app)
        tapByStableCenter(endEarly, in: app)
        let completionRoot = app.otherElements["root.currentView.completion"]
        XCTAssertTrue(completionRoot.waitForExistence(timeout: 30), "End Early should open the completion screen")
        let returnButton = app.buttons["completion.returnButton"]
        XCTAssertTrue(returnButton.waitForExistence(timeout: 8))
        scrollElementIntoVisibleFrame(returnButton, in: app)
        tap(returnButton, thenWaitForRoot: "home", in: app)
        assertNothingCreditedAndCombineOfferedAgain(
            in: app, dayNumbersBefore: dayNumbersBefore, screenshot: "1076-home-after-end-early"
        )
    }

    /// Issue #1076 scenario 2, the discard path: Abandon on a combined sit credits nothing
    /// either. Separate from End Early, which saves the sit.
    @MainActor
    func testIssue1076_abandoningCombinedSitCreditsNothing() throws {
        let app = makeApp(seedAuthenticated: true, resetStore: true, sessionSeconds: 600, timerMultiplier: 0.05)
        app.launchEnvironment["SP_UI_TEST_DUAL_TRACK"] = "1"
        app.launch()
        let dayNumbersBefore = startCombinedSitAndReturnDayNumbers(app)

        let abandon = app.buttons["session.abandonButton"]
        XCTAssertTrue(abandon.waitForExistence(timeout: 8), "Abandon control should show during the sit")
        tapByStableCenter(abandon, in: app)
        waitForRoot("home", in: app, failureMessage: "Home did not return after abandoning", assertColdStart: false)
        assertNothingCreditedAndCombineOfferedAgain(
            in: app, dayNumbersBefore: dayNumbersBefore, screenshot: "1076-home-after-abandon"
        )
    }

    /// Issue #1076 scenario 3: a combined sit finished while offline queues, syncs once
    /// on reconnect, and advances both tracks' counters once.
    ///
    /// The real offline queue and sync coordinator run unmodified. The only seam is the
    /// network edge: `SP_UI_TEST_FORCE_CREATE_SESSION_FAILURE` makes the fake backend's
    /// `createSession` fail as a dead network does (#875). "Reconnect" is a relaunch
    /// without that flag and without any seed flag or store reset, so the persisted fake
    /// backend and the persisted queue file carry over and the app's launch-time
    /// `flushOfflineQueue` uploads the queued sit.
    @MainActor
    func testIssue1076_combinedSitFinishedOfflineQueuesThenSyncsOnceOnReconnect() throws {
        let offline = makeApp(
            seedAuthenticated: true,
            resetStore: true,
            sessionSeconds: 10,
            timerMultiplier: 2.0,
            forceCreateSessionFailure: true
        )
        offline.launchEnvironment["SP_UI_TEST_DUAL_TRACK"] = "1"
        offline.launch()
        let dayNumbersBefore = startCombinedSitAndReturnDayNumbers(offline)
        XCTAssertEqual(dayNumbersBefore.count, 2, "Expected a day number per track card: \(dayNumbersBefore)")

        let completionRoot = offline.otherElements["root.currentView.completion"]
        XCTAssertTrue(completionRoot.waitForExistence(timeout: 90), "Combined sit did not reach its natural completion")
        XCTAssertTrue(offline.staticTexts["completion.dayTitle"].waitForExistence(timeout: 8))
        // Queued, not synced: a sit pending sync has no server row, so the mood ratings
        // are hidden (#875), where a synced sit shows them.
        XCTAssertTrue(
            offline.textViews["completion.endNoteEditor"].waitForExistence(timeout: 8),
            "The note stays on a queued sit's completion screen"
        )
        XCTAssertEqual(moodRatingCells(in: offline).count, 0, "Mood ratings shown on a sit queued offline")
        attachScreenshot("1076-offline-completion-queued", of: offline)
        let returnButton = offline.buttons["completion.returnButton"]
        scrollElementIntoVisibleFrame(returnButton, in: offline, maxSwipes: 8)
        XCTAssertTrue(tapByStableCenter(returnButton, in: offline, timeout: 12))
        waitForRoot("home", in: offline, failureMessage: "Home did not return after the offline sit", assertColdStart: false)
        attachScreenshot("1076-offline-home-pending", of: offline)
        terminateAppReliably(offline)

        // Reconnect: the same persisted store and queue, the network edge no longer failing.
        let online = makeApp(
            seedAuthenticated: true,
            resetStore: false,
            sessionSeconds: 10,
            timerMultiplier: 2.0,
            forceCreateSessionFailure: false
        )
        online.launch()
        waitForRoot("home", in: online, failureMessage: "Home did not appear after reconnecting", assertColdStart: false)
        let doneBadges = online.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "DONE TODAY"))
        XCTAssertTrue(
            doneBadges.firstMatch.waitForExistence(timeout: 20),
            "The queued sit did not sync on reconnect"
        )
        XCTAssertEqual(doneBadges.count, 2, "Both tracks should read done today after the sync")
        // The day numbers refresh from a separate account read that can land after the
        // DONE TODAY badges, so wait (bounded) for them instead of reading once.
        let expectedDayNumbers = dayNumbersBefore.map { String((Int($0) ?? -2) + 1) }
        let numbersAdvanced = NSPredicate { _, _ in self.homeDayNumbers(in: online) == expectedDayNumbers }
        let numbersResult = XCTWaiter().wait(
            for: [XCTNSPredicateExpectation(predicate: numbersAdvanced, object: nil)],
            timeout: 15
        )
        XCTAssertEqual(
            numbersResult, .completed,
            "Each day number should advance exactly once: \(dayNumbersBefore) -> \(homeDayNumbers(in: online))"
        )
        XCTAssertFalse(online.buttons["home.combineButton"].exists, "Action should be gone once both tracks are done")
        attachScreenshot("1076-reconnected-home", of: online)

        openTab(identifier: "tab.progress", in: online, waitingFor: online.staticTexts["history.title"])
        openHistoryJourneyView(in: online)
        let combinedRows = online.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@", "history.session.", "Combined")
        )
        XCTAssertTrue(combinedRows.firstMatch.waitForExistence(timeout: 10), "History should show the synced combined sit")
        XCTAssertEqual(combinedRows.count, 1, "The queued sit should upload exactly once: \(combinedRows.allElementsBoundByIndex.map(\.label))")
        attachScreenshot("1076-reconnected-history", of: online)
    }

    // MARK: - Issue #949

    /// Issue #949 box 1 (History half): web-logged focus sessions show as "Focus ·
    /// <category>" rows, and "Focus" when the session has no category.
    @MainActor
    func testIssue949_focusHistoryRowsShowCategoryLabelsInSessionBuildup() throws {
        let app = makeApp(seedAuthenticated: true, resetStore: true, forceProgressTab: true)
        app.launchEnvironment["SP_UI_TEST_FOCUS_HISTORY"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["history.title"].waitForExistence(timeout: 30), "History did not open")
        attachScreenshot("949-history-calendar", of: app)

        openHistoryJourneyView(in: app)
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "history.session."))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10), "Session buildup should list the seeded sessions")
        attachScreenshot("949-session-buildup", of: app)

        func row(containing text: String) -> XCUIElement {
            app.buttons.matching(
                NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "history.session.", text)
            ).firstMatch
        }
        XCTAssertTrue(row(containing: "Focus \u{00B7} Reading").waitForExistence(timeout: 5), "Missing the Reading row")
        XCTAssertTrue(row(containing: "Focus \u{00B7} Writing").waitForExistence(timeout: 5), "Missing the Writing row")
        let labels = rows.allElementsBoundByIndex.map(\.label)
        let uncategorised = app.buttons["history.session.ui-seed-focus-uncategorised"]
        XCTAssertTrue(uncategorised.waitForExistence(timeout: 5), "Missing the uncategorised Focus row: \(labels)")
        XCTAssertTrue(
            uncategorised.label.components(separatedBy: ", ").contains("Focus"),
            "Uncategorised row should read exactly \"Focus\", with no category: \(uncategorised.label)"
        )
        XCTAssertEqual(labels.filter { $0.contains("Focus") }.count, 4, "Expected the four seeded focus rows: \(labels)")
    }

    /// Issue #949 box 2: "Focus · Listening" wraps to two lines in the label column, and
    /// the long (15-minute) focus session's bar is capped at the track's full width
    /// without shrinking the meditation bars beside it.
    @MainActor
    func testIssue949_listeningRowWrapsToTwoLinesAndLongFocusBarIsCapped() throws {
        let app = makeApp(seedAuthenticated: true, resetStore: true, forceProgressTab: true)
        app.launchEnvironment["SP_UI_TEST_FOCUS_HISTORY"] = "1"
        // A meditation sit to compare against: the focus-history seed layers on the
        // single-track account's two prior sits.
        app.launch()
        XCTAssertTrue(app.staticTexts["history.title"].waitForExistence(timeout: 30), "History did not open")
        openHistoryJourneyView(in: app)

        let listening = app.buttons["history.session.ui-seed-focus-listening"]
        XCTAssertTrue(listening.waitForExistence(timeout: 10), "Missing the Listening row")
        XCTAssertTrue(listening.label.contains("Focus \u{00B7} Listening"), "Unexpected label: \(listening.label)")
        let meditation = app.buttons["history.session.ui-seed-primary-1"]
        XCTAssertTrue(meditation.waitForExistence(timeout: 5), "Missing a meditation row to compare against")
        attachScreenshot("949-listening-row", of: app)

        // The label column is 72pt wide, so the wrapped label makes its row taller than a
        // one-line meditation row.
        XCTAssertGreaterThan(
            listening.frame.height, meditation.frame.height + 4,
            "Listening label should wrap to two lines: row \(listening.frame.height)pt vs \(meditation.frame.height)pt"
        )

        // The row's value is the bar's share of the track, 0 to 100 (UI-test mode only).
        // The 900 s focus bar is capped at 100, and the 120 s meditation bar, which sets
        // the scale, is still full.
        XCTAssertEqual(listening.value as? String, "bar 100", "Long focus bar should be capped at the full track")
        XCTAssertEqual(meditation.value as? String, "bar 100", "Meditation bar should keep its full scale")
    }

    // MARK: - Issue #754

    /// Issue #754 box 1 and the badge-copy box: with an active recovery ramp, saving a
    /// setting (ambient sound) leaves the amber badge on screen and today's duration
    /// at the ramped value. The badge text is the shared `recoveryProgressText`, the
    /// same words as web; web renders it uppercase and iOS as written, which is
    /// recorded here, not changed.
    @MainActor
    func testIssue754_recoveryBadgeAndDurationSurviveASettingsToggle() throws {
        let app = makeApp(seedAuthenticated: true, resetStore: true)
        app.launchEnvironment["SP_UI_TEST_RECOVERY_RAMP"] = "1"
        // The ambient-sound toggle asks for the microphone; allow it if the prompt appears.
        addUIInterruptionMonitor(withDescription: "Microphone permission") { alert in
            for title in ["Allow", "OK", "Allow While Using App"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
        app.launch()
        waitForRoot("home", in: app, failureMessage: "Home screen did not appear", assertColdStart: false)

        let badge = app.staticTexts["home.recoveryBadge"]
        XCTAssertTrue(badge.waitForExistence(timeout: 10), "Recovery badge should show on Home")
        let badgeBefore = badge.label
        XCTAssertNotNil(
            badgeBefore.range(of: "^recovery \\d+/\\d+ \u{00B7} ramping back to day \\d+$", options: .regularExpression),
            "Unexpected badge copy: \(badgeBefore)"
        )
        let durationLine = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "day \u{00B7} ")).firstMatch
        XCTAssertTrue(durationLine.waitForExistence(timeout: 5))
        let durationBefore = durationLine.label
        attachScreenshot("754-home-recovery-badge-before", of: app)

        openSettings(in: app)
        let ambient = app.switches["settings.ambientSoundToggle"]
        XCTAssertTrue(ambient.waitForExistence(timeout: 8))
        scrollIntoMiddleBand(ambient, in: app)
        let wasOn = isOn(ambient)
        tapSwitch(ambient, in: app)
        app.tap()  // lets the interruption monitor answer a microphone prompt
        waitForAccessibilityValue(ambient, wasOn ? "0" : "1", timeout: 8)
        // The toggle flips at once; the save runs behind the microphone prompt. Wait until the
        // fake backend has received the Settings request before leaving Settings.
        let requestCount = app.descendants(matching: .any).matching(identifier: "uiTest.settingsRequestCount").firstMatch
        XCTAssertTrue(requestCount.waitForExistence(timeout: 5), "Settings request marker missing")
        let saved = NSPredicate(format: "value != %@", "0")
        expectation(for: saved, evaluatedWith: requestCount)
        waitForExpectations(timeout: 15)
        attachScreenshot("754-settings-after-toggle", of: app)

        tapByStableCenter(app.tabBars.buttons.element(boundBy: 0), in: app)
        XCTAssertTrue(app.staticTexts["home.recoveryBadge"].waitForExistence(timeout: 10), "Badge should stay on Home")
        XCTAssertEqual(app.staticTexts["home.recoveryBadge"].label, badgeBefore, "Badge changed after a settings save")
        XCTAssertEqual(durationLine.label, durationBefore, "Ramped duration changed after a settings save")
        attachScreenshot("754-home-recovery-badge-after", of: app)
    }

    // MARK: - Issue #785

    @MainActor
    func testIssue785_transientInviteRetriesOnForeground() throws {
        let app = launchWithEnvironment([
            "SP_UI_TEST_BUDDY_INVITE_URL": "stillpoint://buddy/ui-test-token",
            "SP_UI_TEST_BUDDY_JOIN_OUTCOME": "noNetworkOnce",
        ])
        waitForRoot("home", in: app, failureMessage: "Home did not appear")
        let error = app.staticTexts["home.buddyInviteError"]
        XCTAssertTrue(error.waitForExistence(timeout: 20))
        XCTAssertEqual(error.label, "Could not reach the server. We will retry your invite.")
        waitForInviteCounter(1, in: app)
        backgroundAndReactivate(app)
        waitForRoot("buddySession", in: app, timeout: 30, failureMessage: "The retained invite did not retry")
        waitForInviteCounter(2, in: app)
        attachScreenshot("785-invite-retried", of: app)
    }

    @MainActor
    func testIssue785_terminalInvitesAreNotRetried() throws {
        let outcomes = [
            ("invalid", "Session not found"),
            ("expired", "This session is no longer available"),
            ("used", "Session already started; new guests cannot join"),
            ("notFriends", "You must be friends with the host to join"),
        ]
        for (outcome, message) in outcomes {
            let app = launchWithEnvironment([
                "SP_UI_TEST_BUDDY_INVITE_URL": "stillpoint://buddy/ui-test-token",
                "SP_UI_TEST_BUDDY_JOIN_OUTCOME": outcome,
            ])
            waitForRoot("home", in: app, failureMessage: "Home did not appear for \(outcome)")
            let error = app.staticTexts["home.buddyInviteError"]
            XCTAssertTrue(error.waitForExistence(timeout: 20))
            XCTAssertEqual(error.label, message)
            waitForInviteCounter(1, in: app)
            backgroundAndReactivate(app)
            waitForRoot("home", in: app, failureMessage: "Rejected invite routed away from Home")
            assertInviteJoinCountStays(1, in: app)
            attachScreenshot("785-\(outcome)-invite-consumed", of: app)
            app.terminate()
        }
    }

    @MainActor
    func testIssue785_logoutDuringJoinDoesNotHandInviteToNewAccount() throws {
        let app = launchWithEnvironment([
            "SP_UI_TEST_BUDDY_INVITE_URL": "stillpoint://buddy/ui-test-token",
            "SP_UI_TEST_BUDDY_HOLD_UNTIL_LOGOUT": "1",
        ])
        waitForRoot("home", in: app, failureMessage: "Home did not appear")
        waitForInviteCounter(1, in: app)
        waitForInviteCounter(0, identifier: "uiTest.buddyJoinFinishedCount", in: app)
        openSettings(in: app)
        let logout = app.buttons["settings.logoutButton"]
        scrollElementAboveTabBar(logout, in: app)
        tapByStableCenter(logout, in: app)
        waitForRoot("auth", in: app, failureMessage: "Logout did not clear the account")

        // Use a genuinely different fake identity, not a re-login to the fixture ID.
        let password = app.secureTextFields["auth.passwordField"]
        XCTAssertTrue(password.waitForExistence(timeout: 5))
        password.tapAndType("replacement-pass8!", in: app)
        app.textFields["auth.emailField"].tapAndType("replacement@stillpoint.test", in: app)
        tapByStableCenter(app.buttons["auth.signUpToggleButton"], in: app)
        let username = app.textFields["auth.usernameField"]
        XCTAssertTrue(username.waitForExistence(timeout: 5))
        username.tapAndType("replacement_account", in: app)
        username.typeText("\n")
        dismissKeyboardIfPresent(in: app)
        let submit = app.buttons["auth.submitButton"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: submit)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: 5), .completed)
        tapByStableCenter(submit, in: app)
        waitForRoot("home", in: app, timeout: 30, failureMessage: "New account did not stay on Home")
        openSettings(in: app)
        XCTAssertEqual(app.staticTexts["settings.usernameDisplay"].label, "replacement_account")
        waitForInviteCounter(1, identifier: "uiTest.buddyJoinFinishedCount", in: app)
        openTab(identifier: "tab.home", in: app)
        backgroundAndReactivate(app)
        waitForRoot("home", in: app, failureMessage: "Old invite reached the replacement account")
        assertInviteJoinCountStays(1, in: app)
        XCTAssertFalse(app.otherElements["root.currentView.buddySession"].exists)
        attachScreenshot("785-new-account-has-no-old-invite", of: app)
    }

    @MainActor
    private func backgroundAndReactivate(_ app: XCUIApplication) {
        XCUIApplication(bundleIdentifier: "com.apple.springboard").activate()
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.wait(for: .runningBackgroundSuspended, timeout: 5), "App did not background; state=\(app.state.rawValue)")
        app.activate()
    }

    private func waitForInviteCounter(_ count: Int, identifier: String = "uiTest.buddyJoinCount", in app: XCUIApplication) {
        let marker = app.otherElements[identifier]
        XCTAssertTrue(marker.waitForExistence(timeout: 5))
        let expected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", String(count)), object: marker)
        XCTAssertEqual(XCTWaiter().wait(for: [expected], timeout: 20), .completed)
    }

    private func assertInviteJoinCountStays(_ count: Int, in app: XCUIApplication) {
        waitForInviteCounter(count, in: app)
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", String(count)), object: app.otherElements["uiTest.buddyJoinCount"])
        changed.isInverted = true
        XCTAssertEqual(XCTWaiter().wait(for: [changed], timeout: 3), .completed)
    }

    // MARK: - Issue #1204

    private func launchWithEnvironment(_ env: [String: String]) -> XCUIApplication {
        let app = makeApp(seedAuthenticated: true, resetStore: true)
        for (key, value) in env { app.launchEnvironment[key] = value }
        app.launch()
        return app
    }

    private func creditedDay(in app: XCUIApplication) -> String? {
        let marker = app.otherElements["uiTest.creditedDay"]
        guard marker.waitForExistence(timeout: 30) else { return nil }
        let settled = NSPredicate(format: "value != %@", "unsettled")
        let expectation = XCTNSPredicateExpectation(predicate: settled, object: marker)
        _ = XCTWaiter().wait(for: [expectation], timeout: 30)
        return marker.value as? String
    }

    /// Just after local midnight an unfinished previous day is still the open practice
    /// day; with it finished, the new calendar day starts; at 6:00 it starts either way.
    @MainActor
    func testIssue1204_businessClockDecidesTheCreditedDayAtMidnightAndSixAm() throws {
        let zone = ["SP_UI_TEST_TIME_ZONE": "America/New_York"]
        let unfinished = launchWithEnvironment(zone.merging(["SP_UI_TEST_NOW": "2026-03-10T00:05:00"]) { $1 })
        XCTAssertEqual(creditedDay(in: unfinished), "2026-03-09")
        unfinished.terminate()

        let finished = launchWithEnvironment(zone.merging([
            "SP_UI_TEST_NOW": "2026-03-10T00:05:00",
            "SP_UI_TEST_YESTERDAY_DONE": "1",
        ]) { $1 })
        XCTAssertEqual(creditedDay(in: finished), "2026-03-10")
        finished.terminate()

        let sixAm = launchWithEnvironment(zone.merging(["SP_UI_TEST_NOW": "2026-03-10T06:00:00"]) { $1 })
        XCTAssertEqual(creditedDay(in: sixAm), "2026-03-10")
    }

    /// An invite the server rejects shows its message on Home; the fake got one join.
    @MainActor
    func testIssue1204_expiredInviteShowsAnErrorOnHome() throws {
        let app = launchWithEnvironment([
            "SP_UI_TEST_BUDDY_INVITE_URL": "stillpoint://buddy/ui-test-token",
            "SP_UI_TEST_BUDDY_JOIN_OUTCOME": "expired",
        ])
        waitForRoot("home", in: app, failureMessage: "Home screen did not appear")
        let error = app.staticTexts["home.buddyInviteError"]
        XCTAssertTrue(error.waitForExistence(timeout: 20), "Expired invite should show an error on Home")
        XCTAssertEqual(app.otherElements["uiTest.buddyJoinCount"].value as? String, "1")
    }

    /// A good invite opens the buddy waiting room through the real join path.
    @MainActor
    func testIssue1204_successfulInviteOpensTheWaitingRoom() throws {
        let app = launchWithEnvironment(["SP_UI_TEST_BUDDY_INVITE_URL": "stillpoint://buddy/ui-test-token"])
        waitForRoot("buddySession", in: app, timeout: 60, failureMessage: "Joining the invite should open the waiting room")
        XCTAssertEqual(app.otherElements["uiTest.buddyJoinCount"].value as? String, "1")
    }
}

extension StillPointAppUITests {
    /// A visible heading alone can hide the clipped row below it (#1295).
    /// Check the last ten-second cell before any interaction could scroll it.
    @MainActor
    func testLongSitShowsFinalBlocksAndHapticSettingsWithoutScrolling() throws {
        let app = makeApp(seedAuthenticated: true, resetStore: true, sessionSeconds: 1200, forceStartSession: true)
        app.launch()
        waitForRoot("session", in: app, failureMessage: "Expected a running sit")
        let sound = app.buttons["session.soundSettings"]
        XCTAssertTrue(sound.waitForExistence(timeout: 10))
        XCTAssertTrue(sound.isHittable)
        XCTAssertGreaterThanOrEqual(sound.frame.height, 44)
        let timer = app.scrollViews["session.timerScrollArea"]
        let last = app.staticTexts["60s"].firstMatch
        XCTAssertTrue(last.waitForExistence(timeout: 8))
        XCTAssertTrue(last.isHittable)
        XCTAssertLessThanOrEqual(last.frame.maxY, timer.frame.maxY + 0.5)
        for action in ["pauseResumeButton", "endEarlyButton"] {
            XCTAssertTrue(app.buttons["session." + action].isHittable, action)
        }
        sound.tap()

        let end = app.buttons["session.soundToggle.end"]
        XCTAssertTrue(end.waitForExistence(timeout: 8))
        let saved = try XCTUnwrap(end.value as? String)
        let haptic = app.buttons["Haptic"].firstMatch
        XCTAssertTrue(haptic.waitForExistence(timeout: 8))
        haptic.tap()
        let indication = app.staticTexts["session.endVibration"]
        XCTAssertTrue(indication.waitForExistence(timeout: 5))
        XCTAssertFalse(end.exists)
        let interval = app.buttons["Every second"].firstMatch
        XCTAssertTrue(interval.isHittable)
        interval.tap()
        XCTAssertTrue(interval.isSelected)
        attachScreenshot("haptic-settings", of: app)
        let done = app.buttons["session.soundDone"]
        done.tap()
        XCTAssertTrue(sound.waitForExistence(timeout: 8))
        XCTAssertTrue(sound.isHittable)
        XCTAssertTrue(last.isHittable)
        attachScreenshot("haptic-timer", of: app)

        sound.tap()
        XCTAssertTrue(indication.waitForExistence(timeout: 5))
        XCTAssertTrue(interval.isSelected)
        app.buttons["Tick"].firstMatch.tap()
        XCTAssertTrue(end.waitForExistence(timeout: 5))
        XCTAssertEqual(end.value as? String, saved)
        XCTAssertFalse(indication.exists)
    }

    /// #1294 and #1295 cover a Quick minute and an extended sit with
    /// tracking unlocked. The long grid may scroll, but the cue control
    /// must stay in view in both orientations and while the grid moves.
    @MainActor
    func testSessionOptionsStayReachableForShortAndExtendedSits() throws {
        for seconds in [60, 2400] {
            let app = makeApp(seedAuthenticated: true, resetStore: true,
                              sessionSeconds: seconds, timerMultiplier: 0.1,
                              forceStartSession: true)
            if seconds == 2400 { app.launchEnvironment["SP_UI_TEST_SNAPSHOT_SEED"] = "1" }
            app.launch()
            waitForRoot("session", in: app, failureMessage: "Expected a running sit")
            let sound = app.buttons["session.soundSettings"]
            XCTAssertTrue(sound.waitForExistence(timeout: 8))
            XCTAssertTrue(sound.isHittable)
            let timer = app.scrollViews["session.timerScrollArea"]
            let last = app.staticTexts["60s"].firstMatch
            if seconds == 2400 {
                let hold = app.descendants(matching: .any)["session.lightDistractionHoldButton"].firstMatch
                XCTAssertTrue(hold.waitForExistence(timeout: 8))
                XCTAssertTrue(hold.isHittable)
                for _ in 0..<4 where !last.exists || !last.isHittable || last.frame.maxY > timer.frame.maxY + 0.5 {
                    timer.swipeUp()
                }
            }
            XCTAssertTrue(last.waitForExistence(timeout: 8))
            XCTAssertTrue(last.isHittable)
            XCTAssertLessThanOrEqual(last.frame.maxY, timer.frame.maxY + 0.5)
            XCTAssertTrue(sound.isHittable)
            attachScreenshot("timer-portrait-\(seconds)", of: app)
            sound.tap()
            let haptic = app.buttons["Haptic"].firstMatch
            XCTAssertTrue(haptic.waitForExistence(timeout: 8))
            haptic.tap()
            XCTAssertTrue(app.staticTexts["session.endVibration"].waitForExistence(timeout: 5))
            app.buttons["session.soundDone"].tap()
            XCUIDevice.shared.orientation = .landscapeLeft
            let landscape = XCTNSPredicateExpectation(
                predicate: NSPredicate { window, _ in
                    guard let window = window as? XCUIElement else { return false }
                    return window.frame.width > window.frame.height
                }, object: app.windows.firstMatch
            )
            XCTAssertEqual(XCTWaiter().wait(for: [landscape], timeout: 8), .completed)
            XCTAssertTrue(sound.isHittable)
            XCTAssertEqual(sound.value as? String, "Haptic")
            attachScreenshot("timer-landscape-\(seconds)", of: app)
            XCUIDevice.shared.ensurePortraitOrientation()
            terminateAppReliably(app)
        }
    }

    /// #1297 / #1298. Covers choices and warnings, never device delivery.
    @MainActor
    func testSessionLockChoicesPersistAndExplainHapticAndFocus() throws {
        let app = makeApp(seedAuthenticated: true, resetStore: true, sessionSeconds: 600)
        app.launch()
        waitForRoot("home", in: app, failureMessage: "Expected Home")
        let setup = app.buttons["home.timerSetupButton"]
        XCTAssertTrue(setup.waitForExistence(timeout: 8))
        scrollElementAboveTabBar(setup, in: app)
        tapByStableCenter(setup, in: app)
        let awake = app.switches["home.keepScreenAwakeDuringSessionToggle"]
        let audio = app.switches["home.keepTickingWhileLockedToggle"]
        XCTAssertTrue(awake.waitForExistence(timeout: 8))
        XCTAssertTrue(isOn(awake))
        XCTAssertFalse(isOn(audio))
        tapSwitch(awake, in: app)
        waitForAccessibilityValue(awake, "0", timeout: 5)
        tapSwitch(audio, in: app)
        waitForAccessibilityValue(audio, "1", timeout: 5)

        app.buttons["Haptic"].firstMatch.tap()
        XCTAssertFalse(audio.exists)
        let warning = app.staticTexts["home.lockExplanation"]
        XCTAssertTrue(warning.label.contains("suspend vibrations"))
        let focus = app.descendants(matching: .any)["session.focusGuide"].firstMatch
        XCTAssertTrue(focus.waitForExistence(timeout: 5))
        focus.tap()
        let guidance = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Emergency Bypass")).firstMatch
        XCTAssertTrue(guidance.waitForExistence(timeout: 5))
        attachScreenshot("session-focus-guide", of: app)

        app.buttons["home.timerSetupDone"].tap()
        let begin = app.buttons["home.beginButton"]
        scrollIntoMiddleBand(begin, in: app)
        tap(begin, thenWaitForRoot: "session", in: app)
        let settings = app.buttons["session.soundSettings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        XCTAssertEqual(settings.value as? String, "Haptic")
        settings.tap()
        XCTAssertTrue(app.staticTexts["session.endVibration"].waitForExistence(timeout: 5))
        XCTAssertFalse(isOn(app.switches["session.keepScreenAwakeDuringSessionToggle"]))
        let lockedAudio = app.switches["session.keepTickingWhileLockedToggle"]
        XCTAssertFalse(lockedAudio.exists)
        app.buttons["Voice"].firstMatch.tap()
        XCTAssertTrue(lockedAudio.waitForExistence(timeout: 5))
        XCTAssertTrue(isOn(lockedAudio))
        XCTAssertTrue(app.staticTexts["session.lockExplanation"].label.contains("final minute"))
        tapSwitch(lockedAudio, in: app)
        waitForAccessibilityValue(lockedAudio, "0", timeout: 5)
        app.buttons["Tick"].firstMatch.tap()
        XCTAssertFalse(isOn(lockedAudio))
        attachScreenshot("locked-timer-cues", of: app)
    }
}
