mod presentation;

use super::{action,call,id,payload};
use crate::args::Options;
use crate::error::{CliError,Result};
use crate::{input,output::Output,session::Session};
use serde_json::json;
use std::path::{Path,PathBuf};

pub fn run(command:&str,rest:&[String],session:&mut Session)->Result<Output>{
    match command{
        "status"=>{Options::parse(rest,&[],&[],&[])?.expect_count(0,0)?;session.request("status",json!({})).map(presentation::status)}
        "doctor"=>{
            let options=Options::parse(rest,&[],&[],&["prune-links"])?;
            session.request("doctor",json!({"pruneLinks":options.has("prune-links")})).map(presentation::doctor)
        }
        "search"=>search(rest,session),
        "backup"=>backup(rest,session),
        "gui"=>gui(rest,session),
        "database"=>{
            let (verb,tokens)=action(rest)?;
            if verb!="import"{return Err(CliError::usage("Use database import <path>."));}
            let options=Options::parse(tokens,&[],&[],&[])?;
            call(session,"database.import",json!({"path":input::resolve_path(options.required(0,"database path")?)}))
        }
        "topology"=>topology(rest,session),
        _=>Err(CliError::usage(format!("Unknown command '{command}'."))),
    }
}

fn search(rest:&[String],session:&mut Session)->Result<Output>{
    let options=Options::parse(rest,&["scope","folder","limit"],&[],&[])?;
    let query=options.required(0,"search query")?;
    if query.trim().is_empty(){return Err(CliError::usage("Search query cannot be empty."));}
    let scope=options.value("scope").unwrap_or("all").to_lowercase();
    if !matches!(scope.as_str(),"all"|"notes"|"attachments"|"workspace"|"mindmap"|"drawio"|"topology"){return Err(CliError::usage("Unknown search scope."));}
    let limit=options.value("limit").map(|value|value.parse::<usize>().map_err(|_|CliError::usage("--limit expects a nonnegative integer."))).transpose()?.unwrap_or(50);
    let folder=options.value("folder").map(|folder|crate::args::validate_uuid(folder,"folder")).transpose()?;
    let response=session.request("search",json!({"query":query,"folderId":folder,"limit":limit,"scope":scope}))?;
    presentation::search(response,query,&scope,limit,session)
}

fn backup(rest:&[String],session:&mut Session)->Result<Output>{
    let (verb,tokens)=action(rest)?;
    let options=Options::parse(tokens,&[],&[],&["yes","y","force"])?;
    let path=input::resolve_path(options.required(0,"backup path")?);
    match verb{
        "create"=>{
            let result=session.request("backup.create",json!({"path":path,"overwrite":true}))?;
            let bundle=result["path"].as_str().ok_or_else(||CliError::runtime("Backup creation returned no path."))?;
            Ok(Output::raw(json!({"bundlePath":bundle}),format!("Exported backup to {bundle}")))
        },
        "restore"=>{
            if !path.try_exists().map_err(|error|CliError::runtime(error.to_string()))?{
                return Err(CliError::not_found(format!("Backup path not found: {}",path.display())));
            }
            if !path.join("manifest.json").try_exists().map_err(|error|CliError::runtime(error.to_string()))?{
                return Err(CliError::usage(format!("Corrupt or invalid backup bundle (missing manifest.json) at {}",path.display())));
            }
            session.request("backup.restore",json!({"path":path}))?;
            Ok(Output::raw(json!({"restoredFrom":path}),format!("Restored backup from {}",path.display())))
        },
        "inspect"=>{
            if !path.join("manifest.json").try_exists().map_err(|error|CliError::runtime(error.to_string()))?{
                return Err(CliError::not_found(format!("Backup manifest.json not found at {}",path.display())));
            }
            let manifest=aexus_note_core::inspect_backup_manifest(&path)
                .map_err(|error|CliError::runtime(error.to_string()))?;
            let mut counts=json!({});
            for key in ["folders","notes","attachments","versions","blockPages","workspaceDatabases","workspaceItems","mindMapDocuments","drawioDiagrams","entityCrossLinks"]{
                counts[key]=manifest["counts"][key].clone();
            }
            Ok(presentation::backup(json!({"bundlePath":path,"schemaVersion":manifest["schemaVersion"],"exportedAt":manifest["exportedAt"],"counts":counts})))
        }
        _=>Err(CliError::usage(format!("Unknown backup action '{verb}'."))),
    }
}

fn topology(rest:&[String],session:&mut Session)->Result<Output>{
    let (verb,tokens)=action(rest)?;
    if verb=="dsl"{
        let (sub,rest)=action(tokens)?;
        let options=Options::parse(rest,&["out"],&[],&[])?;
        let path=options.required(0,"input path")?;
        let (operation,data)=match sub{
            "parse"=>("topology.dsl.parse",json!({"source":input::read_text(path)?})),
            "serialize"=>("topology.dsl.serialize",json!({"map":input::read_json(path)?})),
            _=>return Err(CliError::usage("Use topology dsl parse or serialize.")),
        };
        let result=session.request(operation,data)?;
        if sub=="serialize"{
            let code=result["code"].as_str().ok_or_else(||CliError::runtime("Topology serializer returned no code."))?;
            input::write_text(options.value("out"),code)?;
            return Ok(Output::raw(result.clone(),code));
        }
        return Ok(Output::data(result));
    }
    let options=Options::parse(tokens,&["title","folder","file"],&[],&[])?;
    let mut data=payload(&options,&[("title","title"),("folder","folderId")]);
    if !matches!(verb,"list"|"create"){data["id"]=json!(id(&options,"topology map")?);}
    if let Some(path)=options.value("file"){
        let map=input::read_json(path)?;
        for key in ["nodes","edges","title"]{if let Some(value)=map.get(key){data[key]=value.clone();}}
    }
    if !matches!(verb,"list"|"get"|"create"|"update"|"delete"){return Err(CliError::usage("Unknown topology action."));}
    call(session,&format!("topology.{verb}"),data)
}

fn gui(rest:&[String],session:&mut Session)->Result<Output>{
    let (verb,tokens)=action(rest)?;
    let options=Options::parse(tokens,&["entity"],&[],&["yes","y","force"])?;
    if verb=="reload"{
        let entity=options.value("entity").unwrap_or("manual_reload");
        let result=session.request("gui.reload",json!({"entity":entity}))?;
        return Ok(Output::raw(json!({"notified":result["notified"],"dbPath":result["dbPath"],"entity":entity}),format!("Posted com.aexus.notes.databaseDidMutate (entity={entity})")));
    }
    if !matches!(verb,"open"|"focus"){return Err(CliError::usage("Use gui open, focus, or reload."));}
    let target=options.positionals.first().map(String::as_str);
    let uri=match target{
        None=>None,
        Some(raw) if raw.starts_with("aexus-cross://")=>Some(raw.to_owned()),
        Some(raw) if raw.starts_with("aexus://")||raw.starts_with("aexus-notes://")=>{
            raw.split_once("://").map(|(_,target)|format!("aexus-cross://{target}"))
        }
        Some("new"|"quick-note")=>target.map(|raw|format!("aexus-cross://{raw}")),
        Some(raw) if raw.starts_with("note:")||raw.starts_with("drawio:")=>{
            let (kind,id)=raw.split_once(':').ok_or_else(||CliError::usage("Invalid GUI target."))?;
            Some(format!("aexus-cross://{kind}/{}",crate::args::validate_uuid(id,"entity")?))
        }
        _=>return Err(CliError::usage("Use note:<UUID>, drawio:<UUID>, new, quick-note, or aexus-cross://….")),
    };
    let application=gui_application()?;
    launch_cross(&application,uri.as_deref())?;
    if verb=="focus"{Ok(Output::raw(json!({"focused":application}),format!("Focused {}",application.display())))}
    else{
        let launched=uri.unwrap_or_else(||application.to_string_lossy().into_owned());
        Ok(Output::raw(json!({"launched":launched,"exitCode":0}),format!("Opened {launched}")))
    }
}

fn gui_application()->Result<PathBuf>{
    if let Some(path)=std::env::var_os("AEXUS_CROSS_GUI").filter(|path|!path.is_empty()){
        let path=PathBuf::from(path);
        return if path.exists(){Ok(path)}else{Err(CliError::not_found(format!("Cross app not found: {}",path.display())))};
    }
    let current=std::env::current_exe().ok().and_then(|path|path.canonicalize().ok());
    default_gui_application(current.as_deref()).ok_or_else(||CliError::not_found("Aexus-Note-cross is not installed. Set AEXUS_CROSS_GUI to use a standalone build."))
}

#[cfg(target_os="macos")]
fn default_gui_application(current:Option<&Path>)->Option<PathBuf>{
    let bundled=current.and_then(Path::parent).and_then(Path::parent).and_then(Path::parent)
        .filter(|bundle|bundle.file_name().is_some_and(|name|name=="Aexus-Note-cross.app"));
    let user=std::env::var_os("HOME").map(|home|PathBuf::from(home).join("Applications/Aexus-Note-cross.app"));
    bundled.map(Path::to_path_buf).into_iter().chain(user).chain([PathBuf::from("/Applications/Aexus-Note-cross.app")])
        .find(|bundle|bundle.join("Contents/MacOS/Aexus-Note-cross").is_file())
}

#[cfg(not(target_os="macos"))]
fn default_gui_application(current:Option<&Path>)->Option<PathBuf>{
    let adjacent=current.and_then(Path::parent).map(|directory|directory.join("Aexus-Note-cross.exe"));
    adjacent.into_iter().chain(["LOCALAPPDATA","ProgramFiles"].into_iter()
        .filter_map(std::env::var_os).map(|base|PathBuf::from(base).join("Aexus-Note-cross/Aexus-Note-cross.exe")))
        .find(|path|path.is_file())
}

#[cfg(target_os="macos")]
fn launch_cross(application:&Path,uri:Option<&str>)->Result<()>{
    let mut command=std::process::Command::new("/usr/bin/open");
    command.arg("-a").arg(application);
    if let Some(uri)=uri{command.arg(uri);}
    let status=command.status().map_err(|e|CliError::runtime(format!("Cannot launch cross app: {e}")))?;
    if status.success(){Ok(())}else{Err(CliError::runtime(format!("Cross app launcher exited with {status}.")))}
}

#[cfg(not(target_os="macos"))]
fn launch_cross(application:&Path,uri:Option<&str>)->Result<()>{
    let mut command=std::process::Command::new(application);
    if let Some(uri)=uri{command.arg(uri);}
    use std::process::Stdio;
    command.stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null());
    command.spawn().map_err(|e|CliError::runtime(format!("Cannot launch cross app: {e}")))?;
    Ok(())
}
