//! Detect incompatible schemas without reading or rewriting user content.
use rusqlite::Connection;

use crate::{Error, Result};

const TABLE_COLUMNS: &[(&str, &str)] = &[
    ("folders", "id,name,parent_id,icon,color_hex,sort_order,sort_preference,created_at,updated_at"),
    ("notes", "id,folder_id,title,snippet,document_json,plain_text,encrypted_payload,salt,is_pinned,is_locked,is_quick_note,is_deleted,deleted_at,created_at,updated_at,tags_json,has_checklist,has_attachments,has_tables,has_sketches,has_links,has_math,word_count,character_count,thumbnail_attachment_id,sort_order,parent_note_id,parent_page_id,page_trash_root_id"),
    ("smart_folders", "id,name,icon,match_mode,rules_json,created_at,updated_at"),
    ("attachments", "id,note_id,kind,filename,mime_type,ut_type_identifier,byte_size,relative_path,ocr_text,created_at"),
    ("note_links", "source_note_id,target_note_id,target_title,context_snippet"),
    ("note_versions", "id,note_id,title,document_json,plain_text,reason,created_at"),
    ("templates", "id,name,icon,description,document_json,is_built_in"),
    ("metadata", "key,value"),
    ("workspace_databases", "id,title,icon,color_hex,columns_json,properties_json,views_json,default_view,is_system_reminders,created_at,updated_at,folder_id,advanced_config_json,parent_page_id,parent_note_id"),
    ("workspace_items", "id,database_id,title,notes,column_id,sort_order,is_completed,completed_at,due_date,has_time,priority,is_flagged,tags_json,cover_color_hex,subtasks_json,property_values_json,linked_note_id,linked_checklist_item_id,created_at,updated_at"),
    ("drawio_diagrams", "id,folder_id,title,xml_content,svg_preview,icon,accent_hex,is_pinned,auto_bind_new_nodes,sync_edges_to_links,node_count,edge_count,page_count,sort_order,created_at,updated_at,pad_folder_id,parent_diagram_id,pad_kind,diagram_type,code_source,paired_note_id"),
    ("pad_element_bindings", "id,diagram_id,page_id,cell_id,cell_label,sub_diagram_id,note_id,element_kind,element_id,element_label,created_at,updated_at,deleted_at"),
    ("drawio_node_bindings", "diagram_id,page_id,page_name,cell_id,cell_label,note_id,updated_at"),
    ("task_categories", "id,name,icon,color_hex,sort_order,created_at,updated_at"),
    ("note_tasks_index", "note_id,paragraph_id,title,indent_level,is_checked,completed_at,due_date,has_time,priority,is_flagged,category_id,sort_order"),
    ("block_pages", "id,parent_page_id,folder_id,title,icon,cover_style,is_favorite,is_template,is_full_width,is_deleted,blocks_json,properties_json,linked_note_id,sort_order,created_at,updated_at,parent_note_id,page_trash_root_id"),
    ("mindmap_documents", "id,title,icon,folder_id,structure_raw,theme_id,root_node_id,nodes_json,annotations_json,linked_study_doc_id,linked_note_id,is_favorite,node_count,created_at,updated_at"),
    ("entity_cross_links", "id,source_kind,source_id,source_sub_id,target_kind,target_id,target_sub_id,relation_type,created_at"),
    ("topology_folders", "id,name,parent_id,sort_order,created_at,updated_at"),
    ("topology_maps", "id,title,folder_id,nodes_json,edges_json,sort_order,created_at,updated_at,parent_map_id,map_kind,mindmap_json"),
    ("topology_detached_notes", "id,map_id,title,document_json,created_at,updated_at"),
    ("drawio_detached_notes", "id,diagram_id,title,document_json,created_at,updated_at"),
    ("drawio_folders", "id,name,parent_id,sort_order,created_at,updated_at"),
    ("notes_fts", "note_id,title,plain_text,tags,ocr_text"),
];

pub(super) fn schema(connection: &Connection) -> Result<()> {
    for (table, columns) in TABLE_COLUMNS {
        // The projection is deliberately explicit: SELECT * would accept truncated schemas.
        let sql = format!("SELECT {columns} FROM {table} LIMIT 0;");
        drop(connection.prepare(&sql).map_err(|error| {
            Error::Message(format!("Incompatible Aexus schema in {table}: {error}"))
        })?);
    }
    let fts_definition: String = connection.query_row(
        "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'notes_fts';",
        [], |row| row.get(0),
    )?;
    if !fts_definition.to_ascii_lowercase().contains("using fts5") {
        return Err(Error::Message("notes_fts must be an FTS5 virtual table".into()));
    }
    Ok(())
}
