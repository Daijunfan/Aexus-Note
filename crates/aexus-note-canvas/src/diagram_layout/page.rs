use super::{ordered_groups, text, Item, Rect};
use serde_json::Value;
use std::collections::{BTreeMap, HashMap, HashSet};

type Frames = HashMap<String, Rect>;

fn explicit_ancestors<'a>(parent: Option<&'a str>, groups: &HashMap<&str, &'a Item>) -> bool {
    let mut current = parent;
    let mut visited = HashSet::new();
    while let Some(id) = current {
        let Some(group) = groups.get(id) else { break };
        if !visited.insert(id) {
            break;
        }
        if group.frame.is_none() {
            return false;
        }
        current = group.parent.as_deref();
    }
    true
}

fn ranks(nodes: &[Item], edges: &[&Value], rank_edges: Option<&HashSet<String>>) -> BTreeMap<usize, Vec<usize>> {
    let indices: HashMap<_, _> = nodes.iter().enumerate().map(|(index, node)| (node.id.as_str(), index)).collect();
    let mut incoming = vec![0usize; nodes.len()];
    let mut outgoing = vec![Vec::new(); nodes.len()];
    for edge in edges {
        if rank_edges.is_some_and(|ids| !ids.contains(text(edge, "id").unwrap_or(""))) {
            continue;
        }
        let endpoints = (text(edge, "sourceId"), text(edge, "targetId"));
        if let (Some(source), Some(target)) = endpoints {
            match (indices.get(source), indices.get(target)) {
                (Some(&source), Some(&target)) if source != target => {
                    outgoing[source].push(target);
                    incoming[target] += 1;
                }
                _ => {}
            }
        }
    }
    let mut rank: Vec<Option<usize>> = vec![None; nodes.len()];
    let mut queue: Vec<_> = (0..nodes.len()).filter(|&index| incoming[index] == 0).collect();
    if queue.is_empty() && !nodes.is_empty() {
        queue.push(0);
    }
    let mut visited = HashSet::new();
    let mut head = 0;
    while head < queue.len() {
        let source = queue[head];
        head += 1;
        if !visited.insert(source) {
            continue;
        }
        let level = rank[source].unwrap_or(0);
        rank[source] = Some(level);
        for &target in &outgoing[source] {
            if !visited.contains(&target) {
                rank[target] = Some(rank[target].unwrap_or(0).max(level + 1));
            }
            incoming[target] = incoming[target].saturating_sub(1);
            if incoming[target] == 0 && !visited.contains(&target) {
                queue.push(target);
            }
        }
    }
    let mut buckets: BTreeMap<usize, Vec<usize>> = BTreeMap::new();
    for (index, rank) in rank.into_iter().enumerate() {
        buckets.entry(rank.unwrap_or(0)).or_default().push(index);
    }
    buckets
}

fn global_node_frames(nodes: &[Item], edges: &[&Value], direction: &str, local: &Frames, rank_edges: Option<&HashSet<String>>) -> Frames {
    let buckets = ranks(nodes, edges, rank_edges);
    let compact = rank_edges.is_some();
    let rank_count = buckets.len();
    let mut result = Frames::new();
    for (rank_index, indices) in buckets.values().enumerate() {
        let mut offset = 0.0;
        for (slot, &index) in indices.iter().enumerate() {
            let node = &nodes[index];
            if node.frame.is_some() || local.contains_key(&node.id) {
                continue;
            }
            let width = node.width();
            let tall = node.diamond() || node.raw.get("equationLatex").is_some_and(|value| !value.is_null());
            let height = if compact { if tall { 72.0 } else { 54.0 } } else if node.diamond() { 80.0 } else { 64.0 };
            let reverse = rank_count.saturating_sub(1 + rank_index) as f64;
            let (x, y) = match direction {
                "RL" => (80.0 + reverse * 310.0, 80.0 + if compact { offset } else { slot as f64 * (height + 48.0) }),
                "TB" => (80.0 + if compact { offset } else { slot as f64 * 268.0 }, 80.0 + rank_index as f64 * if compact { 130.0 } else { height + 72.0 }),
                "BT" => (80.0 + if compact { offset } else { slot as f64 * 268.0 }, 80.0 + reverse * if compact { 130.0 } else { height + 72.0 }),
                _ => (80.0 + rank_index as f64 * 310.0, 80.0 + if compact { offset } else { slot as f64 * (height + 48.0) }),
            };
            offset += if direction == "TB" || direction == "BT" { width + 32.0 } else { height + if compact { 16.0 } else { 48.0 } };
            result.insert(node.id.clone(), Rect { x, y, width, height });
        }
    }
    result
}

fn explicit_group_frames(groups: &[Item], order: &[usize], group_ids: &HashSet<&str>) -> Frames {
    let mut frames: Frames = HashMap::new();
    for &index in order {
        let group = &groups[index];
        let Some(frame) = group.frame else { continue };
        let frame = match group.parent.as_deref().filter(|parent| group_ids.contains(parent)) {
            Some(parent) => frames.get(parent).map(|parent| frame.offset(parent.x, parent.y)),
            None => Some(frame),
        };
        if let Some(frame) = frame {
            frames.insert(group.id.clone(), frame);
        }
    }
    frames
}

fn auto_group_frames(groups: &[Item], nodes: &[Item], order: &[usize], node_frames: &Frames) -> Frames {
    let mut frames: Frames = HashMap::new();
    for &index in order.iter().rev() {
        let group = &groups[index];
        if group.frame.is_some() {
            continue;
        }
        let members: Vec<Rect> = nodes.iter().filter(|node| node.parent.as_deref() == Some(group.id.as_str()))
            .filter_map(|node| node_frames.get(&node.id).copied())
            .chain(groups.iter().filter(|child| child.parent.as_deref() == Some(group.id.as_str()))
                .filter_map(|child| frames.get(&child.id).copied()))
            .collect();
        let explicit: Vec<Rect> = nodes.iter().filter(|node| node.parent.as_deref() == Some(group.id.as_str())).filter_map(|node| node.frame)
            .chain(groups.iter().filter(|child| child.parent.as_deref() == Some(group.id.as_str())).filter_map(|child| child.frame)).collect();
        let minimum_width = explicit.iter().map(|frame| frame.x + frame.width).reduce(f64::max).unwrap_or(0.0) + 24.0;
        let minimum_height = explicit.iter().map(|frame| frame.y + frame.height).reduce(f64::max).unwrap_or(0.0) + 24.0;
        let frame = if members.is_empty() {
            Rect { x: 40.0, y: 40.0, width: minimum_width.max(300.0), height: minimum_height.max(180.0) }
        } else {
            let min_x = members.iter().map(|frame| frame.x).reduce(f64::min).unwrap_or(40.0) - 24.0;
            let min_y = members.iter().map(|frame| frame.y).reduce(f64::min).unwrap_or(40.0) - 44.0;
            let max_x = members.iter().map(|frame| frame.x + frame.width).reduce(f64::max).unwrap_or(340.0) + 24.0;
            let max_y = members.iter().map(|frame| frame.y + frame.height).reduce(f64::max).unwrap_or(220.0) + 24.0;
            Rect { x: min_x, y: min_y, width: (max_x - min_x).max(minimum_width).max(200.0), height: (max_y - min_y).max(minimum_height).max(120.0) }
        };
        frames.insert(group.id.clone(), frame);
    }
    frames
}

pub(super) fn resolve_page(nodes: &mut [Item], groups: &mut [Item], edges: &[&Value], direction: &str, rank_edges: Option<&HashSet<String>>) {
    if nodes.iter().all(|node| node.frame.is_some()) && groups.iter().all(|group| group.frame.is_some()) {
        return;
    }
    let mut group_by_id = HashMap::new();
    for group in groups.iter() {
        group_by_id.entry(group.id.as_str()).or_insert(group);
    }
    let group_ids: HashSet<_> = group_by_id.keys().copied().collect();
    let mut local_frames = Frames::new();
    let mut slot_counts: HashMap<&str, usize> = HashMap::new();
    let mut needs_rank = false;
    for node in nodes.iter().filter(|node| node.frame.is_none()) {
        let explicit_parent = node.parent.as_deref()
            .filter(|parent| group_ids.contains(parent))
            .filter(|parent| explicit_ancestors(Some(parent), &group_by_id));
        if let Some(parent) = explicit_parent {
            let slot = slot_counts.entry(parent).or_default();
            let height = if node.diamond() { 80.0 } else { 64.0 };
            local_frames.insert(node.id.clone(), Rect { x: 24.0, y: 44.0 + *slot as f64 * (height + 24.0), width: node.width(), height });
            *slot += 1;
        } else {
            needs_rank = true;
        }
    }
    let mut global_nodes = if needs_rank { global_node_frames(nodes, edges, direction, &local_frames, rank_edges) } else { Frames::new() };
    let order = ordered_groups(groups);
    let explicit_groups = explicit_group_frames(groups, &order, &group_ids);
    let mut global_groups = auto_group_frames(groups, nodes, &order, &global_nodes);
    let minimum = global_nodes.values().chain(global_groups.values()).fold(None, |minimum, frame| {
        Some(match minimum {
            None => (frame.x, frame.y),
            Some((x, y)) => (f64::min(x, frame.x), f64::min(y, frame.y)),
        })
    });
    if let Some((x, y)) = minimum {
        let (shift_x, shift_y) = ((40.0 - x).max(0.0), (40.0 - y).max(0.0));
        if shift_x != 0.0 || shift_y != 0.0 {
            for frame in global_nodes.values_mut().chain(global_groups.values_mut()) {
                *frame = frame.offset(shift_x, shift_y);
            }
        }
    }
    let mut resolved_groups = explicit_groups;
    resolved_groups.extend(global_groups.clone());
    for &index in &order {
        let group = &groups[index];
        if resolved_groups.contains_key(&group.id) {
            continue;
        }
        let relative = group.frame.unwrap_or(Rect { x: 24.0, y: 44.0, width: 240.0, height: 160.0 });
        let absolute = group.parent.as_deref().and_then(|parent| resolved_groups.get(parent))
            .map_or(relative, |parent| relative.offset(parent.x, parent.y));
        resolved_groups.insert(group.id.clone(), absolute);
    }
    // Drop borrowed group-index maps before applying the final relative frames.
    let owned_ids: HashSet<_> = group_ids.into_iter().map(str::to_owned).collect();
    for group in groups {
        if group.frame.is_none() {
            group.frame = global_groups.get(&group.id).map(|frame| {
                group.parent.as_deref().filter(|parent| owned_ids.contains(*parent))
                    .and_then(|parent| resolved_groups.get(parent))
                    .map_or(*frame, |parent| frame.offset(-parent.x, -parent.y))
            });
        }
    }
    for node in nodes {
        if node.frame.is_some() {
            continue;
        }
        node.frame = local_frames.get(&node.id).copied().or_else(|| {
            global_nodes.get(&node.id).map(|frame| {
                node.parent.as_deref().filter(|parent| owned_ids.contains(*parent))
                    .and_then(|parent| resolved_groups.get(parent))
                    .map_or(*frame, |parent| frame.offset(-parent.x, -parent.y))
            })
        }).or(Some(Rect { x: 80.0, y: 80.0, width: 180.0, height: 64.0 }));
    }
}
