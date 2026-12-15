import Foundation
import StillPointShared
import Testing

/// #1288: one fractional trend total used to discard the entire response shared
/// by Progress and the widget, even when all the actual sessions were valid.
struct SessionsResponseTrendTests: WidgetDataTestSupport {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func response(daily: String = "45.75", period: String = "405.75") throws -> SessionsResponse {
        let sessions = (0...8).map { offset in
            session(date: localDay(-offset, from: now), type: offset == 3 ? .focus : .standard,
                    completed: offset != 4)
        }
        let rows = String(decoding: try JSONEncoder().encode(sessions), as: UTF8.self)
        let percents = """
            "clearPercent":80.5,"lightDistractionPercent":19.5,"heavyDistractionPercent":0,"hyperfocusPercent":0
            """
        let json = """
            {"sessions":\(rows),"stats":{"streak":3,"mindStateTrends":{
                "trailing4Week":{"totalSitSeconds":\(period),\(percents)},
                "allTime":{"totalSitSeconds":500,\(percents)},
                "dailyTrend":[{"date":"\(localDay(0, from: now))","totalSitSeconds":\(daily),
                               "composition":{\(percents)}}]
            }}}
            """
        return try JSONDecoder().decode(SessionsResponse.self, from: Data(json.utf8))
    }

    @Test func fractionalTrendsPreserveProgressAndBackfillWidget() throws {
        let history = try response()
        #expect(history.sessions.count == 9)
        let trends = history.stats.mindStateTrends
        #expect(trends.dailyTrend.first?.totalSitSeconds == 45)
        #expect(trends.trailing4Week.totalSitSeconds == 405)
        #expect(trends.trailing4Week.clearPercent == 80.5)
        #expect(trends.allTime.totalSitSeconds == 500)

        let user = makeUser()
        let prior = WidgetDataStore.makeHistorySnapshot(
            user: user, primaryDoneToday: false, sessions: [history.sessions[1]],
            serverStreak: 1, now: now, previous: .loggedOut
        )
        #expect(prior.completedDates == [localDay(-1, from: now)])
        let snapshot = WidgetDataStore.makeHistorySnapshot(
            user: user, primaryDoneToday: true, sessions: history.sessions,
            serverStreak: history.stats.streak, now: now, previous: prior
        )
        let expected = [-6, -5, -2, -1, 0].map { localDay($0, from: now) }
        #expect(snapshot.completedDates == expected)
        #expect(snapshot.streak == 3)
    }

    @Test func invalidTotalsStillFail() {
        for bad in ["null", "\"45\"", "-0.5", "1e30"] {
            #expect(throws: DecodingError.self) { try response(daily: bad) }
            #expect(throws: DecodingError.self) { try response(period: bad) }
        }
    }
}
