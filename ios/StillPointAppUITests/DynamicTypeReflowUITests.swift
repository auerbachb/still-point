import XCTest

/// #1254: at the largest accessibility text size (AX5) the Settings account rows
/// stack and the session controls stay inside the window and reachable by scrolling.
final class DynamicTypeReflowUITests: XCTestCase {
    private let launchTimeout: TimeInterval = 45

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.ensurePortraitOrientation()
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.ensurePortraitOrientation()
    }

    /// AX5, the largest accessibility category.
    private func launchAtLargestAccessibilitySize(_ app: XCUIApplication) {
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityXXXL"
        ]
        app.launch()
    }

    @MainActor
    func testSettingsAccountRowsStackAtLargestAccessibilitySize() throws {
        let app = makeApp(seedAuthenticated: true, resetStore: true, forceSettingsTab: true)
        launchAtLargestAccessibilitySize(app)

        waitForRoot("home", in: app, timeout: launchTimeout, failureMessage: "Authenticated shell did not appear")
        XCTAssertTrue(app.staticTexts["settings.title"].waitForExistence(timeout: 8))

        let editButton = app.buttons["settings.usernameEditButton"]
        let usernameValue = app.staticTexts["settings.usernameDisplay"]
        let usernameLabel = app.staticTexts["Username"]
        XCTAssertTrue(editButton.waitForExistence(timeout: 8), "Edit button should exist")
        XCTAssertTrue(usernameValue.exists)
        XCTAssertTrue(usernameLabel.exists)

        // Stacked: the label sits above the value and Edit instead of beside them.
        XCTAssertLessThanOrEqual(
            usernameLabel.frame.maxY,
            usernameValue.frame.minY + 1,
            "Username label should sit above its value at AX5"
        )
        XCTAssertLessThanOrEqual(
            usernameLabel.frame.maxY,
            editButton.frame.minY + 1,
            "Username label should sit above Edit at AX5"
        )
        // One line each: a split label would be about twice the value's height.
        XCTAssertLessThan(
            usernameLabel.frame.height,
            usernameValue.frame.height * 1.5,
            "Username label should not wrap across lines"
        )
        let window = app.windows.firstMatch.frame
        for element in [usernameLabel, usernameValue, editButton] {
            XCTAssertGreaterThanOrEqual(element.frame.minX, window.minX)
            XCTAssertLessThanOrEqual(element.frame.maxX, window.maxX)
        }
    }

    @MainActor
    func testSettingsUsernameRowStaysPinnedToEdgesAtDefaultSize() throws {
        let app = makeApp(seedAuthenticated: true, resetStore: true, forceSettingsTab: true)
        app.launch()

        waitForRoot("home", in: app, timeout: launchTimeout, failureMessage: "Authenticated shell did not appear")
        XCTAssertTrue(app.staticTexts["settings.title"].waitForExistence(timeout: 8))

        let editButton = app.buttons["settings.usernameEditButton"]
        let usernameLabel = app.staticTexts["Username"]
        XCTAssertTrue(editButton.waitForExistence(timeout: 8))
        let window = app.windows.firstMatch.frame

        // One line, label at the leading edge and Edit at the trailing edge.
        XCTAssertEqual(usernameLabel.frame.midY, editButton.frame.midY, accuracy: 20)
        XCTAssertLessThan(usernameLabel.frame.minX, window.minX + window.width * 0.2)
        XCTAssertGreaterThan(editButton.frame.maxX, window.maxX - window.width * 0.2)
    }

    @MainActor
    func testSessionControlsStayReachableAtLargestAccessibilitySize() throws {
        let app = makeApp(seedAuthenticated: true, resetStore: true, sessionSeconds: 600, forceStartSession: true)
        launchAtLargestAccessibilitySize(app)

        waitForRoot("session", in: app, timeout: launchTimeout, failureMessage: "Session screen did not appear")
        XCTAssertTrue(app.staticTexts["session.timerLabel"].waitForExistence(timeout: 8))

        let window = app.windows.firstMatch.frame
        let identifiers = [
            "session.pauseResumeButton",
            "session.endEarlyButton",
            "session.extendOneMinuteButton",
            "session.extendFiveMinuteButton",
            "session.abandonButton"
        ]
        for identifier in identifiers {
            let button = app.buttons[identifier]
            XCTAssertTrue(button.waitForExistence(timeout: 8), "\(identifier) should exist")
            // Controls scroll, so bring each one into view, then it must be
            // tappable and inside the window width (no clipped or squeezed pill).
            for _ in 0..<8 where !button.isHittable {
                // Portrait has separate timer and control scroll views. A
                // window-wide swipe can land in the timer on short phones.
                let controls = app.scrollViews["session.controlsScrollArea"]
                XCTAssertTrue(controls.exists, "AX5 controls should have their own scroll area")
                controls.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
                    .press(forDuration: 0.05, thenDragTo: controls.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)))
            }
            XCTAssertTrue(button.isHittable, "\(identifier) should be tappable after scrolling")
            XCTAssertGreaterThanOrEqual(button.frame.minX, window.minX, identifier)
            XCTAssertLessThanOrEqual(button.frame.maxX, window.maxX, identifier)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, "\(identifier) keeps its 44pt tap target")
            // #1254: the action pills reach the one-column fallback instead of
            // squeezing their labels into 2x2 cells.
            if identifier != "session.abandonButton" {
                XCTAssertGreaterThan(button.frame.width, window.width * 0.8, "\(identifier) should span the width at AX5")
            }
        }
        // Hittability alone does not prove the completion action works. Return
        // to End Early after checking the lower controls and actually use it.
        let endEarly = app.buttons["session.endEarlyButton"]
        let controls = app.scrollViews["session.controlsScrollArea"]
        for _ in 0..<8 where !endEarly.isHittable {
            controls.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
                .press(forDuration: 0.05, thenDragTo: controls.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        }
        XCTAssertTrue(endEarly.isHittable)
        endEarly.tap()
        waitForRoot("completion", in: app, timeout: 12, failureMessage: "End Early should open completion at AX5")
    }
    /// #1255: at default text size the "FINAL MINUTE" label sits fully inside
    /// the visible timer area, above the pinned controls, never cut by them.
    @MainActor
    func testFinalMinuteLabelIsFullyVisibleAtDefaultSize() throws {
        let app = makeApp(seedAuthenticated: true, resetStore: true, sessionSeconds: 600, forceStartSession: true)
        app.launch()

        waitForRoot("session", in: app, timeout: launchTimeout, failureMessage: "Session screen did not appear")
        XCTAssertTrue(app.staticTexts["session.timerLabel"].waitForExistence(timeout: 8))

        let label = app.staticTexts["session.finalMinuteLabel"]
        XCTAssertTrue(label.waitForExistence(timeout: 8), "FINAL MINUTE label should exist for a 10 minute sit")

        let window = app.windows.firstMatch.frame
        let frame = label.frame
        XCTAssertGreaterThanOrEqual(frame.minX, window.minX)
        XCTAssertLessThanOrEqual(frame.maxX, window.maxX)
        XCTAssertGreaterThanOrEqual(frame.minY, window.minY)
        XCTAssertLessThanOrEqual(frame.maxY, window.maxY)

        // The text must be on one line at its natural height (10pt mono caps is
        // about 12-14pt tall); a clipped label reports a shorter frame.
        XCTAssertGreaterThanOrEqual(frame.height, 11, "FINAL MINUTE label should not be clipped")

        // Inside the visible timer area, not cut by its bottom edge (#1255: the
        // scroll viewport ended at the divider and cut the label in half).
        let timerArea = app.scrollViews["session.timerScrollArea"]
        XCTAssertTrue(timerArea.waitForExistence(timeout: 4), "Timer scroll area should exist")
        XCTAssertLessThanOrEqual(
            frame.maxY,
            timerArea.frame.maxY + 0.5,
            "FINAL MINUTE label should sit inside the timer area, not cut by its bottom edge"
        )
        XCTAssertTrue(label.isHittable, "FINAL MINUTE label should be on screen")

        // Not under the pinned controls: the label ends above the first control.
        let pause = app.buttons["session.pauseResumeButton"]
        if pause.waitForExistence(timeout: 4) {
            XCTAssertLessThanOrEqual(frame.maxY, pause.frame.minY, "FINAL MINUTE label should sit above the controls")
        }

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "final-minute-label"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
