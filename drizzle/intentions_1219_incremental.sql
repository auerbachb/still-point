-- #1219: opt-in personal intentions and linked reminder delivery.
CREATE TABLE IF NOT EXISTS intentions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  title varchar(80) NOT NULL,
  details varchar(2000) NOT NULL DEFAULT '',
  archived boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT intentions_id_user_unique UNIQUE(id, user_id)
);
CREATE INDEX IF NOT EXISTS intentions_user_idx ON intentions(user_id);
CREATE TABLE IF NOT EXISTS intention_preferences (
  user_id uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  active_intention_id uuid,
  reminders_enabled boolean NOT NULL DEFAULT false,
  use_note_in_reminders boolean NOT NULL DEFAULT false,
  morning_hour integer NOT NULL DEFAULT 12,
  evening_hour integer NOT NULL DEFAULT 19,
  stop_hour integer NOT NULL DEFAULT 22,
  tz varchar(64) NOT NULL DEFAULT 'UTC',
  FOREIGN KEY (active_intention_id, user_id) REFERENCES intentions(id, user_id) ON DELETE CASCADE,
  CONSTRAINT intention_preferences_hours CHECK(morning_hour >= 6 AND morning_hour < evening_hour AND evening_hour < stop_hour AND stop_hour <= 24)
);
CREATE TABLE IF NOT EXISTS intention_notes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  intention_id uuid NOT NULL,
  body varchar(2000) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (intention_id, user_id) REFERENCES intentions(id, user_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS intention_notes_recent_idx ON intention_notes(user_id, intention_id, created_at);
CREATE TABLE IF NOT EXISTS intention_telegram_links (
  user_id uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  chat_id varchar(24) UNIQUE,
  pending_token_hash varchar(64) UNIQUE,
  expires_at timestamptz
);
