use super::super::model::{Bounds, Edge, Node, Options, Point};
use std::collections::HashMap;

const HORIZONTAL: f64 = 190.0;
const VERTICAL: f64 = 56.0;

struct Forest {
    children: Vec<Vec<usize>>,
    parents: Vec<Option<usize>>,
    roots: Vec<usize>,
    spans: Vec<usize>,
    heights: Vec<usize>,
}

fn forest(nodes: &mut [Node], edges: &[Edge], options: &Options) -> Forest {
    let mut edge_order: Vec<_> = edges.iter().collect();
    edge_order.sort_by(|left, right| right.explicit.cmp(&left.explicit).then_with(|| left.id.cmp(&right.id)));
    let mut neighbors = vec![Vec::new(); nodes.len()];
    for edge in edge_order {
        neighbors[edge.source].push(edge.target);
        neighbors[edge.target].push(edge.source);
    }
    let mut order: Vec<_> = (0..nodes.len()).collect();
    order.sort_by(|&left, &right| {
        let left_center = options.center_id.as_deref() == Some(nodes[left].id.as_str());
        let right_center = options.center_id.as_deref() == Some(nodes[right].id.as_str());
        right_center.cmp(&left_center).then_with(|| nodes[right].degree.cmp(&nodes[left].degree))
            .then_with(|| nodes[left].id.cmp(&nodes[right].id))
    });
    let mut children = vec![Vec::new(); nodes.len()];
    let mut parents = vec![None; nodes.len()];
    let mut roots = Vec::new();
    let mut visited = vec![false; nodes.len()];
    let mut traversal = Vec::new();
    for candidate in order {
        if visited[candidate] {
            continue;
        }
        visited[candidate] = true;
        roots.push(candidate);
        nodes[candidate].depth = Some(0);
        let mut queue = vec![candidate];
        let mut head = 0;
        while head < queue.len() {
            let index = queue[head];
            head += 1;
            traversal.push(index);
            let depth = nodes[index].depth.unwrap_or(0);
            for &neighbor in &neighbors[index] {
                if !visited[neighbor] {
                    visited[neighbor] = true;
                    nodes[neighbor].depth = Some(depth + 1);
                    parents[neighbor] = Some(index);
                    children[index].push(neighbor);
                    queue.push(neighbor);
                }
            }
        }
    }
    let mut spans = vec![1usize; nodes.len()];
    let mut heights = vec![0usize; nodes.len()];
    for index in traversal.into_iter().rev() {
        if !children[index].is_empty() {
            spans[index] = children[index].iter().map(|&child| spans[child]).sum();
            heights[index] = 1 + children[index].iter().map(|&child| heights[child]).max().unwrap_or(0);
        }
    }
    Forest { children, parents, roots, spans, heights }
}

fn place_subtree(index: usize, point: Point, direction: f64, forest: &Forest, targets: &mut [Option<Point>]) -> f64 {
    let mut stack = vec![(index, point, false)];
    while let Some((index, point, exiting)) = stack.pop() {
        let children = &forest.children[index];
        if children.is_empty() {
            targets[index] = Some(Point { x: point.x, y: point.y + VERTICAL * 0.5 });
        } else if exiting {
            let first = children.first().and_then(|&index| targets[index]).map_or(point.y, |point| point.y);
            let last = children.last().and_then(|&index| targets[index]).map_or(point.y, |point| point.y);
            targets[index] = Some(Point { x: point.x, y: (first + last) * 0.5 });
        } else {
            stack.push((index, point, true));
            let mut cursor_y = point.y;
            let mut pending = Vec::new();
            for &child in children {
                pending.push((child, Point { x: point.x + direction * HORIZONTAL, y: cursor_y }, false));
                cursor_y += forest.spans[child] as f64 * VERTICAL;
            }
            stack.extend(pending.into_iter().rev());
        }
    }
    forest.spans[index] as f64 * VERTICAL
}

fn orphan_grid(orphans: &[usize], centered: bool, targets: &mut [Option<Point>], bounds: Bounds) {
    if orphans.is_empty() {
        return;
    }
    let center = bounds.center();
    let column_spacing = HORIZONTAL.min(156.0);
    let row_spacing = VERTICAL.max(60.0);
    let ratio = (bounds.width / bounds.height.max(240.0)).clamp(1.0, 2.2);
    let ideal = (orphans.len() as f64 * ratio).sqrt().ceil() as usize;
    let maximum_columns = (((bounds.width.max(640.0) - 80.0) / column_spacing) as usize).max(2);
    let columns = if orphans.len() <= 3 { orphans.len() } else { orphans.len().min(maximum_columns.min(ideal.max(3))).max(2) };
    let start_x = center.x - columns.saturating_sub(1) as f64 * column_spacing * 0.5;
    let rows = orphans.len().div_ceil(columns);
    let start_y = if centered {
        center.y - rows.saturating_sub(1) as f64 * row_spacing * 0.5
    } else {
        targets.iter().flatten().map(|point| point.y).reduce(f64::max).unwrap_or(center.y) + VERTICAL * 1.5
    };
    for (offset, &index) in orphans.iter().enumerate() {
        targets[index] = Some(Point { x: start_x + (offset % columns) as f64 * column_spacing, y: start_y + (offset / columns) as f64 * row_spacing });
    }
}

fn extra_trees(roots: &[usize], forest: &Forest, targets: &mut [Option<Point>], bounds: Bounds) {
    if roots.is_empty() {
        return;
    }
    let center = bounds.center();
    let maximum_width = (bounds.width * 0.88).max(HORIZONTAL * 3.4);
    let gap_x = HORIZONTAL * 0.85;
    let gap_y = VERTICAL * 0.9;
    let mut rows: Vec<Vec<(usize, f64)>> = Vec::new();
    let mut current = Vec::new();
    let mut current_width = 0.0;
    for &root in roots {
        let width = forest.heights[root].max(1) as f64 * HORIZONTAL + 120.0;
        let candidate_width = if current.is_empty() { width } else { current_width + gap_x + width };
        if !current.is_empty() && candidate_width > maximum_width {
            rows.push(current);
            current = vec![(root, width)];
            current_width = width;
        } else {
            current.push((root, width));
            current_width = candidate_width;
        }
    }
    if !current.is_empty() {
        rows.push(current);
    }
    let mut row_y = targets.iter().flatten().map(|point| point.y).reduce(f64::max).unwrap_or(center.y) + VERTICAL * 1.5;
    for row in rows {
        let width = row.iter().map(|(_, width)| width).sum::<f64>() + gap_x * row.len().saturating_sub(1) as f64;
        let mut x = center.x - width * 0.5;
        let mut height = VERTICAL;
        for (root, width) in row {
            height = height.max(place_subtree(root, Point { x, y: row_y }, 1.0, forest, targets));
            x += width + gap_x;
        }
        row_y += height + gap_y;
    }
}

pub(super) fn targets(nodes: &mut [Node], edges: &[Edge], options: &Options) -> (Vec<Point>, HashMap<String, String>) {
    let forest = forest(nodes, edges, options);
    let center = options.bounds.center();
    let mut targets = vec![None; nodes.len()];
    let connected: Vec<_> = forest.roots.iter().copied().filter(|&root| !forest.children[root].is_empty()).collect();
    let orphans: Vec<_> = forest.roots.iter().copied().filter(|&root| forest.children[root].is_empty()).collect();
    if let Some(&primary) = connected.first() {
        let mut right = Vec::new();
        let mut left = Vec::new();
        let mut right_load = 0;
        let mut left_load = 0;
        for &child in &forest.children[primary] {
            let span = forest.spans[child];
            if right_load <= left_load {
                right.push(child);
                right_load += span;
            } else {
                left.push(child);
                left_load += span;
            }
        }
        targets[primary] = Some(center);
        let mut y = center.y - right_load.max(1) as f64 * VERTICAL * 0.5;
        for child in right {
            y += place_subtree(child, Point { x: center.x + HORIZONTAL, y }, 1.0, &forest, &mut targets);
        }
        let mut y = center.y - left_load.max(1) as f64 * VERTICAL * 0.5;
        for child in left {
            y += place_subtree(child, Point { x: center.x - HORIZONTAL, y }, -1.0, &forest, &mut targets);
        }
        extra_trees(&connected[1..], &forest, &mut targets, options.bounds);
        orphan_grid(&orphans, false, &mut targets, options.bounds);
    } else {
        orphan_grid(&orphans, true, &mut targets, options.bounds);
    }
    let parents = forest.parents.into_iter().enumerate().filter_map(|(child, parent)| {
        parent.map(|parent| (nodes[child].id.clone(), nodes[parent].id.clone()))
    }).collect();
    (targets.into_iter().map(|point| point.unwrap_or(center)).collect(), parents)
}
