import Foundation
import StillPointShared

/// Route changes the views ask for: into sits (solo, breath, focus, buddy), the focus
/// picker, and the buddy hub and calendar. Ending a sit, with the saving and syncing
/// that ride on it, is in `AppViewModel+SessionCompletion.swift`.
extension AppViewModel {
    /// - Parameter combined: #898, today's two sits as one (#769). A combined sit
    ///   is always a standard sit on the primary track, whatever `type` and `track`
    ///   say, as web's `handleBegin` does and as `POST /api/sessions` requires.
    func beginSession(type: SessionType = .standard, track: Track = .primary, combined: Bool = false) {
        if combined {
            prepareIntentionStart(target: .session(type: .standard, track: .primary, combined: true))
        } else {
            prepareIntentionStart(target: .session(type: type, track: track))
        }
    }

    func beginBreathCounting() {
        prepareIntentionStart(target: .breathCounting)
    }

    // MARK: - #840 Focus activity

    /// Home's "Focus games" button (#1192): the game's own setup screen comes first.
    func beginFocusGame() {
        currentView = .focusGame(focusActivityDay: focusActivityDay)
    }

    /// The game's setup screen Back, or the game's own dismissal: nothing is saved, and
    /// the buddy invite held back during the game is retried, as the focus picker's Cancel does.
    /// Only from the game, so a late tap cannot leave some other screen.
    func cancelFocusGame() {
        guard case .focusGame = currentView else { return }
        focusGameInProgress = false
        currentView = .home
        scheduleBuddyInviteConsume()
    }

    /// Home's "Focus activity" button: choose a category first.
    func beginFocusActivity() {
        currentView = .focusPicker
    }

    /// A picker card: the timer starts on the goal counter as it stands now.
    ///
    /// Only from the picker. A second card tapped while the picker fades out would
    /// otherwise swap the category under a session that has already started.
    func startFocusSession(category: FocusCategory) {
        guard currentView == .focusPicker else { return }
        currentView = .focusActivity(category: category, focusActivityDay: focusActivityDay)
    }

    /// The picker's Cancel. Retries an invite held back while it was up, as the
    /// breath exits do. Only from the picker, for the same reason as above.
    func cancelFocusActivity() {
        guard currentView == .focusPicker else { return }
        currentView = .home
        scheduleBuddyInviteConsume()
    }

    func beginBuddySession() {
        buddyInviteError = nil
        currentView = .buddyHub
    }

    func openBuddyCalendar() {
        currentView = .buddyCalendar
    }

    func openBuddyCalendarForBuddy(buddyId: String, username: String) {
        currentView = .buddyCalendarWithBuddy(buddyId: buddyId, buddyUsername: username)
    }

    func closeBuddyCalendar() {
        currentView = .buddyHub
    }

    func enterBuddySession(sessionId: String) {
        buddyInviteError = nil
        currentView = .buddySession(sessionId: sessionId)
    }

    func leaveBuddySession() {
        currentView = .home
        scheduleBuddyInviteConsume()
    }
}
