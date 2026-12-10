//! Keep explicit exports outside the open store and its managed asset tree.
use std::{fs,path::{Path,PathBuf}};
use rusqlite::Connection;
use serde_json::Value;
use crate::{asset_files,util,Error,Result};

fn absolute(path:&Path)->Result<PathBuf>{
    let path=if path.is_absolute(){path.to_path_buf()}else{std::env::current_dir()?.join(path)};
    let mut ancestor=path.as_path();
    let mut suffix=Vec::new();
    loop{
        match fs::symlink_metadata(ancestor){
            Ok(_)=>{
                let mut resolved=ancestor.canonicalize()?;
                for part in suffix.into_iter().rev(){resolved.push(part);}
                return Ok(resolved);
            }
            Err(error) if error.kind()==std::io::ErrorKind::NotFound=>{
                let leaf=ancestor.file_name().ok_or_else(||Error::Message("Invalid export path".into()))?;
                suffix.push(leaf.to_os_string());
                ancestor=ancestor.parent().ok_or_else(||Error::Message("Invalid export path".into()))?;
            }
            Err(error)=>return Err(error.into()),
        }
    }
}

fn exists(path:&Path)->Result<bool>{
    match fs::symlink_metadata(path){
        Ok(_)=>Ok(true),
        Err(error) if error.kind()==std::io::ErrorKind::NotFound=>Ok(false),
        Err(error)=>Err(error.into()),
    }
}

pub(crate) fn validate(conn:&Connection,operation:&str,payload:&Value)->Result<()>{
    if !operation.ends_with(".export")&&operation!="note.exportAll"{return Ok(());}
    let Some(raw)=util::optional_str(payload,"path").or_else(||util::optional_str(payload,"directory"))else{return Ok(());};
    validate_destination(conn,&util::expanded_path(raw)?)
}

pub(crate) fn validate_destination(conn:&Connection,path:&Path)->Result<()>{
    let destination=absolute(path)?;
    if let Some(path)=conn.path().filter(|path|!path.is_empty()&&*path!=":memory:"){
        let database=absolute(Path::new(path))?;
        for suffix in ["","-wal","-shm","-journal"]{
            let mut name=database.as_os_str().to_os_string();name.push(suffix);
            let protected=absolute(Path::new(&name))?;
            if destination==protected||(exists(&destination)?&&exists(&protected)?
                &&crate::backups::same_database_file(&destination,&protected)?){
                return Err(Error::Message("Export destination is the open database or a SQLite sidecar".into()));
            }
        }
    }
    if conn.path().is_some_and(|path|!path.is_empty()&&path!=":memory:")
        ||std::env::var_os("AEXUS_ATTACHMENTS_DIR").is_some_and(|path|!path.is_empty()){
        let managed=absolute(&asset_files::root(conn)?)?;
        if destination.starts_with(&managed){
            return Err(Error::Message("Export destination must be outside the store's managed attachments".into()));
        }
    }
    Ok(())
}
