//! Radial hop rings and the balanced tree preview from GraphModels.swift.
mod tree;

use super::model::{adjacency, hash_unit, number, uuid_seed, Edge, Node, Options, Outcome, Point};
use serde_json::Value;
use std::collections::{BTreeMap, HashMap};

fn root_index(nodes: &[Node], center: Option<&str>) -> usize {
    center.and_then(|id| nodes.iter().position(|node| node.id == id)).unwrap_or_else(|| {
        (0..nodes.len()).min_by(|&left, &right| {
            nodes[right].degree.cmp(&nodes[left].degree).then_with(|| nodes[left].id.cmp(&nodes[right].id))
        }).unwrap_or(0)
    })
}

fn radial(nodes: &mut [Node], edges: &[Edge], options: &Options) -> Vec<Point> {
    let center = options.bounds.center();
    if nodes.is_empty() {
        return Vec::new();
    }
    let root = root_index(nodes, options.center_id.as_deref());
    let mut depths: Vec<Option<usize>> = if nodes.iter().all(|node| node.depth.is_some()) {
        nodes.iter().map(|node| node.depth).collect()
    } else {
        let neighbors = adjacency(edges, nodes.len());
        let mut depths = vec![None; nodes.len()];
        depths[root] = Some(0);
        let mut queue = vec![root];
        let mut head = 0;
        while head < queue.len() {
            let index = queue[head];
            head += 1;
            let depth = depths[index].unwrap_or(0);
            for &neighbor in &neighbors[index] {
                if depths[neighbor].is_none() {
                    depths[neighbor] = Some(depth + 1);
                    queue.push(neighbor);
                }
            }
        }
        depths
    };
    let maximum = depths.iter().flatten().copied().max().unwrap_or(0);
    let mut rings: BTreeMap<usize, Vec<usize>> = BTreeMap::new();
    for (index, depth) in depths.iter_mut().enumerate() {
        let depth = depth.get_or_insert(maximum + 1);
        nodes[index].depth = Some(*depth);
        rings.entry(*depth).or_default().push(index);
    }
    let spacing = (options.bounds.width.min(options.bounds.height) * 0.19).max(56.0);
    let mut targets = vec![center; nodes.len()];
    for (ring, mut indices) in rings {
        indices.sort_by(|&left, &right| nodes[left].id.cmp(&nodes[right].id));
        let count = indices.len().max(1) as f64;
        if ring == 0 {
            continue;
        }
        let radius = spacing * ring as f64;
        let phase = ring as f64 * 0.35;
        for (index, node) in indices.into_iter().enumerate() {
            let angle = phase + index as f64 / count * std::f64::consts::TAU;
            targets[node] = Point { x: center.x + angle.cos() * radius, y: center.y + angle.sin() * radius };
        }
    }
    targets
}

pub(super) fn run(nodes: &mut [Node], edges: &[Edge], options: &Options, payload: &Value, is_tree: bool) -> Outcome {
    if nodes.is_empty() {
        return Outcome { alpha: options.alpha, energy: 0.0, settled: true, parents: HashMap::new() };
    }
    let (targets, parents) = if is_tree {
        tree::targets(nodes, edges, options)
    } else {
        (radial(nodes, edges, options), HashMap::new())
    };
    let mut alpha = options.alpha;
    let mut jitter_alpha = number(payload, "reheatAlpha", 0.0).clamp(0.0, 1.0);
    if jitter_alpha > 0.0 {
        jitter_alpha = jitter_alpha.max(0.05);
        alpha = alpha.max(jitter_alpha);
    }
    let generation = payload.get("reheatGeneration").and_then(Value::as_u64).unwrap_or(1);
    let mut energy = 0.0;
    for _ in 0..options.iterations {
        let mut total = 0.0;
        for (node, target) in nodes.iter_mut().zip(&targets) {
            if node.fixed {
                node.velocity = Point::default();
                continue;
            }
            let mut vx = node.velocity.x;
            let mut vy = node.velocity.y;
            if jitter_alpha > 0.0 {
                let id = uuid_seed(&node.id);
                let seed = format!("{id}#{}#{generation}", if is_tree { "mindmap" } else { "radial" });
                if is_tree {
                    vx += (hash_unit(&(seed.clone() + "#x")) - 0.5) * 32.0 * jitter_alpha;
                    vy += (hash_unit(&(seed + "#y")) - 0.5) * 36.0 * jitter_alpha;
                } else {
                    let angle = hash_unit(&seed) * std::f64::consts::TAU;
                    let magnitude = (18.0 + hash_unit(&(seed + "#m")) * 16.0) * jitter_alpha;
                    vx += angle.cos() * magnitude;
                    vy += angle.sin() * magnitude;
                }
            }
            vx = (vx + (target.x - node.position.x) * 0.28) * 0.62;
            vy = (vy + (target.y - node.position.y) * 0.28) * 0.62;
            if !vx.is_finite() { vx = 0.0; }
            if !vy.is_finite() { vy = 0.0; }
            node.position.x += vx;
            node.position.y += vy;
            node.velocity = Point { x: vx, y: vy };
            total += (target.x - node.position.x).hypot(target.y - node.position.y) + vx.hypot(vy);
        }
        jitter_alpha = 0.0;
        alpha = (alpha * 0.90).max(0.02);
        energy = if nodes.is_empty() { 0.0 } else { total / nodes.len() as f64 };
    }
    Outcome { alpha, energy, settled: nodes.is_empty() || (jitter_alpha == 0.0 && energy < 0.25 && alpha <= 0.25), parents }
}
