-- Schema v6. Mixed Notes/Pages tree fields are appended by the v7 migration.
CREATE TABLE IF NOT EXISTS block_pages (
    id TEXT PRIMARY KEY, parent_page_id TEXT REFERENCES block_pages(id) ON DELETE SET NULL,
    folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL, title TEXT NOT NULL,
    icon TEXT NOT NULL DEFAULT 'doc.richtext', cover_style TEXT,
    is_favorite INTEGER NOT NULL DEFAULT 0, is_template INTEGER NOT NULL DEFAULT 0,
    is_full_width INTEGER NOT NULL DEFAULT 0, is_deleted INTEGER NOT NULL DEFAULT 0,
    blocks_json TEXT NOT NULL DEFAULT '[]', properties_json TEXT NOT NULL DEFAULT '{}',
    linked_note_id TEXT REFERENCES notes(id) ON DELETE SET NULL,
    sort_order INTEGER NOT NULL DEFAULT 0, created_at REAL NOT NULL, updated_at REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_block_pages_parent ON block_pages(parent_page_id, is_deleted, sort_order ASC);
CREATE TABLE IF NOT EXISTS mindmap_documents (
    id TEXT PRIMARY KEY, title TEXT NOT NULL, icon TEXT NOT NULL DEFAULT 'arrow.triangle.branch',
    folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
    structure_raw TEXT NOT NULL DEFAULT 'mindMap', theme_id TEXT NOT NULL DEFAULT 'classicPaper',
    root_node_id TEXT NOT NULL, nodes_json TEXT NOT NULL DEFAULT '[]',
    annotations_json TEXT NOT NULL DEFAULT '{}', linked_study_doc_id TEXT,
    linked_note_id TEXT REFERENCES notes(id) ON DELETE SET NULL,
    is_favorite INTEGER NOT NULL DEFAULT 0, node_count INTEGER NOT NULL DEFAULT 1,
    created_at REAL NOT NULL, updated_at REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_mindmap_docs_updated ON mindmap_documents(updated_at DESC);
CREATE TABLE IF NOT EXISTS entity_cross_links (
    id TEXT PRIMARY KEY, source_kind TEXT NOT NULL, source_id TEXT NOT NULL, source_sub_id TEXT,
    target_kind TEXT NOT NULL, target_id TEXT NOT NULL, target_sub_id TEXT,
    relation_type TEXT NOT NULL DEFAULT 'reference', created_at REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_cross_links_source ON entity_cross_links(source_kind, source_id);
CREATE INDEX IF NOT EXISTS idx_cross_links_target ON entity_cross_links(target_kind, target_id);
