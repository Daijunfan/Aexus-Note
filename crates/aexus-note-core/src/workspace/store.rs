use super::{array, boolean, decode_json, default_config, merge, number, required, string, wire};
use crate::{Error, Result};
use rusqlite::{params, Connection, OptionalExtension, Row};
use serde_json::{json, Value};

const DATABASE_COLUMNS: &str = "id,title,icon,color_hex,folder_id,columns_json,properties_json,views_json,default_view,created_at,updated_at,advanced_config_json,parent_page_id,parent_note_id";
const ITEM_COLUMNS: &str = "id,database_id,title,notes,column_id,sort_order,is_completed,completed_at,due_date,has_time,priority,is_flagged,tags_json,cover_color_hex,subtasks_json,property_values_json,linked_note_id,linked_checklist_item_id,created_at,updated_at";

fn map_database_row(row: &Row<'_>) -> rusqlite::Result<(Value, String, String, f64)> {
    let legacy: String = row.get(8)?;
    let legacy = if legacy == "reminders" { "list".to_owned() } else { legacy };
    let updated_at: f64 = row.get(10)?;
    let raw_config: String = row.get(11)?;
    let value = json!({
        "id":row.get::<_,String>(0)?,"title":row.get::<_,String>(1)?,
        "icon":row.get::<_,String>(2)?,"colorHex":row.get::<_,String>(3)?,
        "folderId":row.get::<_,Option<String>>(4)?,
        "columns":decode_json(row.get(5)?,5)?,
        "properties":decode_json(row.get(6)?,6)?,
        "views":decode_json(row.get(7)?,7)?,
        "defaultView":legacy,"defaultViewType":legacy,
        "createdAt":row.get::<_,f64>(9)?,"updatedAt":updated_at,
        "advancedConfig":json!({}),
        "parentPageId":row.get::<_,Option<String>>(12)?,
        "parentNoteId":row.get::<_,Option<String>>(13)?
    });
    Ok((value, raw_config, legacy, updated_at))
}

fn hydrate_config(conn: &Connection, id: &str, raw: Option<&str>, owner: Option<(&str, f64)>) -> Result<Value> {
    let decoded = if let Some(raw) = raw.filter(|r| !r.trim().is_empty() && r.trim() != "{}") {
        serde_json::from_str::<Value>(raw)?
    } else {
        let fallback: Option<Vec<u8>> = conn.query_row(
            "SELECT value FROM metadata WHERE key=?1",
            [format!("workspace.db_v2_config.{id}")],
            |r| r.get(0),
        ).optional()?;
        if let Some(bytes) = fallback { serde_json::from_slice(&bytes)? } else { json!({}) }
    };
    if !decoded.is_object() { return Err(Error::Message("advancedConfig must be an object".into())); }
    let mut value = merge(default_config(), &decoded);
    if let Some((legacy, updated)) = owner {
        super::views::ensure_tabs(&mut value, id, if legacy == "reminders" { "list" } else { legacy });
        value["updatedAt"] = json!(updated);
    }
    Ok(value)
}

pub(crate) fn databases(conn: &Connection) -> Result<Vec<Value>> {
    let mut statement = conn.prepare(&format!("SELECT {DATABASE_COLUMNS} FROM workspace_databases ORDER BY created_at,id"))?;
    let rows = statement.query_map([], map_database_row)?;
    let mut result = Vec::new();
    for entry in rows {
        let (mut database, raw_config, legacy, updated_at) = entry?;
        let id = required(&database, "id")?.to_owned();
        database["advancedConfig"] = hydrate_config(conn, &id, Some(&raw_config), Some((&legacy, updated_at)))?;
        result.push(database);
    }
    Ok(result)
}

pub(crate) fn database_optional(conn: &Connection, id: &str) -> Result<Option<Value>> {
    let Some((mut value, raw_config, legacy, updated_at)) = conn.query_row(
        &format!("SELECT {DATABASE_COLUMNS} FROM workspace_databases WHERE id=?1"),
        [id], map_database_row
    ).optional()? else { return Ok(None); };
    value["advancedConfig"] = hydrate_config(conn, id, Some(&raw_config), Some((&legacy, updated_at)))?;
    Ok(Some(value))
}

pub(crate) fn database(conn: &Connection, id: &str) -> Result<Value> {
    database_optional(conn, id)?
        .ok_or_else(|| Error::Message(format!("Workspace database not found: {id}")))
}

fn default_columns() -> Vec<Value> {
    [("To Do","#007AFF",false),("In Progress","#FF9500",false),("Done","#34C759",true)]
        .into_iter().enumerate().map(|(index,(name,color,done))| json!({
            "id":crate::util::new_id(),"name":name,"colorHex":color,"sortOrder":index,
            "isCompletedStage":done,"isDefaultNewItemStage":false,"wipLimit":null
        })).collect()
}

pub(crate) fn sorted_columns(database: &Value) -> Vec<Value> {
    let mut columns = array(database, "columns");
    columns.sort_by(|a,b| number(a,"sortOrder",0.0).total_cmp(&number(b,"sortOrder",0.0)));
    columns
}

pub(crate) fn default_column(database: &Value, completed: bool) -> Result<Value> {
    let columns = sorted_columns(database);
    let chosen = if completed {
        columns.iter().find(|c| boolean(c,"isCompletedStage",false))
    } else {
        columns.iter().find(|c| boolean(c,"isDefaultNewItemStage",false) && !boolean(c,"isCompletedStage",false))
            .or_else(|| columns.iter().find(|c| boolean(c,"isDefaultNewItemStage",false)))
            .or_else(|| columns.iter().find(|c| !boolean(c,"isCompletedStage",false)))
    };
    chosen.or_else(|| columns.first()).cloned().ok_or_else(|| Error::Message("A workspace database requires a column".into()))
}

pub(crate) fn save_database(conn: &Connection, input: &Value) -> Result<Value> {
    let normalized=wire::database(input)?;
    let input=&normalized;
    let id = string(input, "id").map(str::to_owned).unwrap_or_else(crate::util::new_id);
    let exists = conn.query_row("SELECT EXISTS(SELECT 1 FROM workspace_databases WHERE id=?1)", [&id], |r| r.get::<_,bool>(0))?;
    let old = if exists { Some(database(conn, &id)?) } else { None };
    let now = crate::util::now();
    let columns = input.get("columns").cloned().unwrap_or_else(|| Value::Array(default_columns()));
    if !columns.is_array() { return Err(Error::Message("columns must be an array".into())); }
    let mut seen = std::collections::HashSet::new();
    for column in columns.as_array().into_iter().flatten() {
        if !seen.insert(required(column, "id")?) {
            return Err(Error::Message("Duplicate workspace column id".into()));
        }
    }
    let views = input.get("views").cloned().unwrap_or_else(|| Value::Array(
        [("Board","board"),("Table","table"),("List","list"),("Calendar","calendar"),("Gallery","gallery")]
        .into_iter().map(|(name,kind)| json!({"id":crate::util::new_id(),"name":name,"type":kind,"sortAscending":true,"showCompleted":true})).collect()
    ));
    let legacy = string(input, "defaultView").or_else(|| string(input, "defaultViewType")).unwrap_or("board");
    let legacy = if legacy == "reminders" { "list" } else { legacy };
    if !["list","board","table","calendar","gallery"].contains(&legacy) {
        return Err(Error::Message("Timeline belongs in advancedConfig.activeViewType; defaultView accepts the legacy five views".into()));
    }
    if let Some(folder_id) = string(input,"folderId") {
        let exists: bool = conn.query_row("SELECT EXISTS(SELECT 1 FROM folders WHERE id=?1)", [folder_id], |r| r.get(0))?;
        if !exists { return Err(Error::Message(format!("Folder not found: {folder_id}"))); }
    }
    if let Some(note_id) = string(input,"parentNoteId") {
        if string(input,"parentPageId").is_some() {
            return Err(Error::Message("A database can only have one parent".into()));
        }
        crate::notes::summary(conn,note_id)?;
    }
    if let Some(page_id) = string(input,"parentPageId") {
        crate::pages::get(conn,page_id)?;
    }
    let properties = input.get("properties").cloned().unwrap_or_else(|| json!([]));
    conn.execute(
        "INSERT INTO workspace_databases (id,title,icon,color_hex,folder_id,columns_json,properties_json,views_json,default_view,is_system_reminders,created_at,updated_at)
         VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,0,?10,?11)
         ON CONFLICT(id) DO UPDATE SET title=excluded.title,icon=excluded.icon,color_hex=excluded.color_hex,folder_id=excluded.folder_id,
         columns_json=excluded.columns_json,properties_json=excluded.properties_json,views_json=excluded.views_json,default_view=excluded.default_view,is_system_reminders=0,updated_at=MAX(excluded.updated_at,workspace_databases.updated_at+0.000001)",
        params![id,string(input,"title").unwrap_or("Untitled Database"),string(input,"icon").unwrap_or("rectangle.split.3x1"),
            string(input,"colorHex").unwrap_or("#007AFF"),string(input,"folderId"),serde_json::to_string(&columns)?,
            serde_json::to_string(&properties)?,serde_json::to_string(&views)?,legacy,number(input,"createdAt",now),now]
    )?;
    if input.get("parentNoteId").is_some() {
        conn.execute("UPDATE workspace_databases SET parent_note_id=?1 WHERE id=?2", params![string(input,"parentNoteId"),id])?;
    }
    if input.get("parentPageId").is_some() {
        conn.execute("UPDATE workspace_databases SET parent_page_id=?1 WHERE id=?2", params![string(input,"parentPageId"),id])?;
    }
    if let Some(advanced) = input.get("advancedConfig") { save_config(conn,&id,advanced)?; }
    if let Some(old) = old {
        let old_done_by_col: std::collections::HashMap<String, bool> = array(&old, "columns")
            .into_iter()
            .filter_map(|c| string(&c, "id").map(|cid| (cid.to_owned(), boolean(&c, "isCompletedStage", false))))
            .collect();
        for column in columns.as_array().into_iter().flatten() {
            let Some(column_id) = string(column, "id") else { continue; };
            let done = boolean(column, "isCompletedStage", false);
            let prior = old_done_by_col.get(column_id).copied();
            if prior == Some(done) {
                continue;
            }
            if done {
                conn.execute(
                    "UPDATE workspace_items SET is_completed=1,completed_at=COALESCE(completed_at,?1),updated_at=MAX(?1,updated_at+0.000001) WHERE database_id=?2 AND column_id=?3 AND is_completed=0",
                    params![now, id, column_id],
                )?;
            } else {
                conn.execute(
                    "UPDATE workspace_items SET is_completed=0,completed_at=NULL,updated_at=MAX(?1,updated_at+0.000001) WHERE database_id=?2 AND column_id=?3 AND is_completed=1",
                    params![now, id, column_id],
                )?;
            }
        }
    }
    database(conn,&id)
}

pub(crate) fn config(conn: &Connection, id: &str) -> Result<Value> {
    let row: Option<(String, String, f64)> = conn.query_row(
        "SELECT advanced_config_json,default_view,updated_at FROM workspace_databases WHERE id=?1",
        [id],
        |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
    ).optional()?;
    match row {
        Some((raw, legacy, updated)) => hydrate_config(conn, id, Some(&raw), Some((&legacy, updated))),
        None => hydrate_config(conn, id, None, None),
    }
}

pub(crate) fn save_config(conn: &Connection, id: &str, value: &Value) -> Result<Value> {
    wire::config_value(value)?;
    let mut value = merge(default_config(), value);
    super::input::strip_token(&mut value);
    if let Some(tabs)=value.get_mut("viewTabs").and_then(Value::as_array_mut){
        for tab in tabs{
            super::input::strip_token(tab);
            if let Some(object)=tab.as_object_mut(){object.remove("databaseUpdatedAt");object.remove("updatedAt");}
        }
    }
    let owner:Option<(String,f64)>=conn.query_row("SELECT default_view,updated_at FROM workspace_databases WHERE id=?1",[id],|r|Ok((r.get(0)?,r.get(1)?))).optional()?;
    let previous=owner.as_ref().map(|(_,updated)|*updated).unwrap_or(number(&value,"updatedAt",0.0));
    if let Some((legacy,_))=owner{
        super::views::ensure_tabs(&mut value,id,if legacy=="reminders"{"list"}else{&legacy});
    }
    value["updatedAt"] = json!(super::input::next_timestamp(previous));
    let encoded = serde_json::to_string(&value)?;
    if conn.execute("UPDATE workspace_databases SET advanced_config_json=?1,updated_at=?2 WHERE id=?3",
        params![encoded,number(&value,"updatedAt",0.0),id])? == 0 {
        conn.execute("INSERT INTO metadata(key,value) VALUES(?1,?2) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
            params![format!("workspace.db_v2_config.{id}"),encoded.as_bytes()])?;
    }
    Ok(value)
}

fn map_item(row: &Row<'_>) -> rusqlite::Result<Value> {
    Ok(json!({
        "id":row.get::<_,String>(0)?,"databaseId":row.get::<_,String>(1)?,
        "title":row.get::<_,String>(2)?,"notes":row.get::<_,String>(3)?,"columnId":row.get::<_,String>(4)?,
        "sortOrder":row.get::<_,i64>(5)?,"isCompleted":row.get::<_,bool>(6)?,
        "completedAt":row.get::<_,Option<f64>>(7)?,"dueDate":row.get::<_,Option<f64>>(8)?,
        "hasTime":row.get::<_,bool>(9)?,"priority":row.get::<_,i64>(10)?,"isFlagged":row.get::<_,bool>(11)?,
        "tags":decode_json(row.get(12)?,12)?,"coverColorHex":row.get::<_,Option<String>>(13)?,
        "subtasks":decode_json(row.get(14)?,14)?,"propertyValues":decode_values(row.get(15)?)?,
        "linkedNoteId":row.get::<_,Option<String>>(16)?,"linkedChecklistItemId":row.get::<_,Option<String>>(17)?,
        "createdAt":row.get::<_,f64>(18)?,"updatedAt":row.get::<_,f64>(19)?
    }))
}

pub(crate) fn items(conn: &Connection, database_id: Option<&str>) -> Result<Vec<Value>> {
    let predicate = if database_id.is_some() { "WHERE database_id=?1" } else { "" };
    let mut statement = conn.prepare_cached(&format!(
        "SELECT {ITEM_COLUMNS} FROM workspace_items {predicate} ORDER BY sort_order,created_at,id"
    ))?;
    let rows = statement.query_map(rusqlite::params_from_iter(database_id), map_item)?;
    Ok(rows.collect::<rusqlite::Result<Vec<_>>>()?)
}

pub(crate) fn item(conn: &Connection, id: &str) -> Result<Value> {
    conn.query_row(&format!("SELECT {ITEM_COLUMNS} FROM workspace_items WHERE id=?1"),[id],map_item)
        .optional()?.ok_or_else(|| Error::Message(format!("Workspace item not found: {id}")))
}

pub(crate) fn next_sort(conn: &Connection, database_id: &str, column_id: &str) -> Result<i64> {
    Ok(conn.query_row("SELECT COALESCE(MAX(sort_order),-1)+1 FROM workspace_items WHERE database_id=?1 AND column_id=?2",
        params![database_id,column_id],|r|r.get(0))?)
}

pub(crate) fn save_item(conn: &Connection, input: &Value) -> Result<Value> {
    let id = string(input,"id").map(str::to_owned).unwrap_or_else(crate::util::new_id);
    let database_id = required(input,"databaseId")?;
    let database = database(conn,database_id)?;
    wire::item(input)?;
    let completed = boolean(input,"isCompleted",false);
    let column = if let Some(column_id) = string(input,"columnId") {
        array(&database,"columns").into_iter().find(|c|string(c,"id")==Some(column_id))
            .ok_or_else(|| Error::Message(format!("Kanban column not found: {column_id}")))?
    } else { default_column(&database,completed)? };
    let column_id = required(&column,"id")?;
    let now = crate::util::now();
    let sort = match input.get("sortOrder").and_then(Value::as_i64) {
        Some(order) => order,
        None => next_sort(conn,database_id,column_id)?,
    };
    let values = wire::property_values(input.get("propertyValues").unwrap_or(&json!({})))?;
    let tags = array(input,"tags");
    let subtasks = array(input,"subtasks");
    conn.execute(
        "INSERT INTO workspace_items (id,database_id,title,notes,column_id,sort_order,is_completed,completed_at,due_date,has_time,priority,is_flagged,tags_json,cover_color_hex,subtasks_json,property_values_json,linked_note_id,linked_checklist_item_id,created_at,updated_at)
         VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16,?17,?18,?19,?20)
         ON CONFLICT(id) DO UPDATE SET database_id=excluded.database_id,title=excluded.title,notes=excluded.notes,column_id=excluded.column_id,
         sort_order=excluded.sort_order,is_completed=excluded.is_completed,completed_at=excluded.completed_at,due_date=excluded.due_date,
         has_time=excluded.has_time,priority=excluded.priority,is_flagged=excluded.is_flagged,tags_json=excluded.tags_json,
         cover_color_hex=excluded.cover_color_hex,subtasks_json=excluded.subtasks_json,property_values_json=excluded.property_values_json,
         linked_note_id=excluded.linked_note_id,linked_checklist_item_id=excluded.linked_checklist_item_id,updated_at=MAX(excluded.updated_at,workspace_items.updated_at+0.000001)",
        params![id,database_id,string(input,"title").unwrap_or("Untitled Task"),string(input,"notes").unwrap_or(""),column_id,sort,completed,
            input.get("completedAt").and_then(Value::as_f64).or_else(||completed.then_some(now)),
            input.get("dueDate").and_then(Value::as_f64),boolean(input,"hasTime",false),
            input.get("priority").and_then(Value::as_i64).unwrap_or(0),boolean(input,"isFlagged",false),
            serde_json::to_string(&tags)?,string(input,"coverColorHex"),serde_json::to_string(&subtasks)?,
            serde_json::to_string(&values)?,string(input,"linkedNoteId"),string(input,"linkedChecklistItemId"),
            number(input,"createdAt",now),now]
    )?;
    item(conn,&id)
}

fn decode_values(raw:String)->rusqlite::Result<Value>{
    let value=decode_json(raw,15)?;
    wire::property_values(&value).map_err(|error|rusqlite::Error::FromSqlConversionFailure(
        15,rusqlite::types::Type::Text,Box::new(error)))
}
