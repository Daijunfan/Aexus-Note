use serde_json::{json, Value};
use crate::{dsl, svg, xml};

fn string_field<'a>(payload:&'a Value,keys:&[&str])->Option<&'a str>{
    keys.iter().find_map(|key|payload.get(key).and_then(Value::as_str))
}

fn xml_input(payload:&Value)->Result<&str,String>{
    payload.as_str().or_else(||string_field(payload,&["xml","xmlContent"])).ok_or_else(||"Expected an XML string in 'xml'.".to_owned())
}

pub(crate) fn document(payload:&Value)->Result<Value,String>{
    if let Some(document)=payload.get("document"){
        if !document.is_object(){return Err("'document' must be a CanvasDSLDocument object.".to_owned());}
        return dsl::validate_document(document);
    }
    if let Some(mindmap)=payload.get("mindmap"){
        return dsl::decode_mindmap(mindmap);
    }
    if payload.get("nodes").is_some() && payload.get("kind").is_some(){return dsl::validate_document(payload);}
    if let Some(source)=payload.as_str().or_else(||string_field(payload,&["source","dsl","text"])){return dsl::parse(source);}
    if let Some(xml)=string_field(payload,&["xml","xmlContent"]){return xml::decode(xml,&[]);}
    Err("Expected 'source', 'document', 'mindmap', or 'xml'.".to_owned())
}

fn target_kind(payload:&Value)->Result<Option<&str>,String>{
    let target=string_field(payload,&["targetKind","kind","to"]);
    match target{
        None=>Ok(None),
        Some("diagram"|"drawio"|"pad")=>Ok(Some("diagram")),
        Some("mindmap"|"mindMap")=>Ok(Some("mindmap")),
        Some(value)=>Err(format!("Unsupported Canvas kind '{value}'.")),
    }
}

fn converted(payload:&Value)->Result<Value,String>{
    let document=document(payload)?;
    match target_kind(payload)?{
        Some(kind) if document["kind"].as_str()!=Some(kind)=>dsl::convert(&document,kind),
        _=>Ok(document),
    }
}

pub(crate) fn compile(payload:&Value)->Result<Value,String>{
    let mut document=converted(payload)?;
    if let Some(id)=payload.get("existingId"){document["existingId"]=id.clone();}
    let source=dsl::format(&document)?;
    if document["kind"].as_str()==Some("mindmap"){
        Ok(json!({"dsl":source,"document":document,"mindmap":dsl::encode_mindmap(&document)?}))
    }else{
        let output=if let Some(existing)=string_field(payload,&["existingXml","baselineXml"]){xml::apply(&document,existing)?}else{xml::encode(&document)?};
        Ok(json!({"dsl":source,"document":document,"xml":output}))
    }
}

pub(crate) fn convert(payload:&Value)->Result<Value,String>{
    let document=converted(payload)?;
    Ok(json!({"dsl":dsl::format(&document)?,"document":document}))
}

pub(crate) fn render(payload:&Value)->Result<Value,String>{
    let document=document(payload)?;
    let dark=payload.get("isDark").or_else(||payload.get("dark")).and_then(Value::as_bool).unwrap_or(false);
    Ok(json!({"svg":svg::render(&document,dark)?}))
}

pub(crate) fn decode_xml(payload:&Value)->Result<Value,String>{
    let bindings=payload.get("noteBindings").and_then(Value::as_array).map(Vec::as_slice).unwrap_or(&[]);
    xml::decode(xml_input(payload)?,bindings)
}

pub(crate) fn encode_xml(payload:&Value)->Result<Value,String>{
    let document=document(payload)?;
    let output=if let Some(existing)=string_field(payload,&["existingXml","baselineXml"]){xml::apply(&document,existing)?}else{xml::encode(&document)?};
    Ok(json!({"xml":output}))
}

pub(crate) fn decode_mindmap(payload:&Value)->Result<Value,String>{
    dsl::decode_mindmap(payload.get("mindmap").unwrap_or(payload))
}

pub(crate) fn encode_mindmap(payload:&Value)->Result<Value,String>{
    let mut document=document(payload)?;
    if document["kind"].as_str()!=Some("mindmap"){document=dsl::convert(&document,"mindmap")?;}
    if let Some(id)=payload.get("existingId").or_else(||payload.get("id")){document["existingId"]=id.clone();}
    Ok(json!({"mindmap":dsl::encode_mindmap(&document)?}))
}
