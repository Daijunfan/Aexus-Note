//! Structured database used by the native workspace starter blueprints.
use super::{array, boolean, required, store, string};
use crate::{Error, Result};
use chrono::{Days, Local};
use rusqlite::Connection;
use serde_json::{json, Value};

pub(crate) fn create(conn: &Connection, payload: &Value) -> Result<Value> {
    let module_id = crate::util::new_id();
    let points_id = crate::util::new_id();
    let options = [("Core Engine", "#007AFF"), ("Native UI", "#AF52DE"), ("QA & Polish", "#34C759")]
        .into_iter().map(|(label, color)| json!({"id":crate::util::new_id(),"label":label,"colorHex":color})).collect::<Vec<_>>();
    let properties = json!([
        {"id":module_id,"name":"Module","type":"select","options":options,"isVisibleInCard":true,"isVisibleInTable":true},
        {"id":points_id,"name":"Points","type":"number","options":[],"isVisibleInCard":true,"isVisibleInTable":true},
        {"id":crate::util::new_id(),"name":"Spec Link","type":"url","options":[],"isVisibleInCard":false,"isVisibleInTable":true}
    ]);
    let title = string(payload, "title").unwrap_or("Untitled Database").trim();
    let database = store::save_database(conn, &json!({
        "title":if title.is_empty() {"Untitled Database"} else {title},
        "icon":string(payload,"icon").unwrap_or("tablecells"),
        "colorHex":string(payload,"colorHex").unwrap_or("#007AFF"),
        "parentPageId":payload.get("parentPageId"),"folderId":payload.get("folderId"),
        "properties":properties,"defaultView":"board"
    }))?;
    let database_id = required(&database, "id")?;
    let mut config = store::config(conn, database_id)?;
    config["activeViewType"] = json!("board");
    config["columnSummaries"] = json!({
        "builtin:title":"count","builtin:isCompleted":"checked_percent",
        format!("prop:{points_id}"):"sum"
    });
    config["formulas"] = json!([{
        "id":crate::util::new_id(),"name":"Weighted Score",
        "expression":"if(prop(\"Completed\"), prop(\"Points\") * 10, prop(\"Points\") * 5)",
        "format":{"number":{"decimals":0}},"isVisibleInTable":true,"isVisibleInCard":false
    }]);
    store::save_config(conn, database_id, &config)?;
    if boolean(payload, "seedSampleItems", true) {
        let columns = store::sorted_columns(&database);
        if columns.len() < 3 { return Err(Error::Message("Starter database requires three columns".into())); }
        let option_ids = array(&database["properties"][0], "options");
        let now = Local::now();
        let samples = [
            ("定义领域模型与 SQLite Schema 契约", "确保与既有数据 100% 无损兼容。", 2, true, -1, 3, false, vec!["architecture"], 5),
            ("打磨多视图联动与 120Hz 交互动效", "支持 Table / Board / Timeline / Calendar / Gallery / List 无缝切换。", 1, false, 2, 3, true, vec!["ux", "macos"], 8),
            ("补充端到端回归单测与导出校验", "覆盖复合过滤、公式求值与 Markdown 导出。", 0, false, 5, 2, false, vec!["testing"], 3),
        ];
        for (index, (title, notes, column, completed, offset, priority, flagged, tags, points)) in samples.into_iter().enumerate() {
            let due = if offset < 0 { now.checked_sub_days(Days::new((-offset) as u64)) }
                else { now.checked_add_days(Days::new(offset as u64)) }
                .ok_or_else(|| Error::Message("Starter due date is out of range".into()))?;
            store::save_item(conn, &json!({
                "databaseId":database_id,"title":title,"notes":notes,"columnId":columns[column]["id"],
                "sortOrder":index,"isCompleted":completed,
                "completedAt":if completed {Some(crate::util::now())} else {None},
                "dueDate":due.timestamp_millis() as f64/1000.0,"hasTime":false,
                "priority":priority,"isFlagged":flagged,"tags":tags,
                "propertyValues":{
                    module_id.clone():{"select":{"_0":option_ids[index]["id"]}},
                    points_id.clone():{"number":{"_0":points}}
                }
            }))?;
        }
    }
    store::database(conn, database_id)
}
