use crate::args::{validate_uuid,Options};
use crate::error::{CliError,Result};
use serde_json::{json,Value};

#[derive(Clone,Debug,Eq,PartialEq,Ord,PartialOrd)]
pub struct Endpoint{
    pub kind:String,
    pub id:String,
    pub sub:Option<String>,
}

impl Endpoint{
    pub fn parse(raw:&str)->Result<Self>{
        let raw=raw.trim();
        if raw.to_lowercase().starts_with("aexus://"){
            let remainder=&raw[8..];
            let (authority,path)=remainder.split_once('/').ok_or_else(||CliError::usage("Entity URI is missing an ID."))?;
            let (path,fragment)=path.split_once('#').map_or((path,None),|(path,fragment)|(path,Some(fragment)));
            let (path,query)=path.split_once('?').map_or((path,""),|(path,query)|(path,query));
            let path=percent_decode(path)?;
            let id=validate_uuid(path.trim_matches('/').split('/').next().unwrap_or(""),"entity")?;
            let mut sub=None;
            let mut page=None;
            for pair in query.split('&').filter(|pair|!pair.is_empty()){
                let(key,value)=pair.split_once('=').unwrap_or((pair,""));
                let key=percent_decode(key)?.to_lowercase();
                if sub.is_none()&&matches!(key.as_str(),"sub"|"block"|"node"|"excerpt"|"paragraph"|"cell"){sub=Some(percent_decode(value)?);}
                if key=="pageid"{page=Some(percent_decode(value)?);}
            }
            if sub.is_none(){sub=fragment.map(percent_decode).transpose()?;}
            let kind=kind(&percent_decode(authority)?)?;
            if kind=="drawioDiagram"{if let(Some(page),Some(anchor))=(page,sub.as_ref()){sub=Some(format!("{page}:{anchor}"));}}
            return Ok(Self{kind,id,sub:clean_sub(sub)});
        }
        let mut parts=raw.splitn(3,':');
        let kind=kind(parts.next().unwrap_or(""))?;
        let id=validate_uuid(parts.next().ok_or_else(||CliError::usage("Use kind:<UUID> or aexus://kind/UUID."))?,"entity")?;
        Ok(Self{kind,id,sub:clean_sub(parts.next().map(str::to_owned))})
    }

    pub fn scope(options:&Options)->Result<Option<Self>>{
        if let Some(entity)=options.value("entity"){
            if options.value("kind").is_some()||options.value("id").is_some()||options.value("sub").is_some(){return Err(CliError::usage("Use --entity or --kind/--id/--sub."));}
            return Self::parse(entity).map(Some);
        }
        match(options.value("kind"),options.value("id")){
            (None,None) if options.value("sub").is_none()=>Ok(None),
            (Some(kind_raw),Some(id))=>Ok(Some(Self{kind:kind(kind_raw)?,id:validate_uuid(id,"entity")?,sub:clean_sub(options.value("sub").map(str::to_owned))})),
            _=>Err(CliError::usage("Supply both --kind and --id.")),
        }
    }

    pub fn whole_note(&self)->bool{self.kind=="note"&&self.sub.is_none()}

    pub fn matches(&self,link:&Value,side:&str,exact_sub:bool)->bool{
        let kind_key=format!("{side}Kind");
        let id_key=format!("{side}Id");
        let sub_key=format!("{side}SubId");
        link[&kind_key]==self.kind&&link[&id_key].as_str().is_some_and(|id|id.eq_ignore_ascii_case(&self.id))
            &&(!exact_sub&&self.sub.is_none()||link[&sub_key].as_str()==self.sub.as_deref())
    }

    pub fn uri(&self)->String{
        let mut uri=format!("aexus://{}/{}",self.kind,self.id);
        if let Some(sub)=&self.sub{uri.push_str("?sub=");uri.push_str(&percent_encode(sub));}
        uri
    }

    pub fn json(&self)->Value{
        let mut value=json!({"kind":self.kind,"entityId":self.id});
        if let Some(sub)=&self.sub{value["subId"]=json!(sub);}
        value
    }

    pub fn from_link(link:&Value,side:&str)->Self{
        Self{kind:link[format!("{side}Kind")].as_str().unwrap_or("note").to_owned(),
            id:link[format!("{side}Id")].as_str().unwrap_or("").to_owned(),
            sub:clean_sub(link[format!("{side}SubId")].as_str().map(str::to_owned))}
    }

    pub fn identifier(&self)->String{
        self.sub.as_ref().map_or_else(||format!("{}:{}",self.kind,self.id),|sub|format!("{}:{}:{sub}",self.kind,self.id))
    }

}

fn kind(raw:&str)->Result<String>{
    let canonical=match raw.trim().to_lowercase().as_str(){
        "note"|"notes"=>"note","page"|"blockpage"|"block_page"|"workspace"|"mission"=>"blockPage",
        "database"|"workspacedatabase"|"workspace_database"=>"workspaceDatabase","item"|"workspaceitem"|"workspace_item"=>"workspaceItem",
        "mindmap"|"mind_map"|"xmind"=>"mindMap","mindmapnode"|"mind_map_node"|"topic"=>"mindMapNode",
        "topology"|"topologymap"|"topology_map"|"map"=>"topologyMap",
        "drawio"|"drawiodiagram"|"drawio_diagram"|"diagram"|"canvas"|"pad"=>"drawioDiagram",
        _=>return Err(CliError::usage(format!("Unknown entity kind '{raw}'."))),
    };Ok(canonical.to_owned())
}

fn clean_sub(value:Option<String>)->Option<String>{value.map(|value|value.trim().to_owned()).filter(|value|!value.is_empty())}

fn percent_decode(raw:&str)->Result<String>{
    let bytes=raw.as_bytes();
    let mut result=Vec::with_capacity(bytes.len());
    let mut index=0;
    while index<bytes.len(){
        if bytes[index]==b'%'{
            let digits=bytes.get(index+1..index+3).ok_or_else(||CliError::usage("Incomplete URI escape."))?;
            let hex=std::str::from_utf8(digits).map_err(|_|CliError::usage("Invalid URI escape."))?;
            result.push(u8::from_str_radix(hex,16).map_err(|_|CliError::usage("Invalid URI escape."))?);index+=3;
        }else{result.push(bytes[index]);index+=1;}
    }
    String::from_utf8(result).map_err(|_|CliError::usage("Entity URI must contain UTF-8 text."))
}

fn percent_encode(raw:&str)->String{
    use std::fmt::Write;
    let mut result=String::new();
    for byte in raw.bytes(){
        if byte.is_ascii_alphanumeric()||matches!(byte,b'-'|b'_'|b'.'|b'~'|b'!'|b'$'|b'\''|b'('|b')'|b'*'|b'+'|b','|b';'|b':'|b'@'|b'/'|b'?'){
            result.push(char::from(byte));
        }else{let _=write!(result,"%{byte:02X}");}
    }
    result
}
