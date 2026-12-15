import Foundation
import Testing
@testable import StillPointShared

@Suite struct BackgroundTickPrefsTests {
    private func makeDefaults() -> UserDefaults {
        let name = "BackgroundTickPrefsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func testDefaultIsOff() {
        #expect(!BackgroundTickPrefs.keepTickingWhileLocked(defaults: makeDefaults()))
    }

    @Test func testSetPersists() {
        let defaults = makeDefaults()
        BackgroundTickPrefs.setKeepTickingWhileLocked(true, defaults: defaults)
        #expect(BackgroundTickPrefs.keepTickingWhileLocked(defaults: defaults))
    }

    @Test func testResetRestoresDefault() {
        let defaults = makeDefaults()
        BackgroundTickPrefs.setKeepTickingWhileLocked(true, defaults: defaults)
        BackgroundTickPrefs.resetPersistedPrefs(defaults: defaults)
        #expect(!BackgroundTickPrefs.keepTickingWhileLocked(defaults: defaults))
    }

    @Test func testPausesOnBackgroundWhenDisabled() {
        #expect(BackgroundTickPrefs.shouldPauseEngineOnBackground(keepTickingWhileLocked: false))
    }

    @Test func testDoesNotPauseOnBackgroundWhenEnabled() {
        #expect(!BackgroundTickPrefs.shouldPauseEngineOnBackground(keepTickingWhileLocked: true))
    }

    @Test(arguments: [true, false])
    func backgroundPlaybackFollowsTheLatestChoice(keepPlaying: Bool) {
        var policy = BackgroundCuePolicy()
        #expect(policy.permitsPlayback)
        policy.enterBackground(keepTickingWhileLocked: keepPlaying)
        #expect(policy.permitsPlayback == keepPlaying)
        policy.enterForeground()
        #expect(policy.permitsPlayback)
        policy.enterBackground(keepTickingWhileLocked: !keepPlaying)
        #expect(policy.permitsPlayback != keepPlaying)
    }
}
