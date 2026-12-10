use super::{field, flag, header, mindmap_layout, prefix, rectangle, text, Rect, BRANCH_COLORS};
use crate::xml;
use serde_json::Value;

pub(super) fn render(document:&Value,dark:bool)->String {
    let nodes=xml::flattened_nodes(document);
    if nodes.is_empty() {
        return format!("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"240\" height=\"120\"><rect width=\"240\" height=\"120\" fill=\"{}\"/></svg>",if dark{"#18181B"}else{"#FFFFFF"});
    }
    let frames=mindmap_layout::frames(document,&nodes);
    let rects:Vec<_>=frames.values().copied().collect();
    let root_fill=if dark{"#334155"}else{"#1E293B"};
    let mut output=header(&rects,48.0,(280,160),if dark{"#18181B"}else{"#FAF9F6"},"");
    for boundary in document["boundaries"].as_array().into_iter().flatten(){
        let rects:Vec<_>=boundary["nodeIds"].as_array().into_iter().flatten().filter_map(|id|id.as_str().and_then(|id|frames.get(id))).copied().collect();
        if rects.is_empty(){continue;}
        let x=rects.iter().map(|r|r.x).reduce(f64::min).unwrap_or(0.0)-12.0;
        let y=rects.iter().map(|r|r.y).reduce(f64::min).unwrap_or(0.0)-22.0;
        let width=rects.iter().map(|r|r.x+r.width).reduce(f64::max).unwrap_or(0.0)+12.0-x;
        let height=rects.iter().map(|r|r.y+r.height).reduce(f64::max).unwrap_or(0.0)+12.0-y;
        let color=field(boundary,"colorHex","#3B82F6");
        let extra=if flag(boundary,"isDashed"){" stroke-dasharray=\"6 4\""}else{""};
        output.push_str(&rectangle(Rect{x,y,width,height},12,&format!("{color}18"),color,"1.5",extra));
        output.push_str(&text(x+10.0,y+15.0,field(boundary,"title",""),color,11,Some(600),false));
    }
    let root_id=nodes.iter().find(|node|node["parentId"].as_str().is_none()&&!flag(node,"isFloating")).map(|node|field(node,"id","")).unwrap_or_else(||field(&nodes[0],"id",""));
    for (index,node) in nodes.iter().enumerate(){
        let Some(parent_id)=node["parentId"].as_str() else{continue;};
        let Some(parent)=frames.get(parent_id) else{continue;};
        let Some(child)=frames.get(field(node,"id","")) else{continue;};
        let left=child.x+child.width*0.5<parent.x+parent.width*0.5;
        let sx=if left{parent.x}else{parent.x+parent.width};
        let sy=parent.y+parent.height*0.5;
        let tx=if left{child.x+child.width}else{child.x};
        let ty=child.y+child.height*0.5;
        let mx=(sx+tx)*0.5;
        let color=field(node,"colorHex",BRANCH_COLORS[index%BRANCH_COLORS.len()]);
        output.push_str(&format!("<path d=\"M {} {} C {} {}, {} {}, {} {}\" fill=\"none\" stroke=\"{}\" stroke-width=\"2.2\" stroke-linecap=\"round\"/>",
            sx as i64,sy as i64,mx as i64,sy as i64,mx as i64,ty as i64,tx as i64,ty as i64,xml::escape_attribute(color)));
    }
    for edge in document["edges"].as_array().into_iter().flatten(){
        let Some(source)=frames.get(field(edge,"sourceId","")) else{continue;};
        let Some(target)=frames.get(field(edge,"targetId","")) else{continue;};
        let (sx,sy)=source.center(); let (tx,ty)=target.center();
        let cx=(sx+tx)*0.5+edge["bendX"].as_f64().unwrap_or(0.0);
        let cy=(sy+ty)*0.5+edge["bendY"].as_f64().unwrap_or(-40.0);
        let stroke=field(edge,"colorHex","#F97316");
        output.push_str(&format!("<path d=\"M {} {} Q {} {}, {} {}\" fill=\"none\" stroke=\"{}\" stroke-width=\"1.8\" stroke-dasharray=\"5 4\"/>",
            sx as i64,sy as i64,cx as i64,cy as i64,tx as i64,ty as i64,xml::escape_attribute(stroke)));
        if !field(edge,"label","").is_empty(){output.push_str(&text(cx,cy-4.0,field(edge,"label",""),stroke,11,None,true));}
    }
    for (index,node) in nodes.iter().enumerate(){
        let Some(&rect)=frames.get(field(node,"id","")) else{continue;};
        let root=field(node,"id","")==root_id;
        let accent=field(node,"colorHex",BRANCH_COLORS[index%BRANCH_COLORS.len()]);
        let fill=if root{root_fill}else if dark{"#27272A"}else{"#FFFFFF"};
        let stroke=if root{root_fill}else{accent};
        output.push_str(&rectangle(rect,if root{12}else{8},fill,stroke,"2",""));
        let color=if root{"#FFFFFF"}else if dark{"#F4F4F5"}else{"#0F172A"};
        output.push_str(&text(rect.x+rect.width*0.5,rect.y+rect.height*0.5+4.0,&prefix(field(node,"title",""),32),color,if root{14}else{12},Some(if root{700}else{500}),true));
    }
    output.push_str("</svg>");
    output
}
