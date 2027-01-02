use super::{array, boolean, database_id, merge, number, required, store, string};
use crate::{Error, Result};
use rusqlite::{params, Connection};
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};

pub(super) fn execute(conn: &Connection, operation: &str, payload: &Value) -> Result<Value> {
    super::wire::fields(payload,&["title"],&["isCompleted","checked","isFlagged","hasTime"],
        &["sortOrder","priority","dueDate","startDate","endDate"],&["dueDate"])?;
    match operation {
        "workspace.item.create" => {
            let mut item = payload.get("item").cloned().unwrap_or_else(||payload.clone());
            if let Some(id)=string(&item,"id"){
                let exists:bool=conn.query_row("SELECT EXISTS(SELECT 1 FROM workspace_items WHERE id=?1)",[id],|row|row.get(0))?;
                if exists{return Err(Error::Message(format!("Workspace item already exists: {id}")));}
            }
            if item.get("propertyValues").is_none(){item["propertyValues"]=json!({});}
            let database=store::database(conn,required(&item,"databaseId")?)?;
            super::wire::assign_properties(&mut item,payload,&database)?;
            let explicit_completed = item.get("isCompleted").and_then(Value::as_bool);
            if explicit_completed.is_none() {
                let target_col_done = if let Some(column_id) = string(&item, "columnId") {
                    array(&database, "columns").iter().any(|c| {
                        string(c, "id") == Some(column_id) && boolean(c, "isCompletedStage", false)
                    })
                } else {
                    store::default_column(&database, false)
                        .is_ok_and(|c| boolean(&c, "isCompletedStage", false))
                };
                if target_col_done {
                    item["isCompleted"] = json!(true);
                }
            }
            let saved = store::save_item(conn,&item)?;
            if let Some(completed) = explicit_completed {
                complete(conn,saved,completed)
            } else { Ok(saved) }
        }
        "workspace.item.update" => {
            let patch = payload.get("item").unwrap_or(payload);
            let existing = store::item(conn,required(patch,"id")?)?;
            let previous_due = existing["dueDate"].as_f64();
            let previous_column = string(&existing, "columnId").map(str::to_owned);
            let mut value = super::input::patch_item(conn,existing,patch)?;
            if previous_due != value["dueDate"].as_f64() {
                sync_timeline_due(conn, &mut value)?;
            }
            if let Some(completed) = patch.get("isCompleted").and_then(Value::as_bool) {
                complete(conn,value,completed)
            } else {
                if previous_column.as_deref() != string(&value, "columnId") {
                    if let (Some(db_id), Some(col_id)) = (string(&value, "databaseId"), string(&value, "columnId")) {
                        let database = store::database(conn, db_id)?;
                        if let Some(column) = array(&database, "columns").into_iter().find(|c| string(c, "id") == Some(col_id)) {
                            let done = boolean(&column, "isCompletedStage", false);
                            value["isCompleted"] = json!(done);
                            value["completedAt"] = if done { json!(number(&value, "completedAt", crate::util::now())) } else { Value::Null };
                        }
                    }
                }
                store::save_item(conn,&value)
            }
        }
        "workspace.item.move" => move_item(conn,payload),
        "workspace.item.complete" => {
            let item = store::item(conn,required(payload,"id")?)?;
            let completed = boolean(payload,"isCompleted",!boolean(&item,"isCompleted",false));
            complete(conn,item,completed)
        }
        "workspace.item.reorder" | "workspace.items.reorder" => reorder(conn,payload),
        "workspace.subtask.create" | "workspace.subtask.update" | "workspace.subtask.delete" |
        "workspace.item.subtask.add" | "workspace.item.subtask.check" | "workspace.item.subtask.rename" | "workspace.item.subtask.remove" => subtask(conn,operation,payload),
        "workspace.database.columns" | "workspace.database.properties" => {
            let id = database_id(payload)?;
            let mut value = store::database(conn,id)?;
            let old_properties = array(&value, "properties");
            let key = if operation.ends_with("columns") { "columns" } else { "properties" };
            value[key] = payload.get(key).cloned().ok_or_else(||Error::Message(format!("Missing {key}")))?;
            let saved = store::save_database(conn,&value)?;
            if key == "properties" && reconcile_select_options(conn, id, Some(&old_properties), &saved)? {
                return store::database(conn, id);
            }
            Ok(saved)
        }
        "workspace.column.delete" => delete_column(conn,payload),
        "workspace.relation.set" | "workspace.relation.toggle" => relation(conn,operation,payload),
        "workspace.timeline.update" => timeline(conn,payload),
        "workspace.dependency.create" | "workspace.dependency.delete" => dependency(conn,operation,payload),
        "workspace.template.apply" => apply_template(conn,payload),
        _ => Err(Error::Message(format!("Unsupported workspace mutation: {operation}"))),
    }
}

fn complete(conn: &Connection, mut item: Value, completed: bool) -> Result<Value> {
    let database_id = required(&item,"databaseId")?.to_owned();
    let database = store::database(conn,&database_id)?;
    let columns = store::sorted_columns(&database);
    let column_id = required(&item,"columnId")?.to_owned();
    let current_done = columns.iter().find(|c|string(c,"id")==Some(column_id.as_str()))
        .is_some_and(|c|boolean(c,"isCompletedStage",false));
    let target = if completed {
        if current_done {
            None
        } else {
            columns.iter().find(|c|boolean(c,"isCompletedStage",false)).cloned()
        }
    } else if current_done {
        columns.iter().find(|c|boolean(c,"isDefaultNewItemStage",false) && !boolean(c,"isCompletedStage",false))
            .or_else(|| columns.iter().find(|c|!boolean(c,"isCompletedStage",false)))
            .or_else(|| columns.first()).cloned()
    } else { None };
    if let Some(column) = target {
        let next = required(&column,"id")?;
        if next != column_id {
            item["columnId"] = json!(next);
            item["sortOrder"] = json!(store::next_sort(conn,&database_id,next)?);
        }
    }
    item["isCompleted"] = json!(completed);
    item["completedAt"] = if completed { json!(number(&item,"completedAt",crate::util::now())) } else { Value::Null };
    store::save_item(conn,&item)
}

fn delete_column(conn: &Connection, payload: &Value) -> Result<Value> {
    let database_id = database_id(payload)?;
    let column_id = required(payload, "columnId")?;
    let target_column_id = required(payload, "targetColumnId")?;
    if column_id == target_column_id {
        return Err(Error::Message("Target column must differ from the deleted column".into()));
    }
    let mut database = store::database(conn, database_id)?;
    let mut columns = store::sorted_columns(&database);
    if columns.len() <= 1 {
        return Err(Error::Message("A workspace database requires at least one column".into()));
    }
    if !columns.iter().any(|c| string(c, "id") == Some(column_id)) {
        return Err(Error::Message(format!("Kanban column not found: {column_id}")));
    }
    let target_done = columns.iter().find(|c| string(c, "id") == Some(target_column_id))
        .map(|c| boolean(c, "isCompletedStage", false))
        .ok_or_else(|| Error::Message(format!("Kanban column not found: {target_column_id}")))?;
    let moving: Vec<Value> = store::items(conn, Some(database_id))?.into_iter()
        .filter(|item| string(item, "columnId") == Some(column_id))
        .collect();
    let start_order = store::next_sort(conn, database_id, target_column_id)?;
    let now = crate::util::now();
    let mut moved_items = Vec::with_capacity(moving.len());
    for (next_order, mut item) in (start_order..).zip(moving) {
        let item_id = required(&item, "id")?.to_owned();
        let completed_at = if target_done { Some(number(&item, "completedAt", now)) } else { None };
        let updated_at: f64 = conn.query_row(
            "UPDATE workspace_items SET column_id=?1,sort_order=?2,is_completed=?3,completed_at=?4,updated_at=MAX(?5,updated_at+0.000001) WHERE id=?6 RETURNING updated_at",
            params![target_column_id, next_order, target_done, completed_at, now, item_id],
            |row| row.get(0),
        )?;
        item["columnId"] = json!(target_column_id);
        item["sortOrder"] = json!(next_order);
        item["isCompleted"] = json!(target_done);
        item["completedAt"] = completed_at.map(|ts| json!(ts)).unwrap_or(Value::Null);
        item["updatedAt"] = json!(updated_at);
        moved_items.push(item);
    }
    columns.retain(|c| string(c, "id") != Some(column_id));
    for (index, column) in columns.iter_mut().enumerate() {
        column["sortOrder"] = json!(index);
    }
    database["columns"] = Value::Array(columns);
    store::save_database(conn, &database)?;
    let mut config = store::config(conn, database_id)?;
    let mut templates_changed = false;
    if let Some(templates) = config.get_mut("templates").and_then(Value::as_array_mut) {
        for template in templates {
            if string(template, "defaultColumnId") == Some(column_id) {
                template["defaultColumnId"] = json!(target_column_id);
                templates_changed = true;
            }
        }
    }
    if templates_changed {
        store::save_config(conn, database_id, &config)?;
    }
    let saved = store::database(conn, database_id)?;
    Ok(json!({ "database": saved, "movedItems": moved_items }))
}

fn property_schema_map(database: &Value) -> HashMap<String, (String, HashSet<String>)> {
    let mut map = HashMap::new();
    for prop in array(database, "properties") {
        let Some(prop_id) = string(&prop, "id") else { continue; };
        let Some(kind) = string(&prop, "type") else { continue; };
        let ids = if kind == "select" || kind == "multiSelect" {
            array(&prop, "options").into_iter()
                .filter_map(|opt| string(&opt, "id").map(|id| id.to_ascii_uppercase()))
                .collect::<HashSet<_>>()
        } else {
            HashSet::new()
        };
        map.insert(prop_id.to_ascii_uppercase(), (kind.to_owned(), ids));
    }
    map
}

fn sanitize_property_values(
    values: &mut serde_json::Map<String, Value>,
    schema_by_prop: &HashMap<String, (String, HashSet<String>)>,
) -> bool {
    let keys: Vec<String> = values.keys().cloned().collect();
    let mut changed = false;
    for prop_id in keys {
        let Some(entry) = values.get(&prop_id).cloned() else { continue; };
        let has_select = entry.get("select").is_some();
        let has_multi = entry.get("multiSelect").is_some();
        if !has_select && !has_multi {
            continue;
        }
        match schema_by_prop.get(&prop_id.to_ascii_uppercase()) {
            Some((kind, valid_ids)) if kind == "select" => {
                if !has_select {
                    values.remove(&prop_id);
                    changed = true;
                    continue;
                }
                let selected = entry.get("select").and_then(|v| v.get("_0")).and_then(Value::as_str);
                if let Some(sel_id) = selected {
                    if !valid_ids.contains(&sel_id.to_ascii_uppercase()) {
                        values.remove(&prop_id);
                        changed = true;
                    }
                }
            }
            Some((kind, valid_ids)) if kind == "multiSelect" => {
                if !has_multi {
                    values.remove(&prop_id);
                    changed = true;
                    continue;
                }
                if let Some(arr) = entry.get("multiSelect").and_then(|v| v.get("_0")).and_then(Value::as_array) {
                    let filtered: Vec<Value> = arr.iter()
                        .filter(|v| v.as_str().is_some_and(|s| valid_ids.contains(&s.to_ascii_uppercase())))
                        .cloned()
                        .collect();
                    if filtered.len() != arr.len() {
                        if filtered.is_empty() {
                            values.remove(&prop_id);
                        } else {
                            values.insert(prop_id, json!({"multiSelect": {"_0": filtered}}));
                        }
                        changed = true;
                    }
                }
            }
            _ => {
                values.remove(&prop_id);
                changed = true;
            }
        }
    }
    changed
}

pub(super) fn reconcile_select_options(
    conn: &Connection,
    database_id: &str,
    old_properties: Option<&[Value]>,
    database: &Value,
) -> Result<bool> {
    let new_schema = property_schema_map(database);
    if let Some(old_props) = old_properties {
        let old_schema = property_schema_map(&json!({ "properties": old_props }));
        let mut needs_reconcile = false;
        for (prop_id, (old_kind, old_ids)) in &old_schema {
            if old_kind != "select" && old_kind != "multiSelect" {
                continue;
            }
            match new_schema.get(prop_id) {
                Some((new_kind, new_ids)) if new_kind == old_kind => {
                    if old_ids.iter().any(|id| !new_ids.contains(id)) {
                        needs_reconcile = true;
                        break;
                    }
                }
                _ => {
                    needs_reconcile = true;
                    break;
                }
            }
        }
        if !needs_reconcile {
            return Ok(false);
        }
    }
    let now = crate::util::now();
    let mut statement = conn.prepare_cached(
        "SELECT id, property_values_json FROM workspace_items WHERE database_id=?1"
    )?;
    let rows = statement.query_map([database_id], |row| {
        Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?))
    })?.collect::<rusqlite::Result<Vec<_>>>()?;
    let mut update = conn.prepare_cached(
        "UPDATE workspace_items SET property_values_json=?1, updated_at=MAX(?2, updated_at+0.000001) WHERE id=?3"
    )?;
    for (item_id, raw_json) in rows {
        if raw_json.trim().is_empty() || raw_json.trim() == "{}" {
            continue;
        }
        let Ok(Value::Object(mut values)) = serde_json::from_str::<Value>(&raw_json) else {
            continue;
        };
        if sanitize_property_values(&mut values, &new_schema) {
            update.execute(params![serde_json::to_string(&Value::Object(values))?, now, item_id])?;
        }
    }
    let mut config = store::config(conn, database_id)?;
    let mut templates_changed = false;
    if let Some(templates) = config.get_mut("templates").and_then(Value::as_array_mut) {
        for template in templates {
            if let Some(defaults) = template.get_mut("defaultPropertyValuesByKey").and_then(Value::as_object_mut) {
                if sanitize_property_values(defaults, &new_schema) {
                    templates_changed = true;
                }
            }
        }
    }
    if templates_changed {
        store::save_config(conn, database_id, &config)?;
    }
    Ok(templates_changed)
}

fn move_item(conn: &Connection, payload: &Value) -> Result<Value> {
    let mut item = store::item(conn,required(payload,"id")?)?;
    let database_id = required(&item,"databaseId")?.to_owned();
    let database = store::database(conn,&database_id)?;
    let column_id = required(payload,"columnId")?;
    let column = array(&database,"columns").into_iter().find(|c|string(c,"id")==Some(column_id))
        .ok_or_else(||Error::Message(format!("Kanban column not found: {column_id}")))?;
    let previous = required(&item,"columnId")?.to_owned();
    item["columnId"] = json!(column_id);
    if let Some(sort) = payload.get("sortOrder") { item["sortOrder"] = sort.clone(); }
    else if previous != column_id { item["sortOrder"] = json!(store::next_sort(conn,&database_id,column_id)?); }
    if previous != column_id {
        let completed = boolean(&column,"isCompletedStage",false);
        item["isCompleted"] = json!(completed);
        item["completedAt"] = if completed { json!(number(&item,"completedAt",crate::util::now())) } else { Value::Null };
    }
    store::save_item(conn,&item)
}

fn reorder(conn: &Connection, payload: &Value) -> Result<Value> {
    let database_id = database_id(payload)?;
    let database = store::database(conn,database_id)?;
    let ids = payload.get("ids").or_else(||payload.get("orderedItemIds"))
        .and_then(Value::as_array).ok_or_else(||Error::Message("Missing orderedItemIds".into()))?;
    let existing = store::items(conn,Some(database_id))?;
    let by_id: HashMap<_,_> = existing.iter().filter_map(|item| {
        string(item,"id").map(|id| (id,item))
    }).collect();
    let column = string(payload,"columnId");
    let mut seen = HashSet::new();
    let mut order = Vec::new();
    for id in ids.iter().filter_map(Value::as_str) {
        if by_id.contains_key(id) && seen.insert(id) { order.push(id); }
    }
    if column.is_none() && !order.is_empty() {
        for item in &existing {
            let id = required(item,"id")?;
            if !boolean(item,"isCompleted",false) && seen.insert(id) { order.push(id); }
        }
    }
    // Validate the entire batch (including implicitly appended rows) before
    // writing. The outer transaction owns this snapshot until commit.
    if let Some(tokens) = payload.get("expectedUpdatedAts") {
        let tokens = tokens.as_object().ok_or_else(||Error::Message("expectedUpdatedAts must be an object".into()))?;
        for (id,token) in tokens {
            let item = by_id.get(id.as_str()).filter(|item| {
                // An empty global reorder is a no-op. The original API still
                // checks tokens for incomplete rows in that case.
                seen.contains(id.as_str()) || (order.is_empty() && column.is_none() && !boolean(item,"isCompleted",false))
            }).ok_or_else(||Error::Message(format!("Version token does not identify a reordered item: {id}")))?;
            let actual = item["updatedAt"].as_f64().ok_or_else(||Error::Message(format!("Missing item timestamp: {id}")))?;
            crate::util::check_expected(&json!({"expectedUpdatedAt":token}),"item",id,actual)?;
        }
    }
    let mut saved = Vec::with_capacity(order.len());
    let mut update_sort = conn.prepare_cached(
        "UPDATE workspace_items SET sort_order=?1,updated_at=MAX(?2,updated_at+0.000001) WHERE id=?3 RETURNING updated_at"
    )?;
    if let Some(column_id) = column {
        if !array(&database, "columns").iter().any(|c| string(c, "id") == Some(column_id)) {
            return Err(Error::Message(format!("Kanban column not found: {column_id}")));
        }
        for (index,id) in order.into_iter().enumerate() {
            if string(by_id[id], "columnId") == Some(column_id) {
                let updated: f64 = update_sort.query_row(params![index as i64, crate::util::now(), id], |row| row.get(0))?;
                let mut item = (*by_id[id]).clone();
                item["sortOrder"] = json!(index);
                item["updatedAt"] = json!(updated);
                saved.push(item);
            } else {
                saved.push(move_item(conn,&json!({"id":id,"columnId":column_id,"sortOrder":index}))?);
            }
        }
    } else {
        for (index,id) in order.into_iter().enumerate() {
            let updated: f64 = update_sort.query_row(params![index as i64,crate::util::now(),id], |row| row.get(0))?;
            let mut item = (*by_id[id]).clone();
            item["sortOrder"] = json!(index);
            item["updatedAt"] = json!(updated);
            saved.push(item);
        }
    }
    Ok(Value::Array(saved))
}

fn subtask(conn: &Connection, operation: &str, payload: &Value) -> Result<Value> {
    let item_id=string(payload,"itemId").or_else(||string(payload,"id")).ok_or_else(||Error::Message("Missing itemId".into()))?;
    let mut item = store::item(conn,item_id)?;
    let mut subtasks = array(&item,"subtasks");
    if operation.ends_with(".create")||operation.ends_with(".add") {
        let title = string(payload,"title").unwrap_or("").trim();
        let order = subtasks.iter().map(|s|number(s,"sortOrder",-1.0) as i64).max().unwrap_or(-1)+1;
        subtasks.push(json!({"id":crate::util::new_id(),"title":if title.is_empty(){"Untitled Subtask"}else{title},"isCompleted":false,"sortOrder":order}));
    } else {
        let id = required(payload,"subtaskId")?;
        let index = subtasks.iter().position(|s|string(s,"id")==Some(id)).ok_or_else(||Error::Message(format!("Subtask not found: {id}")))?;
        if operation.ends_with(".delete")||operation.ends_with(".remove") { subtasks.remove(index); }
        else {
            if let Some(title) = string(payload,"title") {
                subtasks[index]["title"] = json!(if title.trim().is_empty(){"Untitled Subtask"}else{title.trim()});
            }
            if let Some(value) = payload.get("isCompleted").or_else(||payload.get("checked")) {
                if !value.is_boolean(){return Err(Error::Message("Subtask completion must be a boolean".into()));}
                subtasks[index]["isCompleted"] = value.clone();
            }else if operation.ends_with(".check"){
                subtasks[index]["isCompleted"]=json!(!boolean(&subtasks[index],"isCompleted",false));
            }
        }
    }
    item["subtasks"] = Value::Array(subtasks);
    store::save_item(conn,&item)
}

pub(super) fn purge_reverse_relations(
    conn: &Connection,
    deleted_database_id: Option<&str>,
    deleted_item_ids: &[String],
) -> Result<()> {
    if deleted_database_id.is_none() && deleted_item_ids.is_empty() {
        return Ok(());
    }
    let deleted_items: HashSet<String> = deleted_item_ids
        .iter()
        .map(|id| id.to_ascii_uppercase())
        .collect();
    let db_ids: Vec<String> = {
        let mut stmt = conn.prepare("SELECT id FROM workspace_databases")?;
        let rows = stmt.query_map([], |row| row.get::<_, String>(0))?;
        rows.collect::<rusqlite::Result<Vec<_>>>()?
    };
    for db_id in db_ids {
        let mut config = store::config(conn, &db_id)?;
        let mut changed = false;
        let mut removed_rel_ids = HashSet::new();
        if let Some(target_db) = deleted_database_id {
            if let Some(rels) = config.get_mut("relations").and_then(Value::as_array_mut) {
                let before = rels.len();
                rels.retain(|rel| {
                    let drop_rel = string(rel, "targetDatabaseId")
                        .is_some_and(|tid| tid.eq_ignore_ascii_case(target_db));
                    if drop_rel {
                        if let Some(rid) = string(rel, "id") {
                            removed_rel_ids.insert(rid.to_owned());
                        }
                    }
                    !drop_rel
                });
                if rels.len() != before {
                    changed = true;
                }
            }
        }
        if let Some(by_key) = config.get_mut("itemRelationsByKey").and_then(Value::as_object_mut) {
            let before_keys = by_key.len();
            by_key.retain(|k, _| !deleted_items.contains(&k.to_ascii_uppercase()));
            if by_key.len() != before_keys {
                changed = true;
            }
            for (_src, rel_map) in by_key.iter_mut() {
                if let Some(rel_obj) = rel_map.as_object_mut() {
                    if !removed_rel_ids.is_empty() {
                        let before = rel_obj.len();
                        rel_obj.retain(|rid, _| !removed_rel_ids.contains(rid));
                        if rel_obj.len() != before {
                            changed = true;
                        }
                    }
                    for (_rid, targets) in rel_obj.iter_mut() {
                        if let Some(list) = targets.as_array_mut() {
                            let before = list.len();
                            list.retain(|val| {
                                val.as_str()
                                    .is_none_or(|tid| !deleted_items.contains(&tid.to_ascii_uppercase()))
                            });
                            if list.len() != before {
                                changed = true;
                            }
                        }
                    }
                }
            }
        }
        if changed {
            store::save_config(conn, &db_id, &config)?;
        }
    }
    Ok(())
}

pub(super) fn delete_item(conn: &Connection, id: &str) -> Result<Value> {
    let item = store::item(conn,id)?;
    let database_id = required(&item,"databaseId")?;
    crate::studios::delete_entity_links(conn, "workspaceItem", id)?;
    conn.execute("DELETE FROM workspace_items WHERE id=?1",[id])?;
    let mut config = store::config(conn,database_id)?;
    for key in ["itemRelationsByKey","timelineSpansByKey"] {
        if let Some(map) = config[key].as_object_mut() { map.remove(id); }
    }
    let dependencies = array(&config,"dependencies").into_iter().filter(|edge|
        string(edge,"fromItemId")!=Some(id) && string(edge,"toItemId")!=Some(id)).collect::<Vec<_>>();
    config["dependencies"] = Value::Array(dependencies);
    store::save_config(conn,database_id,&config)?;
    purge_reverse_relations(conn, None, &[id.to_owned()])?;
    Ok(json!({"deleted":true,"id":id}))
}

pub(super) fn update_config(conn: &Connection, payload: &Value) -> Result<Value> {
    let id = database_id(payload)?;
    store::database(conn,id)?;
    let mut patch = payload.get("config").or_else(||payload.get("advancedConfig")).cloned().unwrap_or_else(||payload.clone());
    if let Some(object) = patch.as_object_mut() {
        object.remove("databaseId"); object.remove("id");object.remove("expectedUpdatedAt");
    }
    super::wire::config_value(&patch)?;
    let mut config = merge(store::config(conn,id)?,&patch);
    // Explicit saved tabs are authoritative. Only an active-view partial edit
    // writes top-level fields back into a tab; full config saves keep every tab.
    if patch.get("viewTabs").is_none(){
        let active=string(&config,"activeViewTabId").map(str::to_owned);
        let mut tabs=array(&config,"viewTabs");
        if let Some(tab)=tabs.iter_mut().find(|tab|string(tab,"id")==active.as_deref()){
            for key in ["filterGroup","sortRules","groupBy","columnSummaries","timelineScale","columnWidths","showCompleted","hiddenPropertyKeys"]{
                if let Some(value)=patch.get(key){tab[key]=value.clone();}
            }
            if let Some(kind)=patch.get("activeViewType"){tab["viewType"]=kind.clone();}
        }
        config["viewTabs"]=Value::Array(tabs);
    }
    validate_views(&config)?;
    store::save_config(conn,id,&config)
}

fn validate_views(config: &Value) -> Result<()> {
    let views = ["list","board","table","calendar","gallery","timeline"];
    if let Some(active) = string(config,"activeViewType") {
        if !views.contains(&active) { return Err(Error::Message(format!("Unknown database view: {active}"))); }
    }
    for tab in array(config,"viewTabs") {
        if let Some(kind) = string(&tab,"viewType") {
            if !views.contains(&kind) { return Err(Error::Message(format!("Unknown database view: {kind}"))); }
        }
    }
    Ok(())
}

fn relation(conn: &Connection, operation: &str, payload: &Value) -> Result<Value> {
    let database_id = database_id(payload)?;
    let item_id = required(payload,"itemId")?;
    let item = store::item(conn,item_id)?;
    if string(&item,"databaseId")!=Some(database_id) { return Err(Error::Message("Item belongs to another database".into())); }
    let mut config = store::config(conn,database_id)?;
    let relation_id = string(payload,"relationId").or_else(||string(payload,"relationPropertyId"))
        .ok_or_else(||Error::Message("Missing relationId".into()))?;
    let relation = array(&config,"relations").into_iter().find(|r|string(r,"id")==Some(relation_id))
        .ok_or_else(||Error::Message(format!("Relation not found: {relation_id}")))?;
    let target_database = required(&relation,"targetDatabaseId")?;
    let mut targets = config["itemRelationsByKey"][item_id][relation_id].as_array().cloned().unwrap_or_default();
    if operation.ends_with(".toggle") {
        let target = required(payload,"targetItemId")?;
        if targets.iter().any(|id|id.as_str()==Some(target)) { targets.retain(|id|id.as_str()!=Some(target)); }
        else {
            if !boolean(&relation,"allowMultiple",true) { targets.clear(); }
            targets.push(json!(target));
        }
    } else {
        targets=payload.get("targetIds").and_then(Value::as_array).cloned()
            .ok_or_else(||Error::Message("targetIds must be an array".into()))?;
    }
    for target in &targets{
        super::wire::uuid(target.as_str().ok_or_else(||Error::Message("Relation target must be a UUID string".into()))?,"relation target")?;
    }
    let mut seen = HashSet::new();
    targets.retain(|id|id.as_str().is_some_and(|id|seen.insert(id.to_owned())));
    if !boolean(&relation,"allowMultiple",true) { targets.truncate(1); }
    for target in &targets {
        let target_id = target.as_str().ok_or_else(||Error::Message("Relation target must be an id".into()))?;
        if string(&store::item(conn,target_id)?,"databaseId")!=Some(target_database) {
            return Err(Error::Message("Relation target belongs to another database".into()));
        }
    }
    config["itemRelationsByKey"][item_id][relation_id] = Value::Array(targets);
    store::save_config(conn,database_id,&config)
}

fn sync_timeline_due(conn: &Connection, item: &mut Value) -> Result<()> {
    let database_id = required(item,"databaseId")?.to_owned();
    let id = required(item,"id")?.to_owned();
    let mut config = store::config(conn,&database_id)?;
    let span = &config["timelineSpansByKey"][&id];
    let (Some(start), Some(end)) = (span["startDate"].as_f64(), span["endDate"].as_f64()) else {
        return Ok(());
    };
    if let Some(due) = item["dueDate"].as_f64() {
        let day = crate::formula::start_of_day(due)
            .ok_or_else(|| Error::Message("dueDate is outside the supported calendar".into()))?;
        if day == end { return Ok(()); }
        // A one-day event moves as a unit. A deadline edit keeps an earlier start.
        let next_start = if start == end { day } else { start.min(day) };
        config["timelineSpansByKey"][&id] = json!({"startDate":next_start,"endDate":day});
        for (key,previous,next) in [("timelineStartPropertyId",start,next_start),("timelineEndPropertyId",end,day)] {
            if let Some(property) = string(&config,key) {
                let date = &item["propertyValues"][property]["date"]["_0"];
                if date.as_f64() == Some(previous) {
                    item["propertyValues"][property]["date"]["_0"] = json!(next);
                }
            }
        }
    } else if let Some(spans) = config["timelineSpansByKey"].as_object_mut() {
        // The Remove Due Date action must not erase independently editable date properties.
        spans.remove(&id);
    }
    store::save_config(conn,&database_id,&config)?;
    Ok(())
}

fn sync_timeline_date_properties(item: &mut Value, config: &Value, start: f64, end: f64) {
    for (key, date) in [("timelineStartPropertyId", start), ("timelineEndPropertyId", end)] {
        if let Some(property) = string(config, key) {
            item["propertyValues"][property] = json!({"date": {"_0": date}});
        }
    }
}

fn timeline(conn: &Connection, payload: &Value) -> Result<Value> {
    let mut item = store::item(conn,required(payload,"itemId")?)?;
    let database_id = required(&item,"databaseId")?.to_owned();
    let mut config = store::config(conn,&database_id)?;
    let start = payload.get("startDate").and_then(Value::as_f64).filter(|v|v.is_finite())
        .ok_or_else(||Error::Message("Missing finite startDate".into()))?;
    let start=crate::formula::start_of_day(start).ok_or_else(||Error::Message("startDate is outside the supported calendar".into()))?;
    let end = payload.get("endDate").and_then(Value::as_f64).filter(|v|v.is_finite()).unwrap_or(start).max(start);
    let end=crate::formula::start_of_day(end).ok_or_else(||Error::Message("endDate is outside the supported calendar".into()))?.max(start);
    let id = required(&item,"id")?.to_owned();
    config["timelineSpansByKey"][&id] = json!({"startDate":start,"endDate":end});
    // Spans use local midnight. Timed deadlines keep their wall clock across offset changes.
    let due = match item["dueDate"].as_f64().filter(|_| boolean(&item,"hasTime",false)) {
        Some(previous) => {
            let moved = crate::formula::local_datetime(end).zip(crate::formula::local_datetime(previous))
                .and_then(|(day,old)| day.date_naive().and_time(old.time()).and_local_timezone(chrono::Local).earliest())
                .ok_or_else(||Error::Message("Deadline time does not exist on the selected date".into()))?;
            moved.timestamp() as f64 + moved.timestamp_subsec_nanos() as f64 / 1_000_000_000.0
        }
        None => end,
    };
    item["dueDate"] = json!(due);
    sync_timeline_date_properties(&mut item, &config, start, end);
    store::save_config(conn,&database_id,&config)?;
    store::save_item(conn,&item)
}

fn dependency(conn: &Connection, operation: &str, payload: &Value) -> Result<Value> {
    let database_id = database_id(payload)?;
    let mut config = store::config(conn,database_id)?;
    let mut edges = array(&config,"dependencies");
    if operation.ends_with(".delete") {
        let id = required(payload,"dependencyId")?;
        let count = edges.len();
        edges.retain(|edge|string(edge,"id")!=Some(id));
        if edges.len()==count { return Err(Error::Message(format!("Dependency not found: {id}"))); }
    } else {
        let from = required(payload,"fromItemId")?;
        let to = required(payload,"toItemId")?;
        if from==to || edges.iter().any(|e|string(e,"fromItemId")==Some(from)&&string(e,"toItemId")==Some(to)) {
            return Err(Error::Message("Dependency must be unique and connect different items".into()));
        }
        for id in [from,to] {
            if string(&store::item(conn,id)?,"databaseId")!=Some(database_id) {
                return Err(Error::Message("Dependency item belongs to another database".into()));
            }
        }
        let mut stack = vec![to.to_owned()];
        let mut seen = HashSet::new();
        while let Some(id) = stack.pop() {
            if id==from { return Err(Error::Message("Cannot create circular task dependency".into())); }
            if seen.insert(id.clone()) {
                stack.extend(edges.iter().filter(|e|string(e,"fromItemId")==Some(id.as_str()))
                    .filter_map(|e|string(e,"toItemId").map(str::to_owned)));
            }
        }
        edges.push(json!({"id":crate::util::new_id(),"fromItemId":from,"toItemId":to,"label":payload.get("label")}));
    }
    config["dependencies"] = Value::Array(edges);
    store::save_config(conn,database_id,&config)
}

fn apply_template(conn: &Connection, payload: &Value) -> Result<Value> {
    let database_id = database_id(payload)?;
    let config = store::config(conn,database_id)?;
    let template_id = string(payload,"templateId").or_else(||string(&config,"defaultTemplateId"))
        .ok_or_else(||Error::Message("Missing templateId".into()))?;
    let template = array(&config,"templates").into_iter().find(|t|string(t,"id")==Some(template_id))
        .ok_or_else(||Error::Message(format!("Row template not found: {template_id}")))?;
    let database = store::database(conn, database_id)?;
    let schema_by_prop = property_schema_map(&database);
    let mut property_values = template.get("defaultPropertyValuesByKey")
        .and_then(Value::as_object)
        .cloned()
        .unwrap_or_default();
    if let Some(overrides) = payload.get("propertyValues").and_then(Value::as_object) {
        for (key, value) in overrides {
            if value.is_null() {
                property_values.retain(|existing, _| !existing.eq_ignore_ascii_case(key));
            } else {
                property_values.insert(key.clone(), value.clone());
            }
        }
    }
    sanitize_property_values(&mut property_values, &schema_by_prop);
    let title = string(payload, "title")
        .filter(|s| !s.trim().is_empty())
        .or_else(|| string(&template, "defaultTitle"))
        .unwrap_or("");
    let mut item = json!({
        "databaseId":database_id,"title":title,
        "notes":string(payload,"notes").or_else(||string(&template,"defaultNotes")).unwrap_or(""),
        "priority":payload.get("priority").or_else(||template.get("defaultPriority")).cloned().unwrap_or(json!(0)),
        "isFlagged":payload.get("isFlagged").and_then(Value::as_bool).unwrap_or_else(||boolean(&template,"defaultIsFlagged",false)),
        "tags":payload.get("tags").and_then(Value::as_array).cloned().unwrap_or_else(||array(&template,"defaultTags")),
        "propertyValues":Value::Object(property_values),
        "subtasks":array(&template,"defaultSubtasks").iter().enumerate().map(|(index,title)|json!({
            "id":crate::util::new_id(),"title":title,"sortOrder":index,"isCompleted":false
        })).collect::<Vec<_>>()
    });
    let columns = store::sorted_columns(&database);
    let requested_col = string(payload, "columnId").or_else(|| string(&template, "defaultColumnId"));
    let resolved_column = requested_col
        .and_then(|col_id| columns.iter().find(|c| string(c, "id") == Some(col_id)).cloned());
    let explicit_completed = payload.get("isCompleted").and_then(Value::as_bool);
    if let Some(ref column) = resolved_column {
        item["columnId"] = column["id"].clone();
        if explicit_completed.unwrap_or_else(|| boolean(column, "isCompletedStage", false)) {
            item["isCompleted"] = json!(true);
        }
    } else if explicit_completed.unwrap_or_else(|| store::default_column(&database, false).is_ok_and(|c| boolean(&c, "isCompletedStage", false))) {
        item["isCompleted"] = json!(true);
    }
    let mut explicit_span: Option<(f64, f64)> = None;
    let duration_days = template.get("defaultDurationDays").and_then(Value::as_i64);
    let due_override = payload.get("dueDate");
    if due_override == Some(&Value::Null) {
        item["dueDate"] = Value::Null;
        item["hasTime"] = json!(false);
    } else if let Some(override_due) = due_override.and_then(Value::as_f64).filter(|v| v.is_finite()) {
        item["dueDate"] = json!(override_due);
        if let Some(has_time) = payload.get("hasTime").and_then(Value::as_bool) {
            item["hasTime"] = json!(has_time);
        }
        if let Some(duration) = duration_days {
            use chrono::{Duration, Local, TimeZone};
            if let Some(end_day) = crate::formula::local_datetime(override_due).map(|dt| dt.date_naive()) {
                let end_mid = end_day.and_hms_opt(0, 0, 0).and_then(|d| Local.from_local_datetime(&d).earliest()).map(|dt| dt.timestamp() as f64).unwrap_or(override_due);
                let start_mid = Duration::try_days(duration.max(1) - 1)
                    .and_then(|delta| end_day.checked_sub_signed(delta))
                    .and_then(|d| d.and_hms_opt(0, 0, 0))
                    .and_then(|d| Local.from_local_datetime(&d).earliest())
                    .map(|dt| dt.timestamp() as f64)
                    .unwrap_or(end_mid);
                explicit_span = Some((start_mid, end_mid));
            }
        }
    } else if let Some(days) = template.get("dueDateOffsetDays").and_then(Value::as_i64) {
        use chrono::{Duration, Local, TimeZone};
        let today = Local::now().date_naive();
        let date = Duration::try_days(days).and_then(|delta| today.checked_add_signed(delta)).ok_or_else(||Error::Message("Date offset out of range".into()))?;
        let midnight = date.and_hms_opt(0,0,0).and_then(|d|Local.from_local_datetime(&d).earliest())
            .ok_or_else(||Error::Message("Date cannot be represented".into()))?;
        let due = midnight.timestamp() as f64;
        item["dueDate"]=json!(due);
        if let Some(duration)=duration_days {
            let start_mid = Duration::try_days(duration.max(1) - 1)
                .and_then(|delta| date.checked_sub_signed(delta))
                .and_then(|d| d.and_hms_opt(0, 0, 0))
                .and_then(|d| Local.from_local_datetime(&d).earliest())
                .map(|dt| dt.timestamp() as f64)
                .unwrap_or(due);
            explicit_span = Some((start_mid, due));
        }
    } else if let Some(duration) = duration_days {
        use chrono::{Duration, Local, TimeZone};
        let today = Local::now().date_naive();
        let start_mid = today.and_hms_opt(0, 0, 0).and_then(|d| Local.from_local_datetime(&d).earliest())
            .ok_or_else(|| Error::Message("Date cannot be represented".into()))?
            .timestamp() as f64;
        let end_date = Duration::try_days(duration.max(1) - 1).and_then(|delta| today.checked_add_signed(delta))
            .ok_or_else(|| Error::Message("Date offset out of range".into()))?;
        let end_mid = end_date.and_hms_opt(0, 0, 0).and_then(|d| Local.from_local_datetime(&d).earliest())
            .ok_or_else(|| Error::Message("Date cannot be represented".into()))?
            .timestamp() as f64;
        item["dueDate"] = json!(end_mid);
        explicit_span = Some((start_mid, end_mid));
    }
    if let Some((start_mid, end_mid)) = explicit_span {
        sync_timeline_date_properties(&mut item, &config, start_mid, end_mid);
    }
    let saved = store::save_item(conn,&item)?;
    if let Some((start_mid, end_mid)) = explicit_span {
        let mut config=config;
        config["timelineSpansByKey"][required(&saved,"id")?]=json!({"startDate": start_mid, "endDate": end_mid});
        store::save_config(conn,database_id,&config)?;
    }
    Ok(saved)
}
