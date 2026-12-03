-- #112: counters bound provider spending; journal text/output is never stored here.
CREATE TABLE IF NOT EXISTS journal_insight_usage (
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  usage_date date NOT NULL,
  attempts integer NOT NULL CONSTRAINT journal_insight_usage_attempts_range CHECK (attempts BETWEEN 1 AND 3),
  PRIMARY KEY (user_id, usage_date)
);
