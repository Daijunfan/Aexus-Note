use super::{Edge, Module, Specification};

pub(super) const SPEC: Specification = Specification {
    page_name: "Multi-Agent DAG",
    page_size: [1800, 1100],
    modules: &[
        Module {
            cell_id: "m1",
            title: "Orchestrator & Task Planner",
            label: r##"<b>Orchestrator</b><br><font style="font-size:11px;" color="#64748B">Task Decomposition &amp; Specs</font>"##,
            body: "Decomposes high-level user goals into isolated worker contracts and acceptance criteria.",
            rect: [80, 210, 210, 84], fill: "#1E293B", stroke: "#0F172A",
        },
        Module {
            cell_id: "m2",
            title: "Worker Peer A (Core Engine)",
            label: r##"<b>Worker Peer A</b><br><font style="font-size:11px;">Storage &amp; Schema</font>"##,
            body: "Clean-context worker responsible for SQLite WAL schema and repository layer.",
            rect: [390, 80, 210, 78], fill: "#EFF6FF", stroke: "#2563EB",
        },
        Module {
            cell_id: "m3",
            title: "Worker Peer B (UI & Bridge)",
            label: r##"<b>Worker Peer B</b><br><font style="font-size:11px;">120Hz Canvas &amp; Bridge</font>"##,
            body: "Clean-context worker responsible for native macOS UI and WKWebView bridge.",
            rect: [390, 213, 210, 78], fill: "#F5F3FF", stroke: "#7C3AED",
        },
        Module {
            cell_id: "m4",
            title: "Worker Peer C (Test Suite)",
            label: r##"<b>Worker Peer C</b><br><font style="font-size:11px;">Regression &amp; Stress</font>"##,
            body: "Clean-context worker writing deterministic unit and integration tests.",
            rect: [390, 346, 210, 78], fill: "#F0FDFA", stroke: "#0D9488",
        },
        Module {
            cell_id: "m5",
            title: "Strict Multi-Round Auditor",
            label: r##"<b>Verification Gate</b><br><font style="font-size:11px;">3-Round Closed-Loop Audit</font>"##,
            body: "Validates deliverables against every acceptance criterion; rolls back on any defect.",
            rect: [710, 210, 220, 84], fill: "#FFF7ED", stroke: "#EA580C",
        },
    ],
    edges: &[
        Edge { cell_id: "e1", source: "m1", target: "m2", label: "dispatch" },
        Edge { cell_id: "e2", source: "m1", target: "m3", label: "dispatch" },
        Edge { cell_id: "e3", source: "m1", target: "m4", label: "dispatch" },
        Edge { cell_id: "e4", source: "m2", target: "m5", label: "artifact" },
        Edge { cell_id: "e5", source: "m3", target: "m5", label: "artifact" },
        Edge { cell_id: "e6", source: "m4", target: "m5", label: "artifact" },
    ],
};
