//! Parent-child connectors and table outlines share the same resolved geometry.

use super::geometry::{fishbone_run, Rect};
use super::topology::Node;
use super::{LayoutEdge, LayoutNode};
use crate::model::{Point2D, Sheet, Skeleton};

fn frame_points(cell: Rect) -> Vec<Point2D> {
    let point = Point2D::new;
    vec![
        point(cell.left, cell.top),
        point(cell.right, cell.top),
        point(cell.right, cell.bottom),
        point(cell.left, cell.bottom),
        point(cell.left, cell.top),
    ]
}

fn rib_x(axis_y: f64, child: &Node<'_>) -> f64 {
    child.center.x - f64::from(child.side) * fishbone_run(child.center.y - axis_y)
}

// Like a table frame, the spine belongs to its parent, not to any one child.
pub(super) fn fishbone_spine(parent: &Node<'_>, nodes: &[Node<'_>], dark: bool) -> Option<LayoutEdge> {
    let a = parent.frame.offset(parent.center);
    let (start, dir) = match parent.mode {
        Skeleton::FishboneLeft => (a.right, 1.0),
        Skeleton::FishboneRight => (a.left, -1.0),
        _ => return None,
    };
    let y = a.mid_y();
    let tail = parent.children.iter()
        .map(|&j| dir * rib_x(y, &nodes[j]))
        .reduce(f64::max)?;
    Some(LayoutEdge {
        from_id: parent.topic.id.clone(),
        to_id: parent.topic.id.clone(),
        kind: "fishbone".into(),
        points: vec![Point2D::new(start, y), Point2D::new(dir * tail, y)],
        color: if dark { "#D6C4B4" } else { "#5A4A3E" }.into(),
        width: 2.4,
        dash: "solid".into(),
        tapered: false,
    })
}

pub(super) fn edge(parent: &Node<'_>, child: &Node<'_>, paint: &LayoutNode, sheet: &Sheet) -> LayoutEdge {
    use Skeleton::*;
    let a = parent.frame.offset(parent.center);
    let b = child.frame.offset(child.center);
    let mode = parent.mode;
    let right = child.side >= 0;
    let point = Point2D::new;
    let (kind, points) = match mode {
        Matrix | MatrixColumn | TreeTable | TreeTableVertical => {
            let c = child.cell.unwrap_or(child.frame).offset(child.center);
            ("matrix", frame_points(c))
        }
        Tree | TreeLeft => {
            let indent = (a.width() * 0.35).min(if sheet.options.compact { 10. } else { 15. });
            let x = if mode == Tree {
                a.left + indent
            } else {
                a.right - indent
            };
            (
                "tree",
                vec![
                    point(x, a.bottom),
                    point(x, b.mid_y()),
                    point(if mode == Tree { b.left } else { b.right }, b.mid_y()),
                ],
            )
        }
        Organization | OrganizationUp => {
            let up = mode == OrganizationUp;
            let p = point(a.mid_x(), if up { a.top } else { a.bottom });
            let q = point(b.mid_x(), if up { b.bottom } else { b.top });
            let m = (p.y + q.y) * 0.5;
            ("ortho", vec![p, point(p.x, m), point(q.x, m), q])
        }
        TimelineHorizontal | TimelineHorizontalDown | TimelineHorizontalUp => (
            "timeline",
            vec![
                point(a.right, a.mid_y()),
                point(b.mid_x(), a.mid_y()),
                point(
                    b.mid_x(),
                    if b.mid_y() > a.mid_y() {
                        b.top
                    } else {
                        b.bottom
                    },
                ),
            ],
        ),
        TimelineVertical => (
            "timeline",
            vec![
                point(a.mid_x(), a.bottom),
                point(a.mid_x(), b.mid_y()),
                point(
                    if b.mid_x() > a.mid_x() {
                        b.left
                    } else {
                        b.right
                    },
                    b.mid_y(),
                ),
            ],
        ),
        FishboneLeft | FishboneRight => {
            let rib = rib_x(a.mid_y(), child);
            let y = if b.mid_y() > a.mid_y() {
                b.top
            } else {
                b.bottom
            };
            let attach_x = b.mid_x() - f64::from(child.side) * fishbone_run(b.mid_y() - y);
            ("fishbone", vec![point(rib, a.mid_y()), point(attach_x, y)])
        }
        _ => {
            let p = point(if right { a.right } else { a.left }, a.mid_y());
            let q = point(if right { b.left } else { b.right }, b.mid_y());
            let m = (p.x + q.x) * 0.5;
            let kind = match mode {
                Bracket | BracketLeft => "brace",
                Logic | LogicLeft => "ortho",
                _ => "bezier",
            };
            (kind, vec![p, point(m, p.y), point(m, q.y), q])
        }
    };
    let style = &child.topic.style;
    LayoutEdge {
        from_id: parent.topic.id.clone(),
        to_id: child.topic.id.clone(),
        kind: kind.into(),
        points,
        color: paint.branch_color.clone(),
        width: style.line_width.clamp(0.0, 20.0),
        dash: style.branch_dash.clone().unwrap_or_else(|| "solid".into()),
        tapered: mode.supports_tapered_branches()
            && (style.tapered || sheet.tapered_default && parent.depth == 0),
    }
}

pub(super) fn table_frame(
    node: &Node<'_>,
    parent: Option<&Node<'_>>,
    paint: &LayoutNode,
) -> Option<LayoutEdge> {
    if !matches!(node.mode, Skeleton::TreeTable | Skeleton::TreeTableVertical)
        || parent.is_some_and(|parent| parent.mode == node.mode)
    {
        return None;
    }
    let cell = node.cell?.offset(node.center);
    Some(LayoutEdge {
        from_id: node.topic.id.clone(),
        to_id: node.topic.id.clone(),
        kind: "matrix".into(),
        points: frame_points(cell),
        color: paint.branch_color.clone(),
        width: 1.0,
        dash: "solid".into(),
        tapered: false,
    })
}
