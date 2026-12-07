#if DEBUG
import Foundation
import AppKit
import SwiftUI
import AexusCore
import AexusEditor
import AexusGraph
import AexusWorkspace

/// 100% silent, zero-focus-steal (`.prohibited`), isolated-DB offscreen visual review suite
/// (`AEXUS_AUDIT_SUITE=pm_review`) covering all Round-2/3 PM inspection items:
/// LaTeX math display formatting across every pillar, Notes Gallery wide-image clipping & tag contrast,
/// Map auto-fit safe margins & Tree uniform below-dot labels, Pad Style/Templates/DSL/Split/Narrow,
/// Notes Aa popover, Focus Mode, Secondary views (Pages, Tags, Attachments, Recently Deleted),
/// OmniSearch (`math` & `>` commands), Shortcuts HUD, Welcome 3 slides, and all 4 Settings tabs.
@MainActor
enum OffscreenPMReviewAudit {
    static func run(outputDirectory: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let prevLang = L10n.currentLanguage
        defer {
            L10n.setLanguage(prevLang)
            AexusLocalization.shared.setLanguage(prevLang)
        }

        let outURL = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("aexus-pm-review-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let dbURL = tempRoot.appendingPathComponent("pm_review.sqlite")
        let appState = AppState(
            databaseURL: dbURL,
            attachmentsBaseURL: tempRoot
        )
        appState.settings.zoomScale = 1.0
        appState.sidebarStore.zoomScale = 1.0
        appState.sidebarStore.isOnboardingPresented = false
        appState.settings.appearance = .light

        func setLang(_ lang: AppLanguage) {
            appState.settings.language = lang
            AexusLocalization.shared.setLanguage(lang)
            L10n.setLanguage(lang)
            OffscreenVisualAudit.pumpRunLoop(seconds: 0.14)
        }

        let sizeWide = CGSize(width: 1440, height: 900)
        let sizeNarrow = CGSize(width: 880, height: 580)

        setLang(.en)

        // ------------------------------------------------------------------
        // 1. Seed realistic multi-pillar dataset including exact user LaTeX notes
        // ------------------------------------------------------------------
        let mathFolder = appState.createFolder(name: "Math", parentId: nil)
        let engFolder = appState.createFolder(name: "Engineering", parentId: nil)
        let planFolder = appState.createFolder(name: "产品规划", parentId: nil)

        // Math Note 1: starts with raw LaTeX segment (exact user formula!)
        let mathNote1 = appState.createNewNote(inFolder: mathFolder?.id, isQuickNote: false)
        if let mathNote1 {
            let doc = NoteDocument(segments: [
                .latex(id: UUID(), expression: #"x_1 = e_1, \quad x_2 = e_2, \quad x_3 = e_3, \quad x_4 = e_4"#),
                .richText(id: UUID(), paragraphs: [
                    RichParagraph(style: .body, runs: [TextRun(text: #"线性变换基向量展开：设 $\xi_1 \in V_1 \cap V_2 \subset \mathbb{R}^4$，则 $A^{-1} = \frac{1}{\det(A)} A^T$。"#)]),
                    RichParagraph(style: .body, runs: [TextRun(text: "#线性代数 #功能清单")])
                ])
            ])
            appState.updateNoteDocument(noteId: mathNote1.id, document: doc)
            appState.flushPendingSaves(flushDrawioCanvas: false)
        }

        // Math Note 2: Greek + set intersection + blackboard bold R^4
        let mathNote2 = appState.createNewNote(inFolder: mathFolder?.id, isQuickNote: false)
        if let mathNote2 {
            let doc = NoteDocument(segments: [
                .latex(id: UUID(), expression: #"\xi_1, \xi_2 \in V_1 \cap V_2 \subset \mathbb{R}^4"#),
                .richText(id: UUID(), paragraphs: [
                    RichParagraph(style: .body, runs: [TextRun(text: #"子空间交集维度公式与正交补证明。 #Ticket总览 #功能清单"#)])
                ])
            ])
            appState.updateNoteDocument(noteId: mathNote2.id, document: doc)
            appState.flushPendingSaves(flushDrawioCanvas: false)
        }

        // Math Note 3: Wide panoramic math screenshot attachment (verifies P0-1 Gallery clipping!) + LaTeX title
        let mathNote3 = appState.createNewNote(inFolder: mathFolder?.id, isQuickNote: false)
        if let mathNote3 {
            var segments: [DocumentSegment] = [
                .latex(id: UUID(), expression: #"E_{12}, E_{21}, E_{22} \in M_2(\mathbb{R})"#)
            ]
            if let widePNG = makePanoramicMathImagePNG(width: 1400, height: 220),
               let saved = try? appState.attachmentStore.saveData(
                   widePNG,
                   noteId: mathNote3.id,
                   filename: "matrix_basis_panoramic.png",
                   kind: .image,
                   mimeType: "image/png"
               ) {
                appState.handleAttachmentAdded(saved)
                segments.append(.attachment(id: UUID(), attachmentId: saved.id, displaySize: .large))
            }
            segments.append(.richText(id: UUID(), paragraphs: [
                RichParagraph(style: .body, runs: [TextRun(text: "Matrix basis panoramic capture verification #功能清单")])
            ]))
            appState.updateNoteDocument(noteId: mathNote3.id, document: NoteDocument(segments: segments))
            appState.flushPendingSaves(flushDrawioCanvas: false)
        }

        // Handle / snake_case Note 4: verifies `@djf_mac` and `aexus_notes.sqlite` stay 100% untouched!
        let handleNote = appState.createNewNote(inFolder: engFolder?.id, isQuickNote: false)
        if let handleNote {
            let doc = NoteDocument.fromPlainText("""
            @djf_mac @research-execution
            Database file: aexus_notes.sqlite (WAL mode)
            Inline formula test: $\\forall x \\in \\mathbb{R}, \\|x\\| \\ge 0$
            #API设计 #Ticket总览
            """)
            appState.updateNoteDocument(noteId: handleNote.id, document: doc)
            appState.flushPendingSaves(flushDrawioCanvas: false)
        }

        // Additional connected + orphan notes so Map Global / Tree orphan grid is richly populated
        let linkedTitles: [(UUID?, String)] = [
            (engFolder?.id, "ADE 设计哲学\n1. 本地优先与零延迟\n2. 双向链接与画布融合 #API设计"),
            (engFolder?.id, "API 网关与边缘路由规范\n统一鉴权、熔断与灰度流量分发。"),
            (engFolder?.id, "分布式状态机与 WAL 协议\n日志复制与幂等恢复边界。"),
            (planFolder?.id, "Q4 产品里程碑排期\n核心模块验收与发布清单 #功能清单"),
            (planFolder?.id, "节点拓扑布局算法笔记\n力导图与多列孤立节点网格排版。"),
            (planFolder?.id, "性能预算与 120fps 渲染规范\n视口裁剪与零阻塞后台持久化。"),
            (engFolder?.id, "缓存淘汰策略复盘\nLRU 内存上限与热数据钉选机制。"),
            (planFolder?.id, "设计系统色彩与对比度指南\n暖纸基底与 WCAG 可访问深琥珀色。")
        ]
        var extraNotes: [Note] = []
        for (folderId, content) in linkedTitles {
            if let note = appState.createNewNote(inFolder: folderId, isQuickNote: false) {
                appState.updateNoteDocument(noteId: note.id, document: .fromPlainText(content))
                appState.flushPendingSaves(flushDrawioCanvas: false)
                extraNotes.append(note)
            }
        }

        // Connect a small connected cluster while leaving 6+ notes as orphans for Tree orphan grid test!
        if let mathNote1, let mathNote2, let handleNote, extraNotes.count >= 2 {
            appState.connectNotesSilently(sourceId: handleNote.id, targetId: mathNote1.id)
            appState.connectNotesSilently(sourceId: handleNote.id, targetId: mathNote2.id)
            appState.connectNotesSilently(sourceId: extraNotes[0].id, targetId: extraNotes[1].id)
            appState.flushPendingSaves(flushDrawioCanvas: false)
        }

        // Create 2 trashed notes (including a LaTeX note!) for Recently Deleted verification
        if let trash1 = appState.createNewNote(inFolder: engFolder?.id, isQuickNote: false) {
            appState.updateNoteDocument(noteId: trash1.id, document: .fromPlainText("Legacy Draft Note\nArchived before v7 cleanup."))
            appState.flushPendingSaves(flushDrawioCanvas: false)
            appState.deleteNote(noteId: trash1.id)
        }
        if let trash2 = appState.createNewNote(inFolder: mathFolder?.id, isQuickNote: false) {
            let doc = NoteDocument(segments: [.latex(id: UUID(), expression: #"\lambda_1 + \lambda_2 = \operatorname{tr}(A)"#)])
            appState.updateNoteDocument(noteId: trash2.id, document: doc)
            appState.flushPendingSaves(flushDrawioCanvas: false)
            appState.deleteNote(noteId: trash2.id)
        }

        // Seed 1 Block Page for Pages Home verification
        appState.blockWorkspaceStore.bootstrapIfNeeded(seedSamplesIfEmpty: true)
        appState.reloadPageTree()

        // Seed a long Chinese note to bind to the titled `Core Module` Pad node, verifying that
        // titled shapes display ONLY the ultra-minimal interior top-right micro-icon (zero floating pill).
        let longZhNote = appState.createNewNote(inFolder: mathFolder?.id, isQuickNote: false)
        if let longZhNote {
            let doc = NoteDocument.fromPlainText("""
            如果两个线性变换对每个基向量的作用都相同，则它们在整个空间上完全相等
            线性映射唯一性定理：由基向量的像唯一确定整个向量空间上的线性变换。
            """)
            appState.updateNoteDocument(noteId: longZhNote.id, document: doc)
            appState.flushPendingSaves(flushDrawioCanvas: false)
        }

        // Seed a 3-node Pad diagram (`Architecture Blueprint`: 1 Text + 1 titled bound node + 1 empty-label bound math node)
        // with an intentionally stale cached `node_count = 1` in SQLite to verify P2 self-healing (`1 -> 3`)!
        appState.drawioStore.bootstrapIfNeeded()
        var archDiagramId: UUID?
        if let repo = appState.drawioStore.repository, let mathNote1, let longZhNote {
            let legacyXML = """
            <mxfile host="AexusNotes" version="32.7.4" type="device">
              <diagram id="p_arch" name="Page-1">
                <mxGraphModel dx="1200" dy="800" grid="1" page="0" math="1">
                  <root>
                    <mxCell id="0"/>
                    <mxCell id="1" parent="0"/>
                    <mxCell id="n_15" value="Core Linear Algebra Module" style="text;html=1;align=center;verticalAlign=middle;resizable=0;points=[];autosize=1;strokeColor=none;fillColor=none;fontSize=15;fontStyle=1;" vertex="1" parent="1">
                      <mxGeometry x="240" y="110" width="220" height="32" as="geometry"/>
                    </mxCell>
                    <UserObject label="Core Module" aexusNoteId="\(longZhNote.id.uuidString)" id="n_17">
                      <mxCell style="rounded=1;whiteSpace=wrap;html=1;fillColor=#EFF6FF;strokeColor=#3B82F6;fontColor=#1E3A8A;strokeWidth=1.5;fontSize=13;fontStyle=1;" vertex="1" parent="1">
                        <mxGeometry x="110" y="196" width="180" height="74" as="geometry"/>
                      </mxCell>
                    </UserObject>
                    <UserObject label="" aexusNoteId="\(mathNote1.id.uuidString)" id="n_16">
                      <mxCell style="rounded=1;whiteSpace=wrap;html=1;fillColor=#FFFBEB;strokeColor=#D97706;fontColor=#78350F;strokeWidth=1.5;" vertex="1" parent="1">
                        <mxGeometry x="350" y="191" width="240" height="84" as="geometry"/>
                      </mxCell>
                    </UserObject>
                  </root>
                </mxGraphModel>
              </diagram>
            </mxfile>
            """
            if let created = try? repo.createDiagram(
                title: "Architecture Blueprint",
                folderId: engFolder?.id,
                xmlContent: legacyXML,
                svgPreview: nil,
                icon: "flowchart",
                accentHex: "#0284C7",
                autoBindNewNodes: false,
                syncEdgesToNoteLinks: true,
                indexBindings: true
            ) {
                archDiagramId = created.id
                // Simulate pre-fix legacy DB row with stale `node_count = 1`
                try? repo.updateCachedMetrics(diagramId: created.id, nodeCount: 1, edgeCount: 0)
                appState.drawioStore.reloadDiagramsAndBindings()
            }
        }

        // ------------------------------------------------------------------
        // 2. Capture Notes + Inspector (ZH Light, EN Dark) + Aa Popover (EN & ZH)
        // ------------------------------------------------------------------
        if let mathNote1 {
            appState.navigateToNote(id: mathNote1.id)
        }
        appState.sidebarStore.activeSidebarTab = .explorer
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.sidebarStore.centerMode = .noteEditor
        appState.viewMode = .list
        appState.isInspectorVisible = true
        appState.refreshActiveNoteContext()
        appState.toastItem = nil

        setLang(.zhHans)
        appState.settings.appearance = .light
        OffscreenVisualAudit.pumpRunLoop(seconds: 0.45)
        appState.toastItem = nil
        OffscreenVisualAudit.pumpRunLoop(seconds: 0.10)
        OffscreenVisualAudit.captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: sizeWide, isDark: false,
            to: outURL.appendingPathComponent("pm_01_notes_zh_light_inspector.png")
        )

        setLang(.en)
        appState.settings.appearance = .dark
        appState.toastItem = nil
        OffscreenVisualAudit.pumpRunLoop(seconds: 0.30)
        appState.toastItem = nil
        OffscreenVisualAudit.captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: sizeWide, isDark: true,
            to: outURL.appendingPathComponent("pm_02_notes_en_dark.png")
        )
        appState.settings.appearance = .light

        // Notes Aa Formatting Popover (EN & ZH) — verifies Subheading zero truncation!
        let fmtController = EditorCommandController()
        setLang(.en)
        OffscreenVisualAudit.captureRetina(
            view: FormattingPopoverView(controller: fmtController)
                .background(AppleNotesTheme.editorBackground)
                .observeAexusLanguage(),
            size: CGSize(width: 410, height: 370), isDark: false,
            to: outURL.appendingPathComponent("pm_03_notes_aa_popover_en.png")
        )
        setLang(.zhHans)
        OffscreenVisualAudit.captureRetina(
            view: FormattingPopoverView(controller: fmtController)
                .background(AppleNotesTheme.editorBackground)
                .observeAexusLanguage(),
            size: CGSize(width: 410, height: 370), isDark: false,
            to: outURL.appendingPathComponent("pm_03b_notes_aa_popover_zh.png")
        )

        // ------------------------------------------------------------------
        // 3. Notes Gallery (wide image clip + formatted LaTeX + accessible tags) & Focus Mode
        // ------------------------------------------------------------------
        setLang(.en)
        appState.isInspectorVisible = false
        appState.sidebarStore.activeSidebarTab = .explorer
        appState.sidebarStore.selectedDestination = .allNotes
        appState.viewMode = .gallery
        appState.toastItem = nil
        OffscreenVisualAudit.pumpRunLoop(seconds: 0.35)
        OffscreenVisualAudit.captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: sizeWide, isDark: false,
            to: outURL.appendingPathComponent("pm_04_notes_gallery_light.png")
        )

        // Focus Mode (enter while Inspector is open -> Inspector MUST hide!)
        appState.viewMode = .list
        if let handleNote { appState.navigateToNote(id: handleNote.id) }
        appState.isInspectorVisible = true
        OffscreenVisualAudit.pumpRunLoop(seconds: 0.20)
        appState.toggleFocusMode()
        appState.toastItem = nil
        OffscreenVisualAudit.pumpRunLoop(seconds: 0.25)
        OffscreenVisualAudit.captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: sizeWide, isDark: false,
            to: outURL.appendingPathComponent("pm_05_focus_mode_en.png")
        )
        appState.toggleFocusMode() // exit Focus Mode
        appState.isInspectorVisible = false

        // ------------------------------------------------------------------
        // 4. Secondary Views: Pages Home, Tags & Smart Folders, Attachments, Recently Deleted
        // ------------------------------------------------------------------
        setLang(.en)
        appState.openBlockWorkspace()
        appState.blockWorkspaceStore.activeSurface = .home
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.toastItem = nil
        OffscreenVisualAudit.pumpRunLoop(seconds: 0.30)
        OffscreenVisualAudit.captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: sizeWide, isDark: false,
            to: outURL.appendingPathComponent("pm_06_pages_home_en.png")
        )

        appState.selectSidebarTab(.tagsAndSmart)
        appState.toastItem = nil
        OffscreenVisualAudit.pumpRunLoop(seconds: 0.25)
        OffscreenVisualAudit.captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: sizeWide, isDark: false,
            to: outURL.appendingPathComponent("pm_07_tags_smart_en.png")
        )

        appState.selectSidebarTab(.attachments)
        appState.toastItem = nil
        OffscreenVisualAudit.pumpRunLoop(seconds: 0.25)
        OffscreenVisualAudit.captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: sizeWide, isDark: false,
            to: outURL.appendingPathComponent("pm_08_attachments_en.png")
        )

        appState.selectSidebarTab(.trash)
        appState.toastItem = nil
        OffscreenVisualAudit.pumpRunLoop(seconds: 0.25)
        OffscreenVisualAudit.captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: sizeWide, isDark: false,
            to: outURL.appendingPathComponent("pm_09_recently_deleted_en.png")
        )

        // ------------------------------------------------------------------
        // 5. Map (Note Topology): Global, Tree (orphan grid!), Local + Folder Filter Dark, Narrow 880x580
        // ------------------------------------------------------------------
        setLang(.en)
        appState.openNoteTopologyStudio()
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.sidebarStore.highlightedGraphFolderId = nil
        appState.knowledgeGraphSession.folderId = nil
        appState.knowledgeGraphSession.mode = .forceGraph
        appState.toastItem = nil
        OffscreenVisualAudit.pumpRunLoop(seconds: 0.65)
        OffscreenVisualAudit.captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: sizeWide, isDark: false,
            to: outURL.appendingPathComponent("pm_10_map_global_en_light.png")
        )

        appState.knowledgeGraphSession.mode = .mindmapReady
        OffscreenVisualAudit.pumpRunLoop(seconds: 0.55)
        OffscreenVisualAudit.captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: sizeWide, isDark: false,
            to: outURL.appendingPathComponent("pm_11_map_tree_en_light.png")
        )

        setLang(.zhHans)
        appState.settings.appearance = .dark
        appState.knowledgeGraphSession.mode = .radialLocal
        if let mathFolder {
            appState.sidebarStore.highlightedGraphFolderId = mathFolder.id
            appState.knowledgeGraphSession.folderId = mathFolder.id
        }
        OffscreenVisualAudit.pumpRunLoop(seconds: 0.55)
        OffscreenVisualAudit.captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: sizeWide, isDark: true,
            to: outURL.appendingPathComponent("pm_12_map_local_folder_zh_dark.png")
        )

        setLang(.en)
        appState.settings.appearance = .light
        appState.sidebarStore.highlightedGraphFolderId = nil
        appState.knowledgeGraphSession.folderId = nil
        appState.knowledgeGraphSession.mode = .forceGraph
        OffscreenVisualAudit.pumpRunLoop(seconds: 0.55)
        OffscreenVisualAudit.captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: sizeNarrow, isDark: false,
            to: outURL.appendingPathComponent("pm_13_map_narrow_880x580.png")
        )

        // ------------------------------------------------------------------
        // 6. Pad (Node Flow): Wide EN Light, Split Note ZH Dark, DSL Drawer, Narrow 880x580, Style & Templates Popovers
        // ------------------------------------------------------------------
        setLang(.en)
        appState.settings.appearance = .light
        appState.openDrawioStudio(diagramId: archDiagramId)
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.drawioStore.isSplitStudioVisible = false
        appState.sidebarStore.isVisualCanvasDSLPaneVisible = false
        appState.toastItem = nil
        OffscreenVisualAudit.captureRetinaWithWebViewWarmup(
            view: MainWorkspaceView(appState: appState),
            size: sizeWide, isDark: false, warmupSeconds: 1.8,
            to: outURL.appendingPathComponent("pm_14_pad_nodeflow_en_light.png")
        )

        setLang(.zhHans)
        appState.settings.appearance = .dark
        appState.drawioStore.isSplitStudioVisible = true
        appState.sidebarStore.isVisualCanvasDSLPaneVisible = false
        OffscreenVisualAudit.captureRetinaWithWebViewWarmup(
            view: MainWorkspaceView(appState: appState),
            size: sizeWide, isDark: true, warmupSeconds: 1.2,
            to: outURL.appendingPathComponent("pm_15_pad_split_note_zh_dark.png")
        )

        setLang(.en)
        appState.settings.appearance = .light
        appState.drawioStore.isSplitStudioVisible = false
        appState.sidebarStore.isVisualCanvasDSLPaneVisible = true
        OffscreenVisualAudit.captureRetinaWithWebViewWarmup(
            view: MainWorkspaceView(appState: appState),
            size: sizeWide, isDark: false, warmupSeconds: 1.0,
            to: outURL.appendingPathComponent("pm_16_pad_dsl_drawer_en.png")
        )

        OffscreenVisualAudit.captureRetinaWithWebViewWarmup(
            view: MainWorkspaceView(appState: appState),
            size: sizeNarrow, isDark: false, warmupSeconds: 1.0,
            to: outURL.appendingPathComponent("pm_17_pad_narrow_dsl_880x580.png")
        )
        appState.sidebarStore.isVisualCanvasDSLPaneVisible = false

        // Pad Style Popover (EN & ZH) — verifies `"Thin"` never wraps to `"Thi\nn"`!
        setLang(.en)
        OffscreenVisualAudit.captureRetina(
            view: DrawioStyleInspectorPopover(
                canvasController: appState.drawioStore.canvasController,
                drawioStore: appState.drawioStore,
                accentColor: Color(hex: "#0284C7"),
                onDismiss: {}
            )
            .background(AppleNotesTheme.editorBackground)
            .observeAexusLanguage(),
            size: CGSize(width: 390, height: 520), isDark: false,
            to: outURL.appendingPathComponent("pm_18_pad_style_popover_en.png")
        )
        setLang(.zhHans)
        OffscreenVisualAudit.captureRetina(
            view: DrawioStyleInspectorPopover(
                canvasController: appState.drawioStore.canvasController,
                drawioStore: appState.drawioStore,
                accentColor: Color(hex: "#0284C7"),
                onDismiss: {}
            )
            .background(AppleNotesTheme.editorBackground)
            .observeAexusLanguage(),
            size: CGSize(width: 390, height: 520), isDark: false,
            to: outURL.appendingPathComponent("pm_18b_pad_style_popover_zh.png")
        )

        // Pad Templates Modal (EN & ZH) — verifies ALL 6 cards zero title truncation!
        setLang(.en)
        OffscreenVisualAudit.captureRetina(
            view: DrawioTemplateGallerySheet(
                accentColor: appState.sidebarStore.accentColor,
                onSelectTemplate: { _, _ in },
                onCancel: {}
            )
            .observeAexusLanguage(),
            size: CGSize(width: 720, height: 560), isDark: false,
            to: outURL.appendingPathComponent("pm_19_pad_templates_modal_en.png")
        )
        setLang(.zhHans)
        OffscreenVisualAudit.captureRetina(
            view: DrawioTemplateGallerySheet(
                accentColor: appState.sidebarStore.accentColor,
                onSelectTemplate: { _, _ in },
                onCancel: {}
            )
            .observeAexusLanguage(),
            size: CGSize(width: 720, height: 560), isDark: false,
            to: outURL.appendingPathComponent("pm_19b_pad_templates_modal_zh.png")
        )

        // ------------------------------------------------------------------
        // 7. OmniSearch (Math LaTeX + `>` Commands), Shortcuts HUD, Welcome 3 Slides, Settings 4 Tabs
        // ------------------------------------------------------------------
        setLang(.en)
        appState.selectSidebarTab(.explorer)
        if let mathNote1 { appState.navigateToNote(id: mathNote1.id) }
        appState.toastItem = nil

        GlobalOmniSearchController.shared.present(initialQuery: "e_1", category: .all, appState: appState)
        OffscreenVisualAudit.pumpRunLoop(seconds: 0.25)
        OffscreenVisualAudit.captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: sizeWide, isDark: false,
            to: outURL.appendingPathComponent("pm_20_omnisearch_math_en.png")
        )

        GlobalOmniSearchController.shared.present(initialQuery: ">", category: .commands, appState: appState)
        OffscreenVisualAudit.pumpRunLoop(seconds: 0.25)
        OffscreenVisualAudit.captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: sizeWide, isDark: false,
            to: outURL.appendingPathComponent("pm_21_omnisearch_commands_en.png")
        )
        appState.dismissGlobalSearch()

        appState.sidebarStore.isShortcutCheatSheetPresented = true
        OffscreenVisualAudit.pumpRunLoop(seconds: 0.20)
        OffscreenVisualAudit.captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: sizeWide, isDark: false,
            to: outURL.appendingPathComponent("pm_22_shortcuts_hud_en.png")
        )
        appState.sidebarStore.isShortcutCheatSheetPresented = false

        // Welcome Tour: all 3 slides in Light Mode
        let welcomeSize = CGSize(width: 1120, height: 740)
        for step in 0..<3 {
            OffscreenVisualAudit.captureRetina(
                view: WelcomeOnboardingOverlayView(
                    appState: appState,
                    isPresented: .constant(true),
                    initialStepIndex: step
                )
                .observeAexusLanguage(),
                size: welcomeSize, isDark: false,
                to: outURL.appendingPathComponent("pm_\(23 + step)_welcome_\(step + 1).png")
            )
        }

        // Settings: all 4 tabs (General, Editor, Lock, Data)
        var settingsModel = appState.settings
        let settingsBinding = Binding<AppSettings>(get: { settingsModel }, set: { settingsModel = $0 })
        let settingsSize = CGSize(width: 620, height: 600)
        let settingsTabs: [(SettingsView.SettingsTab, String)] = [
            (.general, "pm_26_settings_general.png"),
            (.editor, "pm_27_settings_editor.png"),
            (.lock, "pm_28_settings_lock.png"),
            (.data, "pm_29_settings_data.png")
        ]
        for (tab, filename) in settingsTabs {
            OffscreenVisualAudit.captureRetina(
                view: SettingsView(
                    settings: settingsBinding,
                    hasMasterPassword: false,
                    initialTab: tab,
                    onOpenSetPassword: {},
                    onOpenChangePassword: {},
                    onImportFiles: {},
                    onImportFolder: {},
                    onExportAllMarkdown: {},
                    onCreateBackup: {},
                    onRestoreBackup: {}
                )
                .observeAexusLanguage(),
                size: settingsSize, isDark: false,
                to: outURL.appendingPathComponent(filename)
            )
        }

        // Verify legacy nodeCount self-healing in runtime state
        let healedNodeCount = appState.drawioStore.diagrams.first(where: { $0.id == archDiagramId })?.nodeCount ?? -1
        print("PM_REVIEW_METRICS: healedArchitectureBlueprintNodeCount=\(healedNodeCount) activeWordCount=\(appState.editorStatsStore.wordCount) activeCharCount=\(appState.editorStatsStore.characterCount)")
        print("PM_REVIEW_AUDIT_DONE: \(outURL.path)")
    }

    private static func makePanoramicMathImagePNG(width: Int, height: Int) -> Data? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.current = ctx
        NSColor(calibratedRed: 0.99, green: 0.985, blue: 0.96, alpha: 1.0).setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: width, height: height)).fill()
        NSColor(calibratedRed: 0.85, green: 0.65, blue: 0.15, alpha: 0.35).setStroke()
        let border = NSBezierPath(rect: NSRect(x: 6, y: 6, width: width - 12, height: height - 12))
        border.lineWidth = 4
        border.stroke()
        let formula = "E₁₂ = [0, 1; 0, 0],   E₂₁ = [0, 0; 1, 0],   E₂₂ = [0, 0; 0, 1]   ∈   M₂(ℝ)   (1400×220 panoramic test)" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 30, weight: .semibold),
            .foregroundColor: NSColor(calibratedRed: 0.15, green: 0.14, blue: 0.12, alpha: 1.0)
        ]
        formula.draw(at: NSPoint(x: 42, y: (height - 40) / 2), withAttributes: attrs)
        return rep.representation(using: .png, properties: [:])
    }
}
#endif
