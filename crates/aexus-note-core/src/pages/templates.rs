use super::{blocks, bridge, create, get, list, save};
use crate::workspace::{array, boolean, merge, required, string};
use crate::{Error, Result};
use rusqlite::Connection;
use serde_json::{json, Value};

pub(super) fn catalog(conn: &Connection, payload: &Value) -> Result<Value> {
    let english = crate::localization::is_english(conn, payload)?;
    let mut result = crate::showcase::localized_blueprints(english);
    for page in list(conn, &json!({"includeTemplates":true,"templatesOnly":true}))? {
        let mut entry = page.clone();
        entry["templateKind"] = json!("savedPage");
        entry["previewBlocks"] = get(conn, required(&page, "id")?)?["blocks"].clone();
        entry["defaultProperties"] = page["properties"].clone();
        entry["coverPreset"] = page["coverStyle"].clone();
        entry["createsStandaloneDatabase"] = json!(false);
        entry["embedsInlineDatabase"] = json!(false);
        result.push(entry);
    }
    Ok(Value::Array(result))
}

pub(super) fn apply(conn: &Connection, payload: &Value) -> Result<Value> {
    let template_id = string(payload, "templateId").or_else(|| string(payload, "id"))
        .ok_or_else(|| Error::Message("Missing templateId".into()))?;
    let english = crate::localization::is_english(conn, payload)?;
    let blueprint = if uuid::Uuid::parse_str(template_id).is_ok() {
        let page = get(conn, template_id)?;
        if boolean(&page, "isDeleted", false) || !boolean(&page, "isTemplate", false) {
            return Err(Error::Message("Saved template is unavailable".into()));
        }
        json!({"title":page["title"],"icon":page["icon"],"coverPreset":page["coverStyle"],
            "isFullWidth":page["isFullWidth"],"previewBlocks":page["blocks"],"defaultProperties":page["properties"],
            "createsStandaloneDatabase":false,"embedsInlineDatabase":false})
    } else {
        crate::showcase::localized_blueprint(template_id, english)?
    };
    let title = string(payload, "title").or_else(|| string(payload, "titleOverride"))
        .or_else(|| string(&blueprint, "title")).unwrap_or("Untitled");
    if boolean(&blueprint, "createsStandaloneDatabase", false) && string(payload, "targetPageId").is_none() {
        return crate::workspace::blueprint::create(conn, &json!({
            "title":title,"icon":blueprint["icon"],"colorHex":blueprint["tintHex"],"folderId":payload.get("folderId"),
            "language":payload.get("language"),"systemLocale":payload.get("systemLocale")
        }));
    }
    let block_list = array(&blueprint, "previewBlocks").into_iter().map(|mut block| {
        blocks::fresh_ids(&mut block); block
    }).collect::<Vec<_>>();
    let patch = json!({
        "title":title,"icon":blueprint["icon"],"coverStyle":blueprint["coverPreset"],
        "isFullWidth":boolean(&blueprint,"isFullWidth",false),"blocks":block_list
    });
    let mut page = if let Some(target_id) = string(payload, "targetPageId") {
        let mut current = active(conn, target_id)?;
        current["properties"] = merge(current["properties"].clone(), &blueprint["defaultProperties"]);
        save(conn, &merge(current, &patch))?
    } else {
        let mut draft = patch;
        draft["properties"] = blueprint["defaultProperties"].clone();
        if let Some(properties) = draft["properties"].as_object_mut() { properties.remove("_syncedSource"); }
        for key in ["parentPageId", "parentNoteId", "parent", "folderId"] {
            if let Some(value) = payload.get(key) { draft[key] = value.clone(); }
        }
        create(conn, &draft)?
    };
    if boolean(&blueprint, "embedsInlineDatabase", false) {
        let suffix = if english {
            if string(payload, "targetPageId").is_some() { "Task Board" } else { "Sprint Board" }
        } else if string(payload, "targetPageId").is_some() {
            "任务看板"
        } else {
            "冲刺看板"
        };
        let database = crate::workspace::blueprint::create(conn, &json!({
            "title":format!("{title} · {suffix}"),"icon":"rectangle.split.3x1",
            "colorHex":blueprint["tintHex"],"parentPageId":page["id"],
            "language":payload.get("language"),"systemLocale":payload.get("systemLocale")
        }))?;
        let mut inline = blocks::paragraph(required(&database, "title")?);
        inline["type"] = json!("inlineDatabase");
        inline["inlineDatabaseId"] = database["id"].clone();
        let mut list = array(&page, "blocks"); list.push(inline); page["blocks"] = json!(list);
        page = save(conn, &page)?;
        bridge::link(conn, required(&page, "id")?, "workspaceDatabase", required(&database, "id")?, "reference")?;
    }
    if string(payload, "targetPageId").is_none() {
        if let Some(parent_id) = string(payload, "parentPageId") {
            let mut parent = active(conn, parent_id)?;
            let mut link = blocks::paragraph(string(&page, "displayTitle").unwrap_or(title));
            link["type"] = json!("subpageLink"); link["targetPageId"] = page["id"].clone();
            let mut list = array(&parent, "blocks"); list.push(link); parent["blocks"] = json!(list);
            save(conn, &parent)?;
        }
    }
    Ok(page)
}

fn active(conn: &Connection, id: &str) -> Result<Value> {
    let page = get(conn, id)?;
    if boolean(&page, "isDeleted", false) { return Err(Error::Message(format!("Block page not found: {id}"))); }
    Ok(page)
}
