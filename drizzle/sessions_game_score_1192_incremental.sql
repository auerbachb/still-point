-- #1192: the focus game's hit count.
-- Nullable integer, null for every session that is not a focus game and for
-- games saved before this column existed. Idempotent + safe to re-run on
-- hand-migrated databases (matches the runner contract in
-- scripts/apply-migrations.ts). Do NOT edit after it is applied (the
-- schema_migrations checksum ledger will reject a changed body).

ALTER TABLE "sessions"
ADD COLUMN IF NOT EXISTS "game_score" integer;
