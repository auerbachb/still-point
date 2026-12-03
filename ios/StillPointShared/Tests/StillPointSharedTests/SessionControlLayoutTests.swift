import Foundation
import Testing
import StillPointShared

/// #1203 — session controls were one shrinking row, so on an iPhone the pills
/// read Pau…, End E…, +1…, +5 m…, Aban…, and the capture pill read "Capture
/// intrusive thou…". #1224 — rotating the phone left that same bottom stack
/// in a short window. These tests pin the widths `SessionView` lays out from.
struct SessionControlLayoutTests {

    /// iPhone 17e is 390pt. 375 is the older SE / mini width, still the
    /// narrowest phone this layout is checked against. 402 is iPhone 17 Pro.
    private let narrowPhones = [375.0, 390, 393, 402]

    @Test func testLabelsStayTheFullWords() {
        #expect(SessionControlLayout.pauseLabel == "Pause")
        #expect(SessionControlLayout.resumeLabel == "Resume")
        #expect(SessionControlLayout.endEarlyLabel == "End Early")
        #expect(SessionControlLayout.extendOneLabel == "+1 min")
        #expect(SessionControlLayout.extendFiveLabel == "+5 min")
        #expect(SessionControlLayout.abandonLabel == "Abandon")
        #expect(SessionControlLayout.captureLabel == "Capture intrusive thought")
        #expect(SessionControlLayout.guidedLabel == "Guided exercise")
        #expect(SessionControlLayout.captureWrappedLines.joined(separator: " ") == SessionControlLayout.captureLabel)
    }

    @Test func testTapTargetsAreAtLeastFortyFourPoints() {
        #expect(SessionControlLayout.minimumTapTarget >= 44)
        for label in [
            SessionControlLayout.pauseLabel,
            SessionControlLayout.resumeLabel,
            SessionControlLayout.endEarlyLabel,
            SessionControlLayout.extendOneLabel,
            SessionControlLayout.extendFiveLabel,
            SessionControlLayout.abandonLabel
        ] {
            #expect(SessionControlLayout.pillWidth(label) >= 44, "\(label) pill")
        }
    }

    /// The acceptance check: at default 12pt mono, every narrow phone is too
    /// narrow for one row, and the 2×2 cell still holds the widest label.
    @Test func testNarrowPhonesUseTheGridAndTheLabelsFit() {
        for width in narrowPhones {
            let inner = SessionControlLayout.panelInnerWidth(screenWidth: width)
            #expect(
                SessionControlLayout.arrangement(panelInnerWidth: inner) == .twoByTwo,
                "\(width)pt should wrap to the grid"
            )
            #expect(SessionControlLayout.actionLabelsFitGrid(panelInnerWidth: inner), "\(width)pt grid")
            #expect(SessionControlLayout.abandonFits(panelInnerWidth: inner), "\(width)pt abandon")
            #expect(
                SessionControlLayout.captureLabelFits(barInnerWidth: SessionControlLayout.barInnerWidth(screenWidth: width)),
                "\(width)pt capture"
            )
        }
    }

    /// Guided exercise makes the capture cluster wider than a 390pt bar, so
    /// that row wraps. The capture pill still has the two icon buttons beside
    /// it, and the full label fits there.
    @Test func testCaptureWrapsBesideGuidedExerciseOnANarrowPhone() {
        let bar = SessionControlLayout.barInnerWidth(screenWidth: 390)
        #expect(SessionControlLayout.captureClusterWidth(showsGuided: true) > bar)
        #expect(SessionControlLayout.captureLabelFits(barInnerWidth: bar))
    }

    /// A 440pt Pro Max panel holds one row. The grid remains correct anywhere
    /// the row does not fit, which is what `ViewThatFits` selects.
    @Test func testAWidePanelCanHoldOneRow() {
        let wide = SessionControlLayout.panelInnerWidth(screenWidth: 440)
        #expect(SessionControlLayout.arrangement(panelInnerWidth: wide) == .oneRow)
        #expect(wide >= SessionControlLayout.actionRowWidth())
    }

    @Test func testPhoneLandscapeUsesSideBySideAndPortraitKeepsTheStack() {
        let phones: [(portraitWidth: Double, portraitHeight: Double)] = [
            (375, 667),
            (390, 844),
            (393, 852),
            (402, 874),
            (430, 932),
            (440, 956)
        ]
        for phone in phones {
            #expect(
                SessionControlLayout.chromeLayout(width: phone.portraitWidth, height: phone.portraitHeight) == .bottomStack,
                "\(phone.portraitWidth) portrait"
            )
            #expect(
                SessionControlLayout.chromeLayout(width: phone.portraitHeight, height: phone.portraitWidth) == .sideBySide,
                "\(phone.portraitWidth) landscape"
            )
        }
    }

    /// iPad landscape is short only relative to a phone. A 744pt-tall window
    /// keeps the bottom stack; the row of actions fits that width.
    @Test func testATabletHeightKeepsTheBottomStack() {
        #expect(SessionControlLayout.chromeLayout(width: 1133, height: 744) == .bottomStack)
        #expect(SessionControlLayout.chromeLayout(width: 1024, height: 768) == .bottomStack)
    }

    @Test func testTheLandscapeColumnFitsTheGridAndTheCaptureLabel() {
        for windowWidth in [667.0, 844, 852, 874, 932, 956] {
            let column = SessionControlLayout.sideColumnWidth(windowWidth: windowWidth)
            #expect(column <= windowWidth * 0.5 + 0.001 || column == SessionControlLayout.minimumSideColumnWidth())
            #expect(column <= SessionControlLayout.preferredSideColumnWidth)
            let inner = SessionControlLayout.panelInnerWidth(screenWidth: column)
            #expect(SessionControlLayout.actionLabelsFitGrid(panelInnerWidth: inner), "\(windowWidth) column")
            #expect(SessionControlLayout.abandonFits(panelInnerWidth: inner))
            #expect(
                SessionControlLayout.captureLabelFits(
                    barInnerWidth: SessionControlLayout.barInnerWidth(screenWidth: column)
                ),
                "\(windowWidth) capture"
            )
        }
    }

    /// iPhone 17 Pro portrait, inside a rough safe area, still has timer room
    /// with the first-frame chrome estimate, so the controls do not scroll.
    @Test func testPortraitEstimateLeavesTheTimerABand() {
        let safeHeight = 874.0 - 59 - 34
        #expect(!SessionControlLayout.secondaryChromeScrolls(
            windowHeight: safeHeight,
            secondaryHeight: SessionControlLayout.estimatedSecondaryHeight,
            pinnedHeight: SessionControlLayout.estimatedPinnedHeight
        ))
        #expect(SessionControlLayout.timerBand(
            windowHeight: safeHeight,
            secondaryHeight: SessionControlLayout.estimatedSecondaryHeight,
            pinnedHeight: SessionControlLayout.estimatedPinnedHeight
        ) >= SessionControlLayout.minimumTimerBand)
    }

    /// A short window whose chrome is taller than the leftover scrolls the
    /// secondary controls and still reserves the timer band.
    @Test func testAShortWindowScrollsSecondaryChromeAndKeepsTheTimerBand() {
        #expect(SessionControlLayout.secondaryChromeScrolls(
            windowHeight: 500,
            secondaryHeight: 400,
            pinnedHeight: 110
        ))
        #expect(SessionControlLayout.timerBand(
            windowHeight: 500,
            secondaryHeight: 400,
            pinnedHeight: 110
        ) == SessionControlLayout.minimumTimerBand)
    }

    /// #1255: the timer area reserves its measured content, so the "FINAL
    /// MINUTE" divider and label are not cut off; it stays within the floor and
    /// the window fraction, and unmeasured content keeps the floor.
    @Test func testReservedTimerBandFollowsMeasuredContentWithinBounds() {
        let floor = SessionControlLayout.minimumTimerBand
        #expect(SessionControlLayout.reservedTimerBand(windowHeight: 800, contentHeight: 0) == floor)
        #expect(SessionControlLayout.reservedTimerBand(windowHeight: 800, contentHeight: 120) == floor)
        #expect(SessionControlLayout.reservedTimerBand(windowHeight: 800, contentHeight: 400) == 400)
        #expect(SessionControlLayout.reservedTimerBand(windowHeight: 800, contentHeight: 900) == 800 * SessionControlLayout.maximumTimerBandFraction)
        #expect(SessionControlLayout.reservedTimerBand(windowHeight: 200, contentHeight: 900) == floor)
    }

    @Test func testALargerBandMakesTheSecondaryControlsScrollSooner() {
        #expect(!SessionControlLayout.secondaryChromeScrolls(windowHeight: 800, secondaryHeight: 380, pinnedHeight: 110))
        #expect(SessionControlLayout.secondaryChromeScrolls(windowHeight: 800, secondaryHeight: 380, pinnedHeight: 110, band: 400))
    }

    /// The capture card used to pad by the full measured stack. On a short
    /// portrait window that stack scrolls, so the extra inset lifted the card
    /// off the top. A tall window is unchanged: the inset is still the stack.
    @Test func testCaptureCardClearsOnlyTheVisibleStack() {
        let gap = 12.0
        let tall = SessionControlLayout.thoughtCaptureBottomPadding(
            windowHeight: 874,
            secondaryHeight: 380,
            pinnedHeight: 110,
            cardHeight: 180,
            gap: gap
        )
        #expect(tall == 380 + 110 + gap)

        let shortCard: Double = 100
        let scrolling = SessionControlLayout.thoughtCaptureBottomPadding(
            windowHeight: 500,
            secondaryHeight: 400,
            pinnedHeight: 110,
            cardHeight: shortCard,
            gap: gap
        )
        let visible = SessionControlLayout.visibleBottomChromeHeight(
            windowHeight: 500,
            secondaryHeight: 400,
            pinnedHeight: 110
        )
        #expect(visible == 500 - SessionControlLayout.minimumTimerBand)
        #expect(visible < 400 + 110)
        #expect(scrolling == visible + gap)
        #expect(scrolling + shortCard <= 500)
    }

    @Test func testTallCaptureCardStaysInsideAShortWindow() {
        let window: Double = 500
        let card: Double = 180
        let padding = SessionControlLayout.thoughtCaptureBottomPadding(
            windowHeight: window,
            secondaryHeight: 400,
            pinnedHeight: 110,
            cardHeight: card,
            gap: 12
        )
        #expect(padding + card <= window)
        #expect(padding < 400 + 110)
        #expect(padding == window - card)
    }
}
