# Timer display modes and an animation process

Design for #670. This document changes no production behavior. It recommends a
small common mode model for web and iOS; implementation is tracked separately.
The sketches below describe appearance, not a promise to extend today's duration
limits. Forty minutes is a design/performance stress case.

## Recommendation and current behavior

Keep **Number + blocks** as the default. Familiar digits give an exact answer and
the existing blocks provide progress without requiring a new user to discover a
setting. Offer Number for people who want less visual information. Keep animation
opt-in and let people try a still preview before choosing it.

Today the clients already have component visibility preferences, a temporary
minimal view, and an opt-in sand carrier. These remain until the follow-ups land.
The mode system should consolidate those choices without restarting a session or
silently changing the display someone previously chose. Sand and its toad scene
are existing renderer work under #1190; they are not the proposed breathing mode.

## Mode menu and sketches

| Mode / stable ID | Sketch and purpose | At 8 minutes and 40 minutes | Small screen, widget and lock screen |
| --- | --- | --- | --- |
| Number / `number` | `7:59` centered in a clear field. For people grounded by an exact countdown. | Same layout at either duration; reserve the starting digit width to prevent jumps. | Scale to available width with an accessible remaining-time label. Static widget/lock screen uses system-supported time text. |
| Blocks / `blocks` | `■ ■ ▧ □ □` with filled, current and future blocks. For people who prefer milestones to large changing digits. | At 8 minutes, minute blocks and the existing final-minute detail; at 40, compact groups with a current-block label rather than forty tiny targets. | Reduce columns and allow vertical reflow, never smaller text to force a fit. Static surfaces use one progress bar and remaining time, not a miniature grid. |
| Number + blocks / `number-blocks` | Exact time above the block sequence. For people who want both position and precision; default. | At 40 minutes, the same grouped block treatment as Blocks. | Number remains primary; optional detail reflows below it. Static surfaces use the Number representation. |
| Slow shape / `slow-shape` | An outlined circle expands and contracts gently; a small arc shows total progress. For people wanting a soft visual rhythm. | A constant, slow cycle at either duration; total progress stays independent of cycle phase. The cycle is a visual rhythm, not an instruction to pace breathing. | Fixed maximum size with room for controls. Reduce Motion shows a fixed circle plus progress. Static surfaces show the arc only. |
| Ambient fill / `ambient-fill` | A stationary circle fills from bottom to top: `○ → ◒ → ●`. For people who find digits or repeated motion distracting. | Fill depends on fraction complete, so a 40-minute sit moves more slowly than an 8-minute sit. No celebratory pulse. | One bounded shape; Reduce Motion updates the fill directly without interpolation. Static surfaces show a progress snapshot with remaining time. |
| Carrier / `carrier` | A character transfers material from one pile to another; Sand carrier and Toad and rocks are scene choices. For people helped by a concrete accumulation metaphor. | Use the existing bounded-trip SandProgress model, not one object per second. Same normalized progress at either duration. | Existing 320×110 proportions fit the content width. Reduce Motion keeps pile progress with a stationary empty-handed carrier. Static surfaces show progress only. |

All modes retain the same session pause, end, capture and safety controls. A mode
never supplies sound or haptics. A screen-reader user gets remaining time and
pause state without automatic announcements every redraw; decorative shapes are
hidden from accessibility. A labeled Reveal time action is available in visual
modes. Color alone cannot identify the current block or progress state.

## Settings, scope and migration

Place **Timer display** in Settings → Session screen, beside the existing component
visibility controls. Use a single-choice list with names, one sentence of purpose
and still previews. Motion previews run only after an explicit Preview action.
The preference is global for future sits in that browser profile or iOS install,
local only and not synchronized across accounts or platforms. Explain that scope
in the UI. It contains no private account data.

Snapshot the selected mode when a sit starts. A Settings edit applies to the next
sit. An in-session display chooser can explicitly apply a different mode at once;
it changes only presentation and saves the choice for future sits. Closing that
chooser changes nothing. Web storage failures leave a working in-memory choice.
Use a versioned local record, for example `{version: 1, mode: 'carrier', scene:
'sand'}`. Unknown IDs/versions fall back to Number + blocks without destroying
unrecognized stored data until the user makes a new choice.

Migration must preserve current intent: enabled sand animation becomes Carrier;
otherwise retain current digits/component visibility rather than overriding it.
A hidden numerical timer with visible blocks becomes Blocks. If both are hidden,
show Number to avoid an empty timer. The existing `showTimer`, `sandAnimation` and
`sandScene` fields must not be erased before migration succeeds. Test those cases
on both clients; do not interpret missing fields as an animation opt-in.

The mode owns its countdown/progress area. The separate mind-state and progress
bar visibility switches still control their own optional components. Blocks
inside a selected Blocks mode remain visible; Settings must distinguish those
from an optional secondary block grid and avoid displaying it twice. Selecting a
mode previews the resulting layout so that preference precedence is visible.

Temporary minimal view means **Number only for this sit's current view**, preserving
the saved mode. This preserves today's reliable, readable escape hatch. Returning
to full view restores the chosen mode. A later design can offer a minimal form of
each renderer after user review; this proposal does not silently change that
contract. Buddy sessions keep their existing numeric timer, shared clock and component
visibility. Display choices and hide shortcuts apply to solo sessions; a buddy
sit retains the stored solo choice and restores it on a supported solo sit.

## Shared extension model

Each mode has a stable ID and a descriptor: name/copy key, still preview key,
clock requirements, supported contexts (solo, buddy, static surfaces), reduced-
motion representation and fallback mode. Descriptors are shared JSON or mirrored
constants verified by a common fixture; no server or arbitrary scripting engine
is needed. Each client implements its own small renderer with native styling.

Renderers receive read-only `elapsed`, `total`, `isPaused`, `isComplete`,
`reduceMotion` and available bounds. The session owns the clock, account scope,
completion and cue scheduling. A renderer must not start timers, save sessions,
request permissions, change session state or infer a different elapsed time.
Derive progress from clamped elapsed / total; invalid/zero totals produce a safe
static state. Any richer pure model has matching Swift/TypeScript functions and
shared golden fixtures, following SandProgress. Scene variants share one model.

Resolve unsupported contexts before rendering. Fallback is explicit and
non-destructive: a widget may show static progress, a buddy sit may use digits,
and an unknown future mode uses the default. Nothing stores a fallback over the
user's saved choice just because one surface cannot render it.

## Animation constraints and acceptance bar

- **Reduced motion:** use the OS setting live. No breathing pulse, walking,
  bobbing, interpolated sweeping fill or implicit SwiftUI animation. Meaningful
  progress can update directly. Never replace time with a frozen image alone.
- **Pause/background/lock:** all phase/progress is derived from session elapsed.
  Pausing freezes it. Foregrounding jumps to the correct point without replaying
  missed frames. Renderers stop redraw work while backgrounded or locked and
  create no background task. Audio/notification/wake-lock policy stays with the
  session. Widget and lock-screen content uses supported system updates and
  static snapshots; it does not run a continuous animation.
- **Battery/CPU:** reuse the existing session update cadence, with no second
  `requestAnimationFrame`, timer or TimelineView. Draw bounded vector geometry;
  avoid per-second object growth, filters and full-screen blur. Before promotion,
  compare a 40-minute Number baseline and animated mode on the same real device:
  CPU/energy, memory, dropped frames and thermal state. Record device, OS,
  brightness and measurement method. The acceptance bar is no sustained memory
  growth, no extra background rendering and no thermal escalation attributable
  to the renderer. Investigate a repeatable >10% relative CPU-time increase;
  that is an engineering review trigger, not a claimed measured result.
- **Appearance/accessibility:** use semantic theme tokens in light, dark and
  system appearance. Check 320px width, short landscape, large Dynamic Type,
  VoiceOver/keyboard focus and 44pt/px controls. Do not convey time by hue alone.
- **Release:** ship behind explicit opt-in, with defaults preserved. Require
  model fixtures, rendering/layout tests, native compile/shared checks, simulator
  interaction and owner aesthetic/device review. A simulator screenshot cannot
  establish energy consumption or whether a 40-minute visual is pleasant.

## Worked example: adding Ambient fill

1. Add descriptor `ambient-fill`, solo capability and static progress fallback.
   Supply the name, description and still preview on both clients. The initial
   release can omit buddy support without changing the saved solo preference.
2. Define pure `fillFraction(elapsed,total)` and fixtures: 0/480 → 0,
   240/480 → 0.5, 480/480 → 1, overshoot → 1, invalid total → 0.
   Add a 2,400-second case to demonstrate duration-independent progress.
3. Web renders one circle outline with a clipped fill; SwiftUI Canvas renders the
   same bounded shape. Both receive elapsed from the existing session. Neither
   owns a clock. Theme tokens supply outline/fill contrast and a non-color edge.
4. In Reduce Motion, draw the current fraction with no interpolation. A paused
   sit holds the exact fill; a background jump to 75% draws 75% immediately.
   VoiceOver retains the existing remaining-time and pause labels.
5. Test preference restoration, switching without clock reset, pause/resume,
   completion, background catch-up and fallback. Validate browser phone/desktop
   and native simulator flows. Record real-device energy and aesthetic review
   before wider exposure. Update the parity checklist with those actual results.

## Filed implementation follow-ups

1. [#1276 — Settings preference and migration](https://github.com/auerbachb/still-point/issues/1276).
2. [#1277 — Number, Blocks and Number + blocks renderers](https://github.com/auerbachb/still-point/issues/1277).
3. [#1278 — Shared Ambient fill renderer](https://github.com/auerbachb/still-point/issues/1278).

Slow shape is a described option, not an implementation commitment in these
three increments. Existing carrier work and visual review remain in #1190.
The follow-ups should link their implementation evidence here and record any
change to the mode/fallback contract before shipping it.

## Implementation status

#1280 implements the first two follow-ups with Number, Blocks, Number + blocks,
Carrier and Ambient fill. The versioned mode record is separate from the legacy component
record. Reading a legacy choice migrates its effective presentation without
deleting the old record; only an explicit selection writes the new record.
Static modes own their block grid. Carrier keeps the separately saved optional
grid setting. Existing show/hide shortcuts remain alongside the mode selector.
Ambient fill also implements the renderer/model portion of #1278. It shares normalized progress fixtures, adds no clock or implicit animation, and remains opt-in. The real-device energy and owner aesthetic checks in #1278 are unverified; no performance or physical-device result is implied.
