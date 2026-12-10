use serde_json::{json, Value};
use std::collections::HashMap;

#[derive(Clone, Copy, Default)]
pub(super) struct Point {
    pub x: f64,
    pub y: f64,
}

#[derive(Clone, Copy)]
pub(super) struct Bounds {
    pub width: f64,
    pub height: f64,
}

impl Bounds {
    pub fn center(self) -> Point {
        Point { x: self.width * 0.5, y: self.height * 0.5 }
    }
}

pub(super) struct Node {
    pub raw: Value,
    pub id: String,
    pub degree: usize,
    pub pinned: bool,
    pub fixed: bool,
    pub position: Point,
    pub velocity: Point,
    pub depth: Option<usize>,
}

impl Node {
    pub fn read(raw: Value) -> Result<Self, String> {
        let id = raw.get("id").and_then(Value::as_str).ok_or("Graph nodes require string ids")?.to_owned();
        let position = raw.get("position").unwrap_or(&raw);
        let velocity = raw.get("velocity").unwrap_or(&Value::Null);
        Ok(Self {
            id,
            degree: raw.get("degree").and_then(Value::as_u64).unwrap_or(0) as usize,
            pinned: raw.get("isPinned").and_then(Value::as_bool).unwrap_or(false),
            fixed: raw.get("isFixed").and_then(Value::as_bool).unwrap_or(false),
            position: Point { x: number(position, "x", 0.0), y: number(position, "y", 0.0) },
            velocity: Point { x: number(velocity, "dx", number(velocity, "x", 0.0)), y: number(velocity, "dy", number(velocity, "y", 0.0)) },
            depth: raw.get("hierarchyDepth").and_then(Value::as_u64).map(|value| value as usize),
            raw,
        })
    }

    pub fn radius(&self) -> f64 {
        ((if self.pinned { 10.5 } else { 8.5 }) + ((self.degree as f64).sqrt() * 3.2).min(13.5)).clamp(8.0, 24.0)
    }

    pub fn output(mut self) -> Value {
        self.raw["position"] = json!({"x":self.position.x,"y":self.position.y});
        self.raw["x"] = json!(self.position.x);
        self.raw["y"] = json!(self.position.y);
        self.raw["velocity"] = json!({"dx":self.velocity.x,"dy":self.velocity.y});
        self.raw["degree"] = json!(self.degree);
        self.raw["radius"] = json!(self.radius());
        if let Some(depth) = self.depth {
            self.raw["hierarchyDepth"] = json!(depth);
        }
        self.raw
    }
}

pub(super) struct Edge {
    pub id: String,
    pub source: usize,
    pub target: usize,
    pub explicit: bool,
    pub weight: f64,
}

pub(super) fn number(value: &Value, key: &str, default: f64) -> f64 {
    value.get(key).and_then(Value::as_f64).filter(|value| value.is_finite()).unwrap_or(default)
}

pub(super) fn edge_endpoints(edge: &Value) -> Option<(&str, &str)> {
    let source = ["sourceId", "sourceNodeId", "source"].iter().find_map(|key| edge.get(key).and_then(Value::as_str))?;
    let target = ["targetId", "targetNodeId", "target"].iter().find_map(|key| edge.get(key).and_then(Value::as_str))?;
    Some((source, target))
}

pub(super) fn edges(raw: &[Value], nodes: &mut [Node]) -> Vec<Edge> {
    let indices: HashMap<_, _> = nodes.iter().enumerate().map(|(index, node)| (node.id.as_str(), index)).collect();
    let mut resolved = Vec::new();
    let mut degrees = vec![0; nodes.len()];
    for edge in raw {
        let Some((source_id, target_id)) = edge_endpoints(edge) else { continue };
        let (Some(&source), Some(&target)) = (indices.get(source_id), indices.get(target_id)) else { continue };
        if source == target {
            continue;
        }
        let explicit = edge.get("kind").and_then(Value::as_str).unwrap_or("explicitLink") == "explicitLink";
        let id = edge.get("id").and_then(Value::as_str).map(str::to_owned).unwrap_or_else(|| {
            if explicit { format!("link:{source_id}->{target_id}") }
            else if source_id <= target_id { format!("tag:{source_id}<->{target_id}") }
            else { format!("tag:{target_id}<->{source_id}") }
        });
        resolved.push(Edge { id, source, target, explicit, weight: number(edge, "weight", 1.0) });
        degrees[source] += 1;
        degrees[target] += 1;
    }
    for (node, degree) in nodes.iter_mut().zip(degrees) {
        if node.raw.get("degree").is_none() {
            node.degree = degree;
        }
    }
    resolved
}

pub(super) fn adjacency(edges: &[Edge], count: usize) -> Vec<Vec<usize>> {
    let mut result = vec![Vec::new(); count];
    for edge in edges {
        result[edge.source].push(edge.target);
        result[edge.target].push(edge.source);
    }
    result
}

pub(super) fn hash_unit(seed: &str) -> f64 {
    let hash = seed.as_bytes().iter().fold(0xcbf29ce484222325u64, |hash, byte| {
        (hash ^ u64::from(*byte)).wrapping_mul(0x100000001b3)
    });
    (hash & 0x001f_ffff_ffff_ffff) as f64 / 0x0020_0000_0000_0000u64 as f64
}

pub(super) fn uuid_seed(id: &str) -> String {
    uuid::Uuid::parse_str(id).map_or_else(|_| id.to_owned(), |id| id.to_string().to_uppercase())
}

pub(super) struct Options {
    pub bounds: Bounds,
    pub iterations: usize,
    pub alpha: f64,
    pub prepare: bool,
    pub preserve: bool,
    pub center_id: Option<String>,
}

pub(super) struct Outcome {
    pub alpha: f64,
    pub energy: f64,
    pub settled: bool,
    pub parents: HashMap<String, String>,
}
