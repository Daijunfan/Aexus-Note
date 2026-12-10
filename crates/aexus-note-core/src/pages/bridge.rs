use super::{array,blocks,boolean,create,get,markdown,required,save,string};
use crate::{Error,Result};
use rusqlite::Connection;
use serde_json::{json,Value};
use unicode_segmentation::UnicodeSegmentation;

fn active(conn:&Connection,id:&str)->Result<Value>{
    let page=get(conn,id)?;
    if boolean(&page,"isDeleted",false){return Err(Error::Message(format!("Block page not found: {id}")));}
    Ok(page)
}

pub(super) fn link(conn:&Connection,page_id:&str,kind:&str,id:&str,relation:&str)->Result<()>{
    crate::studios::execute(conn,"crosslink.create",&json!({
        "sourceKind":"blockPage","sourceId":page_id,"sourceSubId":null,
        "targetKind":kind,"targetId":id,"targetSubId":null,"relationType":relation
    }))?;
    Ok(())
}

pub(super) fn sync_note(conn:&Connection,payload:&Value)->Result<Value>{
    let mut page=active(conn,required(payload,"id")?)?;
    let page_id=required(&page,"id")?.to_owned();
    let stable_id=crate::workspace::views::stable_id(&format!("block-page-note:{}",page_id.to_uppercase()));
    let mut existing=None;
    for id in [string(&page,"linkedNoteId"),Some(stable_id.as_str())].into_iter().flatten(){
        let exists:bool=conn.query_row("SELECT EXISTS(SELECT 1 FROM notes WHERE id=?1)",[id],|r|r.get(0))?;
        if exists{existing=Some(crate::notes::get(conn,id)?);break;}
    }
    let document=markdown::to_document(&page);
    let note=if let Some(current)=existing.as_ref().filter(|note|!boolean(note,"isDeleted",false)){
        if boolean(current,"isLocked",false){return Err(Error::Message("Unlock the linked note before syncing this page".into()));}
        crate::notes::save_document(conn,required(current,"id")?,&document)?
    }else{
        let folder=if let Some(folder)=string(&page,"folderId").or_else(||string(payload,"fallbackFolderId")){
            folder.to_owned()
        }else{crate::notes::default_folder(conn)?};
        let id=if existing.is_none(){stable_id}else{crate::util::new_id()};
        crate::notes::execute(conn,"note.create",&json!({"id":id,"folderId":folder,"document":document}))?
    };
    page["linkedNoteId"]=note["id"].clone();save(conn,&page)?;
    for relation in ["synced","reference"]{link(conn,&page_id,"note",required(&note,"id")?,relation)?;}
    Ok(note)
}

pub(super) fn import_note(conn:&Connection,payload:&Value)->Result<Value>{
    let id=string(payload,"noteId").or_else(||string(payload,"id")).ok_or_else(||Error::Message("Missing noteId".into()))?;
    let note=crate::notes::get(conn,id)?;
    if boolean(&note,"isDeleted",false){return Err(Error::Message(format!("Note not found: {id}")));}
    if boolean(&note,"isLocked",false){return Err(Error::Message("Unlock and remove the note lock before converting it to a page".into()));}
    let tags=array(&note,"tags").iter().filter_map(Value::as_str).collect::<Vec<_>>().join(", ");
    let properties=if tags.is_empty(){json!({})}else{json!({"Tags":tags})};
    let page=create(conn,&json!({
        "title":note["title"],"folderId":note["folderId"],"linkedNoteId":id,"isFavorite":note["isPinned"],
        "icon":if boolean(&note,"isPinned",false){"pin.fill"}else{"doc.richtext"},"coverStyle":"paper",
        "blocks":markdown::from_document(&note["document"],string(&note,"title").unwrap_or("")),
        "properties":properties,"parentPageId":payload.get("parentPageId")
    }))?;
    link(conn,required(&page,"id")?,"note",id,"derivedFrom")?;
    Ok(page)
}

const COLORS:[&str;7]=["#007AFF","#AF52DE","#00C7BE","#34C759","#FF9500","#FF2D55","#5856D6"];

struct MapCompiler<'a>{
    page_id:&'a str,
    root:String,
    now:f64,
    nodes:Vec<Value>,
    sections:Vec<(usize,String)>,
    branches:usize,
}

impl MapCompiler<'_>{
    fn node(&self,parent:Option<&str>,title:&str,order:usize)->Value{
        json!({"id":crate::util::new_id(),"parentId":parent,"title":title,"noteText":"","labels":[],
            "isCollapsed":false,"sortOrder":order,"preferredSide":"auto","linkedBlockPageId":self.page_id,
            "createdAt":self.now,"updatedAt":self.now})
    }
    fn append(&mut self,items:&[Value],forced:Option<&str>,inherited:Option<&str>){
        for (index,block) in items.iter().enumerate(){
            let kind=string(block,"type").unwrap_or("paragraph");
            if ["divider","tableOfContents"].contains(&kind){continue;}
            if kind=="columnList"{
                for (column_index,column) in array(block,"columns").iter().enumerate(){
                    let color=inherited.unwrap_or(COLORS[(self.branches+column_index)%COLORS.len()]).to_owned();
                    let parent=forced.map(str::to_owned).unwrap_or_else(||self.sections.last().map(|(_,id)|id.clone()).unwrap_or_else(||self.root.clone()));
                    let mut node=self.node(Some(&parent),&format!("分栏 {}",column_index+1),index*10+column_index);
                    node["colorHex"]=json!(color);
                    let id=string(&node,"id").unwrap_or("").to_owned();self.nodes.push(node);
                    self.append(&array(column,"blocks"),Some(&id),Some(&color));
                }
                continue;
            }
            if kind=="syncedBlock"{self.append(&array(block,"children"),forced,inherited);continue;}
            let raw=blocks::own_text(block).trim().to_owned();
            if raw.is_empty()&&array(block,"children").is_empty(){continue;}
            let level=match kind{"heading1"=>Some(1),"heading2"=>Some(2),"heading3"=>Some(3),_=>None};
            if forced.is_none(){
                if let Some(level)=level{
                    while self.sections.len()>1&&self.sections.last().is_some_and(|(current,_)|*current>=level){self.sections.pop();}
                }
            }
            let parent=forced.map(str::to_owned).unwrap_or_else(||self.sections.last().map(|(_,id)|id.clone()).unwrap_or_else(||self.root.clone()));
            let color=if parent==self.root{
                let color=COLORS[self.branches%COLORS.len()];self.branches+=1;color.to_owned()
            }else{inherited.unwrap_or(COLORS[self.branches.saturating_sub(1)%COLORS.len()]).to_owned()};
            let title=if raw.is_empty(){display_name(kind).to_owned()}else{raw.graphemes(true).take(120).collect()};
            let mut node=self.node(Some(&parent),&title,self.nodes.len());
            node["noteText"]=json!(if raw.graphemes(true).count()>120{raw.as_str()}else{""});
            node["colorHex"]=json!(color);
            node["marker"]=match kind{"todo"=>json!(if boolean(block,"isChecked",false){"task100"}else{"task0"}),"callout"=>json!("idea"),_=>Value::Null};
            node["hyperlinkURL"]=block.get("bookmarkURL").cloned().unwrap_or(Value::Null);
            if kind=="equation"{node["equationLatex"]=json!(raw);}
            let id=string(&node,"id").unwrap_or("").to_owned();self.nodes.push(node);
            if forced.is_none(){
                if let Some(level)=level{self.sections.push((level,id.clone()));}
            }
            self.append(&array(block,"children"),Some(&id),Some(&color));
        }
    }
}

pub(super) fn generate_map(conn:&Connection,payload:&Value)->Result<Value>{
    let mut page=active(conn,required(payload,"id")?)?;
    let page_id=required(&page,"id")?.to_owned();
    let root=crate::util::new_id();let now=crate::util::now();
    let title=string(&page,"title").filter(|s|!s.trim().is_empty()).unwrap_or("Untitled").trim().to_owned();
    let mut compiler=MapCompiler{page_id:&page_id,root:root.clone(),now,nodes:Vec::new(),sections:vec![(0,root.clone())],branches:0};
    let mut root_node=compiler.node(None,&title,0);root_node["id"]=json!(root);
    root_node["noteText"]=json!(page["properties"]["_description"].as_str().unwrap_or(""));
    root_node["linkedNoteId"]=page["linkedNoteId"].clone();compiler.nodes.push(root_node);
    compiler.append(&array(&page,"blocks"),None,None);
    if compiler.nodes.len()==1{
        for (index,title) in ["核心目标","关键要点","下一步行动"].into_iter().enumerate(){
            let mut node=compiler.node(Some(&root),title,index+1);node["colorHex"]=json!(COLORS[index]);compiler.nodes.push(node);
        }
    }
    let map=crate::studios::execute(conn,"mindmap.create",&json!({
        "title":title,"icon":"arrow.triangle.branch","folderId":page["folderId"],"rootNodeId":root,"nodes":compiler.nodes,
        "structureRaw":"mindMap","themeId":"classicPaper","linkedNoteId":page["linkedNoteId"],"isFavorite":page["isFavorite"],
        "createdAt":now,"updatedAt":now
    }))?;
    let map_id=required(&map,"id")?;
    let mut block=blocks::paragraph(string(&map,"title").unwrap_or(&title));
    block["type"]=json!("mindMapEmbed");block["embeddedEntityId"]=json!(map_id);
    block["metadata"]=json!({"summary":format!("{} 个主题节点",array(&map,"nodes").len())});
    let mut body=array(&page,"blocks");body.push(block);page["blocks"]=Value::Array(body);save(conn,&page)?;
    for relation in ["compiledTo","reference"]{link(conn,&page_id,"mindMap",map_id,relation)?;}
    Ok(map)
}

fn display_name(kind:&str)->&str{
    match kind{
        "heading1"=>"Heading 1","heading2"=>"Heading 2","heading3"=>"Heading 3","todo"=>"To-do",
        "bulletList"=>"Bulleted List","numberedList"=>"Numbered List","toggle"=>"Toggle","callout"=>"Callout",
        "quote"=>"Quote","codeBlock"=>"Code","equation"=>"Equation","subpageLink"=>"Page Link",
        "inlineDatabase"=>"Inline Database","mindMapEmbed"=>"Mind Map","bookmark"=>"Bookmark","simpleTable"=>"Table",
        _=>"Text"
    }
}
