//! The deterministic force engine and sampling schedule used by GraphModels.swift.
use super::model::{hash_unit, uuid_seed, Bounds, Edge, Node, Options, Outcome, Point};
use serde::Deserialize;
use serde_json::Value;
use std::collections::HashMap;

#[derive(Deserialize)]
#[serde(default, rename_all = "camelCase")]
struct Configuration {
    repulsion_strength: f64,
    spring_strength: f64,
    ideal_edge_length: f64,
    shared_tag_edge_length_multiplier: f64,
    shared_tag_spring_multiplier: f64,
    center_gravity: f64,
    damping: f64,
    time_step: f64,
    max_velocity: f64,
    min_distance: f64,
    collision_padding: f64,
    boundary_margin: f64,
    settle_threshold: f64,
}

impl Default for Configuration {
    fn default() -> Self {
        Self {
            repulsion_strength: 18500.0, spring_strength: 0.044, ideal_edge_length: 192.0,
            shared_tag_edge_length_multiplier: 1.35, shared_tag_spring_multiplier: 0.35,
            center_gravity: 0.012, damping: 0.84, time_step: 0.85, max_velocity: 26.0,
            min_distance: 12.0, collision_padding: 24.0, boundary_margin: 44.0, settle_threshold: 0.14,
        }
    }
}

impl Configuration {
    fn mini() -> Self {
        Self {
            repulsion_strength: 2200.0, spring_strength: 0.065, ideal_edge_length: 58.0,
            shared_tag_edge_length_multiplier: 1.25, shared_tag_spring_multiplier: 0.35,
            center_gravity: 0.055, damping: 0.82, time_step: 0.85, max_velocity: 18.0,
            min_distance: 10.0, collision_padding: 8.0, boundary_margin: 20.0, settle_threshold: 0.12,
        }
    }
}

#[derive(Clone, Copy)]
struct World {
    min_x: f64,
    min_y: f64,
    max_x: f64,
    max_y: f64,
}

impl World {
    fn for_nodes(bounds: Bounds, count: usize, margin: f64) -> Self {
        let base_w = bounds.width.max(120.0);
        let base_h = bounds.height.max(120.0);
        let margin = margin.min(base_w.min(base_h) * 0.14);
        let expansion = if count <= 24 { 1.0 } else { (1.0 + ((count - 24) as f64).sqrt() * 0.22).min(3.2) };
        let width = base_w * expansion;
        let height = base_h * expansion;
        let min_x = (base_w - width) * 0.5 + margin;
        let min_y = (base_h - height) * 0.5 + margin;
        Self {
            min_x, min_y,
            max_x: min_x + ((base_w + width) * 0.5 - margin - min_x).max(10.0),
            max_y: min_y + ((base_h + height) * 0.5 - margin - min_y).max(10.0),
        }
    }

    fn clamp(self, point: Point) -> Point {
        Point {
            x: if point.x.is_finite() { point.x.clamp(self.min_x, self.max_x) } else { (self.min_x + self.max_x) * 0.5 },
            y: if point.y.is_finite() { point.y.clamp(self.min_y, self.max_y) } else { (self.min_y + self.max_y) * 0.5 },
        }
    }
}

fn prepare(nodes: &mut [Node], options: &Options, world: World) {
    let center = options.bounds.center();
    let radius = ((world.max_x - world.min_x).min(world.max_y - world.min_y) * 0.36).max(24.0);
    let mut order: Vec<_> = (0..nodes.len()).collect();
    order.sort_by(|&left, &right| {
        let left_center = options.center_id.as_deref() == Some(nodes[left].id.as_str());
        let right_center = options.center_id.as_deref() == Some(nodes[right].id.as_str());
        right_center.cmp(&left_center).then_with(|| nodes[left].id.cmp(&nodes[right].id))
    });
    let count = nodes.len().max(1) as f64;
    for (rank, index) in order.into_iter().enumerate() {
        let node = &mut nodes[index];
        let existing = node.position;
        node.position = if options.preserve && (existing.x.abs() > 0.001 || existing.y.abs() > 0.001) {
            world.clamp(existing)
        } else if rank == 0 && (count == 1.0 || options.center_id.as_deref() == Some(node.id.as_str())) {
            center
        } else {
            let radius = radius * ((rank + 1) as f64 / count).sqrt() * (0.9 + hash_unit(&uuid_seed(&node.id)) * 0.15);
            let angle = rank as f64 * 2.399_963_229_728_653;
            world.clamp(Point { x: center.x + angle.cos() * radius, y: center.y + angle.sin() * radius })
        };
        node.velocity = Point::default();
    }
}

fn repel(nodes: &[Node], forces: &mut [Point], configuration: &Configuration, alpha: f64) {
    let count = nodes.len();
    let exact = count <= 192;
    let half_count = (count - 1) / 2;
    let sample_count = 48usize.min(half_count);
    let weight = if exact { 1.0 } else { half_count as f64 / sample_count as f64 };
    let phase = if exact { 0 } else { ((1.0 - alpha) * 1000.0) as usize % half_count };
    let min_distance_squared = configuration.min_distance.max(1.0).powi(2);
    for source in 0..count {
        let samples = if exact { count - source - 1 } else { sample_count };
        for sample in 0..samples {
            let target = if exact { source + 1 + sample } else { (source + 1 + (sample * half_count / samples + phase) % half_count) % count };
            let mut dx = nodes[target].position.x - nodes[source].position.x;
            let mut dy = nodes[target].position.y - nodes[source].position.y;
            let mut distance_squared = dx * dx + dy * dy;
            if distance_squared < 1e-6 {
                let angle = ((source * 31 + target * 17) % 360) as f64 * (std::f64::consts::PI / 180.0);
                dx = angle.cos() * 0.5;
                dy = angle.sin() * 0.5;
                distance_squared = 0.25;
            }
            let distance = distance_squared.sqrt();
            let mut force = configuration.repulsion_strength / distance_squared.max(min_distance_squared) * weight;
            let minimum = nodes[source].radius() + nodes[target].radius() + configuration.collision_padding;
            if distance < minimum {
                force += (minimum - distance) * 0.9;
            }
            let fx = dx / distance.max(0.001) * force;
            let fy = dy / distance.max(0.001) * force;
            forces[source].x -= fx;
            forces[source].y -= fy;
            forces[target].x += fx;
            forces[target].y += fy;
        }
    }
}

fn springs(nodes: &[Node], edges: &[Edge], forces: &mut [Point], configuration: &Configuration) {
    for edge in edges {
        let dx = nodes[edge.target].position.x - nodes[edge.source].position.x;
        let dy = nodes[edge.target].position.y - nodes[edge.source].position.y;
        let distance = (dx * dx + dy * dy).sqrt().max(0.001);
        let (rest, coefficient) = if edge.explicit {
            (configuration.ideal_edge_length, configuration.spring_strength * edge.weight.max(0.5))
        } else {
            (configuration.ideal_edge_length * configuration.shared_tag_edge_length_multiplier,
             configuration.spring_strength * configuration.shared_tag_spring_multiplier * edge.weight.max(0.25))
        };
        let force = coefficient * (distance - rest);
        let fx = dx / distance * force;
        let fy = dy / distance * force;
        forces[edge.source].x += fx;
        forces[edge.source].y += fy;
        forces[edge.target].x -= fx;
        forces[edge.target].y -= fy;
    }
}

pub(super) fn run(nodes: &mut [Node], edges: &[Edge], options: &Options, payload: &Value) -> Result<Outcome, String> {
    let configuration: Configuration = match payload.get("configuration").or_else(|| payload.get("config")) {
        Some(value) if value.is_object() => serde_json::from_value(value.clone()).map_err(|error| format!("Invalid graph force configuration: {error}"))?,
        _ if payload.get("mini").and_then(Value::as_bool) == Some(true) => Configuration::mini(),
        _ => Configuration::default(),
    };
    let world = World::for_nodes(options.bounds, nodes.len(), configuration.boundary_margin);
    if options.prepare {
        prepare(nodes, options, world);
    }
    let mut alpha = options.alpha;
    let mut energy = 0.0;
    let center = options.bounds.center();
    if nodes.len() == 1 && options.iterations > 0 {
        let node = &mut nodes[0];
        if !node.fixed {
            node.position = world.clamp(Point {
                x: node.position.x + (center.x - node.position.x) * 0.25,
                y: node.position.y + (center.y - node.position.y) * 0.25,
            });
            node.velocity = Point::default();
        }
        alpha = 0.04;
    } else if nodes.len() > 1 {
        let mut forces = vec![Point::default(); nodes.len()];
        let damping = configuration.damping.clamp(0.1, 0.99);
        let time_step = configuration.time_step.clamp(0.05, 2.0);
        let maximum_velocity = configuration.max_velocity.max(1.0);
        for _ in 0..options.iterations {
            forces.fill(Point::default());
            repel(nodes, &mut forces, &configuration, alpha);
            springs(nodes, edges, &mut forces, &configuration);
            let mut total_speed = 0.0;
            for (node, force) in nodes.iter_mut().zip(&mut forces) {
                if node.fixed {
                    node.velocity = Point::default();
                    continue;
                }
                let gravity = configuration.center_gravity * if node.degree == 0 { 1.35 } else { 1.0 };
                force.x += (center.x - node.position.x) * gravity;
                force.y += (center.y - node.position.y) * gravity;
                let mut vx = (node.velocity.x + force.x * time_step * alpha.max(0.04)) * damping;
                let mut vy = (node.velocity.y + force.y * time_step * alpha.max(0.04)) * damping;
                if !vx.is_finite() { vx = 0.0; }
                if !vy.is_finite() { vy = 0.0; }
                let speed = (vx * vx + vy * vy).sqrt();
                if speed > maximum_velocity {
                    let scale = maximum_velocity / speed;
                    vx *= scale;
                    vy *= scale;
                }
                node.position = world.clamp(Point { x: node.position.x + vx * time_step, y: node.position.y + vy * time_step });
                node.velocity = Point { x: vx, y: vy };
                total_speed += speed.min(maximum_velocity);
            }
            alpha = (alpha * 0.988).max(0.04);
            energy = total_speed / nodes.len() as f64;
        }
    }
    Ok(Outcome {
        alpha, energy,
        settled: nodes.is_empty() || (energy < configuration.settle_threshold && alpha <= 0.06),
        parents: HashMap::new(),
    })
}
