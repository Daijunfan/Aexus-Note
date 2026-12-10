//! Swift TopologyCodeCodec data, with its original camelCase JSON representation.
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, Default, Deserialize, Serialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub(super) enum Binding {
    #[default]
    None,
    LinkedNote {
        #[serde(rename = "noteId")]
        note_id: String,
    },
    DetachedMapNote {
        #[serde(rename = "mapNoteId")]
        map_note_id: String,
    },
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Node {
    pub id: String,
    #[serde(default)]
    pub code: String,
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub x: f64,
    #[serde(default)]
    pub y: f64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub color_hex: Option<String>,
    #[serde(default)]
    pub note_binding: Binding,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct Edge {
    pub id: String,
    pub source_node_id: String,
    pub target_node_id: String,
    #[serde(default)]
    pub label: String,
    #[serde(default = "solid")]
    pub style: String,
    #[serde(default = "directed")]
    pub arrow_style: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub color_hex: Option<String>,
}

fn solid() -> String {
    "solid".to_owned()
}

fn directed() -> String {
    "directed".to_owned()
}

#[derive(Default)]
pub(super) struct Draft {
    pub code: String,
    pub title: String,
    pub x: Option<f64>,
    pub y: Option<f64>,
    pub color: Option<String>,
    pub note_id: Option<String>,
    pub note_title: Option<String>,
    pub detached: bool,
}

pub(super) struct EdgeDraft {
    pub source: String,
    pub target: String,
    pub label: String,
    pub style: &'static str,
    pub arrow: &'static str,
}
