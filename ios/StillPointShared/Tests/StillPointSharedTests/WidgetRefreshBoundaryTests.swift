import Foundation
import Testing
import StillPointShared

/// Drive a background history response through the same practice-day selection,
/// write arbitration, persistence and display steps that the widget uses.
struct WidgetRefreshBoundaryTests: WidgetDataTestSupport {
    private let user = UserDTO(
        id: "fixture", email: "owner@example.com", username: "owner",
        isPublic: false, currentDay: 52, dualTrackEnabled: true, secondTrackDay: 2, longSessionPeriod: .pm
    )

    private func monday(hour: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: hour))!
    }

    private func refresh(_ sessions: [SessionDTO], at time: Date, streak: Int = 1) -> WidgetData {
        let instant = WidgetDataStore.practiceInstant(forHistory: sessions, dualTrackEnabled: true, now: time)
        return WidgetDataStore.makeHistorySnapshot(
            user: user,
            primaryDoneToday: WidgetDataStore.primaryStandardSitCompleted(
                on: WidgetDataStore.localDayString(instant), in: sessions
            ),
            sessions: sessions, serverStreak: streak, now: instant, previous: .loggedOut
        )
    }

    /// #798, #917: while one writer still sees a partial Sunday at 03:00,
    /// another learns both sits have landed. A Sunday flag cannot credit Monday.
    @Test(arguments: [Track.primary, .second])
    func gracePeriodMergeKeepsBothSundayMarksWithoutCreditingMonday(first: Track) throws {
        let now = monday(hour: 3)
        let sunday = localDay(-1, from: now)
        let one = session(date: sunday, track: first)
        let two = session(date: sunday, track: first == .primary ? .second : .primary)
        let partial = refresh([one], at: now)
        #expect(partial.weekMarks(now: now).last?.iso == sunday)
        let stored = try #require(WidgetDataStore.resolveWrite(
            incoming: partial, observedGeneration: 0, stored: nil, now: partial.lastUpdated
        ).snapshot)

        let full = refresh([one, two], at: now)
        let write = WidgetDataStore.resolveWrite(
            incoming: full, observedGeneration: 0, stored: stored, now: full.lastUpdated
        )
        #expect(write.outcome == .merged)
        let merged = try #require(write.snapshot)
        #expect(merged.streak == 1)
        for track in [Track.primary, .second] {
            let marks = merged.weekMarks(for: track, now: now)
            #expect(marks.last?.iso == localDay(0, from: now))
            #expect(marks.filter(\.done).map(\.iso) == [sunday])
        }
    }

    /// #1068, #917: clearing the store on sign-out resets its counter. A stale
    /// response from another window can now match the new account's generation.
    @Test func anotherAccountCannotOverwriteANewSnapshotWithTheSameGeneration() throws {
        let now = monday(hour: 9)
        let prior = refresh([session(date: localDay(0, from: now))], at: now)
        let next = WidgetDataStore.makeSnapshot(
            user: makeUser(id: "new"), primaryDoneToday: false, secondDoneToday: false,
            practiceDoneToday: false, now: now, previous: .loggedOut
        )
        let stored = try #require(WidgetDataStore.resolveWrite(
            incoming: next, observedGeneration: 0, stored: nil, now: now
        ).snapshot)
        #expect(stored.writeGeneration == 1)
        let late = WidgetDataStore.resolveWrite(incoming: prior, observedGeneration: 1, stored: stored, now: now)
        #expect(late.outcome == .superseded)
        #expect(late.snapshot == nil)
    }

    /// #693, #782, #949, #1076: Sunday was combined. A Monday morning sit
    /// designated PM counts only on PM, and a focus session cannot fill AM.
    @Test func offlineMondayRestoresTheTwoRowsAndTheWholeStreak() throws {
        let now = monday(hour: 9)
        let today = localDay(0, from: now)
        let sunday = localDay(-1, from: now)
        let combined = SessionDTO(
            id: "combined", dayNumber: 51, duration: 600, completed: true, actualTime: 600, clearPercent: 90,
            thoughtCount: 0, mindStateLog: nil, sessionDate: sunday, buddySessionId: nil, track: .primary, combined: true
        )
        let older = (2...8).map { session(date: localDay(-$0, from: now)) }
        let before = refresh(older + [combined, session(date: today)], at: now, streak: 9)
        let after = refresh(older + [combined, session(date: today), session(date: today, type: .focus)], at: now, streak: 9)
        #expect(before == after)
        let restored = try JSONDecoder().decode(WidgetData.self, from: JSONEncoder().encode(after))
        let widget = WidgetDataStore.normalizedForDisplay(restored, now: now)
        let tracks = SessionPeriod.orderedTracks(longSession: widget.longSessionPeriod)
        #expect(tracks.map { SessionPeriod.period(for: $0, longSession: widget.longSessionPeriod).widgetLabel } == ["AM", "PM"])
        #expect(widget.weekMarks(for: tracks[0], now: now).filter(\.done).map(\.iso) == [sunday])
        #expect(widget.weekMarks(for: tracks[1], now: now).filter(\.done).count == 7)
        #expect(widget.streak == 9)
    }
}

struct WidgetForegroundOwnerTests {
    @Test func switchedAccountBlocksStaleSceneEvenBeforeNewSnapshot() {
        var owner = WidgetForegroundOwner()
        let credentials = CredentialOwner()
        credentials.publish(accountId: "A")
        owner.adopt("A", replacing: nil, credentials: credentials.snapshot)
        #expect(owner.permits("A", credentials: credentials.snapshot))

        // The shared token goes before the sign-out UI finishes.
        credentials.invalidate()
        #expect(!owner.permits("A", credentials: credentials.snapshot))
        // Window B has credentials but has not written a widget yet.
        credentials.publish(accountId: "B")
        #expect(!owner.permits("A", credentials: credentials.snapshot))
        owner.adopt("B", replacing: nil, credentials: credentials.snapshot)
        owner.adopt("A", replacing: "A", credentials: credentials.snapshot)
        #expect(!owner.permits("A", credentials: credentials.snapshot))
        #expect(owner.permits("B", credentials: credentials.snapshot))
    }

    @Test func clearedIdentityBlocksLateSceneUntilSignIn() {
        var owner = WidgetForegroundOwner()
        let credentials = CredentialOwner()
        credentials.publish(accountId: "A")
        owner.adopt("A", replacing: nil, credentials: credentials.snapshot)
        owner.clear()
        // An auth rejection can clear the identity before the token goes.
        #expect(!owner.permits("A", credentials: credentials.snapshot))
        credentials.invalidate()
        owner.adopt("A", replacing: "A", credentials: credentials.snapshot)
        #expect(!owner.permits("A", credentials: credentials.snapshot))
        credentials.publish(accountId: "A")
        owner.adopt("A", replacing: nil, credentials: credentials.snapshot)
        #expect(owner.permits("A", credentials: credentials.snapshot))
    }

    @Test func offlineLaunchAndReconnectNeedNoSecondIdentityCacheRead() {
        var owner = WidgetForegroundOwner()
        let credentials = CredentialOwner()
        owner.adopt("A", replacing: nil, credentials: credentials.snapshot)
        #expect(owner.permits("A", credentials: credentials.snapshot))
        #expect(!owner.permits("B", credentials: credentials.snapshot))
        credentials.confirm(accountId: "A", ifStillCurrent: credentials.snapshot)
        #expect(owner.permits("A", credentials: credentials.snapshot))
        owner.adopt("B", replacing: "A", credentials: credentials.snapshot)
        #expect(owner.permits("A", credentials: credentials.snapshot))
    }
}
