# iPhone timer checks for screen lock and Focus

Open **Screen lock & Focus** on Home before starting a solo sit, or **Sound & vibration** during a sit. Keep the display awake for a vibration-only sit. iOS may suspend haptic playback when locked. The screen-awake setting controls Auto-Lock and cannot prevent a manual lock. Locked audio is opt-in. Changing modes leaves the saved locked-audio choice intact.

**Still Point reminders** and **iPhone Focus** are independent. A server session hold expires after three minutes without a refresh. The app normally refreshes it every minute. An offline or suspended app may miss that deadline. A timer that catches up on return does not prove the cues or the hold continued. Longer holds would also silence reminders after a crash, so this change leaves their expiry alone.

## Optional user shortcut

A personal shortcut can set a dedicated Focus until a chosen end time before opening Still Point. Check for a Focus already in use and skip the change if one is active. A fixed end time cannot follow a pause, extension or early finish. If you stop early, turn off the session Focus yourself. If you extend, update its end time. At the natural finish check whether the previous state has returned. Avoid an automatic toggle on app close because locking, leaving the app and finishing the session are different events. Still Point does not change system settings.

## Physical-device pass

Use a test account and consenting test contacts. Preserve existing emergency settings. Record the device, iOS version, build, elapsed time, sound, vibration and visible interruptions separately for each run.

1. Compare a screen-awake baseline, a side-button lock, and Auto-Lock. Repeat for Tick and Voice with locked audio on and off, then Haptic for all three intervals. Lock across a minute boundary and across the finish. Check whether the final countdown speaks and whether the chosen end sound or vibration occurs on time. Confirm no end sound for Haptic.
2. Unlock once before the deadline and once well after it. Verify elapsed time, no replayed cues and exactly one history row. Try pause, resume, extension, ending early and abandoning. An early exit should produce no finish cue.
3. Compare your usual setup with a dedicated Focus using empty allowed lists for People and Apps. Check the caller group separately from the list, including Favorites. Turn off repeated calls, time-sensitive alerts and intelligent breakthroughs for the dedicated test. Try an ordinary contact, a Favorite, an explicitly allowed test contact, a repeat call and another app’s alert. Check sound, vibration and banners both awake and locked.
4. In a Haptic sit over five minutes, schedule a Still Point test reminder after minute four. Check the session hold and delivery online and offline, then check the release after natural completion or abandon. Confirm that alerts return and that Focus has returned to the intended state.

References include [Apple’s Focus guide](https://support.apple.com/guide/iphone/allow-or-silence-notifications-for-a-focus-iph21d43af5b/ios) and [Core Haptics engine lifecycle](https://developer.apple.com/documentation/corehaptics/preparing-your-app-to-play-haptics).
