-- Schema v2; subsequent columns are appended by the versioned migration.
CREATE TABLE IF NOT EXISTS workspace_databases (
    id TEXT PRIMARY KEY, title TEXT NOT NULL, icon TEXT NOT NULL, color_hex TEXT NOT NULL,
    columns_json TEXT NOT NULL, properties_json TEXT NOT NULL, views_json TEXT NOT NULL,
    default_view TEXT NOT NULL, is_system_reminders INTEGER NOT NULL DEFAULT 0,
    created_at REAL NOT NULL, updated_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS workspace_items (
    id TEXT PRIMARY KEY, database_id TEXT NOT NULL, title TEXT NOT NULL,
    notes TEXT NOT NULL DEFAULT '', column_id TEXT NOT NULL,
    sort_order INTEGER NOT NULL DEFAULT 0, is_completed INTEGER NOT NULL DEFAULT 0,
    completed_at REAL, due_date REAL, has_time INTEGER NOT NULL DEFAULT 0,
    priority INTEGER NOT NULL DEFAULT 0, is_flagged INTEGER NOT NULL DEFAULT 0,
    tags_json TEXT NOT NULL DEFAULT '[]', cover_color_hex TEXT,
    subtasks_json TEXT NOT NULL DEFAULT '[]', property_values_json TEXT NOT NULL DEFAULT '{}',
    linked_note_id TEXT, linked_checklist_item_id TEXT,
    created_at REAL NOT NULL, updated_at REAL NOT NULL,
    FOREIGN KEY(database_id) REFERENCES workspace_databases(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS idx_workspace_items_db_col_sort ON workspace_items(database_id, column_id, sort_order);
CREATE INDEX IF NOT EXISTS idx_workspace_items_due_date ON workspace_items(due_date);
CREATE INDEX IF NOT EXISTS idx_workspace_items_linked_checklist ON workspace_items(linked_note_id, linked_checklist_item_id);
CREATE INDEX IF NOT EXISTS idx_workspace_items_completed_flagged ON workspace_items(is_completed, is_flagged);
