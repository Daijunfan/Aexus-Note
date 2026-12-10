//! Exact module/edge records from DrawioCompilerEngine.buildTemplateXML.
mod agents;
mod other;
mod scientific;

use super::metadata::Kind;

pub(super) struct Module {
    pub cell_id: &'static str,
    pub title: &'static str,
    pub label: &'static str,
    pub body: &'static str,
    pub rect: [i32; 4],
    pub fill: &'static str,
    pub stroke: &'static str,
}

pub(super) struct Edge {
    pub cell_id: &'static str,
    pub source: &'static str,
    pub target: &'static str,
    pub label: &'static str,
}

pub(super) struct Specification {
    pub page_name: &'static str,
    pub page_size: [u32; 2],
    pub modules: &'static [Module],
    pub edges: &'static [Edge],
}

pub(super) fn specification(kind: Kind) -> Specification {
    match kind {
        Kind::BlankCanvas => Specification {
            page_name: "Page-1", page_size: [1600, 1000], modules: &[], edges: &[],
        },
        Kind::ScientificPipeline => scientific::SPEC,
        Kind::MultiAgentDag => agents::SPEC,
        Kind::LayeredSystemArchitecture => other::SYSTEM,
        Kind::ResearchPaperMethodology => other::RESEARCH,
        Kind::SwimlaneProtocol => other::PROTOCOL,
    }
}
