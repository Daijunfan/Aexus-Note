import Foundation
import CoreGraphics

extension AexusCanvasDSL {
    // MARK: - 4. Template Engine

    public static func availableTemplates() -> [CanvasDSLBuiltInTemplate] {
        CanvasDSLBuiltInTemplate.allCases
    }

    public static func templateSource(
        _ name: String,
        variables: [String: String] = [:]
    ) -> Result<String, [CanvasDSLDiagnostic]> {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let template = CanvasDSLBuiltInTemplate(rawValue: normalized) else {
            return .failure([
                CanvasDSLDiagnostic(
                    line: 1,
                    column: 1,
                    severity: .error,
                    message: "Unknown canvas template '\(name)'. Available: \(CanvasDSLBuiltInTemplate.allCases.map(\.rawValue).joined(separator: ", "))."
                )
            ])
        }

        let defaults: [String: String] = [
            "title": defaultTitle(for: template),
            "author": "Aexus",
            "serviceA": "API Gateway",
            "serviceB": "Core Engine",
            "storage": "SQLite WAL",
            "owner": "Team",
            "quarter": "Q1"
        ]
        var merged = defaults
        for (k, v) in variables {
            merged[k] = v
        }

        var raw = rawTemplateText(for: template)
        for (k, v) in merged {
            raw = raw.replacingOccurrences(of: "{{\(k)}}", with: escapeQuotedString(v))
        }
        // Replace any unresolved {{...}} tokens with the variable key name so templates remain valid DSL
        if let regex = try? NSRegularExpression(pattern: #"\{\{([A-Za-z0-9_\-]+)\}\}"#) {
            let ns = raw as NSString
            let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length)).reversed()
            for match in matches {
                if let full = Range(match.range, in: raw),
                   let keyRange = Range(match.range(at: 1), in: raw) {
                    raw.replaceSubrange(full, with: String(raw[keyRange]))
                }
            }
        }
        return .success(raw)
    }

    public static func applyTemplate(
        _ name: String,
        variables: [String: String] = [:]
    ) -> Result<CanvasDSLDocument, [CanvasDSLDiagnostic]> {
        switch templateSource(name, variables: variables) {
        case .success(let source):
            return parse(source)
        case .failure(let diags):
            return .failure(diags)
        }
    }

    private static func defaultTitle(for template: CanvasDSLBuiltInTemplate) -> String {
        switch template {
        case .architecture: return "System Architecture"
        case .flowchart: return "Processing Flowchart"
        case .productMindmap: return "Product Strategy"
        case .studyTree: return "Literature Study Tree"
        case .sequence: return "Service Sequence"
        case .erd: return "Domain Entity Schema"
        case .swot: return "SWOT Analysis"
        case .okr: return "Quarterly OKRs"
        case .roadmap: return "Product Roadmap"
        }
    }

    private static func rawTemplateText(for template: CanvasDSLBuiltInTemplate) -> String {
        switch template {
        case .architecture:
            return """
            aexus-canvas v1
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
            edge n_sync -> n_db : "WAL commit" [arrow:block]
            """

        case .flowchart:
            return """
            aexus-canvas v1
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
            edge n_exec -> n_done : "notify" [arrow:block]
            """

        case .productMindmap:
            return """
            aexus-canvas v1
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
            link cli_dsl -> ux_canvas : "live preview" [color:#F97316, dashed:true]
            """

        case .studyTree:
            return """
            aexus-canvas v1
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
                - "Limitations" [id:limits, marker:warning]
            """

        case .sequence:
            return """
            aexus-canvas v1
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
            edge a_svc -> a_client : "4. Response" [arrow:open, dashed:true]
            """

        case .erd:
            return """
            aexus-canvas v1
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
            edge t_canvas -> t_links : "1:N cross-link" [arrow:open]
            """

        case .swot:
            return """
            aexus-canvas v1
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
                - "Feature Bloat" [id:t1]
            """

        case .okr:
            return """
            aexus-canvas v1
            kind: mindmap
            title: "{{title}}"
            direction: LR
            structure: orgChart

            - "{{title}}" [id:root, shape:roundedRect, color:#1E293B, marker:flag]
              - "O1: Ship Flagship Release" [id:o1, color:#2563EB, marker:priority1, progress:65, assignee:"{{owner}}"]
                - "KR1: 100% CLI Parity" [id:kr1, marker:task75, progress:80, assignee:"{{owner}}"]
                - "KR2: Zero Layout Overflow" [id:kr2, marker:task50, progress:50, assignee:"{{owner}}"]
              - "O2: Real-User Quality" [id:o2, color:#059669, marker:priority2, progress:40, assignee:"{{owner}}"]
                - "KR3: State-Machine Acceptance" [id:kr3, marker:task25, progress:40, assignee:"{{owner}}"]
            """

        case .roadmap:
            return """
            aexus-canvas v1
            kind: mindmap
            title: "{{title}}"
            direction: LR
            structure: timeline

            - "{{title}}" [id:root, shape:roundedRect, color:#1E293B, marker:star]
              - "{{quarter}} Foundation" [id:p1, color:#2563EB, start:2026-11-28, end:2026-12-05, progress:100, assignee:"{{owner}}"]
                - "Core Sync & DSL" [id:p1_1, start:2026-11-28, end:2026-12-01, progress:100]
              - "Polish & Unification" [id:p2, color:#059669, start:2026-12-06, end:2026-12-15, progress:50, assignee:"{{owner}}"]
                - "Studio UX Diet" [id:p2_1, start:2026-12-06, end:2026-12-10, progress:50]
              - "Launch Milestone" [id:p3, color:#7C3AED, start:2026-12-20, end:2026-12-20, progress:0, milestone:true]
            """
        }
    }
}
