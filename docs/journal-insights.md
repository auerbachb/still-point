# Opt-in journal reflections (#112)

The web Journal offers **Explore journal themes** only when a provider is
configured. A person selects 1–30 of their own captured thoughts/completion notes,
reviews the text and named provider, and consents for that one request. Changing
the selection clears consent; another request needs fresh consent. A changed
server provider is rejected before sending any notes and requires reviewing again.

The provider receives selected text, ordinal references, relative practice-day
numbers and whether each entry is a thought or completion note. It does not
receive account details, real note/session IDs, timestamps, unselected entries,
intentions or habit data. The server loads notes from the authenticated account;
foreign or missing selections reject the whole request. Input is capped at
16,000 text characters and output at 1,200 provider tokens plus strict text/shape
and source-reference bounds. Notes are quoted data, not instructions. The prompt
asks for tentative themes and one reflection question, without diagnosis,
medical claims, predictions or personality/protected-attribute inference.

Generated interpretations can still be wrong. Each theme shows source notes so
the person can compare it with their words. Model text renders as plain React
text, not HTML or executable links. Reflections live only in the current Journal
component; closing it or changing accounts clears them. Still Point does not
save note payloads or generated reflections in an insight table or local storage.
Provider data use/retention is governed by its terms and the configured plan;
the consent screen links those terms rather than promising provider-side deletion.

## Operator configuration

First deploy the append-only `journal_insights_112_incremental.sql` migration
through the normal migration runner. Then set these **server-only** values in
secure deployment settings:

- `JOURNAL_AI_PROVIDER`: `gemini` or `openai`.
- `JOURNAL_AI_MODEL`: an explicitly selected, currently supported low-cost text
  model with JSON output. There is no silently chosen model or free-tier promise.
- `JOURNAL_AI_API_KEY`: a dedicated key for that provider, never in Git/chat or a
  `NEXT_PUBLIC_*` variable.

The Gemini adapter calls the fixed HTTPS `generateContent` endpoint with the key
in `x-goog-api-key`. The OpenAI adapter calls the fixed HTTPS Chat Completions
endpoint with bearer authentication, JSON output and `store: false`. That flag is
not a promise about all provider retention. Model IDs are bounded and cannot
supply arbitrary hosts/paths. Pick a compatible model, configure provider-side
billing quotas/alerts, and perform a live test using non-sensitive sample notes
before offering the feature. This implementation does not provision an account,
choose a paid plan or send real journal data during setup/build.

Each account gets **three provider attempts per UTC day**. An atomic database
claim enforces that limit across concurrent requests. Failed/timeout attempts
still count because a provider might have accepted/billed them. The UI shows the
remaining requests and the reset in the person's local timezone. These small
usage counters contain no note/output text and cascade on account deletion.
This is a per-account cap, not a global billing limit; provider-side budgets are
still needed. Changing the cap requires matching the schema constraint,
migration, API and UI.

## Validation and remaining work

Unit tests cover request consent/identity bounds, outbound payload minimization,
provider request/response shapes, partial output/citation rejection, configuration
and silent failure without credential/content logging. PGlite route tests cover
ownership, UTC quotas, concurrent claims, failure accounting, account deletion
and fresh/replayed migration behavior. Browser tests cover selection/consent,
source notes, provider-change review and account-adoption races.

Tests use mocked providers; they do not establish live model availability,
pricing, provider retention or the quality of generated interpretations. No AI
credentials are present in this Cloud environment. Live provider validation remains open on #112.

## Native iOS

The native Journal uses the same consent, source-reference and quota API. Its
reflection sheet clears selection/consent on opening, requires fresh consent
for each request, and drops output on closing, tab changes or account changes.
The client checks the shared credential owner before sending and after receiving
responses, verifying an unknown credential owner through read-only `/api/auth/identity`
first. That endpoint does not run `/me`’s practice-day recovery calculations or
trust a stale scene’s calendar context. Journal
reads use that same owner guard; the tab is keyed to the
identity generation so old loaded or pending notes cannot carry into a newly
adopted account. Private note reads also carry `Cache-Control: no-store`.

The native client allows 30 seconds for a reflection request, matching the
server function's budget around its 20-second provider call. Unit contracts and
two critical-lane UI scenarios cover consent/source notes, clearing output, and
failure/quota recovery using the in-memory fake. Shared Swift tests, unsigned
iPhone/Watch compilation and both focused small-iPhone scenarios passed
([47239215448](https://github.com/auerbachb/still-point/actions/runs/47239215448)).
The combined smoke/critical regression evidence is tracked in #1274 and #1280.
These checks do not establish live provider or physical-device behavior.
