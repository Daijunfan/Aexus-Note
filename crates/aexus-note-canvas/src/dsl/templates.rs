use super::syntax::escape;
use serde_json::{json, Value};
use std::collections::BTreeMap;

struct Template {
    name: &'static str,
    kind: &'static str,
    title: &'static str,
    description: &'static str,
    source: &'static str,
}

const TEMPLATES: &[Template] = &[
    Template { name: "architecture", kind: "diagram", title: "System Architecture",
        description: "Layered system architecture with core, storage, and client groups",
        source: r##"aexus-canvas v1
kind: diagram
title: "{{title}}"
direction: LR

group g_client "Client & CLI" [fill:#EFF6FF, stroke:#2563EB] {
  node n_app "macOS Studio App" [shape:roundedRect, fill:#DBEAFE, stroke:#1D4ED8]
  node n_cli "aexus CLI" [shape:roundedRect, fill:#ECFDF5, stroke:#059669]
}

group g_core "AexusCore Engine" [fill:#F5F3FF, stroke:#7C3AED] {
  node n_dsl "AexusCanvasDSL" [shape:roundedRect, fill:#EDE9FE, stroke:#6D28D9]
  node n_sync "{{serviceB}}" [shape:roundedRect, fill:#F3E8FF, stroke:#7C3AED]
  node n_db "{{storage}}" [shape:cylinder, fill:#F0FDFA, stroke:#0D9488]
}

edge n_app -> n_dsl : "render & edit" [arrow:block]
edge n_cli -> n_dsl : "parse & export" [arrow:block]
edge n_dsl -> n_sync : "sync events" [arrow:open, dashed:true]
edge n_sync -> n_db : "WAL commit" [arrow:block]"## },
    Template { name: "flowchart", kind: "diagram", title: "Processing Flowchart",
        description: "Decision flowchart with validation, processing, and error paths",
        source: r##"aexus-canvas v1
kind: diagram
title: "{{title}}"
direction: TB

node n_start "Receive Input" [shape:capsule, fill:#ECFDF5, stroke:#059669]
node n_parse "Validate DSL" [shape:roundedRect, fill:#EFF6FF, stroke:#2563EB]
node n_valid "Syntax Valid?" [shape:diamond, fill:#FFF7ED, stroke:#EA580C]
node n_exec "Commit to {{storage}}" [shape:roundedRect, fill:#F5F3FF, stroke:#7C3AED]
node n_err "Emit Diagnostics" [shape:roundedRect, fill:#FEF2F2, stroke:#DC2626]
node n_done "Done" [shape:capsule, fill:#F0FDFA, stroke:#0D9488]

edge n_start -> n_parse : "tokenize" [arrow:block]
edge n_parse -> n_valid : "AST check" [arrow:block]
edge n_valid -> n_exec : "Yes" [arrow:block]
edge n_valid -> n_err : "No" [arrow:block, dashed:true, color:#DC2626]
edge n_exec -> n_done : "notify" [arrow:block]"## },
    Template { name: "product-mindmap", kind: "mindmap", title: "Product Strategy",
        description: "Product strategy mind map with boundaries, summaries, and cross-links",
        source: r##"aexus-canvas v1
kind: mindmap
title: "{{title}}"
direction: LR
structure: mindMap

- "{{title}}" [id:root, shape:roundedRect, color:#1E293B, marker:star]
  > Core product direction owned by {{author}}
  - "User Experience" [id:ux, color:#2563EB, marker:priority1]
    - "Instant OmniSearch" [id:ux_search, tag:Core]
    - "Zero-Jitter Canvas" [id:ux_canvas, tag:Performance]
  - "Automation & CLI" [id:cli, color:#059669, marker:idea]
    - "Bidirectional DSL" [id:cli_dsl]
    - "WAL Live Sync" [id:cli_sync]
  - "Success Metrics" [id:metrics, color:#7C3AED, marker:flag]
    - "Sub-10ms Search" [id:m_search]
    - "Zero Data Loss" [id:m_data]

boundary b_core "Release Scope" nodes:[ux, ux_search, ux_canvas, cli, cli_dsl] [color:#3B82F6, dashed:true]
summary s_outcomes "Launch Targets" parent:root nodes:[metrics] [color:#8B5CF6]
link cli_dsl -> ux_canvas : "live preview" [color:#F97316, dashed:true]"## },
    Template { name: "study-tree", kind: "mindmap", title: "Literature Study Tree",
        description: "Academic study outline tree with quotes, methodology, and open questions",
        source: r##"aexus-canvas v1
kind: mindmap
title: "{{title}}"
direction: LR
structure: logicChart

- "{{title}}" [id:root, shape:roundedRect, color:#1E293B]
  - "Research Question" [id:rq, color:#2563EB, marker:question]
    >> "Primary thesis statement from source literature" [page:1]
  - "Methodology" [id:method, color:#059669, marker:idea]
    - "Dataset & Baseline" [id:data]
    - "Ablation Setup" [id:ablation]
  - "Key Findings" [id:findings, color:#EA580C, marker:star]
    - "Quantitative Gains" [id:quant]
    - "Limitations" [id:limits, marker:warning]"## },
    Template { name: "sequence", kind: "diagram", title: "Service Sequence",
        description: "Multi-actor request/response service sequence diagram",
        source: r##"aexus-canvas v1
kind: diagram
title: "{{title}}"
direction: LR

node a_client "Client" [shape:actor, fill:#EFF6FF, stroke:#2563EB, x:60, y:80, w:140, h:68]
node a_gw "{{serviceA}}" [shape:roundedRect, fill:#F5F3FF, stroke:#7C3AED, x:280, y:80, w:170, h:68]
node a_svc "{{serviceB}}" [shape:roundedRect, fill:#ECFDF5, stroke:#059669, x:530, y:80, w:170, h:68]
node a_db "{{storage}}" [shape:cylinder, fill:#FFF7ED, stroke:#EA580C, x:780, y:80, w:160, h:72]

edge a_client -> a_gw : "1. Request" [arrow:block]
edge a_gw -> a_svc : "2. Dispatch" [arrow:block]
edge a_svc -> a_db : "3. Persist" [arrow:block]
edge a_svc -> a_client : "4. Response" [arrow:open, dashed:true]"## },
    Template { name: "erd", kind: "diagram", title: "Domain Entity Schema",
        description: "Entity-relationship schema diagram with foreign-key edges",
        source: r##"aexus-canvas v1
kind: diagram
title: "{{title}}"
direction: LR

group g_schema "SQLite Schema" [fill:#F8FAFC, stroke:#475569] {
  node t_folders "folders (id, name, parent_id)" [shape:rect, fill:#EFF6FF, stroke:#2563EB]
  node t_notes "notes (id, folder_id, title)" [shape:rect, fill:#ECFDF5, stroke:#059669]
  node t_links "entity_cross_links (src, dst)" [shape:rect, fill:#F5F3FF, stroke:#7C3AED]
  node t_canvas "mindmap / drawio" [shape:rect, fill:#FFF7ED, stroke:#EA580C]
}

edge t_folders -> t_notes : "1:N contains" [arrow:block]
edge t_notes -> t_links : "1:N source/target" [arrow:open]
edge t_canvas -> t_links : "1:N cross-link" [arrow:open]"## },
    Template { name: "swot", kind: "mindmap", title: "SWOT Analysis",
        description: "SWOT strategic analysis mind map",
        source: r##"aexus-canvas v1
kind: mindmap
title: "{{title}}"
direction: LR
structure: mindMap

- "{{title}}" [id:root, shape:roundedRect, color:#1E293B]
  - "Strengths" [id:s, color:#059669, marker:check]
    - "Native Swift Performance" [id:s1]
  - "Weaknesses" [id:w, color:#EA580C, marker:warning]
    - "Complex Surface Area" [id:w1]
  - "Opportunities" [id:o, color:#2563EB, marker:idea]
    - "CLI + AI Agent Automation" [id:o1]
  - "Threats" [id:t, color:#DC2626, marker:fire]
    - "Feature Bloat" [id:t1]"## },
    Template { name: "okr", kind: "mindmap", title: "Quarterly OKRs",
        description: "Objectives & Key Results tree with progress schedules",
        source: r##"aexus-canvas v1
kind: mindmap
title: "{{title}}"
direction: LR
structure: orgChart

- "{{title}}" [id:root, shape:roundedRect, color:#1E293B, marker:flag]
  - "O1: Ship Flagship Release" [id:o1, color:#2563EB, marker:priority1, progress:65, assignee:"{{owner}}"]
    - "KR1: 100% CLI Parity" [id:kr1, marker:task75, progress:80, assignee:"{{owner}}"]
    - "KR2: Zero Layout Overflow" [id:kr2, marker:task50, progress:50, assignee:"{{owner}}"]
  - "O2: Real-User Quality" [id:o2, color:#059669, marker:priority2, progress:40, assignee:"{{owner}}"]
    - "KR3: State-Machine Acceptance" [id:kr3, marker:task25, progress:40, assignee:"{{owner}}"]"## },
    Template { name: "roadmap", kind: "mindmap", title: "Product Roadmap",
        description: "Quarterly milestone roadmap with timeline dates and progress",
        source: r##"aexus-canvas v1
kind: mindmap
title: "{{title}}"
direction: LR
structure: timeline

- "{{title}}" [id:root, shape:roundedRect, color:#1E293B, marker:star]
  - "{{quarter}} Foundation" [id:p1, color:#2563EB, start:2026-11-28, end:2026-12-05, progress:100, assignee:"{{owner}}"]
    - "Core Sync & DSL" [id:p1_1, start:2026-11-28, end:2026-12-01, progress:100]
  - "Polish & Unification" [id:p2, color:#059669, start:2026-12-06, end:2026-12-15, progress:50, assignee:"{{owner}}"]
    - "Studio UX Diet" [id:p2_1, start:2026-12-06, end:2026-12-10, progress:50]
  - "Launch Milestone" [id:p3, color:#7C3AED, start:2026-12-20, end:2026-12-20, progress:0, milestone:true]"## },
];

pub(super) fn list() -> Value {
    Value::Array(TEMPLATES.iter().map(|template| json!({
        "id": template.name, "name": template.name, "kind": template.kind, "description": template.description,
    })).collect())
}

pub(super) fn source(name: &str, variables: &Value) -> Result<String, String> {
    let normalized = name.trim().to_lowercase();
    let template = TEMPLATES.iter().find(|template| template.name == normalized).ok_or_else(|| {
        let names = TEMPLATES.iter().map(|template| template.name).collect::<Vec<_>>().join(", ");
        format!("Unknown canvas template '{name}'. Available: {names}.")
    })?;
    let mut merged = BTreeMap::from([
        ("title".to_owned(), template.title.to_owned()), ("author".into(), "Aexus".into()),
        ("serviceA".into(), "API Gateway".into()), ("serviceB".into(), "Core Engine".into()),
        ("storage".into(), "SQLite WAL".into()), ("owner".into(), "Team".into()), ("quarter".into(), "Q1".into()),
    ]);
    if let Some(variables) = variables.as_object() {
        for (key, value) in variables {
            let value = value.as_str().ok_or_else(|| format!("Template variable '{key}' must be a string."))?;
            merged.insert(key.clone(), value.to_owned());
        }
    } else if !variables.is_null() {
        return Err("Template variables must be an object of strings.".into());
    }
    let mut source = template.source.to_owned();
    for (key, value) in merged { source = source.replace(&format!("{{{{{key}}}}}"), &escape(&value)); }
    let unresolved = regex::Regex::new(r"\{\{([A-Za-z0-9_\-]+)\}\}").map_err(|error| error.to_string())?;
    Ok(unresolved.replace_all(&source, "$1").into_owned())
}
