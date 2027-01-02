//! Retire exact attachment files only after their last persisted owner is removed.
use std::{collections::HashSet,path::PathBuf};
use rusqlite::Connection;
use serde_json::Value;
use crate::{asset_files,Error,Result};

fn identity(path:PathBuf)->PathBuf{path.canonicalize().unwrap_or(path)}

fn live_paths(conn: &Connection) -> Result<HashSet<PathBuf>> {
    let mut statement = conn.prepare(
        "SELECT relative_path FROM attachments
         UNION SELECT json_extract(j.value,'$.relativePath') FROM templates t,
             json_each(CAST(t.document_json AS TEXT),'$.attachments') j
         UNION SELECT json_extract(CAST(value AS TEXT),'$.relativePath') FROM metadata
             WHERE key GLOB 'detached_attachment:*'
         UNION SELECT cover_style FROM block_pages
             WHERE cover_style LIKE 'Attachments/Covers/%'",
    )?;
    let remaining = statement
        .query_map([], |row| row.get::<_, Option<String>>(0))?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    drop(statement);
    let mut live = HashSet::new();
    for relative in remaining.into_iter().flatten() {
        live.insert(identity(asset_files::resolved(conn, &relative)?));
    }
    Ok(live)
}

pub(crate) fn defer_if_unreferenced(conn: &Connection, relative: &str) -> Result<()> {
    let path = asset_files::resolved(conn, relative)?;
    let key = identity(path.clone());
    if !live_paths(conn)?.contains(&key) {
        asset_files::defer_delete(path)?;
    }
    Ok(())
}

pub(crate) fn defer_purged(conn:&Connection,value:&Value)->Result<()>{
    let ids=value["purgedNoteIds"].as_array();
    let paths=value["purgedAttachmentPaths"].as_array();
    if ids.is_some_and(|ids|!ids.is_empty())&&paths.is_none(){
        return Err(Error::Message("Permanent deletion did not provide its captured attachment paths".into()));
    }
    let Some(paths)=paths.filter(|paths|!paths.is_empty())else{return Ok(())};
    let live=live_paths(conn)?;
    let mut retired=HashSet::new();
    for value in paths{
        let relative=value.as_str().ok_or_else(||Error::Message("A captured attachment path must be text".into()))?;
        let path=asset_files::resolved(conn,relative)?;
        let key=identity(path.clone());
        if !live.contains(&key)&&retired.insert(key){asset_files::defer_delete(path)?;}
    }
    Ok(())
}
