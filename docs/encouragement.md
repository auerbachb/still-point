# Encouragement clips on the web and iPhone

In Settings, enter up to 240 characters, consent to the named providers, then create a preview. Review the recording before giving it a nickname and saving it. A full set of three needs a deletion to make space. The buttons appear during active solo sits in full view. Pause, switching to minimal view and leaving the sit stop the clip. Session cues keep their existing schedule and can overlap the recording.

## Storage and privacy

The server submits only the message to OpenAI for rewriting and only the resulting speech script to ElevenLabs. Provider retention policies apply. The server stores an attempt count for each account and UTC date. Every generation attempt, including a failed upstream call, spends one of three daily attempts. The attempt counter is independent of journal insights.

Audio and nicknames live in this browser’s IndexedDB, keyed by account. Signing out leaves them available when the same account signs back in. They can be read by someone with access to the browser profile. Avoid using shared devices. Delete saved clips in Settings or clear site data to remove them. Account deletion in Settings attempts local cleanup on that browser only. Offline playback reads this browser’s cached account without a network request. Changing accounts or signing out in another tab stops playback and drops uncommitted drafts. There is no cross-device sync.

The iPhone app saves up to three clips per account in Application Support with complete file protection and backup exclusion. Signing out keeps the files for a later sign-in. Delete clips in Settings to remove them from that device. Account deletion attempts local cleanup on that device only. Starting a solo sit reads the local file once, including offline. Only Settings checks generation availability. The app stops playback when it leaves the foreground or audio is interrupted. Clips leave the timer’s sound and vibration preferences unchanged.

## Deployment

Apply `drizzle/encouragement_1290_incremental.sql` through the normal migration runner. Configure the four server-only provider variables and set `ENCOURAGEMENT_ENABLED=true` only after approving provider privacy terms, a voice, a model and provider spending limits. Choose an OpenAI chat model that accepts `max_completion_tokens` and an ElevenLabs voice compatible with multilingual v2. The default is off. Missing configuration hides creation. Previously saved clips remain playable and deletable.

The adapters use [Chat Completions](https://platform.openai.com/docs/api-reference/chat/create) and [Create speech](https://elevenlabs.io/docs/api-reference/text-to-speech/convert). The 25-second deadline covers both requests together. Responses over 512,000 audio bytes fail the preview.

## Verification

`npx vitest run src/app/api/encouragement/route.integration.test.ts` uses PGlite and mocked provider requests. `npx playwright test e2e/settings/encouragement.spec.ts` checks browser persistence, ownership, playback controls, pause and deletion using fixture responses. Both run without provider credentials. Before enabling paid generation, verify voice quality and actual playback with non-sensitive text on the target browsers and iPhone.

On iOS, `EncouragementTests` covers consent, payload and binary validation, account isolation, relaunch persistence and concurrent edits. `EncouragementUITests.swift` uses a bundled countdown recording with a fake account to exercise the Settings and solo timer flows. Neither suite contacts a provider.
