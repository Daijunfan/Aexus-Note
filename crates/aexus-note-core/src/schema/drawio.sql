-- Schema v4; pad_folder_id is appended after drawio_folders exists.
CREATE TABLE IF NOT EXISTS drawio_diagrams (
    id TEXT PRIMARY KEY, folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
    title TEXT NOT NULL, xml_content TEXT NOT NULL, svg_preview TEXT,
    icon TEXT NOT NULL DEFAULT 'square.on.circle', accent_hex TEXT NOT NULL DEFAULT '#F08705',
    is_pinned INTEGER NOT NULL DEFAULT 0, auto_bind_new_nodes INTEGER NOT NULL DEFAULT 0,
    sync_edges_to_links INTEGER NOT NULL DEFAULT 1, node_count INTEGER NOT NULL DEFAULT 0,
    edge_count INTEGER NOT NULL DEFAULT 0, page_count INTEGER NOT NULL DEFAULT 1,
    sort_order INTEGER NOT NULL DEFAULT 0, created_at REAL NOT NULL, updated_at REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS drawio_node_bindings (
    diagram_id TEXT NOT NULL REFERENCES drawio_diagrams(id) ON DELETE CASCADE,
    page_id TEXT NOT NULL, page_name TEXT NOT NULL DEFAULT 'Page-1',
    cell_id TEXT NOT NULL, cell_label TEXT NOT NULL DEFAULT '',
    note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
    updated_at REAL NOT NULL, PRIMARY KEY (diagram_id, page_id, cell_id)
);
CREATE INDEX IF NOT EXISTS idx_drawio_diagrams_sort ON drawio_diagrams(is_pinned DESC, sort_order ASC, updated_at DESC);
CREATE INDEX IF NOT EXISTS idx_drawio_bindings_note ON drawio_node_bindings(note_id);
CREATE TABLE IF NOT EXISTS pad_element_bindings (
    id TEXT PRIMARY KEY,
    diagram_id TEXT NOT NULL REFERENCES drawio_diagrams(id) ON DELETE CASCADE,
    page_id TEXT NOT NULL DEFAULT 'page-1',
    cell_id TEXT NOT NULL,
    cell_label TEXT NOT NULL DEFAULT '',
    sub_diagram_id TEXT REFERENCES drawio_diagrams(id) ON DELETE SET NULL,
    note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
    element_kind TEXT NOT NULL CHECK(element_kind IN ('text', 'image')),
    element_id TEXT NOT NULL,
    element_label TEXT NOT NULL DEFAULT '',
    created_at REAL NOT NULL,
    updated_at REAL NOT NULL,
    deleted_at REAL,
    UNIQUE(diagram_id, page_id, cell_id)
);
