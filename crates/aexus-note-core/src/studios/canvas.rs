use rusqlite::{params,Connection,OptionalExtension};
use serde_json::{json,Value};
use crate::{util,Client,Error,Result};

const COLUMNS:&str="id,folder_id,title,xml_content,svg_preview,icon,accent_hex,is_pinned,auto_bind_new_nodes,
    sync_edges_to_links,node_count,edge_count,page_count,sort_order,created_at,updated_at,pad_folder_id";
const BLANK_XML:&str=r#"<mxfile host="AexusNotes" version="32.7.4" type="device">
  <diagram id="page-1" name="Page-1">
    <mxGraphModel dx="1420" dy="860" grid="1" gridSize="10" guides="1" tooltips="1" connect="1" arrows="1" fold="1" page="0" pageScale="1" pageWidth="1600" pageHeight="1000" math="1" shadow="0">
      <root><mxCell id="0" /><mxCell id="1" parent="0" /></root>
    </mxGraphModel>
  </diagram>
</mxfile>"#;

fn row(r:&rusqlite::Row<'_>)->rusqlite::Result<Value>{
    Ok(json!({"id":r.get::<_,String>(0)?,"folderId":r.get::<_,Option<String>>(1)?,"title":r.get::<_,String>(2)?,
        "xmlContent":r.get::<_,Option<String>>(3)?,"svgPreview":r.get::<_,Option<String>>(4)?,
        "icon":r.get::<_,String>(5)?,"accentHex":r.get::<_,String>(6)?,"isPinned":r.get::<_,bool>(7)?,
        "autoBindNewNodes":r.get::<_,bool>(8)?,"syncEdgesToNoteLinks":r.get::<_,bool>(9)?,
        "nodeCount":r.get::<_,i64>(10)?,"edgeCount":r.get::<_,i64>(11)?,"pageCount":r.get::<_,i64>(12)?,
        "sortOrder":r.get::<_,i64>(13)?,"createdAt":r.get::<_,f64>(14)?,"updatedAt":r.get::<_,f64>(15)?,
        "padFolderId":r.get::<_,Option<String>>(16)?}))
}

pub(super) fn get(conn:&Connection,id:&str)->Result<Value>{
    let mut value=conn.query_row(&format!("SELECT {COLUMNS} FROM drawio_diagrams WHERE id=?1"),[id],row)
        .optional()?.ok_or_else(||util::not_found("Diagram",id))?;
    let raw=value["xmlContent"].as_str().unwrap_or("").to_owned();
    let inspected=super::canvas_bindings::inspect(&raw);
    value["bindings"]=super::canvas_bindings::list(conn,&json!({"diagramId":id}))?;
    let inspection=match inspected{
        Ok(inspection)=>inspection,
        Err(_)=>{
            // Historical parse failures do not make the metadata entity unreadable.
            // Never expose an uninspectable cached preview or bypass SQL failures.
            let private:bool=conn.query_row(
                "SELECT EXISTS(SELECT 1 FROM notes WHERE is_locked=1 OR is_deleted=1)",
                [],|row|row.get(0))?;
            value["xmlContent"]=json!(if private{""}else{&raw});
            value["svgPreview"]=Value::Null;
            value["directedEdges"]=json!([]);
            value["xmlInspectionError"]=json!("Stored diagram XML could not be inspected");
            value["xmlUnavailableForPrivacy"]=json!(private);
            return Ok(value);
        }
    };
    let(xml,changed)=super::privacy::protect_canvas(conn,&raw)?;
    if changed||super::canvas_bindings::has_private(conn,&inspection["bindings"])?{value["svgPreview"]=Value::Null;}
    value["xmlContent"]=json!(xml);
    value["directedEdges"]=inspection["directedEdges"].clone();
    Ok(value)
}

fn list(conn:&Connection,p:&Value)->Result<Value>{
    let columns=COLUMNS.replace("xml_content","NULL").replace("svg_preview",
        "CASE WHEN EXISTS(SELECT 1 FROM drawio_node_bindings b JOIN notes n ON n.id=b.note_id
        WHERE b.diagram_id=drawio_diagrams.id AND (n.is_locked=1 OR n.is_deleted=1)) THEN NULL ELSE svg_preview END");
    let mut statement=conn.prepare_cached(&format!("SELECT {columns} FROM drawio_diagrams
        WHERE (?1=0 OR folder_id IS ?2) AND (?3=0 OR pad_folder_id IS ?4)
        ORDER BY is_pinned DESC,sort_order ASC,updated_at DESC"))?;
    let mut rows=statement.query_map(params![p.get("folderId").is_some(),util::optional_str(p,"folderId"),
        p.get("padFolderId").is_some(),util::optional_str(p,"padFolderId")],row)?
        .collect::<std::result::Result<Vec<_>,_>>()?;
    for value in &mut rows{if let Some(object)=value.as_object_mut(){object.remove("xmlContent");}}
    Ok(json!(rows))
}

pub(super) fn save(conn:&Connection,p:&Value,creating:bool)->Result<Value>{
    save_for(conn, p, creating, Client::Workspace)
}

/// Swift CLI indexes explicit XML and changed DSL without applying the Studio
/// editor's edge-to-Note synchronization. It never treats a stale folder as fatal.
fn cli_options(conn: &Connection, value: &mut Value, p: &Value, creating: bool) -> Result<bool> {
    if let Some(folder) = value["folderId"].as_str() {
        let exists: bool = conn.query_row(
            "SELECT EXISTS(SELECT 1 FROM folders WHERE id=?1)", [folder], |row| row.get(0),
        )?;
        if !exists { value["folderId"] = Value::Null; }
    }
    if creating {
        let title = value["title"].as_str().map(str::trim).filter(|s| !s.is_empty());
        value["title"] = json!(title.unwrap_or("Untitled Diagram"));
        value["autoBindNewNodes"] = json!(false);
        return Ok(true);
    }
    p.get("indexBindings").map_or(Ok(false), |flag| {
        flag.as_bool().ok_or_else(|| Error::Message("indexBindings must be a boolean".into()))
    })
}

pub(super) fn save_for(conn:&Connection,p:&Value,creating:bool,client:Client)->Result<Value>{
    let id=if creating{util::optional_str(p,"id").map(str::to_owned).unwrap_or_else(util::new_id)}
        else{util::required_str(p,"id")?.to_owned()};
    let now=util::now();
    let mut value=if creating{
        let order=conn.query_row("SELECT coalesce(max(sort_order),-1)+1 FROM drawio_diagrams",[],|r|r.get::<_,i64>(0))?;
        json!({"id":id,"folderId":null,"padFolderId":null,"title":"Untitled Diagram","xmlContent":BLANK_XML,
            "svgPreview":null,"icon":"square.on.circle","accentHex":"#F08705","isPinned":false,
            "autoBindNewNodes":false,"syncEdgesToNoteLinks":true,"nodeCount":0,"edgeCount":0,"pageCount":1,
            "sortOrder":order,"createdAt":now,"updatedAt":now})
    }else{get(conn,&id)?};
    let previous_timestamp=value["updatedAt"].as_f64().ok_or_else(||Error::Message("Diagram updatedAt is invalid".into()))?;
    if !creating{util::check_expected(p,"canvas",&id,previous_timestamp)?;}
    // A readable historical projection is never an editable empty document.
    // This marker was derived from stored XML before applying any caller fields.
    if value.get("xmlInspectionError").is_some(){
        return Err(Error::Message("Stored diagram XML could not be inspected; the original diagram was left unchanged".into()));
    }
    let updated_at=if creating{now}else{util::next_timestamp(previous_timestamp)?};
    let studio = client == Client::Workspace;
    let xml_changed = util::optional_str(p, "xml").or_else(|| p["xmlContent"].as_str())
        .is_some_and(|xml| Some(xml) != value["xmlContent"].as_str());
    let previous_edges=if !studio||creating||value["syncEdgesToNoteLinks"].as_bool()!=Some(true){json!([])}
        else{value["directedEdges"].clone()};
    for key in ["folderId","padFolderId","title","xmlContent","svgPreview","icon","accentHex","isPinned",
        "autoBindNewNodes","syncEdgesToNoteLinks","sortOrder"]{
        if let Some(field)=p.get(key){value[key]=field.clone();}
    }
    if let Some(xml)=util::optional_str(p,"xml"){value["xmlContent"]=json!(xml);}
    let(xml,changed)=super::privacy::protect_canvas(conn,util::required_str(&value,"xmlContent")?)?;
    let mut inspection=super::canvas_bindings::inspect(&xml)?;
    let reindex = studio || cli_options(conn, &mut value, p, creating)? || xml_changed;
    // The bridge omits older direct mxCell bindings. Only reuse its display
    // captions for matching bindings, never its partial list of notes or edges.
    if studio {
        if let Some(captions)=p.get("bindings"){
            super::canvas_bindings::apply_captions(&mut inspection["bindings"],captions)?;
        }
    }
    let bindings=&inspection["bindings"];
    let edges=&inspection["directedEdges"];
    if changed||super::canvas_bindings::has_private(conn,bindings)?||
        super::canvas_bindings::has_private(conn,&p["bindings"])?{value["svgPreview"]=Value::Null;}
    value["xmlContent"]=json!(xml);
    if reindex {
        for key in ["nodeCount","edgeCount","pageCount"]{
            let minimum=if key=="pageCount"{1}else{0};
            value[key]=json!(p[key].as_i64().unwrap_or_else(||inspection[key].as_i64().unwrap_or(minimum)).max(minimum));
        }
    }
    let sql=if creating{"INSERT INTO drawio_diagrams(id,folder_id,title,xml_content,svg_preview,icon,accent_hex,is_pinned,
        auto_bind_new_nodes,sync_edges_to_links,node_count,edge_count,page_count,sort_order,created_at,updated_at,pad_folder_id)
        VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,?15,?16,?17)"}
        else{"UPDATE drawio_diagrams SET folder_id=?2,title=?3,xml_content=?4,svg_preview=?5,icon=?6,accent_hex=?7,
        is_pinned=?8,auto_bind_new_nodes=?9,sync_edges_to_links=?10,node_count=?11,edge_count=?12,page_count=?13,
        sort_order=?14,created_at=?15,updated_at=?16,pad_folder_id=?17 WHERE id=?1"};
    conn.execute(sql,params![id,value["folderId"].as_str(),value["title"].as_str().unwrap_or("Untitled Diagram"),
        value["xmlContent"].as_str(),value["svgPreview"].as_str(),value["icon"].as_str().unwrap_or("square.on.circle"),
        value["accentHex"].as_str().unwrap_or("#F08705"),value["isPinned"].as_bool().unwrap_or(false),
        value["autoBindNewNodes"].as_bool().unwrap_or(false),value["syncEdgesToNoteLinks"].as_bool().unwrap_or(true),
        value["nodeCount"].as_i64(),value["edgeCount"].as_i64(),value["pageCount"].as_i64(),
        value["sortOrder"].as_i64().unwrap_or(0),value["createdAt"].as_f64(),updated_at,value["padFolderId"].as_str()])?;
    if reindex { super::canvas_bindings::replace(conn,&id,bindings)?; }
    if studio && value["syncEdgesToNoteLinks"].as_bool()==Some(true){
        super::canvas_bindings::synchronize_edges(conn,&id,&previous_edges,edges)?;
    }
    get(conn,&id)
}

/// Native reload corrects nonempty geometry caches without changing updatedAt.
/// Keep the compiler's initial return value independent of that later cache.
pub(super) fn cache_compiled_metrics(conn:&Connection,saved:&Value,inspection:&Value)->Result<()>{
    let metric=|key:&str|inspection[key].as_i64().filter(|value|*value>=0)
        .ok_or_else(||Error::Message(format!("The XML inspector returned invalid {key}")));
    let nodes=metric("nodeCount")?;
    let edges=metric("edgeCount")?;
    if (nodes>0 || edges>0) &&
        (saved["nodeCount"].as_i64()!=Some(nodes) || saved["edgeCount"].as_i64()!=Some(edges)){
        conn.execute("UPDATE drawio_diagrams SET node_count=?1,edge_count=?2 WHERE id=?3",
            params![nodes,edges,util::required_str(saved,"id")?])?;
    }
    Ok(())
}

pub(super) fn backlinks(conn:&Connection,p:&Value)->Result<Value>{
    let id=util::optional_str(p,"noteId").or_else(||util::optional_str(p,"id"))
        .ok_or_else(||Error::Message("noteId is required".into()))?;
    let mut statement=conn.prepare_cached("SELECT d.id,d.title,d.icon,d.accent_hex,
        CASE WHEN n.is_locked=1 OR n.is_deleted=1 THEN NULL ELSE d.svg_preview END,
        b.page_id,b.page_name,b.cell_id,
        CASE WHEN n.is_locked=1 THEN 'Locked Note' WHEN n.is_deleted=1 THEN 'Deleted Note' ELSE b.cell_label END,
        b.note_id,b.updated_at FROM drawio_node_bindings b JOIN drawio_diagrams d ON d.id=b.diagram_id
        JOIN notes n ON n.id=b.note_id WHERE UPPER(b.note_id)=UPPER(?1)
        ORDER BY d.is_pinned DESC,d.updated_at DESC,b.page_name")?;
    let rows=statement.query_map([id],|r|Ok(json!({
        "diagramId":r.get::<_,String>(0)?,"diagramTitle":r.get::<_,String>(1)?,"diagramIcon":r.get::<_,String>(2)?,
        "diagramAccentHex":r.get::<_,String>(3)?,"svgPreview":r.get::<_,Option<String>>(4)?,
        "pageId":r.get::<_,String>(5)?,"pageName":r.get::<_,String>(6)?,"cellId":r.get::<_,String>(7)?,
        "cellLabel":r.get::<_,String>(8)?,"noteId":r.get::<_,String>(9)?,"updatedAt":r.get::<_,f64>(10)?
    })))?.collect::<std::result::Result<Vec<_>,_>>()?;
    Ok(json!(rows))
}

fn reorder(conn:&Connection,p:&Value)->Result<Value>{
    let ids=p["orderedIds"].as_array().ok_or_else(||Error::Message("orderedIds must be an array".into()))?;
    let existing=list(conn,&json!({}))?;
    let rows=existing.as_array().ok_or_else(||Error::Message("Diagram list must be an array".into()))?;
    let by_id=rows.iter().map(|row|Ok((util::required_str(row,"id")?,row)))
        .collect::<Result<std::collections::HashMap<_,_>>>()?;
    let mut ordered=Vec::new();
    for value in ids{
        let id=value.as_str().ok_or_else(||Error::Message("orderedIds must contain diagram ID strings".into()))?;
        if !by_id.contains_key(id){return Err(util::not_found("Diagram",id));}
        if !ordered.contains(&id){ordered.push(id);}
    }
    for row in rows{
        let id=util::required_str(row,"id")?;
        if !ordered.contains(&id){ordered.push(id);}
    }
    if p.get("expectedUpdatedAt").is_some(){
        if ordered.len()!=1{return Err(Error::Message("A multi-diagram reorder uses expectedUpdatedAts keyed by diagram ID".into()));}
        let id=ordered[0];
        let actual=by_id[id]["updatedAt"].as_f64().ok_or_else(||Error::Message("Diagram updatedAt is invalid".into()))?;
        util::check_expected(p,"canvas",id,actual)?;
    }
    if let Some(tokens)=p.get("expectedUpdatedAts"){
        let tokens=tokens.as_object().ok_or_else(||Error::Message("expectedUpdatedAts must be an object".into()))?;
        for(id,token)in tokens{
            let row=by_id.get(id.as_str()).ok_or_else(||util::not_found("Reordered diagram",id))?;
            let actual=row["updatedAt"].as_f64().ok_or_else(||Error::Message("Diagram updatedAt is invalid".into()))?;
            util::check_expected(&json!({"expectedUpdatedAt":token}),"canvas",id,actual)?;
        }
    }
    for(index,id)in ordered.iter().enumerate(){
        let previous=by_id[*id]["updatedAt"].as_f64().ok_or_else(||Error::Message("Diagram updatedAt is invalid".into()))?;
        let updated_at=util::next_timestamp(previous)?;
        conn.execute("UPDATE drawio_diagrams SET sort_order=?1,updated_at=?2 WHERE id=?3",
            params![util::checked_count(index)?,updated_at,id])?;
    }
    list(conn,&json!({}))
}

pub(super) fn execute(conn:&Connection,operation:&str,p:&Value)->Result<Value>{
    if operation.starts_with("canvas.binding."){return super::canvas_bindings::execute(conn,operation,p);}
    match operation{
        "canvas.list"=>list(conn,p),
        "canvas.get"=>get(conn,util::required_str(p,"id")?),
        "canvas.create"=>save(conn,p,true),
        "canvas.update"|"canvas.rename"|"canvas.move"=>save(conn,p,false),
        "canvas.backlinks"=>super::canvas_notes::backlinks(conn,p),
        "canvas.reorder"=>reorder(conn,p),
        _=>super::canvas_conversion::execute(conn,operation,p)
    }
}
