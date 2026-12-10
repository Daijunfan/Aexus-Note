use super::{Edge, Module, Specification};

pub(super) const SPEC: Specification = Specification {
    page_name: "Scientific Pipeline",
    page_size: [1800, 1100],
    modules: &[
        Module {
            cell_id: "s1",
            title: "Data Ingestion & Representation",
            label: r##"<b>Data Ingestion &amp; Representation</b><div data-aexus-spec="1" style="margin-top:3px;">$$\mathcal{X} \in \mathbb{R}^{B \times T \times D}$$</div>"##,
            body: "Raw multimodal corpus preprocessing, tokenization, and tensor normalization.",
            rect: [70, 170, 220, 96], fill: "#EFF6FF", stroke: "#2563EB",
        },
        Module {
            cell_id: "s2",
            title: "Backbone Encoder",
            label: r##"<b>Backbone Encoder</b><div data-aexus-spec="1" style="margin-top:3px;">$$\mathbf{Z} = f_{\theta}(\mathcal{X})$$</div>"##,
            body: "Hierarchical representation extraction and cross-attention conditioning.",
            rect: [370, 170, 220, 96], fill: "#F5F3FF", stroke: "#7C3AED",
        },
        Module {
            cell_id: "s3",
            title: "Constraint & Policy Head",
            label: r##"<b>Constraint &amp; Policy Head</b><div data-aexus-spec="1" style="margin-top:3px;">$$\mathcal{L}_{total} = \mathcal{L}_{task} + \lambda \mathcal{L}_{reg}$$</div>"##,
            body: "Objective optimization, reward shaping, and gradient regularization.",
            rect: [670, 170, 240, 96], fill: "#ECFDF5", stroke: "#059669",
        },
        Module {
            cell_id: "s4",
            title: "Evaluation & Benchmarks",
            label: r##"<b>Evaluation &amp; Benchmarks</b><div data-aexus-spec="1" style="margin-top:3px;font-size:11px;color:#64748B;">SOTA · Ablation · Latency</div>"##,
            body: "Benchmark datasets, ablation matrix, and statistical significance metrics.",
            rect: [990, 170, 210, 96], fill: "#FFF7ED", stroke: "#EA580C",
        },
    ],
    edges: &[
        Edge { cell_id: "e1", source: "s1", target: "s2", label: "" },
        Edge { cell_id: "e2", source: "s2", target: "s3", label: "" },
        Edge { cell_id: "e3", source: "s3", target: "s4", label: "" },
    ],
};
