# Intentions and reminders (#1219)

The web Intentions page (`/app/intentions`, also linked from Home) stores personal
titles and reasons, lets a person select a Home banner, and offers an optional
note before a solo standard, quick or breath-counting sit. Notes belong to the
intention, not to session statistics. Archiving keeps notes and clears selection.
No medical or research claims are generated from a person's goal.

Reminders are off by default. An opted-in account receives a reminder naming its
selected intention while a required standard sit remains unfinished. Default
hours are noon for morning, 19:00 for evening, hourly until 22:00, in the chosen
IANA timezone. Hours must be ordered and begin no earlier than the 06:00 practice
day boundary. A single-track account follows its long-session AM/PM label; dual
tracks map the second sit to the opposite period. Completed combined sits credit
both. Focus sessions and incomplete sits do not satisfy the required tracks.

The existing cron endpoint dispatches these reminders alongside existing daily
nudges. Existing quiet hours and during-session suppression apply. Each channel
claims a user/local-date/hour ledger entry; accepted channels are not retried
when another channel fails. A repeated local hour during DST is deduplicated.
Private note text is excluded unless the person explicitly enables it; even
then only the selected intention's latest note is used, bounded to 140 characters.

## Push

Push uses the existing APNs and Web Push infrastructure and the account's global
push setting. The app checks active-session suppression again at send time.
Missing provider configuration reports no accepted delivery. Provider acceptance
does not establish that a person saw the notification.

## Telegram operator setup

Use a dedicated bot created through Telegram's BotFather. Configure these values
in secure deployment settings (and local environment settings only if testing):

- `TELEGRAM_BOT_TOKEN`: bot credential, server-only.
- `TELEGRAM_BOT_USERNAME`: public bot username without `@`.
- `TELEGRAM_WEBHOOK_SECRET`: a separate high-entropy secret; `openssl rand -hex 32`
  can generate one. Never put values in Git, chat, screenshots or command logs.

Once the app and migration are deployed, register its webhook from a shell with
those secrets already injected. The setup command does not print credentials:

```sh
TELEGRAM_WEBHOOK_URL=https://www.still-point.me/api/telegram/webhook \
  npx tsx scripts/setup-telegram-webhook.ts
```

Telegram must reach that public HTTPS endpoint. Outbound sends require HTTPS to
`api.telegram.org`. Setup is an explicit operator action, never a build/start hook.

Each account then chooses **Connect Telegram** in Intentions, opens its short-lived
link and starts the bot in a private chat. Only a secret-authenticated Telegram
webhook can consume the one-use token; the browser cannot supply an arbitrary
chat ID. Links expire after ten minutes and only their hashes are stored. A
verified relink transfers the chat to the new account rather than sharing it.
Connecting does not enable reminders. Disconnecting removes the chat/token and,
if no push channel is enabled, disables the account's intention reminders.

## Validation and remaining delivery checks

PGlite integration tests exercise authentication/ownership constraints, reminder
claims, active/quiet-hour gates, completion/combined-track behavior, channel retry
isolation, webhook authentication, expiry/replay and account-deletion cascades.
Browser checks use the repository API fixture for selection, settings, notes and
account-adoption races. A live Telegram bot, real APNs/Web Push credentials, and
device delivery are separate checks; mocks do not establish them.

Native iOS exposes Intentions from Home, with the same editor, selection, reminder
settings, private Telegram linking and recent notes. The selected title appears
on Home. Standard, quick, combined and breath-counting starts offer the optional
note before entering the timer. Loading failures still allow a sit; a failed note
requires retrying or explicitly beginning without saving it. Starts are scoped
to the account, identity generation, source route and tab. Client requests also
check the shared credential owner before sending and after receiving a response,
so an iPad scene cannot mutate goals under another scene's account.

Native UI tests create/select a goal and exercise both saved and refused notes;
the account-keyed fake never calls a live bot. Simulator results do not establish
real-device push delivery or live Telegram webhook configuration.
