use super::{parent_order, text, Item, Rect};
use serde_json::Value;
use std::collections::{BTreeMap, HashMap, HashSet};

fn ranks(nodes: &[&Item], edges: &[&Value], rank_edges: Option<&HashSet<String>>) -> Vec<usize> {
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
    rank.into_iter().map(Option::unwrap_or_default).collect()
}

// Fully automatic siblings share the page's flow direction and edge ranks.
// Use measured subtree sizes for the row/column steps, including nested cards.
fn arrange(indices: &[usize], frames: &mut [Rect], ranks: &[usize], direction: &str, compact: bool, origin: (f64, f64)) {
    let mut buckets: BTreeMap<_, Vec<_>> = BTreeMap::new();
    for &i in indices {
        buckets.entry(ranks[i]).or_default().push(i);
    }
    let mut buckets: Vec<_> = buckets.into_values().collect();
    if matches!(direction, "RL" | "BT") {
        buckets.reverse();
    }
    let vertical = matches!(direction, "TB" | "BT");
    let mut along = if vertical { origin.1 } else { origin.0 };
    for bucket in buckets {
        let mut across = if vertical { origin.0 } else { origin.1 };
        let mut step = 0.0_f64;
        for i in bucket {
            let frame = &mut frames[i];
            if vertical {
                (frame.x, frame.y) = (across, along);
                across += if compact { frame.width + 32.0 } else { (frame.width + 24.0).max(268.0) };
                step = step.max(if compact { (frame.height + 24.0).max(130.0) } else { frame.height + 72.0 });
            } else {
                (frame.x, frame.y) = (along, across);
                across += frame.height + if compact { 16.0 } else { 48.0 };
                step = step.max((frame.width + 48.0).max(310.0));
            }
        }
        along += step;
    }
}

// Push only siblings whose formerly clear space is occupied by an expanding
// card or a displaced sibling. Existing overlaps may be intentional.
fn separate(siblings: &mut [usize], items: &[&Item], frames: &mut [Rect], horizontal: bool) {
    let axis = |rect: Rect| if horizontal { (rect.x, rect.width) } else { (rect.y, rect.height) };
    let across = |rect: Rect| if horizontal { (rect.y, rect.y + rect.height) } else { (rect.x, rect.x + rect.width) };
    siblings.sort_by(|&a, &b| axis(frames[a]).0.total_cmp(&axis(frames[b]).0));
    let mut expanded = Vec::new();
    for &i in siblings.iter() {
        let Some(old) = items[i].frame else { continue };
        let frame = &mut frames[i];
        let (start, length) = axis(old);
        let (from, to) = across(if horizontal { old } else { *frame });
        let (mut position, size) = axis(*frame);
        for &(old_end, new_start, new_end, low, high) in &expanded {
            if old_end <= start && new_start < position + size && position < new_end && low < to && from < high {
                position = new_end + 24.0;
            }
        }
        if horizontal {
            frame.x = position;
        } else {
            frame.y = position;
        }
        if position + size > start + length {
            // A wide card can jump past a neighbor in the next column. Check
            // its final rectangle, in placement order, rather than its path.
            let at = expanded.partition_point(|entry| entry.1 <= position);
            expanded.insert(at, (start + length, position, position + size, from, to));
        }
    }
}

pub(super) fn resolve_page(
    nodes: &mut [Item],
    groups: &mut [Item],
    edges: &[&Value],
    direction: &str,
    rank_edges: Option<&HashSet<String>>,
) {
    if nodes.iter().all(|node| node.frame.is_some()) && groups.iter().all(|group| group.frame.is_some()) {
        return;
    }
    // Each rectangle stays in its immediate parent's coordinate system. Measure
    // the entire branch before placing it beside its siblings; the page is the
    // final (virtual) parent. Fractional ports never consume layout space.
    let items: Vec<_> = groups.iter().chain(nodes.iter()).collect();
    let page = items.len();
    let ids: HashMap<_, _> = items.iter().enumerate().map(|(i, item)| (item.id.as_str(), i)).collect();
    let mut children = vec![Vec::new(); page + 1];
    for (i, item) in items.iter().enumerate() {
        if item.raw["frame"]["relative"] == true {
            continue;
        }
        let parent = item.parent.as_deref().and_then(|id| ids.get(id)).copied().unwrap_or(page);
        children[parent].push(i);
    }
    let compact = rank_edges.is_some();
    let mut ranks = ranks(&items, edges, rank_edges);
    let mut frames: Vec<_> = items
        .iter()
        .enumerate()
        .map(|(i, item)| {
            item.frame.unwrap_or_else(|| {
                let (width, height) = if !children[i].is_empty() {
                    (200.0, 120.0)
                } else if i < groups.len() {
                    (300.0, 180.0)
                } else if compact {
                    let tall = item.diamond() || item.raw["equationLatex"].is_string();
                    (item.width(), if tall { 72.0 } else { 54.0 })
                } else {
                    (item.width(), if item.diamond() { 80.0 } else { 64.0 })
                };
                Rect { x: 0.0, y: 0.0, width, height }
            })
        })
        .collect();
    let order = parent_order(items.iter().map(|item| (item.id.as_str(), item.parent.as_deref())));
    for parent in order.into_iter().rev().chain([page]) {
        let siblings = &children[parent];
        if siblings.is_empty() {
            continue;
        }
        let (mut fixed, new): (Vec<_>, Vec<_>) = siblings.iter().copied().partition(|&i| items[i].frame.is_some());
        if fixed.iter().any(|&i| items[i].frame != Some(frames[i])) {
            separate(&mut fixed, &items, &mut frames, true);
            separate(&mut fixed, &items, &mut frames, false);
        }
        let container = items.get(parent);
        let automatic = container.is_none_or(|item| item.frame.is_none());
        if !new.is_empty() {
            let origin = if let Some(item) = container {
                (24.0, item.title_inset(frames[parent].width))
            } else if new.iter().any(|&i| !children[i].is_empty()) {
                (56.0, 40.0)
            } else {
                (80.0, 80.0)
            };
            if automatic && fixed.is_empty() {
                arrange(&new, &mut frames, &ranks, direction, compact, origin);
            } else {
                // Insert after the final occupied row. A new branch takes one
                // slot at its full size, just like an ordinary leaf.
                let mut y = fixed.iter().map(|&i| frames[i].y + frames[i].height + 24.0).fold(origin.1, f64::max);
                for i in new {
                    (frames[i].x, frames[i].y) = (origin.0, y);
                    y += frames[i].height + 24.0;
                }
            }
        }
        if parent == page {
            continue;
        }
        // A branch follows the rank of its earliest connected child.
        let first_rank = siblings.iter().map(|&i| ranks[i]).min().unwrap_or_default();
        ranks[parent] = ranks[parent].max(first_rank);
        for &i in siblings {
            let child = frames[i];
            if automatic || items[i].frame != Some(child) {
                frames[parent].width = frames[parent].width.max(child.x + child.width + 24.0);
                frames[parent].height = frames[parent].height.max(child.y + child.height + 24.0);
            }
        }
    }
    for (item, frame) in groups.iter_mut().chain(nodes).zip(frames) {
        item.frame = Some(frame);
    }
}
