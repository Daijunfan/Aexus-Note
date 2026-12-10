//! Drawio XML, including compressed pages and non-destructive DSL edits.
mod cached_metrics;
mod decode;
mod dom;
mod encode;
mod merge;
mod preview;
mod projection;
mod style;

pub(crate) use cached_metrics::cached_metrics;
pub(crate) use decode::decode;
pub(crate) use encode::{encode, flattened_nodes, ordered_groups};
pub(crate) use merge::apply;
pub(crate) use preview::preview;
pub(crate) use projection::{execute as project, plain_label};

pub(crate) fn escape_attribute(value: &str) -> String { dom::escape_attribute(value) }
pub(crate) fn escape_text(value: &str) -> String { dom::escape_text(value) }
