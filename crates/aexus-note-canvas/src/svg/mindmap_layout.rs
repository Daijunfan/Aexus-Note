use super::{count, field, flag, Frames, Rect};
use serde_json::Value;
use std::collections::{BTreeMap, BTreeSet};

struct Layout<'a> {
    nodes: &'a [Value],
    children: BTreeMap<String,Vec<usize>>,
    spans: BTreeMap<(usize,u64),f64>,
    visiting: BTreeSet<usize>,
    frames: Frames,
    balanced: bool,
}

impl Layout<'_> {
    fn size(&self,index:usize,root:bool)->(f64,f64) {
        let width=count(field(&self.nodes[index],"title","")) as f64*8.5+if root{54.0}else{40.0};
        (width.clamp(if root{150.0}else{120.0},240.0),if root{52.0}else{38.0})
    }
    fn kids(&self,index:usize)->Vec<usize> {
        self.children.get(field(&self.nodes[index],"id","")).cloned().unwrap_or_default()
    }
    fn span(&mut self,index:usize,minimum:f64)->f64 {
        let key=(index,minimum.to_bits());
        if let Some(span)=self.spans.get(&key){return *span;}
        if !self.visiting.insert(index){return minimum;}
        let kids=self.kids(index);
        let span=if kids.is_empty(){minimum}else{kids.into_iter().map(|child|self.span(child,minimum)).sum::<f64>().max(minimum)};
        self.visiting.remove(&index);
        self.spans.insert(key,span);
        span
    }
    fn vertical(&mut self,index:usize,center_x:f64,y:f64,root:bool) {
        let id=field(&self.nodes[index],"id","").to_owned();
        if self.frames.contains_key(&id){return;}
        let (width,height)=self.size(index,root);
        self.frames.insert(id,Rect{x:center_x-width*0.5,y,width,height});
        let kids=self.kids(index);
        let mut x=center_x-kids.iter().map(|&child|self.span(child,180.0)).sum::<f64>()*0.5;
        for child in kids {
            let span=self.span(child,180.0);
            self.vertical(child,x+span*0.5,y+height+56.0,false);
            x+=span;
        }
    }
    fn column(&mut self,kids:&[usize],x:f64,center_y:f64,direction:f64) {
        let mut y=center_y-kids.iter().map(|&child|self.span(child,54.0)).sum::<f64>()*0.5;
        for &child in kids {
            let span=self.span(child,54.0);
            self.horizontal(child,x,y+span*0.5,direction,false);
            y+=span;
        }
    }
    fn horizontal(&mut self,index:usize,x:f64,center_y:f64,direction:f64,root:bool) {
        let id=field(&self.nodes[index],"id","").to_owned();
        if self.frames.contains_key(&id){return;}
        let (width,height)=self.size(index,root);
        let origin_x=if root{x-width*0.5}else if direction>0.0{x}else{x-width};
        self.frames.insert(id,Rect{x:origin_x,y:center_y-height*0.5,width,height});
        let kids=self.kids(index);
        if root && self.balanced && kids.len()>1 {
            let right:Vec<_>=kids.iter().enumerate().filter(|(index,_)|index%2==0).map(|(_,child)|*child).collect();
            let left:Vec<_>=kids.iter().enumerate().filter(|(index,_)|index%2==1).map(|(_,child)|*child).collect();
            self.column(&right,origin_x+width+68.0,center_y,1.0);
            self.column(&left,origin_x-68.0,center_y,-1.0);
        } else {
            self.column(&kids,if direction>0.0{origin_x+width+64.0}else{origin_x-64.0},center_y,direction);
        }
    }
}

pub(super) fn frames(document:&Value,nodes:&[Value])->Frames {
    if nodes.is_empty(){return Frames::new();}
    let mut children:BTreeMap<String,Vec<usize>>=BTreeMap::new();
    for (index,node) in nodes.iter().enumerate(){
        if let Some(parent)=node["parentId"].as_str(){children.entry(parent.to_owned()).or_default().push(index);}
    }
    let root=nodes.iter().position(|node|node["parentId"].as_str().is_none()&&!flag(node,"isFloating")).unwrap_or(0);
    let mut layout=Layout{nodes,children,spans:BTreeMap::new(),visiting:BTreeSet::new(),frames:Frames::new(),balanced:field(document,"structure","mindMap")=="mindMap"};
    if field(document,"structure","mindMap")=="orgChart" || matches!(field(document,"direction","LR"),"TB"|"BT") {
        layout.vertical(root,0.0,0.0,true);
    } else {
        layout.horizontal(root,0.0,0.0,if field(document,"direction","LR")=="RL"{-1.0}else{1.0},true);
    }
    for (floating_index,(index,node)) in nodes.iter().enumerate().filter(|(_,node)|node["parentId"].as_str().is_none()&&flag(node,"isFloating")).enumerate(){
        let (width,height)=layout.size(index,false);
        let x=node["frame"]["x"].as_f64().filter(|x|x.is_finite()).unwrap_or(260.0);
        let y=node["frame"]["y"].as_f64().filter(|y|y.is_finite()).unwrap_or(-180.0-floating_index as f64*70.0);
        layout.frames.insert(field(node,"id","").to_owned(),Rect{x,y,width,height});
        for (child_index,child) in layout.kids(index).into_iter().enumerate(){
            let (child_width,child_height)=layout.size(child,false);
            layout.frames.insert(field(&nodes[child],"id","").to_owned(),Rect{x:x+width+48.0,y:y+child_index as f64*48.0,width:child_width,height:child_height});
        }
    }
    layout.frames
}
