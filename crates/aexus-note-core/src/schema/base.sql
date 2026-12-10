-- AexusCore DatabaseManager.swift:809-864. Keep storage types and foreign keys compatible.
CREATE TABLE IF NOT EXISTS folders (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    parent_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
    icon TEXT NOT NULL DEFAULT 'folder',
    color_hex TEXT,
    sort_order INTEGER NOT NULL DEFAULT 0,
    sort_preference TEXT,
    created_at REAL NOT NULL,
    updated_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS notes (
    id TEXT PRIMARY KEY,
    folder_id TEXT NOT NULL REFERENCES folders(id) ON DELETE RESTRICT,
    title TEXT NOT NULL,
    snippet TEXT NOT NULL,
    document_json BLOB,
    plain_text TEXT NOT NULL DEFAULT '',
    encrypted_payload BLOB,
    salt BLOB,
    is_pinned INTEGER NOT NULL DEFAULT 0,
    is_locked INTEGER NOT NULL DEFAULT 0,
    is_quick_note INTEGER NOT NULL DEFAULT 0,
    is_deleted INTEGER NOT NULL DEFAULT 0,
    deleted_at REAL,
    created_at REAL NOT NULL,
    updated_at REAL NOT NULL,
    tags_json TEXT NOT NULL DEFAULT '[]',
    has_checklist INTEGER NOT NULL DEFAULT 0,
    has_attachments INTEGER NOT NULL DEFAULT 0,
    has_tables INTEGER NOT NULL DEFAULT 0,
    has_sketches INTEGER NOT NULL DEFAULT 0,
    has_links INTEGER NOT NULL DEFAULT 0,
    has_math INTEGER NOT NULL DEFAULT 0,
    word_count INTEGER NOT NULL DEFAULT 0,
    character_count INTEGER NOT NULL DEFAULT 0,
    thumbnail_attachment_id TEXT,
    sort_order INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS smart_folders (
    id TEXT PRIMARY KEY, name TEXT NOT NULL, icon TEXT NOT NULL,
    match_mode TEXT NOT NULL, rules_json TEXT NOT NULL,
    created_at REAL NOT NULL, updated_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS attachments (
    id TEXT PRIMARY KEY,
    note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
    kind TEXT NOT NULL, filename TEXT NOT NULL, mime_type TEXT NOT NULL,
    ut_type_identifier TEXT, byte_size INTEGER NOT NULL, relative_path TEXT NOT NULL,
    ocr_text TEXT, created_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS note_links (
    source_note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
    target_note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
    target_title TEXT NOT NULL, context_snippet TEXT NOT NULL DEFAULT '',
    PRIMARY KEY (source_note_id, target_note_id)
);
CREATE TABLE IF NOT EXISTS note_versions (
    id TEXT PRIMARY KEY,
    note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
    title TEXT NOT NULL, document_json BLOB NOT NULL, plain_text TEXT NOT NULL,
    reason TEXT NOT NULL, created_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS templates (
    id TEXT PRIMARY KEY, name TEXT NOT NULL, icon TEXT NOT NULL,
    description TEXT NOT NULL, document_json BLOB NOT NULL,
    is_built_in INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS metadata (key TEXT PRIMARY KEY, value BLOB NOT NULL);
-- This contentful FTS table is maintained by repositories, not SQL triggers.
CREATE VIRTUAL TABLE IF NOT EXISTS notes_fts USING fts5(
    note_id UNINDEXED, title, plain_text, tags, ocr_text, tokenize='unicode61'
);
CREATE INDEX IF NOT EXISTS idx_notes_folder_id ON notes(folder_id);
CREATE INDEX IF NOT EXISTS idx_notes_updated_at ON notes(updated_at DESC);
CREATE INDEX IF NOT EXISTS idx_attachments_note_id ON attachments(note_id);
CREATE INDEX IF NOT EXISTS idx_note_links_target ON note_links(target_note_id);
CREATE INDEX IF NOT EXISTS idx_note_versions_note_id ON note_versions(note_id, created_at DESC);
