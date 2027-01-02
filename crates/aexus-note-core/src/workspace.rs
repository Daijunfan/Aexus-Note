//! Workspace and page operations. Transactions are owned by AexusStore.
mod mutations;
pub(crate) mod blueprint;
pub(crate) mod input;
pub(crate) mod wire;
pub(crate) mod store;
pub(crate) mod views;

use crate::{Error, Result};
use rusqlite::Connection;
use serde_json::{json, Value};

pub(crate) fn execute(conn: &Connection, operation: &str, payload: &Value) -> Result<Value> {
    let wrapper=if operation.starts_with("workspace.database."){"database"}else if operation.starts_with("workspace.item."){"item"}
        else if matches!(operation,"workspace.config.update"|"workspace.view.update"){
            if payload.get("view").is_some(){"view"}else if payload.get("config").is_some(){"config"}else{"advancedConfig"}
        }else{"__none"};
    let normalized=input::unwrap_entity(payload,wrapper)?;
    input::workspace(conn,operation,&normalized)?;
    let payload=&normalized;
    match operation {
        "workspace.database.list" => {
            let mut databases=store::databases(conn)?;
            databases.retain(|database|["folderId","parentPageId","parentNoteId"].iter().all(|key|
                payload.get(*key).is_none_or(|value|value==&database[*key])));
            Ok(Value::Array(databases))
        },
        "workspace.database.get" => store::database(conn, required(payload, "id")?),
        "workspace.database.create" | "workspace.database.update" => {
            let mut value = payload.get("database").cloned().unwrap_or_else(|| payload.clone());
            if value.get("defaultView").is_none(){
                if let Some(kind)=value.get("defaultViewType").cloned(){value["defaultView"]=kind;}
            }
            let mut old_properties: Option<Vec<Value>> = None;
            if operation.ends_with(".update") {
                let existing = store::database(conn, required(&value, "id")?)?;
                old_properties = Some(array(&existing, "properties"));
                value = merge(existing, &value);
            }else if let Some(id)=string(&value,"id"){
                let exists:bool=conn.query_row("SELECT EXISTS(SELECT 1 FROM workspace_databases WHERE id=?1)",[id],|row|row.get(0))?;
                if exists{return Err(Error::Message(format!("Workspace database already exists: {id}")));}
            }
            let saved = store::save_database(conn, &value)?;
            let updated_props = payload.get("properties").is_some()
                || payload.get("propertySpecs").is_some()
                || payload.get("database").is_some_and(|d| d.get("properties").is_some() || d.get("propertySpecs").is_some());
            if operation.ends_with(".update") && updated_props {
                let db_id = required(&saved, "id")?;
                if mutations::reconcile_select_options(conn, db_id, old_properties.as_deref(), &saved)? {
                    return store::database(conn, db_id);
                }
            }
            Ok(saved)
        }
        "workspace.database.delete" => {
            let id = required(payload, "id")?;
            store::database(conn, id)?;
            let item_ids: Vec<String> = {
                let mut stmt = conn.prepare("SELECT id FROM workspace_items WHERE database_id=?1")?;
                let rows = stmt.query_map([id], |row| row.get::<_, String>(0))?;
                rows.collect::<rusqlite::Result<Vec<_>>>()?
            };
            for item_id in &item_ids {
                crate::studios::delete_entity_links(conn, "workspaceItem", item_id)?;
            }
            crate::studios::delete_entity_links(conn, "workspaceDatabase", id)?;
            conn.execute("DELETE FROM workspace_databases WHERE id=?1", [id])?;
            conn.execute("DELETE FROM metadata WHERE key=?1", [format!("workspace.db_v2_config.{id}")])?;
            mutations::purge_reverse_relations(conn, Some(id), &item_ids)?;
            Ok(json!({"deleted":true,"id":id}))
        }
        "workspace.item.list" => {
            let mut items=store::items(conn,string(payload,"databaseId"))?;
            if !boolean(payload,"includeCompleted",true){items.retain(|item|!boolean(item,"isCompleted",false));}
            Ok(Value::Array(items))
        },
        "workspace.item.get" => store::item(conn, required(payload, "id")?),
        "workspace.item.create" | "workspace.item.update" | "workspace.item.move" |
        "workspace.item.complete" | "workspace.item.reorder" | "workspace.items.reorder" |
        "workspace.subtask.create" | "workspace.subtask.update" | "workspace.subtask.delete" |
        "workspace.item.subtask.add" | "workspace.item.subtask.check" | "workspace.item.subtask.rename" | "workspace.item.subtask.remove" |
        "workspace.database.columns" | "workspace.database.properties" | "workspace.column.delete" => mutations::execute(conn, operation, payload),
        "workspace.item.delete" => mutations::delete_item(conn, required(payload, "id")?),
        "workspace.config.get" => {
            let id=database_id(payload)?;store::database(conn,id)?;store::config(conn,id)
        },
        "workspace.config.update" => mutations::update_config(conn, payload),
        "workspace.view.list" | "workspace.view.get" | "workspace.view.update" => views::execute(conn,operation,payload),
        "workspace.relation.set" | "workspace.relation.toggle" | "workspace.timeline.update" |
        "workspace.dependency.create" | "workspace.dependency.delete" |
        "workspace.template.apply" => mutations::execute(conn, operation, payload),
        "workspace.query" | "workspace.export" | "workspace.export.csv" | "workspace.export.markdown" |
        "workspace.formula.evaluate" | "workspace.summary" => crate::workspace_query::execute(conn, operation, payload),
        op if op.starts_with("pages.") || op.starts_with("blocks.") => crate::pages::execute(conn, op, payload),
        op if op.starts_with("tree.") || op.starts_with("trash.") ||
            matches!(op, "note.delete" | "note.restore" | "note.purge" | "note.duplicate" | "note.move") => {
                crate::page_tree::execute(conn, op, payload)
            }
        _ => Err(Error::Message(format!("Unsupported workspace operation: {operation}"))),
    }
}

pub(crate) fn required<'a>(value: &'a Value, key: &str) -> Result<&'a str> {
    string(value, key).filter(|s| !s.trim().is_empty())
        .ok_or_else(|| Error::Message(format!("Missing {key}")))
}

pub(crate) fn string<'a>(value: &'a Value, key: &str) -> Option<&'a str> {
    value.get(key).and_then(Value::as_str)
}

pub(crate) fn number(value: &Value, key: &str, fallback: f64) -> f64 {
    value.get(key).and_then(Value::as_f64).filter(|n| n.is_finite()).unwrap_or(fallback)
}

pub(crate) fn boolean(value: &Value, key: &str, fallback: bool) -> bool {
    value.get(key).and_then(Value::as_bool).unwrap_or(fallback)
}

pub(crate) fn array(value: &Value, key: &str) -> Vec<Value> {
    value.get(key).and_then(Value::as_array).cloned().unwrap_or_default()
}

pub(crate) fn database_id(payload: &Value) -> Result<&str> {
    string(payload, "databaseId").or_else(|| string(payload, "id"))
        .ok_or_else(|| Error::Message("Missing databaseId".into()))
}

pub(crate) fn merge(mut base: Value, patch: &Value) -> Value {
    if let (Some(base), Some(patch)) = (base.as_object_mut(), patch.as_object()) {
        for (key, value) in patch {
            base.insert(key.clone(), value.clone());
        }
    }
    base
}

pub(crate) fn decode_json(raw: String, column: usize) -> rusqlite::Result<Value> {
    serde_json::from_str(&raw).map_err(|error| rusqlite::Error::FromSqlConversionFailure(
        column, rusqlite::types::Type::Text, Box::new(error)
    ))
}

pub(crate) fn default_config() -> Value {
    json!({
        "activeViewTabId":null,"activeViewType":"table","viewTabs":[],
        "filterGroup":{"id":crate::util::new_id(),"conjunction":"and","rules":[],"subgroups":[]},
        "sortRules":[],"groupBy":{"field":"none","ascending":true,"hideEmptyGroups":false,"collapsedGroupKeys":[]},
        "columnSummaries":{},"formulas":[],"relations":[],"rollups":[],"itemRelationsByKey":{},
        "timelineScale":"month","timelineStartPropertyId":null,"timelineEndPropertyId":null,
        "timelineSpansByKey":{},"dependencies":[],"templates":[],"defaultTemplateId":null,
        "columnWidths":{},"wrapTableCells":false,"updatedAt":0
    })
}

pub(crate) fn property_payload(value: &Value) -> Value {
    if let Some(object) = value.as_object() {
        for key in ["text","number","select","multiSelect","date","checkbox","url"] {
            if let Some(payload) = object.get(key) {
                return payload.get("_0").cloned().unwrap_or_else(|| payload.clone());
            }
        }
        if let Some(payload) = object.get("value") {
            return payload.clone();
        }
    }
    value.clone()
}


