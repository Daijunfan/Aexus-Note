#if DEBUG
import Foundation
import AppKit
import CoreImage
import PDFKit
import SwiftUI
import WebKit
import AexusCore
import AexusEditor
import AexusGraph
import AexusStudy
import AexusWorkspace

/// 100% invisible off-screen visual QA renderer (`.prohibited` activation policy, zero visible windows,
/// zero focus steal, isolated temporary SQLite database). Captures real pixel-exact SwiftUI + AppKit PNGs
/// so visual proportions can be inspected directly without ever disturbing the user's desktop.
@MainActor
enum OffscreenVisualAudit {
    static func run(outputDirectory: String) {
        if let output = ProcessInfo.processInfo.environment["AEXUS_APPSTATE_BENCH_DIR"], !output.isEmpty {
            AppStateBenchmarkRunner.run(outputDirectory: output)
            return
        }
        if OffscreenAuditFixtureReplay.begin(outputDirectory: outputDirectory) { return }
        if ProcessInfo.processInfo.environment["AEXUS_AUDIT_SUITE"] == "bilingual" {
            runBilingualUXAudit(outputDirectory: outputDirectory)
            return
        }
        if ProcessInfo.processInfo.environment["AEXUS_AUDIT_SUITE"] == "folder_qa" {
            runFolderAndInlineRenameQA(outputDirectory: outputDirectory)
            return
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let outURL = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("aexus-visual-audit-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let auditSizes = parseAuditSizes()
        let primarySize = auditSizes.first ?? CGSize(width: 1440, height: 900)
        let narrowSize = auditSizes.last ?? CGSize(width: 860, height: 540)

        let dbURL = tempRoot.appendingPathComponent("audit.sqlite")
        let appState = AppState(
            databaseURL: dbURL,
            attachmentsBaseURL: tempRoot
        )

        OffscreenAuditFixtureReplay.attach(appState)

        // Ensure crisp default 100% zoom & default font size for honest first-impression inspection
        appState.settings.zoomScale = 1.0
        appState.sidebarStore.zoomScale = 1.0
        appState.sidebarStore.isOnboardingPresented = false

        // Seed realistic Chinese + English notes & folder structure mirroring real user usage
        let designFolder = appState.createFolder(name: "架构与设计", parentId: nil)
        let n1 = appState.createNewNote(inFolder: designFolder?.id, isQuickNote: false)
        if let n1 {
            let doc = NoteDocument.fromPlainText("""
            ADE 设计哲学
            1. 基础工作节点上下文干净，只有少量污染
            2. 工作是下级，上级是验收
            3. 提供全套 CLI 接口和 API 说明文档
            4. API 说明文档统一放在一个地方，只保存一份
            5. API 还有更新接口，能查看上一次和这次修改了哪些内容
            6. 初始化时只告诉角色背景、职级等必要信息，角色会自己根据需要去阅读
            7. 上级能给下级发消息，反之不行
            8. 上级可以抓取下级的上下文
            9. 一个节点是一个基础单位（node），对应一名员工（Worker / Employee）
            10. 节点是广义上的节点，内部可以是复杂工作流结构，对外只有一个入口和出口
            """)
            appState.updateNoteDocument(noteId: n1.id, document: doc)
        }
        let n2 = appState.createNewNote(inFolder: designFolder?.id, isQuickNote: false)
        if let n2 {
            appState.updateNoteDocument(noteId: n2.id, document: .fromPlainText("DAG 节点通信协议\n定义上下级消息传递与上下文抓取边界。"))
        }
        let n3 = appState.createNewNote(inFolder: nil, isQuickNote: false)
        if let n3 {
            appState.updateNoteDocument(noteId: n3.id, document: .fromPlainText("API 规范与版本演进\n统一文档源与向后兼容策略。"))
        }
        let n4 = appState.createNewNote(inFolder: nil, isQuickNote: false)
        if let n4 {
            appState.updateNoteDocument(noteId: n4.id, document: .fromPlainText("Q4 里程碑排期\n核心模块验收与上线计划。"))
        }

        // Seed Knowledge Graph note links & MindMap Studio documents
        if let n1, let n2, let n3, let n4 {
            appState.connectNotesSilently(sourceId: n1.id, targetId: n2.id)
            appState.connectNotesSilently(sourceId: n1.id, targetId: n3.id)
            appState.connectNotesSilently(sourceId: n2.id, targetId: n4.id)
            appState.selectedNoteId = n1.id
            appState.selectedNoteIds = [n1.id]
        }
        appState.mindMapStore.bootstrapIfNeeded()

        appState.toastItem = nil
        pumpRunLoop(seconds: 0.20)

        // 1. Notes Editor View WITH Sidebar Expanded (1440 x 900)
        appState.sidebarStore.activeSidebarTab = .explorer
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.sidebarStore.centerMode = .noteEditor
        appState.viewMode = .list
        capture(
            view: MainWorkspaceView(appState: appState),
            size: primarySize,
            to: outURL.appendingPathComponent("audit_01_notes_\(sizeTag(primarySize)).png")
        )

        // 2. Unified Pad — Note Topology View (Primary + Narrow)
        OffscreenAuditFixtureReplay.openTopology(appState)
        appState.sidebarStore.isSidebarPanelExpanded = true
        pumpRunLoop(seconds: 0.25)
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: primarySize,
            isDark: false,
            to: outURL.appendingPathComponent("audit_02_graph_\(sizeTag(primarySize)).png")
        )
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: narrowSize,
            isDark: false,
            to: outURL.appendingPathComponent("audit_03_graph_narrow_\(sizeTag(narrowSize)).png")
        )

        // 3. Visual Canvas Studio — MindMap Mode across requested AEXUS_AUDIT_SIZES + Outliner / Gantt
        OffscreenAuditFixtureReplay.openMindMap(appState)
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.sidebarStore.isVisualCanvasDSLPaneVisible = false
        appState.mindMapStore.activeSubMode = .map
        pumpRunLoop(seconds: 0.20)
        for sz in auditSizes {
            captureRetina(
                view: MainWorkspaceView(appState: appState),
                size: sz,
                isDark: false,
                to: outURL.appendingPathComponent("audit_04_visual_canvas_mindmap_\(sizeTag(sz)).png")
            )
        }

        appState.mindMapStore.activeSubMode = .gantt
        pumpRunLoop(seconds: 0.15)
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: primarySize,
            isDark: false,
            to: outURL.appendingPathComponent("audit_04b_mindmap_gantt_\(sizeTag(primarySize)).png")
        )

        appState.mindMapStore.activeSubMode = .outliner
        pumpRunLoop(seconds: 0.15)
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: primarySize,
            isDark: false,
            to: outURL.appendingPathComponent("audit_06_mindmap_outliner_\(sizeTag(primarySize)).png")
        )
        appState.mindMapStore.activeSubMode = .map

        // 4. Visual Canvas Studio — Live Bidirectional DSL Drawer (1220x780 & Narrow)
        appState.sidebarStore.isVisualCanvasDSLPaneVisible = true
        pumpRunLoop(seconds: 0.20)
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: CGSize(width: 1220, height: 780),
            isDark: false,
            to: outURL.appendingPathComponent("audit_20_visual_canvas_dsl_1220x780.png")
        )
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: narrowSize,
            isDark: false,
            to: outURL.appendingPathComponent("audit_21_visual_canvas_dsl_\(sizeTag(narrowSize)).png")
        )
        appState.sidebarStore.isVisualCanvasDSLPaneVisible = false

        // 5. Tasks & Databases View (1440 x 900)
        appState.sidebarStore.activeSidebarTab = .explorer
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.openWorkspaceStudio()
        capture(
            view: MainWorkspaceView(appState: appState),
            size: primarySize,
            to: outURL.appendingPathComponent("audit_05_tasks_\(sizeTag(primarySize)).png")
        )

        // 6. Live AppKit AppleNotesTextView QA: exact `7.` Backspace + Inline Copy/Paste pixel verification
        captureEditorBackspaceAndPasteQA(to: outURL.appendingPathComponent("audit_07_editor_backspace_paste.png"))

        // 7. Visual Canvas Studio — Draw.io + Split Note Studio (Primary & Narrow)
        appState.drawioStore.bootstrapIfNeeded()
        if let compiledDiag = appState.drawioStore.compileFolderSubgraphToDiagram(folderId: designFolder?.id, isDark: false) {
            OffscreenAuditFixtureReplay.openDrawio(appState, diagramId: compiledDiag.id, spotlightNoteId: n1?.id)
            appState.drawioStore.isSplitStudioVisible = true
            if let n1 {
                appState.insertInlineDrawioBlock(into: n1.id, diagramId: compiledDiag.id)
            }
        } else {
            OffscreenAuditFixtureReplay.openDrawio(appState, spotlightNoteId: n1?.id)
            appState.drawioStore.isSplitStudioVisible = true
        }
        appState.toastItem = nil
        pumpRunLoop(seconds: 1.0)
        capture(
            view: MainWorkspaceView(appState: appState),
            size: primarySize,
            to: outURL.appendingPathComponent("audit_08_drawio_studio_\(sizeTag(primarySize)).png")
        )
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: narrowSize,
            isDark: false,
            to: outURL.appendingPathComponent("audit_09_drawio_narrow_\(sizeTag(narrowSize)).png")
        )
        appState.drawioStore.isSplitStudioVisible = false

        // 8. Note Detail with Reverse Draw.io Backlink Pill + Embedded /drawio Live Block (1440x900 & 860x540)
        if let n1 {
            appState.navigateToNote(id: n1.id)
            appState.toastItem = nil
            pumpRunLoop(seconds: 0.25)
            capture(
                view: MainWorkspaceView(appState: appState),
                size: primarySize,
                to: outURL.appendingPathComponent("audit_10_note_with_drawio_embed_\(sizeTag(primarySize)).png")
            )
            captureRetina(
                view: MainWorkspaceView(appState: appState),
                size: narrowSize,
                isDark: false,
                to: outURL.appendingPathComponent("audit_22_note_drawio_embed_\(sizeTag(narrowSize)).png")
            )
        }

        // 10. M2 Shell, Notes Purity & Narrow-Width Matrix (1220x780 & 860x540)
        appState.sidebarStore.activeSidebarTab = .explorer
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.sidebarStore.centerMode = .noteEditor
        appState.viewMode = .list
        appState.isInspectorVisible = true
        if let n1 {
            appState.navigateToNote(id: n1.id)
        }
        appState.toastItem = nil
        pumpRunLoop(seconds: 0.25)

        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: CGSize(width: 1220, height: 780),
            isDark: false,
            to: outURL.appendingPathComponent("audit_11_notes_1220x780.png")
        )

        // 1050x700 Narrow-Inline Boundary Check
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: CGSize(width: 1050, height: 700),
            isDark: false,
            to: outURL.appendingPathComponent("audit_19_notes_1050x700.png")
        )

        // 860x540 Explorer + Editor + Adaptive Inspector Drawer
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: CGSize(width: 860, height: 540),
            isDark: false,
            to: outURL.appendingPathComponent("audit_12_notes_inspector_drawer_860x540.png")
        )
        appState.isInspectorVisible = false
        pumpRunLoop(seconds: 0.20)
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: CGSize(width: 860, height: 540),
            isDark: false,
            to: outURL.appendingPathComponent("audit_18_notes_editor_860x540.png")
        )

        // 860x540 Notes Gallery
        appState.viewMode = .gallery
        pumpRunLoop(seconds: 0.25)
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: CGSize(width: 860, height: 540),
            isDark: false,
            to: outURL.appendingPathComponent("audit_13_notes_gallery_860x540.png")
        )
        appState.viewMode = .list

        // 860x540 Unified OmniSearch (`>` command mode)
        GlobalOmniSearchController.shared.present(
            initialQuery: ">",
            category: .commands,
            appState: appState
        )
        pumpRunLoop(seconds: 0.25)
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: CGSize(width: 860, height: 540),
            isDark: false,
            to: outURL.appendingPathComponent("audit_14_omnisearch_commands_860x540.png")
        )
        appState.dismissGlobalSearch()

        // 860x540 Welcome Onboarding Overlay
        appState.sidebarStore.isOnboardingPresented = true
        pumpRunLoop(seconds: 0.25)
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: CGSize(width: 860, height: 540),
            isDark: false,
            to: outURL.appendingPathComponent("audit_15_onboarding_860x540.png")
        )
        appState.sidebarStore.isOnboardingPresented = false

        // Settings adaptive sizing (500x440 & 620x540)
        var settingsModel = appState.settings
        let settingsBinding = Binding<AppSettings>(
            get: { settingsModel },
            set: { settingsModel = $0 }
        )
        let settingsView = SettingsView(
            settings: settingsBinding,
            hasMasterPassword: appState.hasMasterPassword,
            onOpenSetPassword: {},
            onOpenChangePassword: {},
            onImportFiles: {},
            onImportFolder: {},
            onExportAllMarkdown: {},
            onCreateBackup: {},
            onRestoreBackup: {}
        )
        captureRetina(
            view: settingsView,
            size: CGSize(width: 500, height: 440),
            isDark: false,
            to: outURL.appendingPathComponent("audit_16_settings_min_500x440.png")
        )
        captureRetina(
            view: settingsView,
            size: CGSize(width: 620, height: 540),
            isDark: false,
            to: outURL.appendingPathComponent("audit_17_settings_default_620x540.png")
        )

        OffscreenAuditFixtureReplay.finish(expectedSceneCount: 22 + auditSizes.count)
        print("OFFSCREEN_VISUAL_AUDIT_DONE: \(outURL.path)")
    }

    // MARK: - 6-Scene 2x Retina Files + In-Page Tasks Visual Audit

    static func runFusionAudit(outputDirectory: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let outURL = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        if let path = ProcessInfo.processInfo.environment["AEXUS_PAGE_LIBRARY_AUDIT_DB"], !path.isEmpty {
            renderMixedPageLibrary(databaseURL: URL(fileURLWithPath: path), output: outURL)
            return
        }

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("aexus-fusion-audit-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let dbURL = tempRoot.appendingPathComponent("fusion_audit.sqlite")
        let appState = AppState(
            databaseURL: dbURL,
            attachmentsBaseURL: tempRoot
        )

        appState.settings.zoomScale = 1.0
        appState.sidebarStore.zoomScale = 1.0
        appState.sidebarStore.isOnboardingPresented = false
        appState.settings.appearance = .light

        // 1. Seed Custom Task Categories (for InPageTaskInspectorPopover audit scene)
        let researchCat = appState.createTaskCategory(name: "网页端-Research", icon: "sparkles", colorHex: "#5856D6")
        _ = researchCat
        let engCat = appState.createTaskCategory(name: "网页端-Eng", icon: "hammer.fill", colorHex: "#007AFF")
        let antiCat = appState.createTaskCategory(name: "Anti-Eng", icon: "bolt.shield.fill", colorHex: "#FF9500")

        // 2. Seed folders & realistic CJK + English Notes with native in-page tasks
        let archFolder = appState.createFolder(name: "架构与产品设计", parentId: nil)
        let sprintFolder = appState.createFolder(name: "Q4 研发交付", parentId: nil)

        let calendar = Calendar.current
        let now = Date()
        let startOfToday = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? now.addingTimeInterval(-86_400)
        let todayLateAfternoon = calendar.date(bySettingHour: 17, minute: 0, second: 0, of: now) ?? now
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? now.addingTimeInterval(86_400)

        let cleanProseNote = appState.createNewNote(inFolder: archFolder?.id, isQuickNote: false)
        if let cleanProseNote {
            let doc = NoteDocument(segments: [
                .richText(id: UUID(), paragraphs: [
                    RichParagraph(style: .body, runs: [TextRun(text: "ADE 统一工作区设计原则")]),
                    RichParagraph(style: .subheading, runs: [TextRun(text: "1. 零打扰纸感写作与原生页内任务")]),
                    RichParagraph(style: .body, runs: [TextRun(text: "普通笔记默认以正文样式起笔，无任何外挂抽屉；输入 /todo 或 [] 即可创建带自定义分类、截止时间与优先级的页内任务。")]),
                    RichParagraph(style: .subheading, runs: [TextRun(text: "2. 侧边栏一级目录直达")]),
                    RichParagraph(style: .numberedList, runs: [TextRun(text: "第一栏专注承载 PINNED 与 FILES 树形目录")]),
                    RichParagraph(style: .numberedList, runs: [TextRun(text: "顶部全局 OmniSearch 支持毫秒级 FTS5、OCR 与 > 命令执行")])
                ])
            ])
            appState.updateNoteDocument(noteId: cleanProseNote.id, document: doc)
            appState.flushPendingSaves(flushDrawioCanvas: false)
            appState.togglePin(noteId: cleanProseNote.id)
        }

        let activeSprintNote = appState.createNewNote(inFolder: sprintFolder?.id, isQuickNote: false)
        if let activeSprintNote {
            let doc = NoteDocument(segments: [
                .richText(id: UUID(), paragraphs: [
                    RichParagraph(style: .body, runs: [TextRun(text: "网页端 Research 路线 2 联调纪要")]),
                    RichParagraph(style: .body, runs: [TextRun(text: "围绕多模态检索延迟优化、自定义分类与单撤销栈制定本周收尾清单。")]),
                    RichParagraph(
                        style: .checklist,
                        runs: [TextRun(text: "网页端-Research-路线2 延迟基线验证")],
                        isChecked: false,
                        taskMeta: TaskMetadata(categoryId: researchCat?.id, dueDate: yesterday, hasTime: false, priority: .high, isFlagged: true)
                    ),
                    RichParagraph(
                        style: .checklist,
                        runs: [TextRun(text: "网页端-Eng-完成原生页内任务尾部芯片渲染")],
                        isChecked: false,
                        taskMeta: TaskMetadata(categoryId: engCat?.id, dueDate: todayLateAfternoon, hasTime: true, priority: .medium, isFlagged: true)
                    ),
                    RichParagraph(
                        style: .checklist,
                        runs: [TextRun(text: "Anti-Eng-安全审计回归验证")],
                        isChecked: false,
                        taskMeta: TaskMetadata(categoryId: antiCat?.id, dueDate: tomorrow, hasTime: false, priority: .low, isFlagged: false)
                    ),
                    RichParagraph(
                        style: .checklist,
                        runs: [TextRun(text: "验证 CJK 中文输入法候选词回车上屏安全性")],
                        isChecked: true,
                        taskMeta: TaskMetadata(categoryId: engCat?.id, completedAt: now)
                    )
                ])
            ])
            appState.updateNoteDocument(noteId: activeSprintNote.id, document: doc)
            appState.flushPendingSaves(flushDrawioCanvas: false)
        }

        let embeddedBlockNote = appState.createNewNote(inFolder: sprintFolder?.id, isQuickNote: false)

        let store = appState.workspaceStore
        let sprintDb = store.createDatabase(
            title: "Aexus 研发冲刺",
            icon: "bolt.fill",
            colorHex: "#007AFF",
            defaultView: .list
        ) ?? store.databases.first

        if let sprintDb {
            if let sprintFolderId = sprintFolder?.id {
                appState.moveDatabase(sprintDb.id, toFolder: sprintFolderId)
            }
            if let embeddedBlockNote {
                let doc = NoteDocument(segments: [
                    .richText(id: UUID(), paragraphs: [
                        RichParagraph(style: .body, runs: [TextRun(text: "Q4 版本发布验收清单")]),
                        RichParagraph(style: .body, runs: [TextRun(text: "下方内嵌了多视图列表数据库块：")])
                    ]),
                    .database(
                        id: UUID(),
                        databaseId: sprintDb.id,
                        preferredViewType: .list
                    ),
                    .richText(id: UUID(), paragraphs: [
                        RichParagraph(style: .body, runs: [TextRun(text: "数据库可自由挂载至任意 FILES 文件夹中。")])
                    ])
                ])
                appState.updateNoteDocument(noteId: embeddedBlockNote.id, document: doc)
                appState.flushPendingSaves(flushDrawioCanvas: false)
            }
        }

        appState.toastItem = nil
        let windowSize = CGSize(width: 1440, height: 900)

        // Scene 01: Clean Prose Note + Pure Files Sidebar (PINNED + FILES tree, Light)
        appState.settings.appearance = .light
        appState.sidebarStore.activeSidebarTab = .explorer
        appState.sidebarStore.explorerScope = .tree
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.sidebarStore.centerMode = .noteEditor
        appState.viewMode = .list
        if let cleanProseNote {
            appState.navigateToNote(id: cleanProseNote.id)
        }
        appState.toastItem = nil
        pumpRunLoop(seconds: 0.30)
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: windowSize,
            isDark: false,
            to: outURL.appendingPathComponent("01_fused_note_clean_light.png")
        )

        // Scene 02: Active Note with in-page native task chips (Light)
        if let activeSprintNote {
            appState.navigateToNote(id: activeSprintNote.id)
        }
        appState.toastItem = nil
        pumpRunLoop(seconds: 0.35)
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: windowSize,
            isDark: false,
            to: outURL.appendingPathComponent("02_inpage_tasks_light.png")
        )

        // Scene 03: Full Dark Mode parity of Scene 02
        appState.settings.appearance = .dark
        pumpRunLoop(seconds: 0.35)
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: windowSize,
            isDark: true,
            to: outURL.appendingPathComponent("03_inpage_tasks_dark.png")
        )

        // Scene 04: Note with embedded .list InlineDatabaseBlockView
        appState.settings.appearance = .light
        if let embeddedBlockNote {
            appState.navigateToNote(id: embeddedBlockNote.id)
        }
        appState.toastItem = nil
        pumpRunLoop(seconds: 0.35)
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: windowSize,
            isDark: false,
            to: outURL.appendingPathComponent("04_note_embedded_list_block_light.png")
        )

        // Scene 05: Notes Gallery View in Light Paper
        appState.sidebarStore.activeSidebarTab = .explorer
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.sidebarStore.centerMode = .noteEditor
        appState.viewMode = .gallery
        appState.toastItem = nil
        pumpRunLoop(seconds: 0.35)
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: windowSize,
            isDark: false,
            to: outURL.appendingPathComponent("05_notes_gallery_light.png")
        )
        appState.viewMode = .list

        // Scene 06: InPageTaskInspectorPopover showcase over active Note
        if let activeSprintNote {
            appState.navigateToNote(id: activeSprintNote.id)
        }
        let showcaseView = InPageTaskInspectorAuditView(
            appState: appState,
            sampleMeta: TaskMetadata(
                categoryId: engCat?.id,
                dueDate: todayLateAfternoon,
                hasTime: true,
                priority: .high,
                isFlagged: true
            )
        )
        pumpRunLoop(seconds: 0.25)
        captureRetina(
            view: showcaseView,
            size: windowSize,
            isDark: false,
            to: outURL.appendingPathComponent("06_inpage_task_inspector_light.png")
        )

        // Scene 07: Multi-Viewport Responsive Matrix (honoring AEXUS_AUDIT_SIZES, including Dark + 1.15x zoom narrow check)
        let auditSizes = parseAuditSizes()
        if let activeSprintNote {
            appState.navigateToNote(id: activeSprintNote.id)
        }
        for sz in auditSizes where sz != windowSize {
            let isNarrow = sz.width <= 900
            appState.settings.appearance = isNarrow ? .dark : .light
            appState.settings.zoomScale = isNarrow ? 1.15 : 1.0
            appState.sidebarStore.zoomScale = isNarrow ? 1.15 : 1.0
            pumpRunLoop(seconds: 0.18)
            captureRetina(
                view: MainWorkspaceView(appState: appState),
                size: sz,
                isDark: isNarrow,
                to: outURL.appendingPathComponent("07_responsive_\(sizeTag(sz))_\(isNarrow ? "dark" : "light").png")
            )
        }
        appState.settings.appearance = .light
        appState.settings.zoomScale = 1.0
        appState.sidebarStore.zoomScale = 1.0

        print("OFFSCREEN_FUSION_AUDIT_DONE: \(outURL.path)")
    }

    // MARK: - Commercial Polish Multi-Studio Light & Dark Retina Visual Audit (M10)

    static func runCommercialPolishAudit(outputDirectory: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let outURL = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("aexus-commercial-audit-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let dbURL = tempRoot.appendingPathComponent("commercial_audit.sqlite")
        let appState = AppState(
            databaseURL: dbURL,
            attachmentsBaseURL: tempRoot
        )

        appState.settings.zoomScale = 1.0
        appState.sidebarStore.zoomScale = 1.0
        appState.seedFullShowcaseWorkspace()
        appState.sidebarStore.isOnboardingPresented = false
        appState.toastItem = nil

        let windowSize = CGSize(width: 1440, height: 900)

        // 1. Notes + Unified Frosted OmniSearch (`⌘K` / `⌘O`) in Light Paper & Dark Aqua
        appState.sidebarStore.activeSidebarTab = .explorer
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.sidebarStore.centerMode = .noteEditor
        appState.viewMode = .list
        appState.presentGlobalSearch(allNotesScope: false)
        pumpRunLoop(seconds: 0.30)

        appState.settings.appearance = .light
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: windowSize,
            isDark: false,
            to: outURL.appendingPathComponent("commercial_01_omnisearch_light.png")
        )

        appState.settings.appearance = .dark
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: windowSize,
            isDark: true,
            to: outURL.appendingPathComponent("commercial_02_omnisearch_dark.png")
        )
        appState.dismissGlobalSearch()

        // 2. MarginNote Study Studio (Decluttered Immersive Split Reader)
        appState.settings.appearance = .light
        appState.openStudyStudio()
        appState.toastItem = nil
        pumpRunLoop(seconds: 0.35)
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: windowSize,
            isDark: false,
            to: outURL.appendingPathComponent("commercial_03_study_studio_light.png")
        )

        // 3. Block Workspace & Multi-View Databases
        appState.openBlockWorkspace()
        appState.toastItem = nil
        pumpRunLoop(seconds: 0.35)
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: windowSize,
            isDark: false,
            to: outURL.appendingPathComponent("commercial_04_block_workspace_light.png")
        )

        // 4. Visual Canvas — MindMap Mode
        appState.openMindMapStudio()
        appState.toastItem = nil
        pumpRunLoop(seconds: 0.35)
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: windowSize,
            isDark: false,
            to: outURL.appendingPathComponent("commercial_05_visual_canvas_mindmap_light.png")
        )

        // 5. Visual Canvas — Draw.io Clean Architecture Canvas (Split Hidden by Default)
        appState.openDrawioStudio()
        appState.toastItem = nil
        pumpRunLoop(seconds: 1.2)
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: windowSize,
            isDark: false,
            to: outURL.appendingPathComponent("commercial_06_visual_canvas_drawio_light.png")
        )

        // 6. Rich Notion Block Page Editor (Light & Dark)
        appState.blockWorkspaceStore.bootstrapIfNeeded(seedSamplesIfEmpty: true)
        if let richPage = appState.blockWorkspaceStore.pages.first(where: { !$0.isDeleted && $0.title.contains("Aexus") })
            ?? appState.blockWorkspaceStore.pages.first(where: { !$0.isDeleted }) {
            appState.openBlockWorkspace(pageId: richPage.id)
            appState.toastItem = nil
            pumpRunLoop(seconds: 0.35)

            appState.settings.appearance = .light
            captureRetina(
                view: MainWorkspaceView(appState: appState),
                size: windowSize,
                isDark: false,
                to: outURL.appendingPathComponent("commercial_07_notion_page_light.png")
            )

            appState.settings.appearance = .dark
            captureRetina(
                view: MainWorkspaceView(appState: appState),
                size: windowSize,
                isDark: true,
                to: outURL.appendingPathComponent("commercial_08_notion_page_dark.png")
            )
            appState.settings.appearance = .light
        }

        // 7. Brand-New Blank Untitled Notion Page (Light — matches user's new-page scenario)
        if let blankRef = appState.createPage(.notion, in: nil) {
            appState.openPage(blankRef)
            appState.toastItem = nil
            appState.settings.appearance = .light
            pumpRunLoop(seconds: 0.35)
            captureRetina(
                view: MainWorkspaceView(appState: appState),
                size: windowSize,
                isDark: false,
                to: outURL.appendingPathComponent("commercial_09_notion_blank_page_light.png")
            )
        }

        print("OFFSCREEN_COMMERCIAL_POLISH_AUDIT_DONE: \(outURL.path)")
    }

    private static func renderMixedPageLibrary(databaseURL: URL, output: URL) {
        let state = AppState(databaseURL: databaseURL, attachmentsBaseURL: databaseURL.deletingLastPathComponent())
        state.sidebarStore.isOnboardingPresented = false
        state.sidebarStore.isSidebarPanelExpanded = true
        state.sidebarStore.isSplitNotesListVisible = false
        state.sidebarStore.zoomScale = 1
        guard let note = state.pageTreeEntries.first(where: { $0.kind == .notes && $0.parent?.kind == .notion && !$0.isDeleted }),
              let block = state.pageTreeEntries.first(where: { $0.kind == .notion && $0.parent?.kind == .notes && !$0.isDeleted })
        else {
            fputs("The page library audit requires both mixed nesting directions.\n", stderr)
            return
        }

        let sizes = [CGSize(width: 1440, height: 900), CGSize(width: 860, height: 600)]
        for (name, reference) in [("notes", note.reference), ("notion", block.reference)] {
            state.openPage(reference)
            for size in sizes {
                captureRetina(
                    view: MainWorkspaceView(appState: state), size: size, isDark: false,
                    to: output.appendingPathComponent("pages_\(name)_\(sizeTag(size)).png")
                )
            }
        }

        state.openBlockWorkspace()
        for size in sizes {
            captureRetina(
                view: MainWorkspaceView(appState: state), size: size, isDark: false,
                to: output.appendingPathComponent("pages_home_\(sizeTag(size)).png")
            )
        }
    }

    static func captureEditorBackspaceAndPasteQA(to url: URL) {
        let size = NSSize(width: 820, height: 480)
        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.white.cgColor
        container.appearance = NSAppearance(named: .aqua)

        let tv = AppleNotesTextView.makeTextKit1TextView(frame: NSRect(x: 24, y: 24, width: size.width - 48, height: size.height - 48))
        tv.isEditable = true
        tv.appearance = NSAppearance(named: .aqua)
        tv.loadParagraphs([
            RichParagraph(style: .title, runs: [TextRun(text: "ADE 设计哲学")]),
            RichParagraph(style: .numberedList, runs: [TextRun(text: "基础工作节点上下文干净，只有少量污染")]),
            RichParagraph(style: .numberedList, runs: [TextRun(text: "工作是下级，上级是验收")]),
            RichParagraph(style: .numberedList, runs: [TextRun(text: "提供全套CLI接口，和API说明文档")]),
            RichParagraph(style: .numberedList, runs: [TextRun(text: "API说明文档统一放在一个地方，只保存一份")]),
            RichParagraph(style: .numberedList, runs: [TextRun(text: "API还有更新接口，能查看上一次和这次修改了哪些内容")]),
            RichParagraph(style: .numberedList, runs: [TextRun(text: "初始化时只告诉角色背景、职级等必要信息")])
        ], settings: AppSettings(), resetSelection: true)

        // 1. Copy "基础工作节点" from item 1 and paste inline into middle of item 3
        let pb = NSPasteboard(name: NSPasteboard.Name("AexusAudit-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        guard let storage = tv.textStorage else {
            OffscreenAuditFixtureReplay.fail(OffscreenAuditFixtureReplay.AuditFailure("Editor audit has no text storage"))
        }
        let fullStr = storage.string as NSString
        let copyRange = fullStr.range(of: "基础工作节点")
        if copyRange.location != NSNotFound {
            tv.setSelectedRange(copyRange)
            tv.copySelection(to: pb)
            let anchor = fullStr.range(of: "提供全套CLI接口，")
            if anchor.location != NSNotFound {
                tv.setSelectedRange(NSRange(location: NSMaxRange(anchor), length: 0))
                _ = tv.pasteFromPasteboard(pb)
            }
        }

        // 2. Press Return after item 6 -> creates empty trailing `7.` -> press Backspace ONCE -> `7.` disappears cleanly!
        tv.setSelectedRange(NSRange(location: storage.length, length: 0))
        tv.insertNewline(nil)
        tv.deleteBackward(nil)
        tv.insertText("按退格后列点 7. 已彻底清除，光标在最左端正常输入正文", replacementRange: tv.selectedRange())

        let h = tv.computeContentHeight()
        tv.frame = NSRect(x: 24, y: max(20, size.height - h - 24), width: size.width - 48, height: h)
        container.addSubview(tv)

        let window = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = container
        window.isReleasedWhenClosed = false
        container.layoutSubtreeIfNeeded()
        pumpRunLoop(seconds: 0.15)

        OffscreenAuditFixtureReplay.captureEditor(host: container, size: size, to: url)
        window.contentView = nil
        window.close()
    }

    private static func capture<V: View>(view: V, size: CGSize, to url: URL) {
        captureRetina(view: view, size: size, isDark: false, to: url)
    }

    static func captureRetina<V: View>(
        view: V,
        size: CGSize,
        isDark: Bool,
        to url: URL
    ) {
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        let scheme: ColorScheme = isDark ? .dark : .light
        let previousAppAppearance = NSApp.appearance
        NSApp.appearance = appearance
        defer { NSApp.appearance = previousAppAppearance }

        let root = view
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, scheme)
            .observeAexusLanguage()
            .environment(\.locale, OffscreenAuditFixtureReplay.locale)
            .environment(\.timeZone, OffscreenAuditFixtureReplay.timeZone)

        let host = NSHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: size)
        host.appearance = appearance

        let window = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.contentView = host
        window.isReleasedWhenClosed = false

        host.layoutSubtreeIfNeeded()
        pumpRunLoop(seconds: 0.25)
        host.layoutSubtreeIfNeeded()
        pumpRunLoop(seconds: 0.12)

        OffscreenAuditFixtureReplay.capture(view: view, host: host, size: size, dark: isDark, to: url)
        window.contentView = nil
        window.close()
        pumpRunLoop(seconds: 0.03)
    }

    /// Captures a 2x Retina PNG directly from an already-mounted offscreen `NSHostingView`,
    /// compositing real live `WKWebView.takeSnapshot(with:)` and `PDFView` vector page renders at exact Z-order
    /// so SwiftUI overlays (floating pills, toolbars, highlights, margin notes, dividers) render faithfully on top.
    private static func writeRetinaPNG(from host: NSView, to url: URL, waitForWebViews: Bool = true) {
        do {
            try writeRetinaPNGStrict(from: host, to: url, waitForWebViews: waitForWebViews)
        } catch {
            OffscreenAuditFixtureReplay.fail(error)
        }
    }

    static func writeRetinaPNGStrict(from host: NSView, to url: URL, waitForWebViews: Bool = true) throws {
        host.layoutSubtreeIfNeeded()
        var injectedOverlays: [NSView] = []
        defer { for overlay in injectedOverlays { overlay.removeFromSuperview() } }

        if waitForWebViews {
            let visibleWebViews = collectVisibleWebViews(in: host)
            for wv in visibleWebViews {
                let loadDeadline = Date().addingTimeInterval(2.5)
                while wv.isLoading && Date() < loadDeadline {
                    pumpRunLoop(seconds: 0.05)
                }
                guard !wv.isLoading else {
                    throw OffscreenAuditFixtureReplay.AuditFailure("WebKit still loading at snapshot")
                }
                pumpRunLoop(seconds: 0.12)

                let config = WKSnapshotConfiguration()
                config.rect = wv.bounds
                config.snapshotWidth = NSNumber(value: Double(wv.bounds.width * 2.0))
                var snapshotImage: NSImage?
                var snapshotDone = false
                var snapshotError: Error?
                wv.takeSnapshot(with: config) { image, error in
                    snapshotImage = image
                    snapshotError = error
                    snapshotDone = true
                }
                let snapDeadline = Date().addingTimeInterval(4.0)
                while !snapshotDone && Date() < snapDeadline {
                    RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
                }
                guard snapshotDone else {
                    throw OffscreenAuditFixtureReplay.AuditFailure("WebKit snapshot callback timed out")
                }
                if let snapshotError { throw snapshotError }
                guard let snapshotImage else {
                    throw OffscreenAuditFixtureReplay.AuditFailure("WebKit returned no snapshot image")
                }
                let overlay = NSImageView(frame: wv.bounds)
                overlay.image = snapshotImage
                overlay.imageScaling = .scaleAxesIndependently
                overlay.autoresizingMask = [.width, .height]
                wv.addSubview(overlay)
                injectedOverlays.append(overlay)
            }
        }

        // Render visible PDFView pages synchronously at 2x Retina (AppKit CATiledLayer skips offscreen cacheDisplay)
        let visiblePDFViews = collectVisiblePDFViews(in: host)
        for pdfView in visiblePDFViews {
            guard !pdfView.visiblePages.isEmpty else {
                if (pdfView.document?.pageCount ?? 0) > 0 {
                    throw OffscreenAuditFixtureReplay.AuditFailure("PDF has pages but none became visible")
                }
                continue
            }
            let pvBounds = pdfView.bounds
            let scale: CGFloat = 2.0
            let pw = Int((pvBounds.width * scale).rounded())
            let ph = Int((pvBounds.height * scale).rounded())
            guard pw > 0, ph > 0,
                  let rep = NSBitmapImageRep(
                    bitmapDataPlanes: nil,
                    pixelsWide: pw,
                    pixelsHigh: ph,
                    bitsPerSample: 8,
                    samplesPerPixel: 4,
                    hasAlpha: true,
                    isPlanar: false,
                    colorSpaceName: .deviceRGB,
                    bytesPerRow: 0,
                    bitsPerPixel: 0
                  ) else {
                throw OffscreenAuditFixtureReplay.AuditFailure("Could not create 2x PDF bitmap")
            }
            rep.size = pvBounds.size
            NSGraphicsContext.saveGraphicsState()
            if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
                NSGraphicsContext.current = ctx
                let cg = ctx.cgContext
                pdfView.backgroundColor.setFill()
                pvBounds.fill()

                for page in pdfView.visiblePages {
                    let mediaBox = page.bounds(for: .mediaBox)
                    let rectInPDFView = pdfView.convert(mediaBox, from: page)
                    cg.saveGState()
                    cg.setFillColor(NSColor.white.cgColor)
                    cg.fill(rectInPDFView)
                    cg.translateBy(x: rectInPDFView.minX, y: rectInPDFView.minY)
                    if mediaBox.width > 0 && mediaBox.height > 0 {
                        cg.scaleBy(
                            x: rectInPDFView.width / mediaBox.width,
                            y: rectInPDFView.height / mediaBox.height
                        )
                        cg.translateBy(x: -mediaBox.minX, y: -mediaBox.minY)
                    }
                    page.draw(with: .mediaBox, to: cg)
                    cg.restoreGState()
                }
            } else {
                NSGraphicsContext.restoreGraphicsState()
                throw OffscreenAuditFixtureReplay.AuditFailure("Could not create PDF graphics context")
            }
            NSGraphicsContext.restoreGraphicsState()

            var finalImage: NSImage
            if !pdfView.contentFilters.isEmpty, let cgSrc = rep.cgImage {
                var ci = CIImage(cgImage: cgSrc)
                for filter in pdfView.contentFilters {
                    if let copy = filter.copy() as? CIFilter {
                        copy.setValue(ci, forKey: kCIInputImageKey)
                        if let out = copy.outputImage {
                            ci = out
                        }
                    }
                }
                let ciCtx = CIContext(options: nil)
                if let filteredCG = ciCtx.createCGImage(ci, from: ci.extent) {
                    let filteredRep = NSBitmapImageRep(cgImage: filteredCG)
                    filteredRep.size = pvBounds.size
                    let img = NSImage(size: pvBounds.size)
                    img.addRepresentation(filteredRep)
                    finalImage = img
                } else {
                    throw OffscreenAuditFixtureReplay.AuditFailure("PDF content-filter rasterization failed")
                }
            } else {
                let img = NSImage(size: pvBounds.size)
                img.addRepresentation(rep)
                finalImage = img
            }

            let overlay = NSImageView(frame: pvBounds)
            overlay.image = finalImage
            overlay.imageScaling = .scaleAxesIndependently
            overlay.autoresizingMask = [.width, .height]
            // Insert behind any tint/custom subviews of pdfView (above scrollView, below overlays)
            if let docScroll = pdfView.subviews.first {
                pdfView.addSubview(overlay, positioned: .above, relativeTo: docScroll)
            } else {
                pdfView.addSubview(overlay)
            }
            injectedOverlays.append(overlay)
        }

        let bounds = host.bounds
        let scale: CGFloat = 2.0
        let pixelW = Int((bounds.width * scale).rounded())
        let pixelH = Int((bounds.height * scale).rounded())

        guard pixelW > 0, pixelH > 0,
              let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixelW,
                pixelsHigh: pixelH,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
              ) else {
            throw OffscreenAuditFixtureReplay.AuditFailure("Could not allocate exact 2x screenshot bitmap")
        }
        rep.size = bounds.size
        host.cacheDisplay(in: bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw OffscreenAuditFixtureReplay.AuditFailure("Could not encode 2x screenshot PNG")
        }
        try png.write(to: url, options: .atomic)
    }

    private static func collectVisiblePDFViews(in root: NSView) -> [PDFView] {
        var found: [PDFView] = []
        if root.isHidden { return found }
        if let pv = root as? PDFView {
            if !pv.isHiddenOrHasHiddenAncestor && pv.bounds.width > 12 && pv.bounds.height > 12 {
                found.append(pv)
            }
            return found
        }
        for sub in root.subviews {
            found.append(contentsOf: collectVisiblePDFViews(in: sub))
        }
        return found
    }

    private static func collectVisibleWebViews(in root: NSView) -> [WKWebView] {
        var found: [WKWebView] = []
        if root.isHidden { return found }
        if let wv = root as? WKWebView {
            if !wv.isHiddenOrHasHiddenAncestor && wv.bounds.width > 12 && wv.bounds.height > 12 {
                found.append(wv)
            }
            return found
        }
        for sub in root.subviews {
            found.append(contentsOf: collectVisibleWebViews(in: sub))
        }
        return found
    }

    // MARK: - Comprehensive Bilingual (ZH + EN) UX Visual & Interactive Audit Suite

    static func runBilingualUXAudit(outputDirectory: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let prevLang = L10n.currentLanguage
        defer {
            L10n.setLanguage(prevLang)
            AexusLocalization.shared.setLanguage(prevLang)
        }

        let outURL = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        let mirrorURL: URL? = {
            guard let raw = ProcessInfo.processInfo.environment["AEXUS_AUDIT_MIRROR_DIR"], !raw.isEmpty else { return nil }
            let u = URL(fileURLWithPath: raw, isDirectory: true)
            try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
            return u
        }()

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("aexus-bilingual-ux-audit-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let dbURL = tempRoot.appendingPathComponent("bilingual_audit.sqlite")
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
            pumpRunLoop(seconds: 0.14)
        }

        func saveCopyIfMirror(_ filename: String) {
            guard let mirrorURL else { return }
            let src = outURL.appendingPathComponent(filename)
            let dst = mirrorURL.appendingPathComponent(filename)
            try? FileManager.default.removeItem(at: dst)
            try? FileManager.default.copyItem(at: src, to: dst)
        }

        setLang(.zhHans)

        // 1. Seed realistic bilingual folders, notes, links, MindMap, and Super Reader multi-format library
        let archFolder = appState.createFolder(name: "系统架构与产品", parentId: nil)
        let researchFolder = appState.createFolder(name: "AI & Systems", parentId: nil)

        let gatewayNote = appState.createNewNote(inFolder: archFolder?.id, isQuickNote: false)
        if let gatewayNote {
            let doc = NoteDocument(segments: [
                .richText(id: UUID(), paragraphs: [
                    RichParagraph(style: .title, runs: [TextRun(text: "API 网关与边缘路由规范")]),
                    RichParagraph(style: .subheading, runs: [TextRun(text: "1. 零阻塞双向跳转与状态回溯")]),
                    RichParagraph(style: .body, runs: [TextRun(text: "在 Pad 节点流图中双击任意已绑定形状，即可无感跳转至本笔记；点击顶部返回栏或按下 ⌘[，可立即回到原流图并高亮定位来源形状。")]),
                    RichParagraph(style: .subheading, runs: [TextRun(text: "2. 关键延迟与吞吐指标")]),
                    RichParagraph(style: .bulletList, runs: [TextRun(text: "本地 FTS5 检索引擎平均耗时 < 1.5 ms")]),
                    RichParagraph(style: .bulletList, runs: [TextRun(text: "阅读器 150 张导图卡片布局 < 1.0 ms（120fps 视口裁剪）")]),
                    RichParagraph(style: .checklist, runs: [TextRun(text: "完成中英文实时切换与多格式超级阅读器验收")], isChecked: false),
                    RichParagraph(style: .checklist, runs: [TextRun(text: "移除阅读器复习/大纲干扰，聚焦阅读与思维导图")], isChecked: true)
                ])
            ])
            appState.updateNoteDocument(noteId: gatewayNote.id, document: doc)
            appState.flushPendingSaves(flushDrawioCanvas: false)
            appState.togglePin(noteId: gatewayNote.id)
        }

        let consensusNote = appState.createNewNote(inFolder: archFolder?.id, isQuickNote: false)
        if let consensusNote {
            appState.updateNoteDocument(noteId: consensusNote.id, document: .fromPlainText("分布式状态机与 WAL 协议\n定义多节点日志复制、快照压缩与幂等恢复边界。"))
            appState.flushPendingSaves(flushDrawioCanvas: false)
        }

        let cacheNote = appState.createNewNote(inFolder: researchFolder?.id, isQuickNote: false)
        if let cacheNote {
            appState.updateNoteDocument(noteId: cacheNote.id, document: .fromPlainText("LRU Document Render Cache\nBackground Task.detached parsing for PDF, EPUB, Web HTML, Markdown, DOCX & Images."))
            appState.flushPendingSaves(flushDrawioCanvas: false)
        }

        let telemetryNote = appState.createNewNote(inFolder: researchFolder?.id, isQuickNote: false)
        if let telemetryNote {
            appState.updateNoteDocument(noteId: telemetryNote.id, document: .fromPlainText("Observability & 120fps Canvas Budget\nSingle-pass Canvas Bezier connectors + viewport culling."))
            appState.flushPendingSaves(flushDrawioCanvas: false)
        }

        let designNote = appState.createNewNote(inFolder: archFolder?.id, isQuickNote: false)
        if let designNote {
            appState.updateNoteDocument(noteId: designNote.id, document: .fromPlainText("Unified Pad 交互设计指南\n整合思维导图、节点流图与笔记拓扑三大视觉空间。"))
            appState.flushPendingSaves(flushDrawioCanvas: false)
        }

        if let gatewayNote, let consensusNote, let cacheNote, let telemetryNote, let designNote {
            appState.connectNotesSilently(sourceId: gatewayNote.id, targetId: consensusNote.id)
            appState.connectNotesSilently(sourceId: gatewayNote.id, targetId: cacheNote.id)
            appState.connectNotesSilently(sourceId: gatewayNote.id, targetId: designNote.id)
            appState.connectNotesSilently(sourceId: consensusNote.id, targetId: telemetryNote.id)
            appState.connectNotesSilently(sourceId: cacheNote.id, targetId: telemetryNote.id)
            appState.connectNotesSilently(sourceId: designNote.id, targetId: cacheNote.id)
            appState.selectedNoteId = gatewayNote.id
            appState.selectedNoteIds = [gatewayNote.id]
        }

        appState.mindMapStore.bootstrapIfNeeded()
        appState.studyStore.bootstrapIfNeeded()
        appState.drawioStore.bootstrapIfNeeded()

        // Seed multi-format Super Reader documents (PDF already seeded + Web HTML + Markdown + Swift Code + PNG Image)
        let pdfDocId = appState.studyStore.documents.first(where: { $0.format == .pdf })?.id
        let webHTMLSource = """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
          <meta charset="utf-8"/>
          <title>现代边缘计算与本地优先知识引擎架构</title>
          <meta name="author" content="Aexus Research"/>
          <meta property="og:site_name" content="Systems Architecture Review"/>
        </head>
        <body>
          <article>
            <h1>现代边缘计算与本地优先知识引擎架构</h1>
            <p>本地优先（Local-First）知识工具通过 SQLite WAL、后台异步文档解析与 GPU 视口裁剪画布，让阅读器与视觉思维工具同时具备离线隐私安全性与 120fps 顺滑手感。</p>
            <h2>核心设计原则</h2>
            <ul>
              <li><strong>零阻塞解析</strong>：PDF、EPUB、网页 HTML、Markdown、DOCX 与图片全部在后台线程异步解码并进入 LRU 缓存。</li>
              <li><strong>聚焦阅读与思维导图</strong>：去除低频复习与大纲抽屉干扰，只保留沉浸式阅读与一键摘录导图两大核心能力。</li>
              <li><strong>统一 Pad 视觉画布</strong>：将思维导图、节点流图与笔记拓扑收敛到同一入口，减少认知切换成本。</li>
            </ul>
            <blockquote>好的阅读工具应当像纸与铅笔一样安静：当你的注意力留在文字与思想结构上时，界面本身就会自然隐退。</blockquote>
            <h2>多格式离线快照</h2>
            <p>导入网页 URL 或本地 HTML 时，内置 Readability 引擎会剥离导航栏与广告噪音，同时保留原始排版切换能力，支持直接划词生成思维导图卡片。</p>
          </article>
        </body>
        </html>
        """
        var webDoc: StudyDocument?
        var webParseMs: Double = 0
        var webImportDone = false
        Task { @MainActor in
            let t0 = CFAbsoluteTimeGetCurrent()
            webDoc = try? await appState.studyStore.importRawHTML(
                html: webHTMLSource,
                title: "本地优先知识引擎架构",
                sourceURL: "https://systems.aexus.dev/articles/local-first-engine"
            )
            if let wd = webDoc {
                _ = try? await StudyDocumentContentCache.shared.load(
                    documentId: wd.id,
                    fileURL: wd.fileURL,
                    formatKind: .web,
                    fallbackTitle: wd.title,
                    sourceURL: wd.sourceURL
                )
            }
            webParseMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
            webImportDone = true
        }
        let webDeadline = Date().addingTimeInterval(6.0)
        while !webImportDone && Date() < webDeadline {
            pumpRunLoop(seconds: 0.04)
        }
        if let webDoc {
            let rootEx = appState.studyStore.createFreeExcerptCard(
                parentId: nil,
                title: "本地优先知识引擎",
                openInspector: false
            )
            if let rootEx {
                appState.studyStore.updateExcerptInline(id: rootEx.id, title: "本地优先知识引擎", comment: "阅读器 + 思维导图双核心架构总览")
                appState.studyStore.changeExcerptColor(id: rootEx.id, colorHex: "#007AFF")

                if let c1 = appState.studyStore.createFreeExcerptCard(
                    parentId: rootEx.id,
                    title: "零阻塞异步解析",
                    openInspector: false
                ) {
                    appState.studyStore.updateExcerptInline(id: c1.id, title: "零阻塞异步解析", comment: "Task.detached + Actor LRU 缓存")
                    appState.studyStore.changeExcerptColor(id: c1.id, colorHex: "#34C759")
                }
                if let c2 = appState.studyStore.createFreeExcerptCard(
                    parentId: rootEx.id,
                    title: "Readability 离线网页",
                    openInspector: false
                ) {
                    appState.studyStore.updateExcerptInline(id: c2.id, title: "Readability 离线网页", comment: "剥离广告噪音，支持划词摘录")
                    appState.studyStore.changeExcerptColor(id: c2.id, colorHex: "#FF9500")
                }
            }
            _ = webDoc
        }

        // Import local Markdown, Swift code, and PNG image into Super Reader library
        let mdFileURL = tempRoot.appendingPathComponent("SuperReader_Spec.md")
        try? """
        # Super Reader Multi-Format Specification

        Clean editorial typography with **zero Review/Outline clutter**.

        ## Supported Formats

        | Format | Engine | Selection -> Mind Map |
        | --- | --- | --- |
        | PDF | Native PDFKit | Highlight & Area Crop |
        | Web / HTML | WKWebView + Readability | Direct Excerpt Card |
        | EPUB / MD / DOCX / TXT | Background Async Parser | Full-Text Search & Highlight |
        | Images | GPU Pinch/Pan Reader | Region Crop & Caption |

        ```swift
        let layout = StudyBoardLayoutEngine.computeLayout(nodes: excerpts)
        ```
        """.write(to: mdFileURL, atomically: true, encoding: .utf8)
        let mdDoc = try? appState.studyStore.importDocument(from: mdFileURL)

        let swiftFileURL = tempRoot.appendingPathComponent("LayoutEngine.swift")
        try? "public enum FastLayout { static func compute() -> Int { 120 } }\n".write(to: swiftFileURL, atomically: true, encoding: .utf8)
        let swiftDoc = try? appState.studyStore.importDocument(from: swiftFileURL)

        let pngFileURL = tempRoot.appendingPathComponent("SystemDiagram.png")
        let sampleImg = NSImage(size: NSSize(width: 320, height: 200), flipped: false) { rect in
            NSColor(srgbRed: 0.14, green: 0.44, blue: 0.88, alpha: 1.0).setFill()
            rect.fill()
            return true
        }
        if let tiff = sampleImg.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: pngFileURL)
        }
        let imgDoc = try? appState.studyStore.importDocument(from: pngFileURL)

        let readerMultiFormatImportsPassed = (pdfDocId != nil)
            && (webDoc?.format == .web)
            && (mdDoc?.format == .markdown)
            && (swiftDoc?.format == .plainText)
            && (imgDoc?.format == .image)

        let size1440 = CGSize(width: 1440, height: 900)
        let sizeCompact = CGSize(width: 960, height: 640)

        // ------------------------------------------------------------------
        // Interactive Check 1: Live ZH <-> EN Switch & 3-Button Rail & 3 Pad Sub-Modes
        // ------------------------------------------------------------------
        setLang(.zhHans)
        let zhMindMapTitle = VisualCanvasMode.mindMap.displayName
        let zhNodeFlowTitle = VisualCanvasMode.diagram.displayName
        let zhTopologyTitle = VisualCanvasMode.topology.displayName
        let zhReaderRead = StudyStudioLayoutMode.readerOnly.displayName

        setLang(.en)
        let enMindMapTitle = VisualCanvasMode.mindMap.displayName
        let enNodeFlowTitle = VisualCanvasMode.diagram.displayName
        let enTopologyTitle = VisualCanvasMode.topology.displayName
        let enReaderRead = StudyStudioLayoutMode.readerOnly.displayName

        let liveLanguageSwitchPassed = (zhMindMapTitle == "思维导图" && enMindMapTitle == "Mind Map")
            && (zhNodeFlowTitle == "节点流图" && enNodeFlowTitle == "Node Flow")
            && (zhTopologyTitle == "笔记拓扑" && enTopologyTitle == "Note Topology")
            && (zhReaderRead == "阅读" && enReaderRead == "Read")

        let padThreeSubModesPassed = (VisualCanvasMode.allCases == [.mindMap, .diagram, .topology])

        // Measure tab switch latency across Notes -> Reader -> Pad(MindMap) -> Pad(NodeFlow) -> Pad(Topology) -> Notes
        func measureMs(_ block: () -> Void) -> Double {
            let t0 = CFAbsoluteTimeGetCurrent()
            block()
            return (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        }
        let tabLatencyNotesToReader = measureMs { appState.openStudyStudio() }
        let tabLatencyReaderToPadMindMap = measureMs { appState.openMindMapStudio() }
        let tabLatencyPadMindMapToNodeFlow = measureMs { appState.openDrawioStudio() }
        let tabLatencyPadNodeFlowToTopology = measureMs { appState.openNoteTopologyStudio() }
        let tabLatencyTopologyToNotes = measureMs {
            if let gatewayNote { appState.navigateToNote(id: gatewayNote.id) }
        }

        // Measure 150-card Reader MindMap layout performance
        var perfNodes: [StudyTreeNodeInput] = []
        perfNodes.reserveCapacity(150)
        let perfColors = ["#FFD60A", "#34C759", "#007AFF", "#AF52DE", "#FF9500"]
        var perfRoots: [UUID] = []
        for r in 0..<3 {
            let rid = UUID()
            perfRoots.append(rid)
            perfNodes.append(StudyTreeNodeInput(id: rid, parentId: nil, title: "Root \(r + 1)", quoteText: "Core insight", commentText: "", pageIndex: r, colorHex: perfColors[r], tags: [], sortOrder: r, isCollapsed: false))
        }
        var perfL1: [UUID] = []
        for i in 0..<27 {
            let id = UUID()
            perfL1.append(id)
            perfNodes.append(StudyTreeNodeInput(id: id, parentId: perfRoots[i % 3], title: "Branch \(i + 1)", quoteText: "Excerpt", commentText: "", pageIndex: i % 8, colorHex: perfColors[i % 5], tags: [], sortOrder: i, isCollapsed: false))
        }
        for j in 0..<120 {
            perfNodes.append(StudyTreeNodeInput(id: UUID(), parentId: perfL1[j % 27], title: "Leaf \(j + 1)", quoteText: "Supporting evidence", commentText: "", pageIndex: j % 15, colorHex: perfColors[j % 5], tags: [], sortOrder: j, isCollapsed: false))
        }
        _ = StudyBoardLayoutEngine.computeLayout(nodes: perfNodes)
        let mmT0 = CFAbsoluteTimeGetCurrent()
        for _ in 0..<10 { _ = StudyBoardLayoutEngine.computeLayout(nodes: perfNodes) }
        let mindMap150LayoutAvgMs = ((CFAbsoluteTimeGetCurrent() - mmT0) / 10.0) * 1000.0

        // ------------------------------------------------------------------
        // Shot 01: Notes (ZH Light, EN Light, ZH Dark) — 3-Button Left Rail!
        // ------------------------------------------------------------------
        appState.sidebarStore.activeSidebarTab = .explorer
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.sidebarStore.centerMode = .noteEditor
        appState.viewMode = .list
        appState.isInspectorVisible = false
        if let gatewayNote { appState.navigateToNote(id: gatewayNote.id) }
        appState.toastItem = nil

        setLang(.zhHans)
        appState.settings.appearance = .light
        pumpRunLoop(seconds: 0.25)
        captureRetina(view: MainWorkspaceView(appState: appState), size: size1440, isDark: false, to: outURL.appendingPathComponent("01_notes_zh_light.png"))
        saveCopyIfMirror("01_notes_zh_light.png")

        setLang(.en)
        appState.settings.appearance = .light
        pumpRunLoop(seconds: 0.25)
        captureRetina(view: MainWorkspaceView(appState: appState), size: size1440, isDark: false, to: outURL.appendingPathComponent("01_notes_en_light.png"))
        saveCopyIfMirror("01_notes_en_light.png")

        setLang(.zhHans)
        appState.settings.appearance = .dark
        pumpRunLoop(seconds: 0.25)
        captureRetina(view: MainWorkspaceView(appState: appState), size: size1440, isDark: true, to: outURL.appendingPathComponent("01_notes_zh_dark.png"))
        saveCopyIfMirror("01_notes_zh_dark.png")

        // ------------------------------------------------------------------
        // Shot 02: Super Reader Split with Mind Map (ZH Light, EN Light, ZH Dark)
        // ------------------------------------------------------------------
        appState.settings.appearance = .light
        appState.openStudyStudio()
        if let pdfDocId {
            appState.studyStore.selectDocument(pdfDocId)
        }
        appState.studyStore.layoutMode = .split
        appState.studyStore.splitLeftRatio = 0.50
        appState.studyStore.isInspectorVisible = false
        appState.toastItem = nil

        setLang(.zhHans)
        appState.settings.appearance = .light
        pumpRunLoop(seconds: 0.50)
        captureRetina(view: MainWorkspaceView(appState: appState), size: size1440, isDark: false, to: outURL.appendingPathComponent("02_reader_split_zh_light.png"))
        saveCopyIfMirror("02_reader_split_zh_light.png")

        setLang(.en)
        appState.settings.appearance = .light
        pumpRunLoop(seconds: 0.40)
        captureRetina(view: MainWorkspaceView(appState: appState), size: size1440, isDark: false, to: outURL.appendingPathComponent("02_reader_split_en_light.png"))
        saveCopyIfMirror("02_reader_split_en_light.png")

        setLang(.zhHans)
        appState.settings.appearance = .dark
        pumpRunLoop(seconds: 0.45)
        captureRetina(view: MainWorkspaceView(appState: appState), size: size1440, isDark: true, to: outURL.appendingPathComponent("02_reader_split_zh_dark.png"))
        saveCopyIfMirror("02_reader_split_zh_dark.png")

        // ------------------------------------------------------------------
        // Shot 03: Super Reader Web/HTML (ZH) & Multi-Format + Web Import Sheet (EN)
        // ------------------------------------------------------------------
        appState.settings.appearance = .light
        setLang(.zhHans)
        if let webDoc {
            appState.studyStore.selectDocument(webDoc.id)
        }
        appState.studyStore.layoutMode = .split
        appState.studyStore.splitLeftRatio = 0.54
        appState.toastItem = nil
        captureRetinaWithWebViewWarmup(
            view: MainWorkspaceView(appState: appState),
            size: size1440,
            isDark: false,
            warmupSeconds: 1.4,
            to: outURL.appendingPathComponent("03_reader_web_html_zh.png")
        )
        saveCopyIfMirror("03_reader_web_html_zh.png")

        setLang(.en)
        if let mdDoc {
            appState.studyStore.selectDocument(mdDoc.id)
        }
        appState.studyStore.layoutMode = .split
        appState.toastItem = nil
        let webImportShowcase = StudyWebImportAuditOverlayView(appState: appState)
        captureRetinaWithWebViewWarmup(
            view: webImportShowcase,
            size: size1440,
            isDark: false,
            warmupSeconds: 1.2,
            to: outURL.appendingPathComponent("03_reader_formats_en.png")
        )
        saveCopyIfMirror("03_reader_formats_en.png")

        // ------------------------------------------------------------------
        // Shot 04: Reader Mind Map Aesthetic Focus (`.boardOnly`)
        // ------------------------------------------------------------------
        setLang(.zhHans)
        if let pdfDocId {
            appState.studyStore.selectDocument(pdfDocId)
        }
        appState.studyStore.showMindMapOnly()
        appState.toastItem = nil
        pumpRunLoop(seconds: 0.40)
        captureRetina(view: MainWorkspaceView(appState: appState), size: size1440, isDark: false, to: outURL.appendingPathComponent("04_reader_mindmap_focus.png"))
        saveCopyIfMirror("04_reader_mindmap_focus.png")
        appState.studyStore.layoutMode = .split

        // ------------------------------------------------------------------
        // Shot 05: Pad -> Mind Map (`思维导图` / `Mind Map`) with 3 sub-buttons visible!
        // ------------------------------------------------------------------
        appState.openMindMapStudio()
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.sidebarStore.isVisualCanvasDSLPaneVisible = false
        appState.mindMapStore.activeSubMode = .map
        appState.toastItem = nil

        setLang(.zhHans)
        appState.settings.appearance = .light
        pumpRunLoop(seconds: 0.35)
        captureRetina(view: MainWorkspaceView(appState: appState), size: size1440, isDark: false, to: outURL.appendingPathComponent("05_pad_mindmap_zh.png"))
        saveCopyIfMirror("05_pad_mindmap_zh.png")

        setLang(.en)
        pumpRunLoop(seconds: 0.30)
        captureRetina(view: MainWorkspaceView(appState: appState), size: size1440, isDark: false, to: outURL.appendingPathComponent("05_pad_mindmap_en.png"))
        saveCopyIfMirror("05_pad_mindmap_en.png")

        setLang(.zhHans)
        appState.settings.appearance = .dark
        pumpRunLoop(seconds: 0.35)
        captureRetina(view: MainWorkspaceView(appState: appState), size: size1440, isDark: true, to: outURL.appendingPathComponent("05b_pad_mindmap_dark.png"))
        saveCopyIfMirror("05b_pad_mindmap_dark.png")
        appState.settings.appearance = .light

        // ------------------------------------------------------------------
        // Shot 07: Pad -> Note Topology (`笔记拓扑` / `Note Topology`) merged inside Pad!
        // ------------------------------------------------------------------
        appState.openNoteTopologyStudio()
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.toastItem = nil

        setLang(.zhHans)
        appState.settings.appearance = .light
        pumpRunLoop(seconds: 0.50)
        captureRetina(view: MainWorkspaceView(appState: appState), size: size1440, isDark: false, to: outURL.appendingPathComponent("07_pad_topology_zh.png"))
        saveCopyIfMirror("07_pad_topology_zh.png")

        setLang(.en)
        pumpRunLoop(seconds: 0.35)
        captureRetina(view: MainWorkspaceView(appState: appState), size: size1440, isDark: false, to: outURL.appendingPathComponent("07_pad_topology_en.png"))
        saveCopyIfMirror("07_pad_topology_en.png")

        setLang(.zhHans)
        appState.settings.appearance = .dark
        pumpRunLoop(seconds: 0.45)
        captureRetina(view: MainWorkspaceView(appState: appState), size: size1440, isDark: true, to: outURL.appendingPathComponent("07b_pad_topology_dark.png"))
        saveCopyIfMirror("07b_pad_topology_dark.png")
        appState.settings.appearance = .light

        // ------------------------------------------------------------------
        // Shot 06 & Shot 08: Live Mounted Node Flow WKWebView -> Bind -> Double-Click Jump -> Back Return!
        // ------------------------------------------------------------------
        setLang(.zhHans)
        appState.settings.appearance = .light
        var nodeFlowDiagramId: UUID?
        let boundCellId = "nf_shape_gateway"
        if let repo = appState.drawioStore.repository,
           let gw = gatewayNote,
           let cs = consensusNote,
           let ca = cacheNote {
            let flowXML = """
            <mxfile host="AexusNotes" version="32.7.4" type="device">
              <diagram id="p_main" name="Page-1">
                <mxGraphModel dx="1200" dy="800" grid="1" page="0" math="1">
                  <root>
                    <mxCell id="0"/>
                    <mxCell id="1" parent="0"/>
                    <UserObject label="&lt;b&gt;API Gateway&lt;/b&gt;&lt;br&gt;Edge Router" aexusNoteId="\(gw.id.uuidString)" id="\(boundCellId)">
                      <mxCell style="rounded=1;whiteSpace=wrap;html=1;fillColor=#EBF5FF;strokeColor=#2563EB;fontColor=#1E3A8A;strokeWidth=1.5;" vertex="1" parent="1">
                        <mxGeometry x="120" y="160" width="210" height="84" as="geometry"/>
                      </mxCell>
                    </UserObject>
                    <UserObject label="&lt;b&gt;Consensus WAL&lt;/b&gt;&lt;br&gt;Raft State Machine" aexusNoteId="\(cs.id.uuidString)" id="nf_shape_consensus">
                      <mxCell style="rounded=1;whiteSpace=wrap;html=1;fillColor=#ECFDF5;strokeColor=#059669;fontColor=#065F46;strokeWidth=1.5;" vertex="1" parent="1">
                        <mxGeometry x="440" y="100" width="210" height="84" as="geometry"/>
                      </mxCell>
                    </UserObject>
                    <UserObject label="&lt;b&gt;LRU Render Cache&lt;/b&gt;&lt;br&gt;Async Multi-Format" aexusNoteId="\(ca.id.uuidString)" id="nf_shape_cache">
                      <mxCell style="rounded=1;whiteSpace=wrap;html=1;fillColor=#F5F3FF;strokeColor=#7C3AED;fontColor=#4C1D95;strokeWidth=1.5;" vertex="1" parent="1">
                        <mxGeometry x="440" y="230" width="210" height="84" as="geometry"/>
                      </mxCell>
                    </UserObject>
                    <mxCell id="nf_shape_unbound" value="Client Telemetry" style="rhombus;whiteSpace=wrap;html=1;fillColor=#FFFBEB;strokeColor=#D97706;fontColor=#78350F;strokeWidth=1.5;" vertex="1" parent="1">
                      <mxGeometry x="750" y="162" width="160" height="80" as="geometry"/>
                    </mxCell>
                    <mxCell id="e1" edge="1" source="\(boundCellId)" target="nf_shape_consensus" style="edgeStyle=orthogonalEdgeStyle;rounded=1;strokeColor=#64748B;strokeWidth=1.5;" parent="1">
                      <mxGeometry relative="1" as="geometry"/>
                    </mxCell>
                    <mxCell id="e2" edge="1" source="\(boundCellId)" target="nf_shape_cache" style="edgeStyle=orthogonalEdgeStyle;rounded=1;strokeColor=#64748B;strokeWidth=1.5;" parent="1">
                      <mxGeometry relative="1" as="geometry"/>
                    </mxCell>
                    <mxCell id="e3" edge="1" source="nf_shape_consensus" target="nf_shape_unbound" style="edgeStyle=orthogonalEdgeStyle;rounded=1;strokeColor=#64748B;strokeWidth=1.5;" parent="1">
                      <mxGeometry relative="1" as="geometry"/>
                    </mxCell>
                  </root>
                </mxGraphModel>
              </diagram>
            </mxfile>
            """
            if let created = try? repo.createDiagram(
                title: "核心系统节点流图",
                folderId: archFolder?.id,
                xmlContent: flowXML,
                svgPreview: nil,
                icon: "flowchart",
                accentHex: "#0284C7",
                autoBindNewNodes: false,
                syncEdgesToNoteLinks: true,
                indexBindings: true
            ) {
                nodeFlowDiagramId = created.id
                appState.drawioStore.reloadDiagramsAndBindings()
            }
        }

        appState.openDrawioStudio(diagramId: nodeFlowDiagramId)
        appState.drawioStore.isSplitStudioVisible = false
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.toastItem = nil

        // Mount persistent offscreen 1440x900 window for real live WKWebView Node Flow interactions
        let liveAppearance = NSAppearance(named: .aqua)
        let prevAppAppearance = NSApp.appearance
        NSApp.appearance = liveAppearance
        let liveHost = NSHostingView(
            rootView: MainWorkspaceView(appState: appState)
                .frame(width: size1440.width, height: size1440.height)
                .environment(\.colorScheme, .light)
                .observeAexusLanguage()
        )
        liveHost.frame = NSRect(origin: .zero, size: size1440)
        liveHost.appearance = liveAppearance
        let liveWindow = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: size1440.width, height: size1440.height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        liveWindow.appearance = liveAppearance
        liveWindow.contentView = liveHost
        liveWindow.isReleasedWhenClosed = false
        liveHost.layoutSubtreeIfNeeded()

        let engineDeadline = Date().addingTimeInterval(15.0)
        while (!appState.drawioStore.canvasController.isEngineReady
               || !appState.drawioStore.canvasController.pages.contains(where: { $0.id == "p_main" }))
                && Date() < engineDeadline {
            pumpRunLoop(seconds: 0.05)
        }
        pumpRunLoop(seconds: 0.45)

        var nodeFlowBindDoubleClickJumpPassed = false
        var nodeFlowBackReturnReselectPassed = false

        let foundWebViews = collectVisibleWebViews(in: liveHost)
        if let drawioWV = foundWebViews.first(where: { $0 is AexusDrawioWKWebView }) ?? foundWebViews.first {
            // Fit the diagram cleanly in viewport and select the bound gateway shape so both
            // the bound link badge overlay AND NodeFlowSelectionBindingPill appear crisply!
            appState.drawioStore.canvasController.focusAndSelectCell(cellId: boundCellId, pageId: "p_main", haloDurationMs: 400)
            pumpRunLoop(seconds: 0.70)
            // Gently fit all 4 shapes cleanly inside the 1440x900 viewport while keeping bound shape selected
            var fitDone = false
            drawioWV.callAsyncJavaScript(
                """
                const b = window.AexusDrawioBridge;
                if (b && b.ui && b.ui.editor && b.ui.editor.graph) {
                  b.fitCanvas();
                  const g = b.ui.editor.graph;
                  const c = g.getModel().getCell(cid);
                  if (c) g.setSelectionCell(c);
                  return true;
                }
                return false;
                """,
                arguments: ["cid": boundCellId],
                in: nil as WKFrameInfo?,
                in: WKContentWorld.page
            ) { _ in fitDone = true }
            let fitEnd = Date().addingTimeInterval(3.0)
            while !fitDone && Date() < fitEnd { pumpRunLoop(seconds: 0.03) }
            liveHost.layoutSubtreeIfNeeded()
            pumpRunLoop(seconds: 0.25)

            // Capture 06_pad_nodeflow_zh.png (with bound badge + ZH contextual pill!)
            writeRetinaPNG(from: liveHost, to: outURL.appendingPathComponent("06_pad_nodeflow_zh.png"))
            saveCopyIfMirror("06_pad_nodeflow_zh.png")

            // Switch live to EN (0ms zero-reload!) & capture 06_pad_nodeflow_en.png
            setLang(.en)
            pumpRunLoop(seconds: 0.45)
            liveHost.layoutSubtreeIfNeeded()
            writeRetinaPNG(from: liveHost, to: outURL.appendingPathComponent("06_pad_nodeflow_en.png"))
            saveCopyIfMirror("06_pad_nodeflow_en.png")

            // Switch back to ZH and dispatch REAL mxEvent.DOUBLE_CLICK on the bound shape!
            setLang(.zhHans)
            pumpRunLoop(seconds: 0.25)
            var dblDispatched = false
            drawioWV.callAsyncJavaScript(
                """
                const g = window.AexusDrawioBridge.ui.editor.graph;
                const cell = g.getModel().getCell(cid);
                if (cell) {
                  g.setSelectionCell(cell);
                  const ev = new mxEventObject(mxEvent.DOUBLE_CLICK, 'event', new MouseEvent('dblclick', { bubbles: true }), 'cell', cell);
                  g.fireEvent(ev);
                  return { fired: true, consumed: !!ev.isConsumed(), isEditing: g.isEditing() };
                }
                return { fired: false };
                """,
                arguments: ["cid": boundCellId],
                in: nil as WKFrameInfo?,
                in: WKContentWorld.page
            ) { _ in
                dblDispatched = true
            }

            let dblDeadline = Date().addingTimeInterval(5.0)
            while (!dblDispatched || appState.sidebarStore.centerMode != .noteEditor) && Date() < dblDeadline {
                pumpRunLoop(seconds: 0.05)
            }
            pumpRunLoop(seconds: 0.35)

            nodeFlowBindDoubleClickJumpPassed = (appState.sidebarStore.centerMode == .noteEditor)
                && (appState.selectedNoteId == gatewayNote?.id)
                && (appState.sidebarStore.activeDiagramReturnTarget?.cellId == boundCellId)
                && (appState.sidebarStore.activeDiagramReturnTarget?.diagramId == nodeFlowDiagramId)

            // Capture 08_note_jumped_with_back_zh.png & 08_note_jumped_with_back_en.png right after real double-click jump!
            appState.toastItem = nil
            liveHost.layoutSubtreeIfNeeded()
            pumpRunLoop(seconds: 0.25)
            writeRetinaPNG(from: liveHost, to: outURL.appendingPathComponent("08_note_jumped_with_back_zh.png"), waitForWebViews: false)
            saveCopyIfMirror("08_note_jumped_with_back_zh.png")

            setLang(.en)
            liveHost.layoutSubtreeIfNeeded()
            pumpRunLoop(seconds: 0.25)
            writeRetinaPNG(from: liveHost, to: outURL.appendingPathComponent("08_note_jumped_with_back_en.png"), waitForWebViews: false)
            saveCopyIfMirror("08_note_jumped_with_back_en.png")

            // Click the Back button (`returnToNodeFlowOrigin()`) and verify exact return + shape re-selection!
            setLang(.zhHans)
            appState.returnToNodeFlowOrigin()
            pumpRunLoop(seconds: 0.85)
            var reselectedCellId = ""
            var reselectDone = false
            drawioWV.callAsyncJavaScript(
                """
                const g = window.AexusDrawioBridge.ui.editor.graph;
                const sel = g.getSelectionCell();
                return sel ? String(sel.id) : '';
                """,
                arguments: [:],
                in: nil as WKFrameInfo?,
                in: WKContentWorld.page
            ) { res in
                if case .success(let val) = res, let s = val as? String {
                    reselectedCellId = s
                }
                reselectDone = true
            }
            let retDeadline = Date().addingTimeInterval(4.0)
            while !reselectDone && Date() < retDeadline {
                pumpRunLoop(seconds: 0.04)
            }
            nodeFlowBackReturnReselectPassed = (appState.sidebarStore.centerMode == .drawioStudio)
                && (appState.drawioStore.activeDiagramId == nodeFlowDiagramId)
                && (reselectedCellId == boundCellId)
                && (appState.sidebarStore.activeDiagramReturnTarget == nil)

            // Capture 06b_pad_nodeflow_dark.png (Dark Mode Node Flow with bound badges + dark contextual pill!)
            let darkAppearance = NSAppearance(named: .darkAqua)
            NSApp.appearance = darkAppearance
            liveWindow.appearance = darkAppearance
            liveHost.appearance = darkAppearance
            appState.settings.appearance = .dark
            liveHost.rootView = MainWorkspaceView(appState: appState)
                .frame(width: size1440.width, height: size1440.height)
                .environment(\.colorScheme, .dark)
                .observeAexusLanguage()
            appState.drawioStore.canvasController.pushPreferences(darkMode: true)
            pumpRunLoop(seconds: 0.65)
            liveHost.layoutSubtreeIfNeeded()
            pumpRunLoop(seconds: 0.25)
            writeRetinaPNG(from: liveHost, to: outURL.appendingPathComponent("06b_pad_nodeflow_dark.png"))
            saveCopyIfMirror("06b_pad_nodeflow_dark.png")
            appState.settings.appearance = .light
        }

        liveWindow.contentView = nil
        liveWindow.close()
        pumpRunLoop(seconds: 0.04)
        NSApp.appearance = prevAppAppearance

        // ------------------------------------------------------------------
        // Shot 09: Settings showing Language Switcher (ZH & EN)
        // ------------------------------------------------------------------
        var settingsModel = appState.settings
        let settingsBinding = Binding<AppSettings>(
            get: { settingsModel },
            set: { settingsModel = $0 }
        )
        let settingsView = SettingsView(
            settings: settingsBinding,
            hasMasterPassword: appState.hasMasterPassword,
            onOpenSetPassword: {},
            onOpenChangePassword: {},
            onImportFiles: {},
            onImportFolder: {},
            onExportAllMarkdown: {},
            onCreateBackup: {},
            onRestoreBackup: {}
        )
        let settingsSize = CGSize(width: 640, height: 560)

        setLang(.zhHans)
        settingsModel.language = .zhHans
        captureRetina(view: settingsView, size: settingsSize, isDark: false, to: outURL.appendingPathComponent("09_settings_language_zh.png"))
        saveCopyIfMirror("09_settings_language_zh.png")

        setLang(.en)
        settingsModel.language = .en
        captureRetina(view: settingsView, size: settingsSize, isDark: false, to: outURL.appendingPathComponent("09_settings_language_en.png"))
        saveCopyIfMirror("09_settings_language_en.png")

        // ------------------------------------------------------------------
        // Shot 10: Compact 960x640 Responsive Check (Pad + Reader)
        // ------------------------------------------------------------------
        setLang(.zhHans)
        appState.settings.appearance = .light
        appState.openMindMapStudio()
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.toastItem = nil
        pumpRunLoop(seconds: 0.30)
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: sizeCompact,
            isDark: false,
            to: outURL.appendingPathComponent("10_compact_960x640_pad_and_reader.png")
        )
        saveCopyIfMirror("10_compact_960x640_pad_and_reader.png")

        setLang(.en)
        appState.openStudyStudio()
        if let pdfDocId {
            appState.studyStore.selectDocument(pdfDocId)
        }
        appState.studyStore.layoutMode = .split
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.toastItem = nil
        pumpRunLoop(seconds: 0.35)
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: sizeCompact,
            isDark: false,
            to: outURL.appendingPathComponent("10b_compact_960x640_reader.png")
        )
        saveCopyIfMirror("10b_compact_960x640_reader.png")

        // Write structured interactive verification & perf JSON report
        let report: [String: Any] = [
            "liveLanguageSwitchPassed": liveLanguageSwitchPassed,
            "padThreeSubModesPassed": padThreeSubModesPassed,
            "readerMultiFormatImportsPassed": readerMultiFormatImportsPassed,
            "nodeFlowBindDoubleClickJumpPassed": nodeFlowBindDoubleClickJumpPassed,
            "nodeFlowBackReturnReselectPassed": nodeFlowBackReturnReselectPassed,
            "metrics": [
                "mindMap150CardsLayoutAvgMs": round(mindMap150LayoutAvgMs * 1000) / 1000,
                "webHtmlAsyncImportAndParseMs": round(webParseMs * 100) / 100,
                "tabSwitchNotesToReaderMs": round(tabLatencyNotesToReader * 100) / 100,
                "tabSwitchReaderToPadMindMapMs": round(tabLatencyReaderToPadMindMap * 100) / 100,
                "tabSwitchPadMindMapToNodeFlowMs": round(tabLatencyPadMindMapToNodeFlow * 100) / 100,
                "tabSwitchPadNodeFlowToTopologyMs": round(tabLatencyPadNodeFlowToTopology * 100) / 100,
                "tabSwitchTopologyToNotesMs": round(tabLatencyTopologyToNotes * 100) / 100
            ]
        ]
        if let jsonData = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            let reportURL = outURL.appendingPathComponent("interactive_verification_report.json")
            try? jsonData.write(to: reportURL, options: .atomic)
            saveCopyIfMirror("interactive_verification_report.json")
            if let str = String(data: jsonData, encoding: .utf8) {
                print("INTERACTIVE_VERIFICATION_REPORT:\n\(str)")
            }
        }

        print("OFFSCREEN_VISUAL_AUDIT_DONE: \(outURL.path)")
    }

    private static func captureRetinaWithWebViewWarmup<V: View>(
        view: V,
        size: CGSize,
        isDark: Bool,
        warmupSeconds: TimeInterval,
        to url: URL
    ) {
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        let scheme: ColorScheme = isDark ? .dark : .light
        let previousAppAppearance = NSApp.appearance
        NSApp.appearance = appearance
        defer { NSApp.appearance = previousAppAppearance }

        let root = view
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, scheme)
            .observeAexusLanguage()
            .environment(\.locale, OffscreenAuditFixtureReplay.locale)
            .environment(\.timeZone, OffscreenAuditFixtureReplay.timeZone)

        let host = NSHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: size)
        host.appearance = appearance

        let window = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.contentView = host
        window.isReleasedWhenClosed = false

        host.layoutSubtreeIfNeeded()
        pumpRunLoop(seconds: warmupSeconds)
        host.layoutSubtreeIfNeeded()
        pumpRunLoop(seconds: 0.15)

        writeRetinaPNG(from: host, to: url, waitForWebViews: true)
        window.contentView = nil
        window.close()
        pumpRunLoop(seconds: 0.03)
    }

    private static func sizeTag(_ size: CGSize) -> String {
        "\(Int(size.width.rounded()))x\(Int(size.height.rounded()))"
    }

    private static func parseAuditSizes() -> [CGSize] {
        let fallback = [
            CGSize(width: 1440, height: 900),
            CGSize(width: 1220, height: 780),
            CGSize(width: 1050, height: 700),
            CGSize(width: 860, height: 540)
        ]
        guard let raw = ProcessInfo.processInfo.environment["AEXUS_AUDIT_SIZES"],
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return fallback
        }
        let parsed: [CGSize] = raw
            .split(separator: ",")
            .compactMap { token in
                let parts = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().split(separator: "x")
                guard parts.count == 2,
                      let w = Double(parts[0]),
                      let h = Double(parts[1]),
                      w >= 320, h >= 240 else {
                    return nil
                }
                return CGSize(width: w, height: h)
            }
        return parsed.isEmpty ? fallback : parsed
    }

    private static func pumpRunLoop(seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
    }

    private final class OffscreenKeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
    }

    private static func findEditableTextFields(in view: NSView) -> [NSTextField] {
        var result: [NSTextField] = []
        if let tf = view as? NSTextField, tf.isEditable, !tf.isHidden {
            result.append(tf)
        }
        for sub in view.subviews {
            result.append(contentsOf: findEditableTextFields(in: sub))
        }
        return result
    }

    private static func saveCroppedPNG(from sourceURL: URL, cropRectPoints: CGRect, to destURL: URL) {
        guard let image = NSImage(contentsOf: sourceURL),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let scale: CGFloat = 2.0
        let pixelRect = CGRect(
            x: cropRectPoints.origin.x * scale,
            y: cropRectPoints.origin.y * scale,
            width: cropRectPoints.width * scale,
            height: cropRectPoints.height * scale
        ).intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard let cropped = cg.cropping(to: pixelRect) else { return }
        let rep = NSBitmapImageRep(cgImage: cropped)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: destURL, options: .atomic)
        }
    }

    /// 100% invisible off-screen real-user simulation QA for folder creation, inline rename,
    /// folder color consistency, shortcut centerMode preservation, recursive folder deletion,
    /// Trash empty-all, Database V2 layout switching, Pad & Reader inline rename.
    static func runFolderAndInlineRenameQA(outputDirectory: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let outURL = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("aexus-folder-qa-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let dbURL = tempRoot.appendingPathComponent("folder_qa.sqlite")
        let appState = AppState(databaseURL: dbURL, attachmentsBaseURL: tempRoot)
        appState.settings.zoomScale = 1.0
        appState.sidebarStore.zoomScale = 1.0
        appState.sidebarStore.isOnboardingPresented = false
        appState.sidebarStore.activeSidebarTab = .explorer
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.sidebarStore.centerMode = .noteEditor

        // Seed realistic workspace including legacy colorHex folders to verify uniform folder icon color
        let superSkills = appState.createFolder(name: "super-skills", parentId: nil, icon: "folder", colorHex: nil)!
        let projects = appState.createFolder(name: "Projects", parentId: nil, icon: "folder", colorHex: "#0A84FF")!
        _ = appState.createFolder(name: "Work", parentId: nil, icon: "folder", colorHex: "#E5A900")!
        let n1 = appState.createNewNote(inFolder: superSkills.id, isQuickNote: false)!
        appState.updateNoteDocument(noteId: n1.id, document: .fromPlainText("Discussion-Turing\nNotes about Turing test and agents."))
        let n2 = appState.createNewNote(inFolder: superSkills.id, isQuickNote: false)!
        appState.updateNoteDocument(noteId: n2.id, document: .fromPlainText("@djf_mac @research\nResearch log."))
        let rootNote = appState.createNewNote(inFolder: appState.defaultFolderId, isQuickNote: false)!
        appState.updateNoteDocument(noteId: rootNote.id, document: .fromPlainText("Top-Level Scratchpad\nRoot note content."))
        _ = appState.workspaceStore.createDatabase(title: "Sprint Tracker", icon: "tablecells", colorHex: "#007AFF", defaultViewType: .table)
        let blockPageRef = appState.createPage(.notion, in: .folder(superSkills.id))!
        appState.blockWorkspaceStore.renamePage(id: blockPageRef.id, newTitle: "Block Page Demo")
        let nestedBlockUnderNote = appState.createPage(.notion, in: .page(PageTreeReference(kind: .notes, id: n1.id)))!
        appState.blockWorkspaceStore.renamePage(id: nestedBlockUnderNote.id, newTitle: "Child Block Under Note")
        appState.openPage(PageTreeReference(kind: .notes, id: n2.id))
        appState.toastItem = nil

        let size = CGSize(width: 1380, height: 860)
        var checks: [String: Bool] = [:]
        var details: [String: String] = [:]

        func mountWindow(isDark: Bool) -> (OffscreenKeyWindow, NSHostingView<AnyView>) {
            let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
            NSApp.appearance = appearance
            let root = AnyView(
                MainWorkspaceView(appState: appState)
                    .frame(width: size.width, height: size.height)
                    .environment(\.colorScheme, isDark ? .dark : .light)
                    .observeAexusLanguage()
            )
            let host = NSHostingView(rootView: root)
            host.frame = NSRect(origin: .zero, size: size)
            host.appearance = appearance
            let win = OffscreenKeyWindow(
                contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.appearance = appearance
            win.contentView = host
            win.isReleasedWhenClosed = false
            host.layoutSubtreeIfNeeded()
            pumpRunLoop(seconds: 0.25)
            return (win, host)
        }

        func snap(_ host: NSView, _ name: String, cropSidebar: Bool = true) {
            host.layoutSubtreeIfNeeded()
            pumpRunLoop(seconds: 0.08)
            let fullURL = outURL.appendingPathComponent("\(name).png")
            writeRetinaPNG(from: host, to: fullURL, waitForWebViews: false)
            if cropSidebar {
                let zoomURL = outURL.appendingPathComponent("\(name)_sidebar.png")
                saveCroppedPNG(from: fullURL, cropRectPoints: CGRect(x: 55, y: 0, width: 310, height: 480), to: zoomURL)
            }
        }

        // --- LIGHT MODE LIVE INTERACTION WALKTHROUGH ---
        let (win, host) = mountWindow(isDark: false)
        defer {
            win.contentView = nil
            win.close()
        }

        // 1. Initial state — verify uniform folder colors (super-skills, Projects w/ #0A84FF, Work w/ #E5A900)
        snap(host, "qa_01_initial_light")
        checks["initialNoStuckTextField"] = findEditableTextFields(in: host).isEmpty

        // 2. Create Subfolder inside `super-skills` via createFolderAndBeginInlineRename (same path as menu & Shift+Cmd+N)
        let sub1 = appState.createFolderAndBeginInlineRename(parentId: superSkills.id)
        pumpRunLoop(seconds: 0.28)
        let subFields = findEditableTextFields(in: host)
        let subField = subFields.first
        let subFocused = subField != nil && subField?.currentEditor() != nil && (win.firstResponder === subField?.currentEditor())
        let subSelectedAll = (subField?.currentEditor()?.selectedRange.length ?? 0) == (subField?.stringValue.utf16.count ?? -1)
        checks["subfolderCreatesAndFocusesTextField"] = (sub1 != nil) && subFocused
        checks["subfolderSelectsAllInitialText"] = subSelectedAll
        details["subfolderInitialText"] = subField?.stringValue ?? "nil"
        snap(host, "qa_02_subfolder_renaming_light")

        // 3. Simulate typing with Left arrow inside field + Return to commit
        if let editor = subField?.currentEditor() as? NSTextView {
            editor.insertText("Agents", replacementRange: editor.selectedRange())
            for _ in 0..<6 {
                editor.moveLeft(nil)
            }
            editor.insertText("AI ", replacementRange: editor.selectedRange())
            pumpRunLoop(seconds: 0.05)
            editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            pumpRunLoop(seconds: 0.18)
        }
        let renamedSub1 = sub1.flatMap { appState.foldersById[$0.id]?.name }
        checks["subfolderArrowAndReturnCommit"] = (renamedSub1 == "AI Agents")
        checks["subfolderExitsRenameAfterReturn"] = findEditableTextFields(in: host).isEmpty
        details["subfolderAfterReturn"] = renamedSub1 ?? "nil"
        snap(host, "qa_03_subfolder_committed_light")

        // 4. Create second subfolder and BLUR-COMMIT (click away / resignFirstResponder) — exact user bug!
        let sub2 = appState.createFolderAndBeginInlineRename(parentId: superSkills.id)
        pumpRunLoop(seconds: 0.25)
        if let tf2 = findEditableTextFields(in: host).first,
           let editor2 = tf2.currentEditor() as? NSTextView {
            editor2.insertText("Prompts", replacementRange: editor2.selectedRange())
            pumpRunLoop(seconds: 0.05)
            win.makeFirstResponder(nil) // simulates clicking elsewhere in window
            pumpRunLoop(seconds: 0.18)
        }
        let renamedSub2 = sub2.flatMap { appState.foldersById[$0.id]?.name }
        checks["subfolderBlurCommitsTypedName"] = (renamedSub2 == "Prompts")
        checks["subfolderExitsRenameOnBlur"] = findEditableTextFields(in: host).isEmpty
        details["subfolderAfterBlur"] = renamedSub2 ?? "nil"
        snap(host, "qa_04_subfolder_blur_committed_light")

        // 5. Create top-level folder and press ESCAPE to cancel (keeps default name, exits rename mode)
        let sub3 = appState.createFolderAndBeginInlineRename(parentId: nil)
        pumpRunLoop(seconds: 0.25)
        if let tf3 = findEditableTextFields(in: host).first,
           let editor3 = tf3.currentEditor() as? NSTextView {
            editor3.insertText("ShouldCancel", replacementRange: editor3.selectedRange())
            pumpRunLoop(seconds: 0.05)
            editor3.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
            pumpRunLoop(seconds: 0.18)
        }
        let nameAfterEsc = sub3.flatMap { appState.foldersById[$0.id]?.name }
        checks["escapeCancelsWithoutCommittingGarbage"] = (nameAfterEsc != "ShouldCancel" && nameAfterEsc != nil)
        checks["escapeExitsRenameMode"] = findEditableTextFields(in: host).isEmpty
        details["folderAfterEscape"] = nameAfterEsc ?? "nil"
        if let sub3 { appState.deleteFolder(id: sub3.id) }
        pumpRunLoop(seconds: 0.15)

        // 6. Shift+Cmd+N while editing a Block Page MUST preserve centerMode == .blockWorkspace,
        //    create at TOP LEVEL (not accidentally nested in super-skills), and show NO noisy toast!
        appState.toastItem = nil
        appState.openPage(blockPageRef)
        pumpRunLoop(seconds: 0.20)
        let beforeMode = appState.sidebarStore.centerMode
        let blockSafeFolder = appState.createFolderAndBeginInlineRename(parentId: nil)
        pumpRunLoop(seconds: 0.25)
        let afterMode = appState.sidebarStore.centerMode
        checks["cmdShiftNPreservesBlockWorkspaceCenterMode"] = (beforeMode == .blockWorkspace && afterMode == .blockWorkspace)
        checks["cmdShiftNCreatesTopLevelNotNested"] = (blockSafeFolder?.parentId == nil)
        checks["inlineFolderCreateNoPrematureToast"] = (appState.toastItem == nil)
        snap(host, "qa_05_blockpage_new_folder_light")
        // Commit via blur
        if let tf4 = findEditableTextFields(in: host).first,
           let editor4 = tf4.currentEditor() as? NSTextView {
            editor4.insertText("Specs", replacementRange: editor4.selectedRange())
            win.makeFirstResponder(nil)
            pumpRunLoop(seconds: 0.18)
        }
        checks["blockPageFolderRenamed"] = (blockSafeFolder.flatMap { appState.foldersById[$0.id]?.name } == "Specs")

        // Verify consecutive Shift+Cmd+N creates a sibling top-level folder (never staircase-nests)
        let siblingFolder = appState.createFolderAndBeginInlineRename(parentId: nil)
        pumpRunLoop(seconds: 0.20)
        checks["consecutiveCmdShiftNStaysTopLevel"] = (siblingFolder?.parentId == nil)
        win.makeFirstResponder(nil)
        pumpRunLoop(seconds: 0.12)
        if let siblingFolder { appState.deleteFolder(id: siblingFolder.id) }
        pumpRunLoop(seconds: 0.12)

        // 7. Delete `super-skills` while `n1` inside it is open:
        //    - selectedNoteId must NOT stay stuck on deleted `n1`
        //    - subfolders `AI Agents` & `Prompts` must survive (re-parented to top level)
        //    - BOTH notes AND nested block pages inside `super-skills` must be trashed (NOT orphaned at top level!)
        appState.openPage(PageTreeReference(kind: .notes, id: n1.id))
        pumpRunLoop(seconds: 0.15)
        appState.deleteFolder(id: superSkills.id)
        pumpRunLoop(seconds: 0.22)
        let openNoteStillDeleted = appState.selectedNoteId == n1.id
        let sub1Survived = sub1.flatMap { appState.foldersById[$0.id] } != nil
        let sub2Survived = sub2.flatMap { appState.foldersById[$0.id] } != nil
        let blockPageEntry = appState.pageTreeEntry(for: blockPageRef)
        let nestedBlockEntry = appState.pageTreeEntry(for: nestedBlockUnderNote)
        let rootNoteStillActive = appState.pageTreeEntry(for: PageTreeReference(kind: .notes, id: rootNote.id))?.isDeleted == false
        checks["deleteFolderClearsStaleOpenNote"] = !openNoteStillDeleted
        checks["deleteFolderReparentsSubfolders"] = sub1Survived && sub2Survived
        checks["deleteFolderTrashesNestedBlockPages"] = (blockPageEntry?.isDeleted == true) && (nestedBlockEntry?.isDeleted == true)
        checks["deleteFolderPreservesOutsideNotes"] = rootNoteStillActive
        snap(host, "qa_06_after_delete_folder_light")

        // 8. Database V2 layout switching check (persist cfg.viewTabs[idx].viewType + store.activeViewType)
        appState.openWorkspaceStudio()
        if let db = appState.workspaceStore.databases.first {
            appState.workspaceStore.selectDatabase(db.id)
        }
        pumpRunLoop(seconds: 0.25)
        if let db = appState.workspaceStore.databases.first {
            let controller = DatabaseV2Controller.shared(for: appState.workspaceStore)
            let initialCfg = controller.config(for: db)
            let initialTabIdx = 0
            let originalType = initialCfg.viewTabs[initialTabIdx].viewType
            let nextType: DatabaseViewTypeV2 = (originalType == .board) ? .table : .board
            controller.updateConfig(for: db.id) { cfg in
                cfg.viewTabs[initialTabIdx].viewType = nextType
                cfg.activeViewType = nextType
            }
            if let legacy = nextType.legacyViewType {
                appState.workspaceStore.activeViewType = legacy
            }
            pumpRunLoop(seconds: 0.15)
            controller.reloadConfigs()
            let persisted = controller.config(for: db).viewTabs[initialTabIdx].viewType
            checks["databaseV2LayoutSwitchPersists"] = (persisted == nextType && appState.workspaceStore.activeViewType == nextType.legacyViewType)
        }
        snap(host, "qa_08_database_v2_light", cropSidebar: false)

        // 9. Trash view visual check (Empty Trash button available for All / Notes / Block Pages)
        appState.toastItem = nil
        appState.sidebarStore.activeSidebarTab = .trash
        appState.selectedDestination = .recentlyDeleted
        appState.sidebarStore.centerMode = .noteEditor
        pumpRunLoop(seconds: 0.25)
        snap(host, "qa_09_trash_view_light", cropSidebar: false)

        // 10. Pad (VisualCanvas) & Reader (Study) views clean render check
        appState.openMindMapStudio()
        appState.sidebarStore.isSidebarPanelExpanded = true
        pumpRunLoop(seconds: 0.25)
        snap(host, "qa_10_pad_mindmap_light", cropSidebar: false)

        appState.openStudyStudio()
        appState.sidebarStore.isSidebarPanelExpanded = true
        pumpRunLoop(seconds: 0.25)
        snap(host, "qa_11_reader_study_light", cropSidebar: false)

        // Tear down light window before mounting dark window so only one sidebar consumes pendingFolderRenameId
        win.contentView = nil
        win.close()
        pumpRunLoop(seconds: 0.08)

        // 11. Dark mode visual check (folder icon consistency + active inline rename contrast in Dark Mode)
        appState.sidebarStore.activeSidebarTab = .explorer
        appState.sidebarStore.explorerScope = .tree
        appState.sidebarStore.centerMode = .noteEditor
        appState.sidebarStore.isSidebarPanelExpanded = true
        let (darkWin, darkHost) = mountWindow(isDark: true)
        _ = appState.createFolderAndBeginInlineRename(parentId: projects.id)
        pumpRunLoop(seconds: 0.28)
        checks["darkModeRenameFocusesCleanly"] = findEditableTextFields(in: darkHost).first?.currentEditor() != nil
        snap(darkHost, "qa_07_dark_mode_renaming")
        darkWin.makeFirstResponder(nil)
        pumpRunLoop(seconds: 0.15)
        darkWin.contentView = nil
        darkWin.close()

        let allPassed = !checks.isEmpty && checks.values.allSatisfy { $0 }
        let report: [String: Any] = [
            "allPassed": allPassed,
            "checks": checks,
            "details": details
        ]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]),
           let json = String(data: data, encoding: .utf8) {
            try? data.write(to: outURL.appendingPathComponent("folder_qa_report.json"), options: .atomic)
            print("FOLDER_QA_REPORT:\n\(json)")
        }
        if !allPassed {
            fputs("FOLDER_QA_FAILED\n", stderr)
            Foundation.exit(1)
        }
    }
}

private struct InPageTaskInspectorAuditView: View {
    @ObservedObject var appState: AppState
    let sampleMeta: TaskMetadata
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let surface = WorkspaceDesignTokens.cardBackground(colorScheme)
        let border = WorkspaceDesignTokens.border(colorScheme)

        ZStack {
            MainWorkspaceView(appState: appState)
                .allowsHitTesting(false)

            Color.black.opacity(0.16)

            InPageTaskInspectorPopover(
                initialMetadata: sampleMeta,
                categories: appState.taskCategories,
                onCreateCategory: { name, icon, colorHex in
                    appState.createTaskCategory(name: name, icon: icon, colorHex: colorHex)
                },
                onUpdate: { _ in }
            )
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(surface)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(border, lineWidth: 0.85)
            )
            .shadow(color: Color.black.opacity(0.18), radius: 22, x: 0, y: 10)
        }
    }
}

private struct StudyWebImportAuditOverlayView: View {
    @ObservedObject var appState: AppState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let surface = WorkspaceDesignTokens.cardBackground(colorScheme)
        let border = WorkspaceDesignTokens.border(colorScheme)

        ZStack {
            MainWorkspaceView(appState: appState)
                .allowsHitTesting(false)

            Color.black.opacity(0.22)

            StudyWebImportSheet(
                accentColor: Color(hex: appState.settings.accentColorHex),
                onImportURL: { _, _ in },
                onImportRawHTML: { _, _, _ in },
                onImportLocalHTMLFile: { _ in },
                onClose: {}
            )
            .frame(width: 520)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(surface)
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(border, lineWidth: 0.9)
            )
            .shadow(color: Color.black.opacity(0.24), radius: 28, x: 0, y: 12)
        }
    }
}
#endif
