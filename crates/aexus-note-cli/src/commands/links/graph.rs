use super::{endpoint::Endpoint,presentation,resolution::Resolver};
use crate::args::{validate_uuid,Options};
use crate::error::{CliError,Result};
use crate::platform::{Mode, Query};
use crate::{output::Output,session::Session};
use serde_json::{json,Value};
use std::collections::{BTreeMap,BTreeSet,VecDeque};

const SHARED_TAG_CLIQUE_LIMIT:usize=40;

pub fn run(rest:&[String],session:&mut Session)->Result<Output>{
    let options=Options::parse(rest,&["kind","id","sub","entity","layout","focus","depth","folder","search"],&[],&["shared-tags","no-cross-links"])?;
    options.expect_count(0,0)?;
    let requested_scope=Endpoint::scope(&options)?;
    if requested_scope.is_some()&&options.value("focus").is_some(){return Err(CliError::usage("Use either --focus or an entity scope."));}
    let depth=options.value("depth").unwrap_or("1").parse::<usize>().ok().filter(|depth|(1..=3).contains(depth))
        .ok_or_else(||CliError::usage("--depth must be 1, 2 or 3."))?;
    let mut resolver=Resolver::default();
    let scope=requested_scope.map(|endpoint|resolver.resolve(&endpoint,session)).transpose()?;
    if let Some(endpoint)=scope.as_ref().filter(|scope|scope.kind!="note"&&scope.kind!="mindMap"){
        resolver.ensure_exists(endpoint,session)?;
    }
    let requested_focus=options.value("focus").map(|raw|validate_uuid(raw,"focus note")).transpose()?
        .or_else(||scope.as_ref().filter(|scope|scope.kind=="note").map(|scope|scope.id.clone()));
    let layout=options.value("layout").map(str::to_lowercase)
        .unwrap_or_else(||(if requested_focus.is_some()||options.value("depth").is_some(){"radial"}else{"force"}).to_owned());
    let mode=match layout.as_str(){"force"=>"forceGraph","radial"=>"radialLocal","hierarchy"=>"mindmapReady",_=>return Err(CliError::usage("--layout must be force, radial or hierarchy."))};
    let raw_notes=session.request("note.list",json!({}))?;
    let folders=session.request("folder.list",json!({}))?;
    let note_links=session.request("note.link.list",json!({}))?;
    let non_note_scope=scope.as_ref().filter(|scope|scope.kind!="note");
    let cross_links=if options.has("no-cross-links")&&non_note_scope.is_none(){Vec::new()}else{resolver.graph_links(non_note_scope,session)?};
    let mut nodes=raw_notes.as_array().cloned().ok_or_else(||CliError::runtime("Expected note graph summaries."))?;
    nodes.retain(|node|node["isDeleted"].as_bool()!=Some(true));
    nodes.sort_by_key(|node|presentation::string(node,"id").to_owned());
    if let Some(focus)=&requested_focus{
        if !nodes.iter().any(|node|same_id(presentation::string(node,"id"),focus)){
            return Err(CliError::not_found(format!("Visible note not found: {focus}")));
        }
    }
    let folder_map:BTreeMap<String,&Value>=folders.as_array().into_iter().flatten()
        .filter_map(|folder|folder["id"].as_str().map(|id|(id.to_uppercase(),folder))).collect();
    let folder=options.value("folder").map(|raw|validate_uuid(raw,"folder")).transpose()?;
    if let Some(folder)=&folder{
        if !folder_map.contains_key(&folder.to_uppercase()){return Err(CliError::not_found(format!("Folder not found: {folder}")));}
    }
    if let Some(scope)=non_note_scope{
        let related:BTreeSet<String>=cross_links.iter().flat_map(|link|{
            let mut ids=Vec::new();
            if scope.matches(link,"source",false)&&link["targetKind"]=="note"{ids.push(presentation::string(link,"targetId").to_uppercase());}
            if scope.matches(link,"target",false)&&link["sourceKind"]=="note"{ids.push(presentation::string(link,"sourceId").to_uppercase());}
            ids
        }).collect();
        nodes.retain(|node|related.contains(&presentation::string(node,"id").to_uppercase()));
    }
    for node in &mut nodes{
        let folder=folder_map.get(&presentation::string(node,"folderId").to_uppercase());
        node["folderName"]=folder.map_or_else(||json!("Notes"),|folder|folder["name"].clone());
        if node["isLocked"].as_bool()==Some(true){node["tags"]=json!([]);}
    }
    let mut edges=build_edges(&nodes,&note_links,options.has("shared-tags"));
    if let Some(folder)=folder{
        nodes.retain(|node|same_id(presentation::string(node,"folderId"),&folder));
        retain_edges(&nodes,&mut edges);
    }
    degrees(&mut nodes,&edges);
    let untitled = untitled_label(&nodes, session)?;
    let query = Query::new(options.value("search").unwrap_or(""), Mode::Standard);
    let matches = |node: &Value| {
        let title = presentation::string(node, "title");
        query.is_empty()
            || query.contains(title)
            || query.contains(&presentation::title(title, untitled))
            || query.contains(presentation::string(node, "folderName"))
            || node["tags"].as_array().into_iter().flatten()
                .filter_map(Value::as_str).any(|tag| query.contains(tag))
    };
    let focus=requested_focus.filter(|focus|nodes.iter().any(|node|same_id(presentation::string(node,"id"),focus)))
        .or_else(||nodes.iter().filter(|node|matches(node)).max_by(|a,b|a["degree"].as_u64().unwrap_or(0).cmp(&b["degree"].as_u64().unwrap_or(0))
            .then_with(||b["id"].as_str().cmp(&a["id"].as_str()))).and_then(|node|node["id"].as_str().map(str::to_owned)));
    let local=layout=="radial"||options.value("focus").is_some()||options.value("depth").is_some()||scope.as_ref().is_some_and(|scope|scope.kind=="note");
    let hops=if local{focus.as_deref().map(|focus|neighborhood(focus,depth,&edges)).unwrap_or_default()}else{BTreeMap::new()};
    nodes.retain(|node|(!local||hops.contains_key(&presentation::string(node,"id").to_uppercase()))&&matches(node));
    retain_edges(&nodes,&mut edges);
    degrees(&mut nodes,&edges);
    for node in &mut nodes{
        if let Some(hop)=hops.get(&presentation::string(node,"id").to_uppercase()){node["hierarchyDepth"]=json!(hop);}
        node["x"]=json!(0.0);node["y"]=json!(0.0);
    }
    let ids:BTreeSet<String>=nodes.iter().map(|node|presentation::string(node,"id").to_uppercase()).collect();
    let crosses_non_note=non_note_scope.is_some();
    let crosses:Vec<Value>=cross_links.iter().filter(|link|{
        if options.has("no-cross-links"){return false;}
        match(link["sourceKind"]=="note",link["targetKind"]=="note"){
            (true,true)=>false,(true,false)=>ids.contains(&presentation::string(link,"sourceId").to_uppercase()),
            (false,true)=>ids.contains(&presentation::string(link,"targetId").to_uppercase()),(false,false)=>crosses_non_note,
        }
    }).map(presentation::cross_link).collect();
    let mut endpoints=BTreeMap::new();
    for link in &crosses{
        for side in ["source","target"]{
            let endpoint=Endpoint::from_link(link,side);
            if endpoint.kind!="note"{endpoints.insert(endpoint.identifier(),endpoint);}
        }
    }
    if !options.has("no-cross-links"){
        if let Some(scope)=non_note_scope{endpoints.insert(scope.identifier(),scope.clone());}
    }
    let mut entities=Vec::new();
    for endpoint in endpoints.into_values(){
        entities.push(json!({"endpoint":endpoint.json(),"title":resolver.title(&endpoint,session)?,"uri":endpoint.uri()}));
    }
    let iterations=if nodes.len()>192&&layout=="force"{4}else{24};
    let positioned=session.request("graph.layout",json!({"mode":mode,"nodes":nodes,"edges":edges,"width":960,"height":640,"centerNoteId":focus,"iterations":iterations}))?;
    let nodes:Vec<_>=positioned["nodes"].as_array().into_iter().flatten().map(|node| presentation::graph_node(node, untitled)).collect();
    let edges:Vec<_>=positioned["edges"].as_array().into_iter().flatten().map(presentation::graph_edge).collect();
    let visible_links:Vec<_>=note_links.as_array().into_iter().flatten().filter(|link|{
        let source=presentation::string(link,"sourceNoteId");let target=presentation::string(link,"targetNoteId");
        !same_id(source,target)&&ids.contains(&source.to_uppercase())&&ids.contains(&target.to_uppercase())
    }).map(presentation::note_link).collect();
    let mut value=json!({"layout":layout,"nodes":nodes,"edges":edges,"noteLinks":visible_links,"crossLinks":crosses,"entities":entities});
    if local{
        if let Some(focus)=focus{value["focusNoteId"]=json!(focus);}
        value["depth"]=json!(depth);
    }
    let text=graph_text(&value);
    Ok(Output::raw(value,text))
}

fn graph_text(value:&Value)->String{
    let nodes=value["nodes"].as_array().map(Vec::as_slice).unwrap_or(&[]);
    let edges=value["edges"].as_array().map(Vec::as_slice).unwrap_or(&[]);
    let entities=value["entities"].as_array().map(Vec::as_slice).unwrap_or(&[]);
    let layout=match presentation::string(value,"layout"){"radial"=>"Radial","hierarchy"=>"Hierarchy",_=>"Force"};
    let mut lines=vec![format!("{layout} · {} notes · {} links · {} linked entities",nodes.len(),edges.len(),entities.len())];
    if let Some(focus)=value["focusNoteId"].as_str().and_then(|id|nodes.iter().find(|node|presentation::string(node,"id")==id)){
        if let Some(depth)=value["depth"].as_u64(){
            lines.push(format!("Focus {} · {depth} hop{}",presentation::string(focus,"title"),if depth==1{""}else{"s"}));
        }
    }
    lines.extend(nodes.iter().map(|node|format!("  {}\t{}\t{} links",presentation::string(node,"uri"),presentation::string(node,"title"),node["degree"])));
    if !entities.is_empty(){
        lines.push("Linked entities".to_owned());
        lines.extend(entities.iter().map(|entity|format!("  {}\t{}",presentation::string(entity,"uri"),presentation::string(entity,"title"))));
    }
    lines.extend(value["crossLinks"].as_array().into_iter().flatten().map(|link|format!("  {} -[{}]-> {}",
        Endpoint::from_link(link,"source").identifier(),presentation::string(link,"relationType"),Endpoint::from_link(link,"target").identifier())));
    lines.join("\n")
}

fn build_edges(nodes:&[Value],links:&Value,shared:bool)->Vec<Value>{
    let ids:BTreeSet<String>=nodes.iter().filter_map(|node|node["id"].as_str().map(str::to_uppercase)).collect();
    let mut edges=BTreeMap::new();
    for link in links.as_array().into_iter().flatten(){
        let source=link["sourceNoteId"].as_str().unwrap_or("");let target=link["targetNoteId"].as_str().unwrap_or("");
        if !same_id(source,target)&&ids.contains(&source.to_uppercase())&&ids.contains(&target.to_uppercase()){
            let key=format!("link:{source}->{target}");
            edges.entry(key.clone()).or_insert_with(||json!({"id":key,"sourceId":source,"targetId":target,"kind":"explicitLink","weight":1.0,"sharedTags":[]}));
        }
    }
    if shared{
        let mut tags:BTreeMap<String,Vec<String>>=BTreeMap::new();
        for node in nodes.iter().filter(|node|node["isLocked"].as_bool()!=Some(true)){
            let seen:BTreeSet<String>=node["tags"].as_array().into_iter().flatten().filter_map(Value::as_str)
                .map(|tag|tag.trim_matches(|c:char|c=='#'||c.is_whitespace()).to_lowercase()).filter(|tag|!tag.is_empty()).collect();
            for tag in seen{tags.entry(tag).or_default().push(node["id"].as_str().unwrap_or("").to_owned());}
        }
        let mut pairs:BTreeMap<(String,String),BTreeSet<String>>=BTreeMap::new();
        for(tag,group)in tags{
            for i in 0..group.len(){
                let targets:Vec<usize>=if group.len()<=SHARED_TAG_CLIQUE_LIMIT{(i+1..group.len()).collect()}else{vec![(i+1)%group.len(),(i+2)%group.len()]};
                for j in targets{
                    if i==j{continue;}
                    let(a,b)=if group[i]<=group[j]{(group[i].clone(),group[j].clone())}else{(group[j].clone(),group[i].clone())};
                    pairs.entry((a,b)).or_default().insert(tag.clone());
                }
            }
        }
        for((source,target),tags)in pairs{
            let key=format!("tag:{source}<->{target}");let weight=(tags.len()as f64*0.35).min(1.0);
            edges.insert(key.clone(),json!({"id":key,"sourceId":source,"targetId":target,"kind":"sharedTag","sharedTags":tags,"weight":weight}));
        }
    }
    edges.into_values().collect()
}

fn degrees(nodes:&mut[Value],edges:&[Value]){
    let mut degrees:BTreeMap<String,usize>=BTreeMap::new();
    for edge in edges{for key in ["sourceId","targetId"]{if let Some(id)=edge[key].as_str(){*degrees.entry(id.to_uppercase()).or_default()+=1;}}}
    for node in nodes{node["degree"]=json!(degrees.get(&node["id"].as_str().unwrap_or("").to_uppercase()).copied().unwrap_or(0));}
}

fn retain_edges(nodes:&[Value],edges:&mut Vec<Value>){
    let ids:BTreeSet<String>=nodes.iter().filter_map(|node|node["id"].as_str().map(str::to_uppercase)).collect();
    edges.retain(|edge|["sourceId","targetId"].iter().all(|key|ids.contains(&edge[*key].as_str().unwrap_or("").to_uppercase())));
}

fn neighborhood(focus:&str,depth:usize,edges:&[Value])->BTreeMap<String,usize>{
    let mut adjacent:BTreeMap<String,Vec<String>>=BTreeMap::new();
    for edge in edges{
        let source=edge["sourceId"].as_str().unwrap_or("").to_uppercase();let target=edge["targetId"].as_str().unwrap_or("").to_uppercase();
        adjacent.entry(source.clone()).or_default().push(target.clone());adjacent.entry(target).or_default().push(source);
    }
    let focus=focus.to_uppercase();let mut distances=BTreeMap::from([(focus.clone(),0)]);
    let mut queue=VecDeque::from([focus]);
    while let Some(id)=queue.pop_front(){
        let hop=distances[&id];if hop>=depth{continue;}
        for neighbor in adjacent.get(&id).into_iter().flatten(){
            if let std::collections::btree_map::Entry::Vacant(entry)=distances.entry(neighbor.clone()){
                entry.insert(hop+1);queue.push_back(neighbor.clone());
            }
        }
    }
    distances
}

fn same_id(lhs:&str,rhs:&str)->bool{lhs.eq_ignore_ascii_case(rhs)}

/// The same display title participates in focus selection, filtering and output.
/// Resolve the application language at most once, and only for a blank title.
fn untitled_label(nodes: &[Value], session: &mut Session) -> Result<&'static str> {
    const ENGLISH: &str = "Untitled Note";
    if nodes.iter().all(|node| !presentation::string(node, "title").trim().is_empty()) {
        return Ok(ENGLISH);
    }
    let language = session.request("settings.resolvedLanguage", json!({}))?;
    match language["language"].as_str() {
        Some("zhHans") => Ok("未命名笔记"),
        Some("en") => Ok(ENGLISH),
        _ => Err(CliError::runtime("Invalid resolved application language.")),
    }
}
