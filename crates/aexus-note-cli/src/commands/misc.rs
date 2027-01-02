mod presentation;

use super::{action,call,id};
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
    let raw_scope=options.value("scope").unwrap_or("all").to_lowercase();
    let scope = match raw_scope.as_str() {
        "map" => "topology",
        "pad" => "drawio",
        other => other,
    };
    if !matches!(scope,"all"|"notes"|"attachments"|"workspace"|"mindmap"|"drawio"|"topology"){return Err(CliError::usage("Unknown search scope."));}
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
            input::write_text(options.value("out"),code,Some(session.db_path()))?;
            return Ok(Output::raw(result.clone(),code));
        }
        return Ok(Output::data(result));
    }
    if verb=="mind"{
        let (sub,rest)=action(tokens)?;
        return match sub{
            "catalog"=>{
                Options::parse(rest,&[],&[],&[])?.expect_count(0,0)?;
                call(session,"mind.catalog",json!({}))
            }
            "layout"=>{
                let options=Options::parse(rest,&[],&[],&["dark"])?;
                let sheet=input::read_json(options.required(0,"sheet JSON path or '-'")?)?;
                call(session,"mind.layout",json!({"sheet":sheet,"dark":options.has("dark")}))
            }
            "svg"=>{
                let options=Options::parse(rest,&["out"],&[],&["dark"])?;
                let sheet=input::read_json(options.required(0,"sheet JSON path or '-'")?)?;
                let res=session.request("mind.svg",json!({"sheet":sheet,"dark":options.has("dark")}))?;
                let svg=res["svg"].as_str().ok_or_else(||CliError::runtime("Mind SVG renderer returned no svg."))?;
                input::write_text(options.value("out"),svg,Some(session.db_path()))?;
                Ok(Output::raw(res.clone(),svg))
            }
            "livecode-parse"=>{
                let options=Options::parse(rest,&["format"],&[],&[])?;
                let text=input::read_text(options.required(0,"source path or '-'")?)?;
                let format=options.value("format").unwrap_or("markdown").to_lowercase();
                if !matches!(format.as_str(),"markdown"|"mermaid"){return Err(CliError::usage("Unknown --format. Expected: markdown or mermaid."));}
                call(session,"mind.livecode.parse",json!({"text":text,"format":format}))
            }
            "livecode-serialize"=>{
                let options=Options::parse(rest,&["format","out"],&[],&[])?;
                let sheet=input::read_json(options.required(0,"sheet JSON path or '-'")?)?;
                let format=options.value("format").unwrap_or("markdown").to_lowercase();
                if !matches!(format.as_str(),"markdown"|"mermaid"){return Err(CliError::usage("Unknown --format. Expected: markdown or mermaid."));}
                let res=session.request("mind.livecode.serialize",json!({"sheet":sheet,"format":format}))?;
                let text=res["text"].as_str().or_else(||res["source"].as_str()).unwrap_or("");
                input::write_text(options.value("out"),text,Some(session.db_path()))?;
                Ok(Output::raw(res.clone(),text))
            }
            "xmind-import"=>{
                let options=Options::parse(rest,&[],&[],&[])?;
                let bytes=std::fs::read(input::resolve_path(options.required(0,"xmind file path")?))
                    .map_err(|error|CliError::runtime(error.to_string()))?;
                use base64::Engine as _;
                let b64=base64::engine::general_purpose::STANDARD.encode(bytes);
                call(session,"mind.xmind.import",json!({"base64":b64}))
            }
            "xmind-export"=>{
                let options=Options::parse(rest,&["out"],&[],&[])?;
                let sheet=input::read_json(options.required(0,"sheet JSON path or '-'")?)?;
                let out_path=options.value("out").ok_or_else(||CliError::usage("--out PATH is required for xmind-export."))?;
                if out_path=="-"{return Err(CliError::usage("xmind-export writes a binary archive and requires a file path for --out (cannot use '-')."));}
                let res=session.request("mind.xmind.export",json!({"sheet":sheet}))?;
                let b64=res["base64"].as_str().ok_or_else(||CliError::runtime("Mind XMind exporter returned no base64 payload."))?;
                use base64::Engine as _;
                let bytes=base64::engine::general_purpose::STANDARD.decode(b64).map_err(|e|CliError::runtime(e.to_string()))?;
                let resolved=input::resolve_path(out_path);
                input::write_bytes(Some(out_path),&bytes,Some(session.db_path()))?;
                Ok(Output::raw(json!({"path":resolved}),format!("Exported XMind archive to {}",resolved.display())))
            }
            _=>Err(CliError::usage("Use topology mind catalog|layout|svg|livecode-parse|livecode-serialize|xmind-import|xmind-export.")),
        };
    }
    if verb=="reorder"{
        let options=Options::parse(tokens,&[],&[],&[])?;
        if options.positionals.is_empty(){return Err(CliError::usage("Provide at least one topology map UUID to reorder."));}
        let mut ids=Vec::with_capacity(options.positionals.len());
        for raw in &options.positionals{ids.push(crate::args::validate_uuid(raw,"topology map")?);}
        return call(session,"topology.reorder",json!({"orderedIds":ids}));
    }
    let options=Options::parse(tokens,&["title","folder","file","map-kind","parent","mindmap-file"],&[],&[])?;
    let mut data=json!({});
    // Load --file first so explicit CLI flags always override JSON file fields.
    if let Some(path)=options.value("file"){
        let map=input::read_json(path)?;
        for key in ["nodes","edges","title","mapKind","mindmap","parentMapId","folderId"]{
            if let Some(value)=map.get(key){data[key]=value.clone();}
        }
    }
    if let Some(title)=options.value("title"){data["title"]=json!(title);}
    if let Some(folder)=options.value("folder"){
        data["folderId"]=if folder.eq_ignore_ascii_case("root")||folder.eq_ignore_ascii_case("none"){serde_json::Value::Null}
        else{json!(crate::args::validate_uuid(folder,"topology folder")?)};
    }
    if let Some(kind)=options.value("map-kind"){
        let kind=kind.to_lowercase();
        if !matches!(kind.as_str(),"topology"|"mindmap"){return Err(CliError::usage("Unknown --map-kind. Expected: topology or mindmap."));}
        data["mapKind"]=json!(kind);
    }
    if !matches!(verb,"list"|"create"){data["id"]=json!(id(&options,"topology map")?);}
    if let Some(parent_raw)=options.value("parent"){
        if parent_raw.eq_ignore_ascii_case("root")||parent_raw.eq_ignore_ascii_case("none"){
            data["parentMapId"]=serde_json::Value::Null;
        }else{
            data["parentMapId"]=json!(crate::args::validate_uuid(parent_raw,"parent topology map")?);
        }
    }
    if let Some(path)=options.value("mindmap-file"){
        data["mindmap"]=input::read_json(path)?;
        if data.get("mapKind").is_none(){data["mapKind"]=json!("mindmap");}
    }
    if !matches!(verb,"list"|"get"|"create"|"update"|"delete"|"duplicate"){return Err(CliError::usage("Unknown topology action."));}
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
        Some(raw) if raw.starts_with("aexus://")=>Some(raw.to_owned()),
        Some(raw) if raw.starts_with("aexus-notes://")||raw.starts_with("aexus-cross://")=>{
            raw.split_once("://").map(|(_,target)|format!("aexus://{target}"))
        }
        Some("new"|"quick-note")=>target.map(|raw|format!("aexus://{raw}")),
        Some(raw) if raw.starts_with("note:")||raw.starts_with("drawio:")=>{
            let (kind,id)=raw.split_once(':').ok_or_else(||CliError::usage("Invalid GUI target."))?;
            Some(format!("aexus://{kind}/{}",crate::args::validate_uuid(id,"entity")?))
        }
        _=>return Err(CliError::usage("Use note:<UUID>, drawio:<UUID>, new, quick-note, or aexus://….")),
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
    if let Some(path)=std::env::var_os("AEXUS_GUI").or_else(||std::env::var_os("AEXUS_CROSS_GUI")).filter(|path|!path.is_empty()){
        let path=PathBuf::from(path);
        return if path.exists(){Ok(path)}else{Err(CliError::not_found(format!("App not found: {}",path.display())))};
    }
    let current=std::env::current_exe().ok().and_then(|path|path.canonicalize().ok());
    default_gui_application(current.as_deref()).ok_or_else(||CliError::not_found("Aexus-Note is not installed. Set AEXUS_GUI to use a standalone build."))
}

#[cfg(target_os="macos")]
fn default_gui_application(current:Option<&Path>)->Option<PathBuf>{
    let bundled=current.and_then(Path::parent).and_then(Path::parent).and_then(Path::parent)
        .filter(|bundle|bundle.file_name().is_some_and(|name|name=="Aexus-Note.app"));
    let user=std::env::var_os("HOME").map(|home|PathBuf::from(home).join("Applications/Aexus-Note.app"));
    bundled.map(Path::to_path_buf).into_iter().chain(user).chain([PathBuf::from("/Applications/Aexus-Note.app")])
        .find(|bundle|bundle.join("Contents/MacOS/Aexus-Note").is_file())
}

#[cfg(not(target_os="macos"))]
fn default_gui_application(current:Option<&Path>)->Option<PathBuf>{
    let adjacent=current.and_then(Path::parent).map(|directory|directory.join("Aexus-Note.exe"));
    adjacent.into_iter().chain(["LOCALAPPDATA","ProgramFiles"].into_iter()
        .filter_map(std::env::var_os).map(|base|PathBuf::from(base).join("Aexus-Note/Aexus-Note.exe")))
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
