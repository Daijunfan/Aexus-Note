//! Immutable history snapshots and explicit, inspectable document/text comparisons.
use crate::util::{new_id, now, optional_str, required_str};
use crate::{Error, Result};
use base64::engine::general_purpose::STANDARD;
use base64::Engine;
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::{json, Value};

pub fn execute(conn: &Connection, op: &str, p: &Value) -> Result<Value> {
    match op {
        "note.history" => list(conn, note_id(p)?),
        "note.history.get" => version(conn, version_id(p)?),
        "note.history.snapshot" => snapshot(conn,note_id(p)?,optional_str(p,"reason").unwrap_or("Manual Snapshot")),
        "note.history.restore" => restore(conn,p),
        "note.history.diff" => diff(conn,p),
        _ => Err(Error::Message(format!("Unknown history operation: {op}"))),
    }
}

fn note_id(p: &Value) -> Result<&str> {
    optional_str(p,"id").or_else(|| optional_str(p,"noteId")).ok_or_else(|| Error::Message("Missing note id.".into()))
}

fn version_id(p: &Value) -> Result<&str> {
    optional_str(p,"versionId").or_else(|| optional_str(p,"fromVersionId")).or_else(|| optional_str(p,"from"))
        .ok_or_else(|| Error::Message("Missing versionId.".into()))
}

fn list(conn: &Connection, id: &str) -> Result<Value> {
    let note = crate::notes::summary(conn,id)?;
    if note["isLocked"].as_bool()==Some(true) { return Ok(json!([])); }
    let ids = {
        let mut statement = conn.prepare("SELECT id FROM note_versions WHERE note_id=? ORDER BY created_at DESC,id")?;
        let rows = statement.query_map([id],|row| row.get::<_,String>(0))?;
        rows.collect::<rusqlite::Result<Vec<_>>>()?
    };
    let versions = ids.iter().map(|id| version(conn,id)).collect::<Result<Vec<_>>>()?;
    Ok(Value::Array(versions))
}

fn version(conn: &Connection, id: &str) -> Result<Value> {
    let row = conn.query_row(
        "SELECT id,note_id,title,document_json,plain_text,reason,created_at FROM note_versions WHERE id=?",
        [id], |row| Ok((
            row.get::<_,String>(0)?,row.get::<_,String>(1)?,row.get::<_,String>(2)?,
            crate::notes::blob_column(row,3)?.unwrap_or_default(),row.get::<_,String>(4)?,
            row.get::<_,String>(5)?,row.get::<_,f64>(6)?
        )),
    ).optional()?.ok_or_else(|| Error::Message(format!("Note version not found: {id}")))?;
    let note = crate::notes::summary(conn,&row.1)?;
    if note["isLocked"].as_bool()==Some(true) { return Err(Error::Message("Version history is unavailable while the note is locked.".into())); }
    let document: Value = serde_json::from_slice(&row.3)?;
    crate::document::validate(&document)?;
    Ok(json!({"id":row.0,"noteId":row.1,"title":row.2,"document":document,
        "documentJSON":STANDARD.encode(&row.3),"plainText":row.4,"reason":row.5,"createdAt":row.6}))
}

fn snapshot(conn: &Connection, id: &str, reason: &str) -> Result<Value> {
    let note = crate::notes::load(conn,id)?;
    if note["isLocked"].as_bool()==Some(true) {
        return Err(Error::Message("Unlock the note before saving version history.".into()));
    }
    let version_id = new_id();
    conn.execute(
        "INSERT INTO note_versions(id,note_id,title,document_json,plain_text,reason,created_at) VALUES(?,?,?,?,?,?,?)",
        params![version_id,id,note["title"].as_str().unwrap_or(""),serde_json::to_vec(&note["document"])?,
            note["plainText"].as_str().unwrap_or(""),reason,now()],
    )?;
    version(conn,&version_id)
}

fn restore(conn: &Connection, p: &Value) -> Result<Value> {
    let old = version(conn,version_id(p)?)?;
    let id = required_str(&old,"noteId")?;
    if let Ok(requested) = note_id(p) {
        if requested != id { return Err(Error::Message("The version does not belong to this note.".into())); }
    }
    snapshot(conn,id,"Before Restore")?;
    crate::notes::write_content(conn,id,&old["document"],true)?;
    crate::notes::get(conn,id)
}

fn diff(conn: &Connection, p: &Value) -> Result<Value> {
    let before = version(conn,version_id(p)?)?;
    let id = required_str(&before,"noteId")?;
    if let Ok(requested) = note_id(p) {
        if requested!=id { return Err(Error::Message("The version does not belong to this note.".into())); }
    }
    let after = if let Some(other) = optional_str(p,"otherVersionId").or_else(|| optional_str(p,"toVersionId")).or_else(|| optional_str(p,"to")) {
        let other = version(conn,other)?;
        if other["noteId"].as_str()!=Some(id) { return Err(Error::Message("Both versions must belong to the same note.".into())); }
        other
    } else {
        let note = crate::notes::load(conn,id)?;
        if note["isLocked"].as_bool()==Some(true) { return Err(Error::Message("Unlock the note before comparing history.".into())); }
        json!({"id":null,"noteId":id,"title":note["title"],"plainText":note["plainText"],"document":note["document"],"createdAt":note["updatedAt"]})
    };
    let old = before["plainText"].as_str().unwrap_or("");
    let new = after["plainText"].as_str().unwrap_or("");
    let (lines, added, removed, coarse) = line_diff(old,new);
    Ok(json!({
        "noteId":id,"versionId":before["id"],"otherVersionId":after["id"],
        "from":before,"to":after,"beforeText":old,"afterText":new,
        "documentChanged":before["document"]!=after["document"],
        "titleChanged":before["title"]!=after["title"],
        "added":added,"removed":removed,"coarse":coarse,"lines":lines,"changes":lines
    }))
}

fn line_diff(before: &str, after: &str) -> (Vec<Value>,usize,usize,bool) {
    let left: Vec<_> = before.split('\n').collect();
    let right: Vec<_> = after.split('\n').collect();
    let coarse = left.len().saturating_mul(right.len())>2_000_000;
    let mut matches = Vec::new();
    if coarse {
        let prefix = left.iter().zip(&right).take_while(|(a,b)| a==b).count();
        matches.extend((0..prefix).map(|i| (i,i)));
        let tail = left[prefix..].iter().rev().zip(right[prefix..].iter().rev()).take_while(|(a,b)| a==b).count();
        matches.extend((0..tail).rev().map(|i| (left.len()-1-i,right.len()-1-i)));
    } else {
        lcs(&left,&right,0,0,&mut matches);
    }
    let mut output = Vec::new();
    let (mut a, mut b, mut added, mut removed) = (0,0,0,0);
    for (old,new) in matches.into_iter().chain(std::iter::once((left.len(),right.len()))) {
        while a<old {
            output.push(json!({"kind":"delete","text":left[a],"oldLine":a+1,"newLine":null}));
            a+=1; removed+=1;
        }
        while b<new {
            output.push(json!({"kind":"insert","text":right[b],"oldLine":null,"newLine":b+1}));
            b+=1; added+=1;
        }
        if a<left.len() && b<right.len() {
            output.push(json!({"kind":"equal","text":left[a],"oldLine":a+1,"newLine":b+1}));
            a+=1; b+=1;
        }
    }
    (output,added,removed,coarse)
}

fn lcs(left: &[&str], right: &[&str], left_offset: usize, right_offset: usize, matches: &mut Vec<(usize,usize)>) {
    if left.is_empty() || right.is_empty() { return; }
    if left.len()==1 {
        if let Some(index) = right.iter().position(|line| *line==left[0]) {
            matches.push((left_offset,right_offset+index));
        }
        return;
    }
    let half = left.len()/2;
    let forward = lcs_lengths(left[..half].iter().copied(),right.iter().copied());
    let backward = lcs_lengths(left[half..].iter().rev().copied(),right.iter().rev().copied());
    let split = (0..=right.len()).max_by_key(|index| forward[*index]+backward[right.len()-*index]).unwrap_or(0);
    lcs(&left[..half],&right[..split],left_offset,right_offset,matches);
    lcs(&left[half..],&right[split..],left_offset+half,right_offset+split,matches);
}

fn lcs_lengths<'a>(left: impl Iterator<Item=&'a str>, right: impl Iterator<Item=&'a str>) -> Vec<usize> {
    let right: Vec<_> = right.collect();
    let mut row = vec![0;right.len()+1];
    for text in left {
        let mut diagonal = 0;
        for (index,other) in right.iter().enumerate() {
            let old = row[index+1];
            row[index+1] = if text==*other {diagonal+1} else {row[index+1].max(row[index])};
            diagonal = old;
        }
    }
    row
}
