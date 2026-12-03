# Still Point

**The app is live at [www.still-point.me](https://www.still-point.me/)** (production canonical URL — use this for OAuth redirect URIs, third-party developer console domain config, marketing links, and any external integration that needs the prod origin).

Practice focus by watching the clock without thinking for fixed blocks of time.

Start at 60 seconds. Add 10 seconds each day. Track when your mind wanders. Review the thoughts that felt urgent later — most of them weren't.

## How it works

1. **Watch the timer** — blocks fill one by one as seconds pass
2. **Tap "I'm thinking"** when you notice your mind wandering — the timer pauses
3. **Capture the thought** (optional) — write down what pulled your attention, then return
4. **Complete the session** — see your stats, add an end-of-session note
5. **Come back tomorrow** — duration increases by 10 seconds per day

Sessions over 2 minutes use minute-sized blocks with a final minute of 10-second blocks. A 60-second progress bar tracks within each minute.

## Daily habits / new-tab page

Open **Daily habits** from Home, or go directly to `/app/habits`. Add a named,
colored habit and mark or unmark any of the last 35 calendar days. Changes are
saved to the signed-in account; habit marks do not change meditation streaks,
practice days, or session history. Archiving hides a habit and retains its marks.

To use it as a Chrome new-tab screen, configure a new-tab URL extension to open
`https://www.still-point.me/app/habits` and sign in on that origin. No extension
or extra browser permissions are required by Still Point itself. The calendar
uses local calendar dates, independently of the meditation 6am grace period.

## Intentions and reminders

Open **Intentions** from Home or visit `/app/intentions` to save a personal goal,
select its Home banner, and optionally write a note before a sit. Reminders are
opt-in, use your chosen timezone, and respect quiet hours and active sessions.
Push uses the existing notification setup; Telegram requires a configured bot
and a verified private-chat connection. See [setup and behavior](docs/intentions.md).

## Journal reflections

When configured, **Explore journal themes** lets you select journal notes and
consent to one AI reflection. Each theme includes its source notes; reflections
are temporary and stay separate from session statistics. See
[privacy, setup and limits](docs/journal-insights.md).

## Stack

| Layer | Tool |
|-------|------|
| Framework | [Next.js 15](https://nextjs.org) (App Router, TypeScript) |
| Database | [Neon](https://neon.tech) Serverless Postgres |
| ORM | [Drizzle](https://orm.drizzle.team) |
| Auth | Custom JWT via [jose](https://github.com/panva/jose) + [bcryptjs](https://github.com/dcodeIO/bcrypt.js) |
| Hosting | [Vercel](https://vercel.com) |
| Styling | Inline styles (no CSS framework) |
| Fonts | System serif (`Charter, Georgia`) + monospace (`ui-monospace, SF Mono, Menlo`) via CSS custom properties |
| Audio | Web Audio API (synthesized tick, chime, and completion sounds) |

## Local development

```bash
# Clone
git clone https://github.com/auerbachb/still-point.git
cd still-point

# Install dependencies
npm install

# Set up environment variables
cp .env.example .env.local
# Edit .env.local:
# - POSTGRES_URL_TEST = Neon non-production/test DB URL
# - POSTGRES_URL = same value as POSTGRES_URL_TEST for local dev
# - JWT_SECRET = a local secret

# Push schema to database
npx drizzle-kit push

# Run dev server
npm run dev
```

Open [http://localhost:3000](http://localhost:3000).

### iOS shared package tests (`swift test`)

`swift build` in `ios/StillPointModels` needs full Xcode as the active developer directory, not Command Line Tools. `swift test` in `ios/StillPointShared` no longer imports XCTest, but it has not yet passed under Command Line Tools, so use full Xcode for it too. The one Command Line Tools run (Issue #1085, 2026-10-27: CLT `27.0.0.0.1788430756`, Apple Swift 6.4) failed while loading `Package.swift`, with `Invalid manifest` / `Undefined symbols`, before any test compiled. The toolchain table, the Command Line Tools check, the `Invalid manifest` failure, and the no-sudo `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` fix are in [ios/SWIFT_PACKAGES.md](ios/SWIFT_PACKAGES.md).

## Building

Production builds use the standard Next.js build path (without `--turbopack`) for stability:

```bash
npm run build
```

To verify clean build repeatability locally (same check used by CI):

```bash
npm run build:verify -- 3
```

Turbopack builds are kept as an explicit opt-in while Next 15.5 build support remains beta:

```bash
npm run build:turbo
```

## Environment variables

| Variable | Description | How to get it |
|----------|-------------|---------------|
| `POSTGRES_URL` | Runtime DB connection string used by the app (`src/db/index.ts`, `drizzle.config.ts`). In local dev, point at non-production Neon. | [Neon console](https://console.neon.tech) → project/branch → connection string |
| `POSTGRES_URL_TEST` | **Not read by the app** — optional team alias for the non-production URL when documenting or mirroring Vercel Preview envs. | Same as non-prod `POSTGRES_URL` |
| `JWT_SECRET` | Secret for signing auth tokens (`src/lib/auth.ts`, `src/middleware.ts`) | `openssl rand -base64 32` |
| `NEXT_PUBLIC_APP_URL` | Public absolute URL used when generating password reset links. If unset: Vercel **Production** (`VERCEL_ENV=production`) defaults to `https://still-point.me`; Vercel **Preview** uses `https://${VERCEL_URL}`; non-Vercel **`NODE_ENV=production`** (no Vercel URL vars) also defaults to `https://still-point.me`; otherwise `http://127.0.0.1:3000`. See `passwordResetAppBaseUrl()` in `src/lib/email.ts`. | Production: set explicitly to `https://still-point.me`; preview: optional override; local: `http://127.0.0.1:3000` |
| `EMAIL_FROM` | Sender address for password reset email. Required with `RESEND_API_KEY` for password reset email delivery. | Verified sender/domain in the email provider |
| `RESEND_API_KEY` | Server-only Resend API key for password reset email delivery. Never expose to the client. | Resend dashboard → API Keys |
| `DAILY_API_KEY` | [Daily.co](https://www.daily.co/) REST API key — buddy video rooms and meeting tokens (`src/lib/daily.ts`). Server-only; never expose to the client. | Daily dashboard → Developers → API key |
| `BUDDY_REQUIRE_FRIENDSHIP` | Optional. When exactly `true`, buddy join paths enforce an existing friendship (`src/lib/buddySession.ts`). | Any string other than `true` leaves checks off |
| `APNS_BUNDLE_ID` | iOS app bundle identifier used as the APNs topic. | App target bundle id, currently `com.brettonauerbach.stillpoint` |
| `APNS_TEAM_ID` | Apple Developer Team ID for APNs token auth. | Apple Developer account |
| `APNS_KEY_ID` | APNs Auth Key ID. | Apple Developer → Certificates, Identifiers & Profiles → Keys |
| `APNS_PRIVATE_KEY` | Server-only APNs `.p8` private key. Use escaped newlines if the host requires single-line values. | Apple Developer downloaded `.p8`; never commit it |

Never commit credentials. Keep actual values only in local/Vercel environment settings. For a **Production / Preview / Local** map, see [Environment matrix (runbook)](#environment-matrix-runbook) below.

## Password reset behavior

Password reset requests always return the same success message whether or not an account exists, so the endpoint does not reveal registered email addresses. When an account exists, the server stores a single-use hashed reset token that expires after one hour and emails a signed reset link to `/reset-password?token=...`.

The reset request endpoint applies a lightweight per-process rate limit by email plus IP address. Keep platform/WAF throttling enabled in production for stronger abuse protection across serverless instances.

**Production email (Resend, DNS, Vercel):** see [docs/email-setup.md](docs/email-setup.md).

## Database environment topology

To keep production data isolated, use a dedicated non-production Neon project instead of branching directly from production.

- `still-point-prod` project: production data only (used by Vercel Production)
- `still-point-nonprod` project: development/test data only
  - `dev` branch: local development
  - `preview` branch (or `test`): Vercel Preview deployments + integration testing

This avoids writing test data into production and avoids cloning production data into development branches.

## Seed data (non-production)

Use the seeded fixtures script against non-production Neon only.

1. Point local runtime and Drizzle CLI at non-production:
   - `.env.local` `POSTGRES_URL=<nonprod dev branch URL>`
   - optional alias: `.env.local` `POSTGRES_URL_TEST=<same URL>`
2. Apply schema:
   - `npx drizzle-kit push`
3. Seed deterministic fixtures:
   - `SEED_CONFIRM=still-point-nonprod npm run db:seed`
4. Run locally:
   - `npm run dev`

What the script currently creates:
- 3 users (`ava_seed`, `leo_seed`, `maya_seed`)
- 3 sessions (2 completed, 1 incomplete)
- 4 thoughts (including one end-of-session note)
- 1 friendship edge (`ava_seed` ↔ `leo_seed`)

Safety guard:
- the script refuses to run unless `SEED_CONFIRM=still-point-nonprod`
- it also refuses to run with `NODE_ENV=production`
- it refuses unless `POSTGRES_URL` points at a Neon host (`*.neon.tech`)
- all inserts run in a single database transaction (rollback on failure)

## Environment matrix (runbook)

Single place for **which Neon**, **which Vercel scopes**, and **third-party keys**. Values are never pasted into the repo — use placeholders such as `postgresql://…` and `daily_…` in tickets only when needed.

### Neon vs Vercel vs local

| Environment | Purpose | Required for app runtime | Where it is configured | Notes |
|---------------|---------|---------------------------|-------------------------|-------|
| **Production** | Public app + prod data | `POSTGRES_URL`, `JWT_SECRET` | **Vercel** → Project → Settings → Environment Variables → **Production**. **Neon** → `still-point-prod` (or your prod project) connection string for `POSTGRES_URL`. | Buddy video also needs `DAILY_API_KEY` in Production if buddy sits use Daily in prod. |
| **Preview** | PR / branch deploys, non-prod data | `POSTGRES_URL`, `JWT_SECRET` | **Vercel** → same project → variables scoped to **Preview**. **Neon** → non-production project/branch URL for `POSTGRES_URL` (see topology above). | Optionally set `POSTGRES_URL_TEST` to the same non-prod URL for humans/docs only. `DAILY_API_KEY` for buddy video on preview deploys. |
| **Local** | Developer machine | `POSTGRES_URL`, `JWT_SECRET` | **Local** → `.env.local` (from [`.env.example`](./.env.example)); **Neon** → `dev` branch (or your non-prod default). **Drizzle CLI** reads `.env.local` / `.env` via [`drizzle.config.ts`](./drizzle.config.ts) for `POSTGRES_URL`. | `npm run dev` does not load secrets from Vercel; copy values locally only. |

Third-party keys in use today:

| Service | Variable | Used for |
|---------|----------|----------|
| Resend (optional) | `EMAIL_FROM`, `RESEND_API_KEY`, `NEXT_PUBLIC_APP_URL` | Send password reset links (`src/lib/email.ts`). If `EMAIL_FROM` / `RESEND_API_KEY` unset, non-prod logs links; prod requires both or send fails safely. Setup: [docs/email-setup.md](docs/email-setup.md). |
| Daily.co | `DAILY_API_KEY` | Create/delete rooms, issue meeting tokens for buddy video (`src/lib/daily.ts`, `src/app/api/buddy/sessions/[id]/start`, `…/meeting-token`). |
| Apple Push Notification service | `APNS_BUNDLE_ID`, `APNS_TEAM_ID`, `APNS_KEY_ID`, `APNS_PRIVATE_KEY` | iOS push notifications (`src/lib/apns.ts`). |
| Web Push (VAPID) | `WEB_PUSH_VAPID_PUBLIC_KEY`, `WEB_PUSH_VAPID_PRIVATE_KEY`, `WEB_PUSH_VAPID_SUBJECT` | Browser push (`src/lib/web-push.ts`, `public/sw.js`). See [docs/notifications.md](docs/notifications.md). |

### `vercel.json`

[`vercel.json`](./vercel.json) defines `ignoreCommand`: when the git diff against the parent commit is **empty** for the repo (excluding `ios/` and `.claude/`), the command exits **0** and Vercel **skips** creating a new Preview deployment. If there **are** changes in those paths, the command exits **1** and the deployment **runs**. So “no preview” can simply mean “nothing relevant changed,” not necessarily a misconfiguration.

### Common failure modes

| Symptom | Likely cause | What to check |
|---------|----------------|---------------|
| `POSTGRES_URL is not set` at runtime | Missing or wrong Vercel scope | Production vs Preview vs Development scopes in Vercel; local `.env.local` present and loaded |
| Preview writes / reads **production** data | `POSTGRES_URL` on Preview points at prod Neon | Vercel → Env → **Preview** `POSTGRES_URL` = non-prod branch only |
| `JWT_SECRET not set` / 500 on auth | Secret missing in that environment | Same scope as the deployment (Preview PRs use Preview vars) |
| Buddy start: “Video is not configured…” / `DAILY_API_KEY` in error text | Daily key missing for that deploy | Vercel env for the **same** environment as the deployment; redeploy after adding |
| Meeting token 503, logs mention Daily | Invalid or revoked key, or Daily API outage | Rotate key in Daily dashboard; confirm no leading/truncate whitespace in Vercel |
| Buddy join allowed without friendship when you expected otherwise | Flag off by default | Set `BUDDY_REQUIRE_FRIENDSHIP` to the literal string `true` in the target Vercel scope (and locally if testing) |
| `drizzle-kit push` connects to wrong DB | CLI uses `POSTGRES_URL` from `.env.local` / `.env` only | Not from Vercel; align local file with intended Neon branch |

## Tooling

### Vercel (hosting + deployment)

Production deploys via the Vercel CLI:

```bash
npx vercel login
npx vercel --prod --yes
```

Environment variables are managed through the CLI:

```bash
npx vercel env ls                          # list vars
echo "value" | npx vercel env add NAME production  # add var
npx vercel env rm NAME production          # remove var
```

Preview deployments should point to non-production DB credentials:

```bash
# map preview runtime DB URL to Neon non-production branch/project
echo "your_test_db_url" | npx vercel env add POSTGRES_URL preview

# optional canonical alias in preview envs
echo "your_test_db_url" | npx vercel env add POSTGRES_URL_TEST preview
```

Production should continue to use the production Neon URL for `POSTGRES_URL`.

### Neon (database)

Serverless Postgres hosted on [Neon](https://neon.tech). The connection uses `@neondatabase/serverless` with HTTP queries (no persistent connections).

```bash
# Schema changes
npx drizzle-kit push      # push schema to database
npx drizzle-kit studio    # open Drizzle Studio GUI
```

The Neon MCP connector is available in Claude Code for direct SQL access during development.

**Operations:** production restore expectations (RPO/RTO) and a Neon console checklist live in [docs/operations/neon-disaster-recovery.md](docs/operations/neon-disaster-recovery.md).

### GitHub CLI

Used for issue management and repo operations:

```bash
gh issue list                    # view open issues
gh issue create --title "..."    # create issue
gh pr create --title "..."       # create pull request
```

### CodeRabbit

Automated code review on pull requests via [CodeRabbit](https://coderabbit.ai). Reviews are posted as PR comments — no local setup needed.

## Release operations

All iOS release and App Store submission work must reference:

- [iOS release / TestFlight runbook](ios/RELEASING.md)
- [iOS App Store submission and delegation runbook](docs/operations/ios-app-store-submission.md)

Use these files as the source of truth when creating GitHub issues, delegating release tasks, or asking AI coding agents to prepare release work. The release lanes (automatic TestFlight on iOS merges to `main`, the break-glass `ios-v*-build*` tag, and the `ios-vMAJOR.MINOR.PATCH` App Store tag) are summarized at the top of [ios/RELEASING.md](ios/RELEASING.md). For automated vs manual steps, see [docs/operations/automation-evidence.md](docs/operations/automation-evidence.md).

Before the next live App Store submission, run the AI-assisted dry run and save its generated evidence:

```bash
npm run ios:app-store:dry-run
```

What it checks, which build it targets, and its `--intended-tag` / `--require-live` flags: [AI-assisted dry run](docs/operations/ios-app-store-submission.md#ai-assisted-dry-run).

## E2E policy and runbooks

Cross-cutting web + iOS E2E standards (retries, deterministic waits, secrets/env guardrails, artifact policy, flake triage rubric, tags/lanes, visual+perf scope, merge gates, and reproducibility) are documented in:

- [docs/testing/e2e-policy.md](docs/testing/e2e-policy.md)
- [docs/testing/e2e-policy-enforcement.md](docs/testing/e2e-policy-enforcement.md) — how the scripts enforce it (retry classifier signatures, sleep-check matching)
- [docs/testing/e2e-strategy.md](docs/testing/e2e-strategy.md)
- [ios/E2E_RUNBOOK.md](ios/E2E_RUNBOOK.md)

## Merge gates (current)

The required status checks on `main`, the advisory lanes, and the path-filter trap are listed in [docs/testing/branch-protection.md](docs/testing/branch-protection.md). Read the live list with `gh api repos/auerbachb/still-point/branches/main/protection --jq '.required_status_checks.contexts'`. Vercel and CodeRabbit checks also report on every PR. Comprehensive e2e does not run on PRs; see [docs/testing/e2e-strategy.md](docs/testing/e2e-strategy.md).

## Project structure

```
src/
  app/
    page.tsx                 # SPA shell — manages views and auth state
    layout.tsx               # global styles, metadata
    globals.css              # keyframes (fadeIn, breathe, pulse)
    api/
      account/               # account management (password reset, deletion)
      auth/                  # signup, login, logout, me, OAuth (Google, Apple)
      board/                 # public leaderboard
      buddy/                 # buddy-session create/join/start/leave + video token
      cron/                  # scheduled jobs (notification dispatch, cleanup)
      device-token/          # iOS APNs token registration
      failure-reasons/       # failure-reason log (missed-sit capture)
      friends/               # friend requests, accept/reject, list
      notifications/         # notification preferences + web-push subscriptions
      sessions/              # CRUD for meditation sessions
      settings/              # user settings (public toggle, attention tracking, etc.)
      thoughts/              # batch insert + list thoughts
      track/                 # dual-track enable + done-today (which tracks are done on a date)
  components/
    AuthScreen.tsx           # login/signup form (email, Google, Apple)
    HomeView.tsx             # day counter, begin button, pathway preview
    SessionView.tsx          # timer orchestrator + auto-hide controls
    BlockTimer.tsx           # visual block grid + countdown + 60s bar
    MindStateBar.tsx         # green/amber timeline bar
    ThoughtCapture.tsx       # thought input during thinking state
    CompletionScreen.tsx     # stats + session note + mood shift
    HistoryView.tsx          # calendar-first history: month grid, mind-state trends, year-in-review
    ThoughtJournal.tsx       # all captured thoughts by day
    PublicBoard.tsx          # practitioners leaderboard
    SettingsView.tsx         # account, public toggle, notification prefs
    BuddySessionHub.tsx      # buddy session lobby + controls
    BuddyCalendarView.tsx    # unified + per-buddy session calendar
    FriendsView.tsx          # friend search, requests, list
    Pathway.tsx              # L1–L5 lesson pathway preview
    GuidedExerciseOverlay.tsx # guided breath/movement/insight exercises
    WebNotificationSettings.tsx # web push opt-in + failure-reason reminder
    # … plus buddy/, layout, and utility components
  db/
    schema.ts                # Drizzle schema: users, sessions, thoughts, device_tokens,
                             #   friendships, friendRequests, buddySessions, buddySessionParticipants,
                             #   oauthAccounts, notificationPreferences, failureReasons, and more
    index.ts                 # database connection
  lib/
    auth.ts                  # JWT + bcrypt helpers
    api.ts                   # typed fetch wrapper
    audio.ts                 # Web Audio API sound synthesis
    sessionCues.ts           # when a sit's tick / voice / chime / buzz cues are due
    useSessionCues.ts        # plays session cues; recovers suspended audio
    useElapsedClock.ts       # local, buddy-synced, and controlled session clocks
    blockTimerGrid.ts        # session timer block layout
    constants.ts             # BASE_DURATION, INCREMENT, BLOCK_DURATION
    apns.ts                  # Apple Push Notification Service helpers
    web-push.ts              # VAPID web push helpers
    daily.ts                 # Daily.co video room + meeting token helpers
    buddySession.ts          # buddy session logic + friendship gate
    email.ts                 # Resend password-reset email helpers
    pathway.ts               # L1–L5 lesson pathway logic
    guidedExercise.ts        # guided exercise content + sequencing
    notification-scheduler.ts # push notification scheduling logic
    # … plus history aggregation, OAuth, friend, and other helpers
  middleware.ts              # route protection
```

## Database schema

| Table | Purpose | Key fields |
|-------|---------|------------|
| **users** | Accounts with progressive day counter | email, username, currentDay, isPublic |
| **sessions** | One per completed or abandoned sitting | dayNumber, duration, clearPercent, thoughtCount, mindStateLog, sessionDate |
| **thoughts** | Captured during sessions or as end-of-session notes | sessionId, dayNumber, timeInSession, text |
| **device_tokens** | iOS APNs registration targets | userId, platform, tokenHash, apnsEnvironment, enabled |
| **friendships** + **friend_requests** | Mutual friend graph and pending invitations | requesterId, addresseeId, status |
| **buddy_sessions** + **buddy_session_participants** | Shared sits, participant state, and Daily.co video rooms | hostId, roomName, status, dailyRoomName |
| **oauth_accounts** | Linked OAuth provider accounts (Google, Apple) | userId, provider, providerAccountId |
| **notification_preferences** | Per-user push notification settings | userId, failureReasonReminderEnabled, etc. |
| **failure_reasons** | Logged missed-sit reasons | userId, sessionDate, reason |

Thoughts with `timeInSession >= 0` were captured mid-session. Thoughts with `timeInSession = -1` are end-of-session journal notes.

## License

MIT
