//! Deterministic topology layers from TopologyCodeCodec.applyAutoLayout.
use std::collections::{BTreeMap, HashMap, HashSet};

pub(crate) fn positions(
    ids: &[String],
    edges: &[(String, String)],
) -> Vec<(f64, f64)> {
    if ids.is_empty() {
        return Vec::new();
    }
    let index: HashMap<_, _> = ids.iter().enumerate().map(|(i, id)| (id.as_str(), i)).collect();
    let mut outgoing = vec![Vec::new(); ids.len()];
    let mut degree = vec![0usize; ids.len()];
    for (source, target) in edges {
        match (index.get(source.as_str()), index.get(target.as_str())) {
            (Some(&source), Some(&target)) if source != target => {
                outgoing[source].push(target);
                degree[target] += 1;
            }
            _ => {}
        }
    }
    let mut layers = vec![0usize; ids.len()];
    let mut queue: Vec<_> = (0..ids.len()).filter(|&i| degree[i] == 0).collect();
    if queue.is_empty() {
        queue.push(0);
    }
    let mut visited = HashSet::new();
    let mut head = 0;
    while head < queue.len() {
        let source = queue[head];
        head += 1;
        visited.insert(source);
        for &target in &outgoing[source] {
            if !visited.contains(&target) {
                layers[target] = layers[target].max(layers[source] + 1);
            }
            degree[target] = degree[target].saturating_sub(1);
            if degree[target] == 0 && !visited.contains(&target) {
                queue.push(target);
            }
        }
    }
    let mut columns: BTreeMap<usize, Vec<usize>> = BTreeMap::new();
    for (index, layer) in layers.into_iter().enumerate() {
        columns.entry(layer).or_default().push(index);
    }
    let mut result = vec![(0.0, 0.0); ids.len()];
    for (column, rows) in columns {
        let top = 260.0 - rows.len().saturating_sub(1) as f64 * 112.0 / 2.0;
        for (row, index) in rows.into_iter().enumerate() {
            result[index] = (160.0 + column as f64 * 260.0, top + row as f64 * 112.0);
        }
    }
    result
}
