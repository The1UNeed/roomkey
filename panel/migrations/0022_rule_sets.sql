-- Routing rules: named rule sets (shared/rules.ts reads their text), and which
-- one a user or a shared subscription uses (NULL: none). A user can pick their
-- own templates now too, as subscriptions could ({"clash": 3, …}; absent =
-- built-in). A rule set or template that is deleted is taken off everything
-- that used it, in the Worker.
CREATE TABLE IF NOT EXISTS rule_sets (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    name       TEXT NOT NULL,
    body       TEXT NOT NULL,
    created_at TEXT NOT NULL DEFAULT (datetime('now')),
    updated_at TEXT
);
ALTER TABLE users ADD COLUMN rule_set_id INTEGER;
ALTER TABLE users ADD COLUMN templates TEXT NOT NULL DEFAULT '{}';
ALTER TABLE subscriptions ADD COLUMN rule_set_id INTEGER;
