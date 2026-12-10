//! Swift Codable projections and command-specific workspace presentation.
use chrono::{DateTime, SecondsFormat, Utc};
use serde_json::{json, Map, Value};
use crate::output::Output;

pub(super) fn string<'a>(value: &'a Value, key: &str) -> &'a str {
    value.get(key).and_then(Value::as_str).unwrap_or("")
}

pub(super) fn select(value: &Value, fields: &[&str]) -> Value {
    Value::Object(fields.iter().filter_map(|key| {
        value.get(*key).filter(|value| !value.is_null()).map(|value| ((*key).to_owned(), value.clone()))
    }).collect())
}

pub(super) fn page_title(page: &Value) -> &str {
    let title = string(page, "title").trim();
    if title.is_empty() { "Untitled" } else { title }
}

pub(super) fn page(value: &Value) -> Value {
    select(value, &["id","parentPageId","folderId","linkedNoteId","title","icon","coverStyle",
        "isFavorite","isTemplate","isFullWidth","isDeleted","blocks","properties","sortOrder","createdAt","updatedAt"])
}

pub(super) fn database(value: &Value) -> Value {
    let mut output = select(value, &["id","title","icon","colorHex","folderId","columns","properties",
        "views","defaultViewType","createdAt","updatedAt"]);
    if output.get("defaultViewType").is_none() {
        output["defaultViewType"] = value.get("defaultView").cloned().unwrap_or_else(|| json!("board"));
    }
    if let Some(columns) = output["columns"].as_array_mut() {
        for column in columns {
            *column = select(column, &["id","name","colorHex","sortOrder","wipLimit","isCompletedStage","isDefaultNewItemStage"]);
        }
    }
    if let Some(views) = output["views"].as_array_mut() {
        for view in views {
            *view = select(view, &["id","name","type","filterPropertyId","filterValue","sortKey","sortAscending","showCompleted"]);
        }
    }
    output
}

pub(super) fn item(value: &Value) -> Value {
    let mut output = select(value, &["id","databaseId","title","notes","columnId","sortOrder","isCompleted",
        "completedAt","dueDate","hasTime","priority","isFlagged","tags","coverColorHex","subtasks",
        "propertyValues","linkedNoteId","linkedChecklistItemId","createdAt","updatedAt"]);
    if let Some(values) = output["propertyValues"].as_object() {
        let entries: Vec<Value> = values.iter().flat_map(|(id, value)| [json!(id), property_value(value)]).collect();
        output["propertyValues"] = Value::Array(entries);
    } else if let Some(entries) = output["propertyValues"].as_array_mut() {
        for pair in entries.as_chunks_mut::<2>().0 {
            pair[1] = property_value(&pair[1]);
        }
    }
    output
}

fn property_value(value: &Value) -> Value {
    let mut value = value.clone();
    for kind in ["select", "date"] {
        if let Some(payload) = value.get_mut(kind).and_then(Value::as_object_mut) {
            if payload.get("_0").is_some_and(Value::is_null) { payload.remove("_0"); }
        }
    }
    value
}

pub(super) fn entity(value: &Value) -> Value {
    if value.get("blocks").is_some() { page(value) }
    else if value.get("columns").is_some() { database(value) }
    else if value.get("databaseId").is_some() { item(value) }
    else if value.get("document").is_some() { crate::output::note(value.clone()) }
    else { value.clone() }
}

pub(super) fn summary(value: Value) -> Output {
    let title = if value.get("blocks").is_some() { page_title(&value) } else { string(&value, "title") };
    let text = format!("{}\t{title}", string(&value, "id"));
    Output::raw(entity(&value), text)
}

pub(super) fn database_row(database: &Value) -> String {
    let mut columns: Vec<_> = database["columns"].as_array().into_iter().flatten().collect();
    columns.sort_by_key(|column| column["sortOrder"].as_i64().unwrap_or(0));
    let columns = columns.iter().map(|column| string(column, "name")).collect::<Vec<_>>().join(", ");
    let properties = database["properties"].as_array().into_iter().flatten()
        .map(|property| format!("{}:{}", string(property,"name"), string(property,"type"))).collect::<Vec<_>>();
    let properties = if properties.is_empty() { String::new() } else { format!("\tproperties:[{}]", properties.join(", ")) };
    let view = database["defaultViewType"].as_str().or_else(|| database["defaultView"].as_str()).unwrap_or("board");
    format!("{}\t{}\tview:{view}\tcols:[{columns}]{properties}", string(database,"id"), string(database,"title"))
}

pub(super) fn column_name<'a>(database: &'a Value, id: &'a str) -> &'a str {
    database["columns"].as_array().into_iter().flatten()
        .find(|column| string(column,"id").eq_ignore_ascii_case(id))
        .map(|column| string(column,"name")).unwrap_or(id)
}

fn date(value: &Value) -> Option<DateTime<Utc>> {
    if let Some(seconds) = value.as_f64().filter(|seconds| seconds.is_finite()) {
        DateTime::from_timestamp(seconds.floor() as i64, 0)
    } else {
        value.as_str().and_then(|raw| DateTime::parse_from_rfc3339(raw).ok()).map(|date| date.with_timezone(&Utc))
    }
}

fn iso_date(value: &Value) -> String {
    date(value).map(|date| date.to_rfc3339_opts(SecondsFormat::Secs, true)).unwrap_or_default()
}

fn property<'a>(values: &'a Value, id: &str) -> Option<&'a Value> {
    if let Some(values) = values.as_object() {
        values.iter().find(|(key,_)| key.eq_ignore_ascii_case(id)).map(|(_,value)| value)
    } else {
        values.as_array()?.as_chunks::<2>().0.iter().find(|pair| pair[0].as_str().is_some_and(|key| key.eq_ignore_ascii_case(id))).map(|pair| &pair[1])
    }
}

fn property_text(value: &Value, schema: &Value) -> String {
    let (kind, value) = ["text","number","select","multiSelect","date","checkbox","url"].into_iter()
        .find_map(|kind| value.get(kind).map(|payload| (kind, payload.get("_0").unwrap_or(&Value::Null))))
        .unwrap_or((string(schema,"type"), value));
    let choice = |id: &Value| -> String {
        let id = id.as_str().unwrap_or("");
        schema["options"].as_array().into_iter().flatten()
            .find(|option| string(option,"id").eq_ignore_ascii_case(id))
            .map(|option| string(option,"label")).unwrap_or(id).to_owned()
    };
    match kind {
        "text"|"url" => value.as_str().unwrap_or("").to_owned(),
        "number" => value.as_f64().map(|number| if number.fract()==0.0 { format!("{number:.0}") } else { number.to_string() }).unwrap_or_default(),
        "checkbox" => if value.as_bool()==Some(true) { "Yes" } else { "No" }.to_owned(),
        "select" => choice(value),
        "multiSelect" => value.as_array().into_iter().flatten().map(choice).collect::<Vec<_>>().join(", "),
        "date" => iso_date(value),
        _ => String::new(),
    }
}

pub(super) fn item_row(item: &Value, database: &Value) -> String {
    let priority = match item["priority"].as_i64().unwrap_or(0) { 1=>"Low",2=>"Medium",3=>"High",_=>"None" };
    let mut row = format!("{}\t[{}] {}\tcol:{}\tpriority:{priority}", string(item,"id"),
        if item["isCompleted"].as_bool()==Some(true) {"x"} else {" "}, string(item,"title"),
        column_name(database,string(item,"columnId")));
    if let Some(due) = item.get("dueDate").filter(|value| !value.is_null()) {
        let rendered = if item["hasTime"].as_bool() == Some(true) {
            iso_date(due)
        } else {
            date(due).map(super::numeric_date::format).unwrap_or_default()
        };
        row.push_str(&format!("\tdue:{rendered}"));
    }
    for schema in database["properties"].as_array().into_iter().flatten() {
        if let Some(value) = property(&item["propertyValues"], string(schema,"id")) {
            row.push_str(&format!("\t{}:{}", string(schema,"name"), property_text(value,schema)));
        }
    }
    row
}

pub(super) fn groups(value: &Value) -> Value {
    Value::Array(value.as_array().into_iter().flatten().map(|group| {
        let mut projected = select(group, &["key","title","isCollapsed"]);
        projected["items"] = Value::Array(group["items"].as_array().into_iter().flatten().map(item).collect());
        projected
    }).collect())
}

pub(super) fn groups_text(groups: &Value) -> String {
    groups.as_array().into_iter().flatten().map(|group| {
        let rows = group["items"].as_array().into_iter().flatten().map(|item| format!("{}\t{}",string(item,"id"),string(item,"title")))
            .collect::<Vec<_>>().join("\n");
        if rows.is_empty() { string(group,"title").to_owned() } else { format!("{}\n{rows}",string(group,"title")) }
    }).collect::<Vec<_>>().join("\n")
}

pub(super) fn template_summaries(value: &Value) -> Value {
    Value::Array(value.as_array().into_iter().flatten().map(|item| {
        let mut summary = select(item,&["id","title","kind"]);
        if item.get("blocks").is_some() {
            summary["title"] = json!(page_title(item));
            summary["kind"] = json!("saved-page");
        }
        summary
    }).collect())
}

pub(super) fn object(value: &Value) -> Map<String, Value> {
    value.as_object().cloned().unwrap_or_default()
}

pub(super) fn saved_view(value: &Value) -> Value {
    select(value, &["id","name","viewType","filterGroup","sortRules","groupBy","columnSummaries",
        "timelineScale","showCompleted","hiddenPropertyKeys","columnWidths"])
}
