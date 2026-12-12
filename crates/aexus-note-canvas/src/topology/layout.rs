//! Deterministic topology layers from TopologyCodeCodec.applyAutoLayout.

/// Callers have already resolved endpoints. Reuse those indices so no second
/// UUID table or per-edge string copies are needed.
pub(crate) fn positions(
    count: usize,
    edges: impl IntoIterator<Item = (usize, usize)>,
) -> Vec<(f64, f64)> {
    if count == 0 {
        return Vec::new();
    }
    let mut outgoing = vec![Vec::new(); count];
    let mut degree = vec![0usize; count];
    for (source, target) in edges {
        if source != target {
            outgoing[source].push(target);
            degree[target] += 1;
        }
    }
    let mut layers = vec![0usize; count];
    let mut queue: Vec<_> = (0..count).filter(|&i| degree[i] == 0).collect();
    if queue.is_empty() {
        queue.push(0);
    }
    let mut visited = vec![false; count];
    let mut head = 0;
    while head < queue.len() {
        let source = queue[head];
        head += 1;
        visited[source] = true;
        for &target in &outgoing[source] {
            if !visited[target] {
                layers[target] = layers[target].max(layers[source] + 1);
                degree[target] -= 1;
                if degree[target] == 0 {
                    queue.push(target);
                }
            }
        }
    }

    // A layer can have at most count - 1 predecessors. Count rows, then
    // consume each column in original node order, matching Swift's row order.
    let mut rows = vec![0usize; count];
    for &layer in &layers {
        rows[layer] += 1;
    }
    let mut next_y: Vec<_> = rows.into_iter()
        .map(|size| 260.0 - size.saturating_sub(1) as f64 * 112.0 / 2.0)
        .collect();
    layers.into_iter().map(|layer| {
        let y = next_y[layer];
        next_y[layer] += 112.0;
        (160.0 + layer as f64 * 260.0, y)
    }).collect()
}
