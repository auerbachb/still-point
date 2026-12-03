import Foundation

/// #1203 / #1224: how the session screen lays out its controls.
///
/// Portrait (and any window taller than it is wide) keeps the timer above a
/// bottom stack. A rotated phone is short, so the timer stays on the left and
/// the controls move into a column on the right instead of crushing the
/// countdown under a portrait-height stack.
///
/// Action labels stay the full words. The wide candidate is one row of Pause,
/// End Early, +1 min, and +5 min; Abandon is always its own row. Where that
/// row is wider than the panel, those four sit in a 2×2 grid. `SessionView`
/// lets `ViewThatFits` pick, and only picks the row when it fits at the
/// labels' ideal width, so a narrow phone cannot clip them. These widths are
/// the arithmetic behind that choice.
///
/// Free of SwiftUI / UIKit so it compiles and runs under `swift test`.
public enum SessionChromePlacement: String, Equatable, Sendable {
    /// Timer above the controls.
    case bottomStack
    /// Timer beside the controls. Used when the window is landscape-short.
    case sideBySide
}

public enum SessionActionArrangement: String, Equatable, Sendable {
    /// Pause, End Early, +1 min, and +5 min on one line.
    case oneRow
    /// Those four in a 2×2 grid.
    case twoByTwo
}

public enum SessionControlLayout {
    /// Apple HIG minimum. Every session control is at least this tall, and
    /// every text pill is at least this wide.
    public static let minimumTapTarget: Double = 44

    /// `SPFont.mono(12)` advance. SF Mono's em-square advance is 0.6, so a
    /// 12pt glyph is 7.2pt wide, spaces included. Weight does not change it.
    public static let monoAdvance: Double = 7.2
    /// Extra points a fit must clear so a capsule stroke cannot clip a glyph.
    public static let fitSlack: Double = 4

    /// Horizontal padding inside a text pill. Matches the compact capsule's
    /// `SPSpacing.s3`, and the full-width pills pass the same inset.
    public static let labelPadding: Double = 16
    /// Gap between action pills (`SPSpacing.s3`).
    public static let buttonGap: Double = 16
    /// Control panel inset (`SPSpacing.s4`).
    public static let panelPadding: Double = 24
    /// Tracking-bar inset (`SPSpacing.s3`).
    public static let infoBarPadding: Double = 16
    /// Gap between the capture pill and the icon buttons (`SPSpacing.s1`).
    public static let infoBarGap: Double = 8

    public static let pauseLabel = "Pause"
    public static let resumeLabel = "Resume"
    public static let endEarlyLabel = "End Early"
    public static let extendOneLabel = "+1 min"
    public static let extendFiveLabel = "+5 min"
    public static let abandonLabel = "Abandon"
    public static let captureLabel = "Capture intrusive thought"
    /// Narrowest wrap of `captureLabel`: one word a line. A wider pill uses fewer lines.
    public static let captureWrappedLines = ["Capture", "intrusive", "thought"]
    public static let guidedLabel = "Guided exercise"

    /// A rotated iPhone is at most 440pt tall (Pro Max). 500pt still excludes
    /// every iPhone portrait (the shortest, SE, is 667pt).
    public static let sideBySideMaxHeight: Double = 500
    /// The countdown keeps at least this much vertical room. Secondary
    /// controls scroll once the bottom stack would take more.
    public static let minimumTimerBand: Double = 160
    /// First-frame guess for the tracking bar plus the control panel, before
    /// the view measures them. High enough that the timer does not draw
    /// underneath the pills for that frame.
    public static let estimatedSecondaryHeight: Double = 380
    /// First-frame guess for the hold row or the unlock explainer.
    public static let estimatedPinnedHeight: Double = 110
    /// Preferred width of the landscape control column.
    public static let preferredSideColumnWidth: Double = 360

    public static func textWidth(_ label: String) -> Double {
        Double(label.count) * monoAdvance
    }

    /// The pill's outer width at its ideal, unwrapped size.
    public static func pillWidth(_ label: String) -> Double {
        textWidth(label) + 2 * labelPadding
    }

    public static func panelInnerWidth(screenWidth: Double) -> Double {
        screenWidth - 2 * panelPadding
    }

    public static func barInnerWidth(screenWidth: Double) -> Double {
        screenWidth - 2 * infoBarPadding
    }

    /// Width of Pause/Resume, End Early, +1 min, and +5 min on one line,
    /// using the wider pause label so both states fit the same row.
    public static func actionRowWidth(showsResume: Bool = true) -> Double {
        let pause = pillWidth(showsResume ? resumeLabel : pauseLabel)
        return pause
            + pillWidth(endEarlyLabel)
            + pillWidth(extendOneLabel)
            + pillWidth(extendFiveLabel)
            + 3 * buttonGap
    }

    public static func arrangement(panelInnerWidth: Double, showsResume: Bool = true) -> SessionActionArrangement {
        panelInnerWidth >= actionRowWidth(showsResume: showsResume) ? .oneRow : .twoByTwo
    }

    public static func gridCellWidth(panelInnerWidth: Double) -> Double {
        (panelInnerWidth - buttonGap) / 2
    }

    /// The widest action label, Resume or End Early, fits a grid cell without
    /// shrinking or truncating.
    public static func actionLabelsFitGrid(panelInnerWidth: Double) -> Bool {
        let cell = gridCellWidth(panelInnerWidth: panelInnerWidth)
        let widest = max(
            pillWidth(pauseLabel),
            pillWidth(resumeLabel),
            pillWidth(endEarlyLabel),
            pillWidth(extendOneLabel),
            pillWidth(extendFiveLabel)
        )
        return widest + fitSlack <= cell
    }

    public static func abandonFits(panelInnerWidth: Double) -> Bool {
        pillWidth(abandonLabel) + fitSlack <= panelInnerWidth
    }

    /// Width of the capture cluster on one line: optional guided pill, the
    /// capture pill at its ideal width, and the two 44pt icon buttons.
    public static func captureClusterWidth(showsGuided: Bool) -> Double {
        let guided = showsGuided ? pillWidth(guidedLabel) + infoBarGap : 0
        // Two gaps sit between the capture pill and the two icon buttons.
        // A guided pill adds one more gap in front of the capture pill.
        let trailingGaps = 2 * infoBarGap
        return guided + pillWidth(captureLabel) + trailingGaps + 2 * minimumTapTarget
    }

    /// Width left for the capture pill once the two icon buttons sit beside it.
    public static func captureButtonWidth(barInnerWidth: Double) -> Double {
        barInnerWidth - 2 * minimumTapTarget - 2 * infoBarGap
    }

    /// True when the full capture label fits that pill, on one line or wrapped
    /// at `captureWrappedLines`.
    public static func captureLabelFits(barInnerWidth: Double) -> Bool {
        let textBudget = captureButtonWidth(barInnerWidth: barInnerWidth) - 2 * labelPadding
        if textWidth(captureLabel) + fitSlack <= textBudget {
            return true
        }
        return captureWrappedLines.allSatisfy { textWidth($0) + fitSlack <= textBudget }
    }

    /// Side-by-side only for a short window that is wider than it is tall.
    /// A tall window, including iPad landscape, keeps the bottom stack.
    public static func chromeLayout(width: Double, height: Double) -> SessionChromePlacement {
        if height <= sideBySideMaxHeight && width > height {
            return .sideBySide
        }
        return .bottomStack
    }

    /// The 2×2 grid's outer width, including the panel inset.
    public static func minimumSideColumnWidth() -> Double {
        let widest = max(pillWidth(resumeLabel), pillWidth(endEarlyLabel))
        return 2 * widest + buttonGap + 2 * panelPadding + fitSlack
    }

    /// 360pt when the window can spare it, otherwise half the window, and
    /// never narrower than the grid unless the window itself is.
    public static func sideColumnWidth(windowWidth: Double) -> Double {
        let minimum = min(minimumSideColumnWidth(), windowWidth)
        let half = windowWidth * 0.5
        return min(preferredSideColumnWidth, max(half, minimum))
    }

    /// Largest share of the window the countdown area may reserve for itself.
    public static let maximumTimerBandFraction: Double = 0.55

    /// #1255: the room the portrait timer area keeps. Its content (countdown,
    /// progress bar, block grid with the "FINAL MINUTE" divider and label) is
    /// measured; reserving only the fixed floor cut that content off at the
    /// divider. Never below `minimumTimerBand`, never above the fraction of the
    /// window that still leaves the controls a usable viewport. Unmeasured
    /// content (0) keeps the floor.
    public static func reservedTimerBand(windowHeight: Double, contentHeight: Double) -> Double {
        let ceiling = max(minimumTimerBand, windowHeight * maximumTimerBandFraction)
        return min(ceiling, max(minimumTimerBand, contentHeight))
    }

    public static func secondaryChromeScrolls(
        windowHeight: Double,
        secondaryHeight: Double,
        pinnedHeight: Double,
        band: Double = minimumTimerBand
    ) -> Bool {
        windowHeight - secondaryHeight - pinnedHeight < band
    }

    public static func timerBand(
        windowHeight: Double,
        secondaryHeight: Double,
        pinnedHeight: Double
    ) -> Double {
        max(minimumTimerBand, windowHeight - secondaryHeight - pinnedHeight)
    }

    /// The bottom stack's on-screen height. When the secondary controls scroll,
    /// that is the viewport under the timer band, not the measured content.
    public static func visibleBottomChromeHeight(
        windowHeight: Double,
        secondaryHeight: Double,
        pinnedHeight: Double,
        band: Double = minimumTimerBand
    ) -> Double {
        let full = max(0, secondaryHeight) + max(0, pinnedHeight)
        let visibleLimit = max(0, windowHeight - band)
        return min(full, visibleLimit)
    }

    /// Portrait inset for the thought-capture card. Sits just above the visible
    /// controls. When the card is taller than the room above that stack, the
    /// inset shrinks so the card stays inside the window instead of being
    /// lifted off the top by the scrolled-away portion of the controls.
    /// Side-by-side layout does not use this: the controls are beside the card.
    public static func thoughtCaptureBottomPadding(
        windowHeight: Double,
        secondaryHeight: Double,
        pinnedHeight: Double,
        cardHeight: Double,
        gap: Double,
        band: Double = minimumTimerBand
    ) -> Double {
        let aboveChrome = visibleBottomChromeHeight(
            windowHeight: windowHeight,
            secondaryHeight: secondaryHeight,
            pinnedHeight: pinnedHeight,
            band: band
        ) + gap
        let roomForCard = max(gap, windowHeight - max(0, cardHeight))
        return min(aboveChrome, roomForCard)
    }
}
