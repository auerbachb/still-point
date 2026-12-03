import Foundation
import Testing
@testable import StillPointShared

/// #1204: the business clock and the practice day it feeds.
struct BusinessClockTests {
    private let newYork = TimeZone(identifier: "America/New_York")!

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = newYork
        return calendar
    }

    private func instant(_ iso: String) throws -> Date {
        try #require(BusinessClock.parseInstant(iso, timeZone: newYork))
    }

    @Test func testParsesOffsetAndZonelessInstants() throws {
        let withOffset = try instant("2026-03-10T00:05:00-04:00")
        let zoneless = try instant("2026-03-10T00:05:00")
        #expect(withOffset == zoneless)
        #expect(BusinessClock.parseInstant("not a date", timeZone: newYork) == nil)
    }

    @Test func testAnchoredClockAdvancesFromItsAnchor() throws {
        let start = try instant("2026-03-10T00:05:00")
        let anchorInstant = ContinuousClock.now
        let clock = BusinessClock.Anchored(anchor: start, anchorInstant: anchorInstant)
        #expect(clock.now(at: anchorInstant) == start)
        #expect(clock.now(at: anchorInstant.advanced(by: .seconds(60))) == start.addingTimeInterval(60))
        // A stale read from before the anchor must not rewind the clock.
        #expect(clock.now(at: anchorInstant.advanced(by: .seconds(-50))) == start)
    }

    @Test func testConfigReadsTheClockAndZoneOnlyInUITestMode() {
        let env = [
            "SP_UI_TEST_MODE": "1",
            "SP_UI_TEST_NOW": "2026-03-10T06:00:00",
            "SP_UI_TEST_TIME_ZONE": "America/New_York",
        ]
        let config = UITestConfig.from(environment: env)
        #expect(config?.fixedNow != nil)
        #expect(config?.timeZone?.identifier == "America/New_York")
        #expect(UITestConfig.from(environment: ["SP_UI_TEST_NOW": "2026-03-10T06:00:00"]) == nil)
    }

    @Test func testUnknownTimeZoneIsIgnored() {
        let config = UITestConfig.from(environment: [
            "SP_UI_TEST_MODE": "1",
            "SP_UI_TEST_TIME_ZONE": "Mars/Olympus",
        ])
        #expect(config?.timeZone == nil)
    }

    @Test func testJustAfterMidnightKeepsAnUnfinishedPreviousDayOpen() throws {
        let now = try instant("2026-03-10T00:05:00")
        #expect(SessionCalendar.effectiveLocalIsoDate(previousDayComplete: false, now: now, calendar: calendar) == "2026-03-09")
        #expect(SessionCalendar.effectiveLocalIsoDate(previousDayComplete: true, now: now, calendar: calendar) == "2026-03-10")
    }

    @Test func testSixAmStartsTheNewDayEitherWay() throws {
        let now = try instant("2026-03-10T06:00:00")
        #expect(SessionCalendar.effectiveLocalIsoDate(previousDayComplete: false, now: now, calendar: calendar) == "2026-03-10")
        let before = try instant("2026-03-10T05:59:59")
        #expect(SessionCalendar.effectiveLocalIsoDate(previousDayComplete: false, now: before, calendar: calendar) == "2026-03-09")
    }

    @Test func testWithoutAnOverrideTheClockIsTheSystemClock() {
        // The test process sets no `SP_UI_TEST_MODE`, so production behaviour applies.
        let before = Date()
        let read = BusinessClock.now
        let after = Date()
        #expect(read >= before && read <= after)
    }
}
