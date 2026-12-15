-- Only attempt counts are persisted on the server.
CREATE TABLE IF NOT EXISTS encouragement_usage (
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  usage_date date NOT NULL,
  attempts integer NOT NULL CONSTRAINT encouragement_attempts_range CHECK (attempts BETWEEN 1 AND 3),
  PRIMARY KEY (user_id, usage_date)
);
