import Foundation
import Testing
@testable import StillPointShared

struct TimerDisplayModeTests {
    private struct Fixture: Decodable {
        let progress: [Progress]
        struct Progress: Decodable { let elapsed: Double; let total: Double; let expected: Double }
        let ids: [String]
        let fallbacks: [Fallback]
        struct Fallback: Decodable { let mode: String; let minimal: Bool; let buddy: Bool; let expected: String }
    }
    @Test func sharedDescriptorsAndFallbacks() throws {
        let fixture = try SharedFixtures.load("timerDisplayModes.json", as: Fixture.self)
        #expect(TimerDisplayMode.allCases.map(\.rawValue) == fixture.ids)
        for c in fixture.progress {
            #expect(TimerDisplayProgress.fillFraction(elapsed: c.elapsed, total: c.total) == c.expected)
        }
        #expect(TimerDisplayProgress.fillFraction(elapsed: .nan, total: 480) == 0)
        #expect(TimerDisplayProgress.fillFraction(elapsed: 20, total: .infinity) == 0)
        for c in fixture.fallbacks {
            let mode = try #require(TimerDisplayMode(rawValue: c.mode))
            #expect(mode.resolved(minimal: c.minimal, buddy: c.buddy).rawValue == c.expected)
        }
    }
    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let name = "TimerDisplayModeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        body(defaults)
    }
    @Test func legacyChoicesArePreserved() {
        withDefaults { defaults in
            #expect(TimerDisplayModePrefs.load(defaults: defaults) == .numberBlocks)
            SessionScreenPrefsStore.write(false, for: .blockGrid, defaults: defaults)
            #expect(TimerDisplayModePrefs.load(defaults: defaults) == .number)
            defaults.set(true, forKey: TimerDisplayPrefs.sandAnimationKey)
            #expect(TimerDisplayModePrefs.load(defaults: defaults) == .carrier)
        }
    }
    @Test func unknownRecordFallsBackWithoutBeingDestroyed() {
        withDefaults { defaults in
            let future = Data(#"{"version":2,"mode":"future"}"#.utf8)
            defaults.set(future, forKey: TimerDisplayModePrefs.key)
            #expect(TimerDisplayModePrefs.load(defaults: defaults) == .numberBlocks)
            #expect(defaults.data(forKey: TimerDisplayModePrefs.key) == future)
        }
    }
    @Test func choicePersistsWithoutChangingOtherPreferences() {
        withDefaults { defaults in
            SessionScreenPrefsStore.write(false, for: .mindStateBar, defaults: defaults)
            TimerDisplayModePrefs.save(.blocks, defaults: defaults)
            #expect(TimerDisplayModePrefs.load(defaults: defaults) == .blocks)
            #expect(!SessionScreenPrefsStore.load(defaults: defaults).showMindStateBar)
            #expect(TimerDisplayMode.blocks.resolved(minimal: true) == .number)
            #expect(TimerDisplayModePrefs.load(defaults: defaults) == .blocks)
            #expect(TimerDisplayMode.carrier.resolved(minimal: false, buddy: true) == .numberBlocks)
        }
    }
}
