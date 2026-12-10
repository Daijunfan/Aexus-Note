use super::model::Node;
use std::collections::{HashMap, HashSet};

pub(super) struct Entry {
    pub node: Node,
    pub sort_order: i64,
    pub created_at: f64,
}

fn order(left: &Entry, right: &Entry) -> std::cmp::Ordering {
    left.sort_order.cmp(&right.sort_order).then_with(|| left.created_at.total_cmp(&right.created_at))
}

fn mark(start: usize, children: &HashMap<String, Vec<usize>>, entries: &[Entry], anchored: &mut [bool]) {
    let mut pending = vec![start];
    while let Some(index) = pending.pop() {
        if anchored[index] { continue; }
        anchored[index] = true;
        if let Some(branch) = children.get(&entries[index].node.id) { pending.extend(branch); }
    }
}

pub(super) fn normalize(entries: &mut Vec<Entry>, root: &mut String, title: &str, now: f64) {
    if entries.is_empty() {
        entries.push(Entry {
            node: Node { id: root.clone(), title: if title.is_empty() { "Central Topic".into() } else { title.to_owned() }, ..Node::default() },
            sort_order: 0, created_at: now,
        });
    }
    let mut ids = HashSet::new();
    entries.retain(|entry| ids.insert(entry.node.id.clone()));
    if !ids.contains(root) {
        if let Some(entry) = entries.iter().find(|entry| entry.node.parent_id.is_none()).or_else(|| entries.first()) {
            root.clone_from(&entry.node.id);
        }
    }
    let Some(root_index) = entries.iter().position(|entry| &entry.node.id == root) else { return; };
    entries[root_index].node.parent_id = None;
    entries[root_index].node.frame = None;
    entries[root_index].node.is_collapsed = false;
    entries[root_index].node.is_floating = false;
    for (index, entry) in entries.iter_mut().enumerate() {
        if index == root_index { continue; }
        match entry.node.parent_id.as_ref() {
            Some(parent) if parent == &entry.node.id || !ids.contains(parent) => entry.node.parent_id = Some(root.clone()),
            None if entry.node.frame.is_none() => entry.node.parent_id = Some(root.clone()),
            _ => {}
        }
    }
    let mut children: HashMap<String, Vec<usize>> = HashMap::new();
    for (index, entry) in entries.iter().enumerate() {
        if let Some(parent) = &entry.node.parent_id { children.entry(parent.clone()).or_default().push(index); }
    }
    let mut anchored = vec![false; entries.len()];
    mark(root_index, &children, entries, &mut anchored);
    for index in 0..entries.len() {
        if entries[index].node.parent_id.is_none() { mark(index, &children, entries, &mut anchored); }
    }
    for index in 0..entries.len() {
        if !anchored[index] {
            entries[index].node.parent_id = Some(root.clone());
            mark(index, &children, entries, &mut anchored);
        }
    }
    let mut siblings: HashMap<Option<String>, Vec<usize>> = HashMap::new();
    for (index, entry) in entries.iter_mut().enumerate() {
        entry.node.is_floating = entry.node.parent_id.is_none() && index != root_index;
        if index != root_index { siblings.entry(entry.node.parent_id.clone()).or_default().push(index); }
    }
    for bucket in siblings.values_mut() {
        bucket.sort_by(|left, right| order(&entries[*left], &entries[*right]));
        for (position, index) in bucket.iter().enumerate() { entries[*index].sort_order = position as i64; }
    }
}

pub(super) fn tree(entries: &[Entry], root: &str) -> Vec<Node> {
    let mut children: HashMap<String, Vec<usize>> = HashMap::new();
    let mut floating = Vec::new();
    let mut primary = None;
    for (index, entry) in entries.iter().enumerate() {
        if entry.node.id == root {
            primary = Some(index);
        } else if let Some(parent) = &entry.node.parent_id {
            children.entry(parent.clone()).or_default().push(index);
        } else {
            floating.push(index);
        }
    }
    for branch in children.values_mut() { branch.sort_by(|left, right| order(&entries[*left], &entries[*right])); }
    floating.sort_by(|left, right| order(&entries[*left], &entries[*right]));
    fn attach(index: usize, entries: &[Entry], children: &HashMap<String, Vec<usize>>, seen: &mut HashSet<usize>) -> Node {
        let mut node = entries[index].node.clone();
        node.children.clear();
        if seen.insert(index) {
            if let Some(branch) = children.get(&node.id) {
                node.children = branch.iter().map(|child| attach(*child, entries, children, seen)).collect();
            }
            seen.remove(&index);
        }
        node
    }
    primary.into_iter().chain(floating).map(|index| attach(index, entries, &children, &mut HashSet::new())).collect()
}
