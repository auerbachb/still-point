# Voice cadence investigation (#809)

Status: investigation, December 3, 2026. Production speech generation and the
voice/vendor remain undecided. This note proposes a direction for the next
implementation; it does not change the current timer or audio.

## What ships today

`scripts/generate-voice-countdown.ts` generates the spoken integers 1–60 as
`public/audio/voice-countdown/{1..60}.mp3`. Its current cloud adapter uses
ElevenLabs, defaults to `eleven_multilingual_v2` and the Adam voice, and requests
128 kbit/s MP3. Without its API key it can generate development placeholders with
espeak-ng and ffmpeg. Those defaults describe the existing tooling, not a choice
of production vendor or an endorsement of its voice.

Web `src/lib/audio.ts` preloads and decodes these assets, then
`playVoiceCountdown` plays the remaining-second clip in the final minute.
Native `StillPointShared/AudioEngine.swift` preloads the same 60 numbered clips
from the app bundle and uses persistent audio players. Neither client calls TTS
during a sit. Playback has existing burst/late-callback guards; cadence changes
must preserve those protections.

The checked-in web directory contains 60 MP3s totaling 413,891 bytes (about
404 KiB). This inventory measures the current files, not a production voice
quality assessment. A new voice needs listening review. Standard sits currently
cap at 600 seconds (`src/lib/constants.ts`, shared `Constants.swift`); combining
two capped tracks permits 1,200 seconds (`CombinedSit.swift`). Supporting every
second across those sits needs more than the current 60 labels.

## Options

| Approach | Offline behavior | Cost and latency | Main tradeoff |
|---|---|---|---|
| Pre-generate complete phrases for every supported remaining value | Native works from the bundle. Web works after those assets are durably cached; an unvisited asset is not available just because the app shell is cached. | Pay generation cost per approved voice/language revision; playback avoids network/TTS latency. Larger download and decoded-audio memory use. | Bounded, reproducible output that can be reviewed, but a larger catalog to generate, license and ship. |
| Generate at speak-time | A new phrase cannot be generated offline; it needs a defined silent or previously cached fallback. | Pay per generated request/character according to the chosen provider. Request, synthesis and download latency can miss the intended second. | Small initial bundle, but a network-dependent timer cue and more failure states. |
| Generate/download a pack before a sit, then cache | Works offline only after a complete pack has been obtained and retained. Eviction or a fresh installation needs a readiness check. | Generation/download happens ahead of the timer; reuse reduces repeat charges. Needs manifest versioning and storage management. | Could reduce native bundle size, but readiness and eviction complicate the experience. |

Recommendation for prototyping: compare **pre-generated complete phrases** first,
with the finished native pack bundled and a versioned web pack cached before use.
This best preserves today's network-independent playback. Keep pre-session pack
download as an alternative if measured install size is unacceptable. Do not add
speak-time API calls until a concrete experiment demonstrates an acceptable
latency budget and an offline fallback. This preference does not settle the
bundle-versus-on-demand production decision or select a vendor.

Cost should be estimated from the actual script and current vendor quotes, not
an assumed free tier. For pre-generation, count the characters/requests in the
approved catalog, multiply by the quoted rate, and include review/regeneration
and licensing. For on-demand, multiply by active sessions and spoken updates;
a ten-minute sit at one update per second can require roughly 600 updates before
caching. Server-side caching can reduce generation costs but not guarantee
on-time network delivery. Provider credentials must remain server-only.

At the current generator's 128 kbit/s output, a catalog of 1,200 clips averaging
1.5 seconds would be about 28.8 MB before packaging. That is a sizing example,
not a measurement of a new voice. Decoded PCM memory can be much larger than
compressed files, so expanding today's preload-all strategy needs a measured
memory budget and a bounded ready buffer, especially on older iPhones.

## Words, cadence and timing to prototype

Use remaining time, matching today's countdown. For sparse cadences, compare
whole phrases such as “five minutes remaining” and “four minutes, thirty seconds
remaining.” Use complete recordings rather than stitching individually spoken
digits together: joins, rhythm and prosody need review as a whole. Generate a
small audition set before paying to produce the full catalog. Include numbers
1, 10, 59, 60, 90, 300, 599, 600 and 1,200 plus transitions across minute bounds.

The every-second example has a real constraint: a calm recording of “five
hundred and ninety-nine” may exceed one second. Simply truncating it at the next
cue or queueing behind it would undermine either the voice or cadence. Audition
compact, unambiguous time wording and measure clip lengths against the interval.
Do not promise an aesthetic every-second voice across a ten-minute sit merely
because the scheduler can issue 600 callbacks. The audition must resolve this
before that option ships; keeping robotic clips is not completion of #809.

Represent cadence as an interval in seconds, reusable by the cue scheduler;
exercise at least 1, 10, 30, 60 and 300 seconds. These are required examples, not
a final menu. Proposed timing: first cue after one interval of active elapsed
time, then once per interval until the sit ends. A non-divisible duration still
uses that same elapsed-time grid. Pause freezes the grid; resuming does not
replay paused intervals. After suspension or a delayed callback, speak at most
one current cue, never a backlog of stale numbers. Ending, disabling voice,
changing accounts or switching cue modes cancels pending playback. Zero belongs
to the existing completion cue, not an extra overlapping recording.

Haptic reuse remains a follow-up after voice cadence ships. Reuse the interval
model and scheduler semantics while retaining the current exclusive cue-mode
rules; do not add a competing minute-versus-ten-second haptic setting here.
This investigation does not alter any haptic behavior.

## Evidence needed before choosing and shipping

1. Blind-listen to licensed candidate voices on representative phrases, including
   the one-second constraint and longer phrases. Record the chosen wording and
   voice separately from the catalog-delivery decision.
2. Measure actual catalog size, decoded-memory peak and preload/readiness time
   for both native and web. Cache the voice pack explicitly; the service worker's
   current app-shell warm list does not establish full voice-pack availability.
   If a pack is unavailable, offer a clear silent continuation rather than
   pretending voice is ready or synthesizing during the sit without notice.
3. Compare current generation/licensing quotes and measured TTS latency against
   those budgets. No provider credentials or live paid generation are needed to
   merge this investigation.
4. Implement shared cadence fixtures for a ten-minute sit at 1/10/30/60 seconds
   and a twenty-minute combined sit at 300 seconds, plus pause, late callbacks,
   cancellation and account changes. Cover both clients against those fixtures.
5. Test a fresh install, a warmed pack and a cache eviction with the network off.
   Listen on a physical device for timing, audio interruption recovery and voice
   quality. Report separately what was measured versus what needs human ears.

The next implementation must deliver both cadence and the replacement voice.
This note completes the investigation slice only; #809 remains open for that
implementation, listening review and subsequent haptic reuse.
