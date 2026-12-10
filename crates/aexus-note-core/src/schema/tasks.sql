-- Schema v5. The legacy reminders data migration runs in the same transaction.
CREATE TABLE IF NOT EXISTS task_categories (
    id TEXT PRIMARY KEY, name TEXT NOT NULL,
    icon TEXT NOT NULL DEFAULT 'folder.badge.gearshape', color_hex TEXT NOT NULL DEFAULT '#007AFF',
    sort_order INTEGER NOT NULL DEFAULT 0, created_at REAL NOT NULL, updated_at REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_task_categories_sort ON task_categories(sort_order ASC, created_at ASC);
CREATE TABLE IF NOT EXISTS note_tasks_index (
    note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
    paragraph_id TEXT NOT NULL, title TEXT NOT NULL, indent_level INTEGER NOT NULL DEFAULT 0,
    is_checked INTEGER NOT NULL DEFAULT 0, completed_at REAL, due_date REAL,
    has_time INTEGER NOT NULL DEFAULT 0, priority INTEGER NOT NULL DEFAULT 0,
    is_flagged INTEGER NOT NULL DEFAULT 0,
    category_id TEXT REFERENCES task_categories(id) ON DELETE SET NULL,
    sort_order INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (note_id, paragraph_id)
);
CREATE INDEX IF NOT EXISTS idx_note_tasks_category ON note_tasks_index(category_id, is_checked);
CREATE INDEX IF NOT EXISTS idx_note_tasks_due ON note_tasks_index(due_date) WHERE due_date IS NOT NULL;
