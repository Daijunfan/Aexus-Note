use super::{Edge, Module, Specification};

pub(super) const SYSTEM: Specification = Specification {
    page_name: "System Architecture",
    page_size: [1800, 1100],
    modules: &[
        Module {
            cell_id: "l1",
            title: "Presentation Shell (SwiftUI + AppKit)",
            label: r##"<b>Presentation Layer</b><br><font style="font-size:11px;">Activity Rail · Split Studio · 120Hz Canvas</font>"##,
            body: "Top-level macOS window ergonomics, keyboard routing, and theme tokens.",
            rect: [240, 70, 340, 76], fill: "#EFF6FF", stroke: "#2563EB",
        },
        Module {
            cell_id: "l2",
            title: "Domain & Fusion Engine",
            label: r##"<b>Domain &amp; Bi-Compiler Engine</b><br><font style="font-size:11px;">1:1 Node-Note Sync · Topological Compiler</font>"##,
            body: "Bidirectional synchronization state machine between Aexus Pad cells and Aexus Notes.",
            rect: [240, 200, 340, 76], fill: "#F5F3FF", stroke: "#7C3AED",
        },
        Module {
            cell_id: "l3",
            title: "SQLite3 WAL & FTS5 Persistence",
            label: r##"<b>Storage &amp; Index Layer</b><br><font style="font-size:11px;">SQLite3 WAL · FTS5 · .aexusbackup</font>"##,
            body: "ACID persistence, reverse backlink index, and zero-data-loss atomic backups.",
            rect: [240, 330, 340, 76], fill: "#ECFDF5", stroke: "#059669",
        },
    ],
    edges: &[
        Edge { cell_id: "e1", source: "l1", target: "l2", label: "" },
        Edge { cell_id: "e2", source: "l2", target: "l3", label: "" },
    ],
};

pub(super) const RESEARCH: Specification = Specification {
    page_name: "Paper Methodology",
    page_size: [1800, 1100],
    modules: &[
        Module {
            cell_id: "r1",
            title: "Research Bottleneck & Hypothesis",
            label: "<b>1. Bottleneck &amp; Hypothesis</b>",
            body: "Core failure modes of prior work and our falsifiable core hypothesis.",
            rect: [80, 180, 220, 78], fill: "#FFF1F2", stroke: "#E11D48",
        },
        Module {
            cell_id: "r2",
            title: "Core Mechanism Design",
            label: "<b>2. Proposed Mechanism</b>",
            body: "Mathematical formulation, architectural novelty, and complexity bounds.",
            rect: [380, 100, 230, 78], fill: "#EFF6FF", stroke: "#2563EB",
        },
        Module {
            cell_id: "r3",
            title: "Theoretical Guarantees",
            label: "<b>3. Theoretical Analysis</b>",
            body: "Convergence, invariance, or overhead bounds supporting the method.",
            rect: [380, 260, 230, 78], fill: "#F5F3FF", stroke: "#7C3AED",
        },
        Module {
            cell_id: "r4",
            title: "Experiments & Ablation Matrix",
            label: "<b>4. Experiments &amp; Ablations</b>",
            body: "Main comparison table, component ablations, and visualization case studies.",
            rect: [700, 180, 230, 78], fill: "#ECFDF5", stroke: "#059669",
        },
    ],
    edges: &[
        Edge { cell_id: "e1", source: "r1", target: "r2", label: "" },
        Edge { cell_id: "e2", source: "r1", target: "r3", label: "" },
        Edge { cell_id: "e3", source: "r2", target: "r4", label: "" },
        Edge { cell_id: "e4", source: "r3", target: "r4", label: "" },
    ],
};

pub(super) const PROTOCOL: Specification = Specification {
    page_name: "Protocol Flow",
    page_size: [1800, 1100],
    modules: &[
        Module {
            cell_id: "p1",
            title: "Client Request & Auth",
            label: "<b>Client Initiator</b>",
            body: "Constructs signed request payload and validates local preconditions.",
            rect: [90, 140, 200, 76], fill: "#EFF6FF", stroke: "#2563EB",
        },
        Module {
            cell_id: "p2",
            title: "Gateway Router & Rate Limiter",
            label: "<b>Gateway Router</b>",
            body: "Dispatches traffic, enforces quotas, and attaches trace context.",
            rect: [390, 140, 200, 76], fill: "#F0FDFA", stroke: "#0D9488",
        },
        Module {
            cell_id: "p3",
            title: "Execution Worker & Commit",
            label: "<b>Execution Worker</b>",
            body: "Executes idempotent state mutation and emits completion event.",
            rect: [690, 140, 200, 76], fill: "#ECFDF5", stroke: "#059669",
        },
    ],
    edges: &[
        Edge { cell_id: "e1", source: "p1", target: "p2", label: "RPC" },
        Edge { cell_id: "e2", source: "p2", target: "p3", label: "Commit" },
    ],
};
