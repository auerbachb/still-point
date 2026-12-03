import Foundation
import Testing
import StillPointShared

/// #1206 / #1254 — body, labels, buttons, and settings rows follow the system
/// body curve through AX5. The 80pt countdown grows, but only up to 100pt.
struct DynamicTypeMetricsTests {

    @Test func testLargeIsTheDesignSize() {
        for base in [9.0, 10, 11, 12, 13, 14, 15, 17, 18, 28, 32, 42, 80, 100] {
            let scaled = DynamicTypeMetrics.scaledPointSize(
                base: base,
                category: .large,
                maxScale: DynamicTypeMetrics.defaultMaxScale(forBase: base)
            )
            #expect(scaled == base)
        }
    }

    @Test func testBodyCurveMatchesTheSystemSizes() {
        #expect(DynamicTypeMetrics.bodyPointSize(for: .xSmall) == 14)
        #expect(DynamicTypeMetrics.bodyPointSize(for: .large) == 17)
        #expect(DynamicTypeMetrics.bodyPointSize(for: .xxxLarge) == 23)
        #expect(DynamicTypeMetrics.bodyPointSize(for: .accessibility1) == 28)
        #expect(DynamicTypeMetrics.bodyPointSize(for: .accessibility5) == 53)
    }

    /// #1254: text follows the body curve through AX5, uncapped. Only the
    /// display sizes (64pt and up) keep a ceiling.
    @Test func testLabelsAndSettingsRowsScaleThroughAccessibilitySizes() {
        for base in [9.0, 10, 11, 12, 13, 14, 15, 18, 28, 32, 48] {
            #expect(DynamicTypeMetrics.defaultMaxScale(forBase: base) == nil)
            let scale = { (category: DynamicTypeCategory) in
                DynamicTypeMetrics.scaledPointSize(
                    base: base,
                    category: category,
                    maxScale: DynamicTypeMetrics.defaultMaxScale(forBase: base)
                )
            }
            #expect(abs(scale(.xLarge) - base * 19.0 / 17.0) < 0.001)
            #expect(abs(scale(.xxxLarge) - base * 23.0 / 17.0) < 0.001)
            #expect(abs(scale(.accessibility1) - base * 28.0 / 17.0) < 0.001)
            #expect(abs(scale(.accessibility5) - base * 53.0 / 17.0) < 0.001)
            #expect(scale(.accessibility5) > scale(.accessibility1))
            #expect(abs(scale(.xSmall) - base * 14.0 / 17.0) < 0.001)
        }
    }

    @Test func testCountdownCapsAtOneHundredPoints() {
        #expect(DynamicTypeMetrics.defaultMaxScale(forBase: 80) == 1.25)
        #expect(DynamicTypeMetrics.defaultMaxScale(forBase: 100) == 1.25)
        let countdown = DynamicTypeMetrics.scaledPointSize(
            base: 80,
            category: .accessibility5,
            maxScale: DynamicTypeMetrics.defaultMaxScale(forBase: 80)
        )
        #expect(countdown == 100)
        let uncapped = DynamicTypeMetrics.scaledPointSize(
            base: 80,
            category: .accessibility5,
            maxScale: nil
        )
        #expect(uncapped > 100)
    }

    @Test func testSmallerThanLargeShrinksAndTheStepsIncrease() {
        let extraSmall = DynamicTypeMetrics.scaledPointSize(
            base: 17,
            category: .xSmall,
            maxScale: nil
        )
        #expect(extraSmall == 14)

        var previous = 0.0
        for category in DynamicTypeCategory.allCases {
            let size = DynamicTypeMetrics.bodyPointSize(for: category)
            #expect(size > previous)
            previous = size
        }
    }
}
