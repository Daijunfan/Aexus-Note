-- Source additions remain at user_version 7 and must also be ensured for older v7 files.
CREATE TABLE IF NOT EXISTS topology_folders (
    id TEXT PRIMARY KEY, name TEXT NOT NULL,
    parent_id TEXT REFERENCES topology_folders(id) ON DELETE CASCADE,
    sort_order INTEGER NOT NULL DEFAULT 0, created_at REAL NOT NULL, updated_at REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_topology_folders_parent ON topology_folders(parent_id, sort_order ASC);
CREATE TABLE IF NOT EXISTS topology_maps (
    id TEXT PRIMARY KEY, title TEXT NOT NULL,
    folder_id TEXT REFERENCES topology_folders(id) ON DELETE SET NULL,
    nodes_json TEXT NOT NULL DEFAULT '[]', edges_json TEXT NOT NULL DEFAULT '[]',
    sort_order INTEGER NOT NULL DEFAULT 0, created_at REAL NOT NULL, updated_at REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_topology_maps_folder ON topology_maps(folder_id, sort_order ASC, updated_at DESC);
CREATE TABLE IF NOT EXISTS topology_detached_notes (
    id TEXT PRIMARY KEY, map_id TEXT NOT NULL REFERENCES topology_maps(id) ON DELETE CASCADE,
    title TEXT NOT NULL, document_json TEXT NOT NULL, created_at REAL NOT NULL, updated_at REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_topology_detached_notes_map ON topology_detached_notes(map_id);
CREATE TABLE IF NOT EXISTS drawio_detached_notes (
    id TEXT PRIMARY KEY, diagram_id TEXT NOT NULL REFERENCES drawio_diagrams(id) ON DELETE CASCADE,
    title TEXT NOT NULL, document_json TEXT NOT NULL, created_at REAL NOT NULL, updated_at REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_drawio_detached_notes_diagram ON drawio_detached_notes(diagram_id);
CREATE TABLE IF NOT EXISTS drawio_folders (
    id TEXT PRIMARY KEY, name TEXT NOT NULL,
    parent_id TEXT REFERENCES drawio_folders(id) ON DELETE CASCADE,
    sort_order INTEGER NOT NULL DEFAULT 0, created_at REAL NOT NULL, updated_at REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_drawio_folders_parent ON drawio_folders(parent_id, sort_order ASC);
