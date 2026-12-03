-- #86: independent habit tracking; never modifies meditation progress.
CREATE TABLE IF NOT EXISTS habits (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  name varchar(100) NOT NULL,
  color varchar(7) NOT NULL DEFAULT '#40d988',
  archived boolean NOT NULL DEFAULT false,
  created_at timestamp NOT NULL DEFAULT now(),
  CONSTRAINT habits_id_user_unique UNIQUE(id, user_id)
);
CREATE INDEX IF NOT EXISTS habits_user_idx ON habits(user_id);
CREATE TABLE IF NOT EXISTS habit_completions (
  habit_id uuid NOT NULL,
  user_id uuid NOT NULL,
  completion_date date NOT NULL,
  PRIMARY KEY (habit_id, completion_date),
  FOREIGN KEY (habit_id, user_id) REFERENCES habits(id, user_id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS habit_completions_user_date_idx ON habit_completions(user_id, completion_date);
