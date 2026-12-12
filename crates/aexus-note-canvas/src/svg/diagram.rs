use super::{field, flag, header, prefix, rectangle, text, Frames, Rect};
use crate::xml;
use serde_json::Value;

const PALETTE: [(&str,&str,&str);6] = [
    ("#EFF6FF","#2563EB","#1E3A8A"),("#ECFDF5","#059669","#064E3B"),("#F5F3FF","#7C3AED","#4C1D95"),
    ("#FFF7ED","#EA580C","#7C2D12"),("#F0FDFA","#0D9488","#134E4A"),("#FDF2F8","#DB2777","#831843"),
];

fn anchors(source:Rect,target:Rect,direction:&str)->(f64,f64,f64,f64) {
    match direction {
        "RL"=>(source.x,source.y+source.height*0.5,target.x+target.width,target.y+target.height*0.5),
        "TB"=>(source.x+source.width*0.5,source.y+source.height,target.x+target.width*0.5,target.y),
        "BT"=>(source.x+source.width*0.5,source.y,target.x+target.width*0.5,target.y+target.height),
        _=>(source.x+source.width,source.y+source.height*0.5,target.x,target.y+target.height*0.5),
    }
}

pub(super) fn render(document:&Value,dark:bool)->Result<String,String> {
    let document=crate::diagram_layout::resolve(document)?;
    let first_page=document["pages"].as_array().and_then(|pages|pages.first()).and_then(|page|page["id"].as_str()).unwrap_or("page-1");
    let vertices=crate::diagram_layout::vertices(&document,first_page,first_page);
    let parents:std::collections::HashSet<_>=vertices.iter().filter_map(|item|item.parent).collect();
    let edges=document["edges"].as_array().into_iter().flatten().filter(|edge|field(edge,"pageId",first_page)==first_page);
    let mut frames=Frames::new();
    for item in &vertices {
        let parent=item.parent.and_then(|id|frames.get(id));
        let mut rect=Rect::frame(item.raw,[80.0,80.0,180.0,64.0]);
        let frame=&item.raw["frame"];
        if let Some(parent)=parent.filter(|_|flag(frame,"relative")) {
            rect.x=rect.x*parent.width+frame["offsetX"].as_f64().unwrap_or(0.0);
            rect.y=rect.y*parent.height+frame["offsetY"].as_f64().unwrap_or(0.0);
        }
        frames.insert(item.id.to_owned(),rect.offset(parent));
    }
    let rects:Vec<_>=frames.values().copied().collect();
    let edge_stroke=if dark{"#94A3B8"}else{"#475569"};
    let label_color=if dark{"#E2E8F0"}else{"#334155"};
    let defs=format!("<defs><marker id=\"aexusArrow\" viewBox=\"0 0 10 10\" refX=\"9\" refY=\"5\" markerWidth=\"7\" markerHeight=\"7\" orient=\"auto-start-reverse\"><path d=\"M 0 1 L 10 5 L 0 9 z\" fill=\"{edge_stroke}\"/></marker></defs>");
    let mut output=header(&rects,32.0,(240,140),if dark{"#18181B"}else{"#FFFFFF"},&defs);
    let mut leaves=String::new();
    let mut index=0;
    for item in vertices {
        let rect=frames[item.id];
        if item.group {
            let group=item.raw;
            output.push_str(&rectangle(rect,10,if dark{"#20222A"}else{field(group,"fillHex","#F8FAFC")},field(group,"strokeHex",if dark{"#475569"}else{"#94A3B8"}),"1.5"," stroke-dasharray=\"6 3\""));
            output.push_str(&text(rect.x+12.0,rect.y+20.0,field(group,"label",""),if dark{"#E2E8F0"}else{"#1E293B"},12,Some(600),false));
            continue;
        }
        let node=item.raw;
        let container=parents.contains(item.id);
        let output=if container {&mut output} else {&mut leaves};
        let swatch=PALETTE[index%PALETTE.len()];
        let fill=if dark{"#27272A"}else{field(node,"fillHex",swatch.0)};
        let stroke=field(node,"strokeHex",swatch.1);
        let font=if dark{"#F4F4F5"}else{field(node,"fontColorHex",swatch.2)};
        let shape=field(node,"shape","").to_lowercase();
        if shape=="diamond" {
            let (cx,cy)=rect.center();
            let points=format!("{},{} {},{} {},{} {},{}",cx as i64,rect.y as i64,(rect.x+rect.width) as i64,cy as i64,cx as i64,(rect.y+rect.height) as i64,rect.x as i64,cy as i64);
            output.push_str(&format!("<polygon points=\"{points}\" fill=\"{}\" stroke=\"{}\" stroke-width=\"2\"/>",xml::escape_attribute(fill),xml::escape_attribute(stroke)));
        } else {
            let radius=if shape=="capsule"||shape=="ellipse"{(rect.height*0.5).min(32.0) as i64}else if shape=="rect"||shape=="rectangle"{2}else{10};
            output.push_str(&rectangle(rect,radius,fill,stroke,"2",""));
        }
        output.push_str(&text((rect.x+rect.width*0.5).round(),(rect.y+if container {20.0} else {rect.height*0.5+4.0}).round(),&prefix(field(node,"title",""),34),font,13,Some(600),true));
        index+=1;
    }
    let direction=field(&document,"direction","LR");
    for edge in edges {
        let source=field(edge,"sourceId",""); let target=field(edge,"targetId","");
        let Some(&source)=frames.get(source) else{continue;};
        let Some(&target)=frames.get(target) else{continue;};
        let (sx,sy,tx,ty)=anchors(source,target,direction);
        let mx=(sx+tx)*0.5; let my=(sy+ty)*0.5;
        let path=if direction=="TB"||direction=="BT" {
            format!("M {} {} C {} {}, {} {}, {} {}",sx as i64,sy as i64,sx as i64,my as i64,tx as i64,my as i64,tx as i64,ty as i64)
        } else {
            format!("M {} {} C {} {}, {} {}, {} {}",sx as i64,sy as i64,mx as i64,sy as i64,mx as i64,ty as i64,tx as i64,ty as i64)
        };
        let dash=if flag(edge,"isDashed"){" stroke-dasharray=\"6 4\""}else{""};
        let marker=if field(edge,"arrow","")=="none"{""}else{" marker-end=\"url(#aexusArrow)\""};
        output.push_str(&format!("<path d=\"{path}\" fill=\"none\" stroke=\"{}\" stroke-width=\"2\"{dash}{marker}/>",xml::escape_attribute(field(edge,"colorHex",edge_stroke))));
        if !field(edge,"label","").is_empty(){output.push_str(&text(mx,my-6.0,field(edge,"label",""),label_color,11,None,true));}
    }
    output.push_str(&leaves);
    output.push_str("</svg>");
    Ok(output)
}
