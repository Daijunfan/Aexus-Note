#if DEBUG
import Foundation
import AppKit
import SwiftUI
import AexusCore
import AexusEditor
import AexusGraph
import AexusWorkspace

/// 100% invisible off-screen visual QA renderer (`.prohibited` activation policy, zero visible windows,
/// zero focus steal, isolated temporary SQLite database). Captures real pixel-exact SwiftUI + AppKit PNGs
/// so visual proportions can be inspected directly without ever disturbing the user's desktop.
@MainActor
enum OffscreenVisualAudit {
    static func run(outputDirectory: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let outURL = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("aexus-visual-audit-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let suiteName = "com.aexus.visual.audit.\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let dbURL = tempRoot.appendingPathComponent("audit.sqlite")
        let appState = AppState(
            databaseURL: dbURL,
            attachmentsBaseURL: tempRoot,
            mapDefaults: isolatedDefaults
        )

        // Ensure crisp default 100% zoom & default font size for honest first-impression inspection
        appState.settings.zoomScale = 1.0
        appState.sidebarStore.zoomScale = 1.0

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

        // Seed Main Map with connected nodes + a 2nd independent blank Map
        let mainSheetId = appState.mapStore.activeSheetId
        if let n1, let n2, let n3, let n4 {
            appState.mapStore.populateSheet(
                id: mainSheetId,
                nodeIds: [n1.id, n2.id, n3.id, n4.id],
                edges: [
                    XmindMapEdge(sourceId: n1.id, targetId: n2.id),
                    XmindMapEdge(sourceId: n1.id, targetId: n3.id),
                    XmindMapEdge(sourceId: n2.id, targetId: n4.id)
                ]
            )
            _ = appState.mapStore.addSheet(title: "产品规划", accentHex: "#10B981", icon: "sparkles")
            appState.mapStore.selectSheet(id: mainSheetId)
            appState.selectedNoteId = n1.id
            appState.selectedNoteIds = [n1.id]
        }

        appState.toastItem = nil
        pumpRunLoop(seconds: 0.25)

        // 1. Notes Editor View WITH Sidebar Expanded (1440 x 900)
        appState.sidebarStore.activeSidebarTab = .explorer
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.sidebarStore.centerMode = .noteEditor
        appState.viewMode = .list
        capture(
            view: MainWorkspaceView(appState: appState),
            size: CGSize(width: 1440, height: 900),
            to: outURL.appendingPathComponent("audit_01_notes_1440x900.png")
        )

        // 2. Map View (1440 x 900)
        appState.sidebarStore.activeSidebarTab = .graph
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.sidebarStore.centerMode = .noteEditor
        appState.viewMode = .graph
        UserDefaults.standard.set("map", forKey: "aexus.diagramViewMode")
        capture(
            view: MainWorkspaceView(appState: appState),
            size: CGSize(width: 1440, height: 900),
            to: outURL.appendingPathComponent("audit_02_map_1440x900.png")
        )

        // 3. Map View at Narrow Window (1180 x 760)
        capture(
            view: MainWorkspaceView(appState: appState),
            size: CGSize(width: 1180, height: 760),
            to: outURL.appendingPathComponent("audit_03_map_narrow_1180x760.png")
        )

        // 4. Map Gantt View (1440 x 900)
        UserDefaults.standard.set("gantt", forKey: "aexus.diagramViewMode")
        capture(
            view: MainWorkspaceView(appState: appState),
            size: CGSize(width: 1440, height: 900),
            to: outURL.appendingPathComponent("audit_04_gantt_1440x900.png")
        )

        // 5. Map Outliner View (1440 x 900)
        UserDefaults.standard.set("outline", forKey: "aexus.diagramViewMode")
        capture(
            view: MainWorkspaceView(appState: appState),
            size: CGSize(width: 1440, height: 900),
            to: outURL.appendingPathComponent("audit_06_outliner_1440x900.png")
        )
        UserDefaults.standard.set("map", forKey: "aexus.diagramViewMode")

        // 6. Tasks & Databases View (1440 x 900)
        appState.sidebarStore.activeSidebarTab = .explorer
        appState.sidebarStore.isSidebarPanelExpanded = true
        appState.openWorkspaceStudio()
        capture(
            view: MainWorkspaceView(appState: appState),
            size: CGSize(width: 1440, height: 900),
            to: outURL.appendingPathComponent("audit_05_tasks_1440x900.png")
        )

        // 7. Live AppKit AppleNotesTextView QA: exact `7.` Backspace + Inline Copy/Paste pixel verification
        captureEditorBackspaceAndPasteQA(to: outURL.appendingPathComponent("audit_07_editor_backspace_paste.png"))

        // 8. Left-Sidebar Draw.io Studio + 1:1 Split Note Studio (1440 x 900 & 1180 x 760)
        if let n1, let n2 {
            appState.connectNotesSilently(sourceId: n1.id, targetId: n2.id)
        }
        appState.drawioStore.bootstrapIfNeeded()
        if let compiledDiag = appState.drawioStore.compileFolderSubgraphToDiagram(folderId: designFolder?.id, isDark: false) {
            appState.openDrawioStudio(diagramId: compiledDiag.id, spotlightNoteId: n1?.id)
            appState.drawioStore.isSplitStudioVisible = true
            if let n1 {
                appState.insertInlineDrawioBlock(into: n1.id, diagramId: compiledDiag.id)
            }
        } else {
            appState.openDrawioStudio(spotlightNoteId: n1?.id)
        }
        appState.toastItem = nil
        pumpRunLoop(seconds: 2.2)
        capture(
            view: MainWorkspaceView(appState: appState),
            size: CGSize(width: 1440, height: 900),
            to: outURL.appendingPathComponent("audit_08_drawio_studio_1440x900.png")
        )
        capture(
            view: MainWorkspaceView(appState: appState),
            size: CGSize(width: 1180, height: 760),
            to: outURL.appendingPathComponent("audit_09_drawio_narrow_1180x760.png")
        )

        // 9. Note Detail with Reverse Draw.io Backlink Pill + Embedded /drawio Live Block
        if let n1 {
            appState.navigateToNote(id: n1.id)
            appState.toastItem = nil
            pumpRunLoop(seconds: 0.35)
            capture(
                view: MainWorkspaceView(appState: appState),
                size: CGSize(width: 1440, height: 900),
                to: outURL.appendingPathComponent("audit_10_note_with_drawio_embed_1440x900.png")
            )
        }

        print("OFFSCREEN_VISUAL_AUDIT_DONE: \(outURL.path)")
    }

    // MARK: - 6-Scene 2x Retina Files + In-Page Tasks Visual Audit

    static func runFusionAudit(outputDirectory: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let outURL = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("aexus-fusion-audit-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let suiteName = "com.aexus.fusion.audit.\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: suiteName) ?? .standard
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        UserDefaults.standard.set(true, forKey: "aexus.explorer.categoriesExpanded")

        let dbURL = tempRoot.appendingPathComponent("fusion_audit.sqlite")
        let appState = AppState(
            databaseURL: dbURL,
            attachmentsBaseURL: tempRoot,
            mapDefaults: isolatedDefaults
        )

        appState.settings.zoomScale = 1.0
        appState.sidebarStore.zoomScale = 1.0
        appState.settings.appearance = .light

        // 1. Seed Custom Task Categories
        let researchCat = appState.createTaskCategory(name: "网页端-Research", icon: "sparkles", colorHex: "#5856D6")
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
                    RichParagraph(style: .numberedList, runs: [TextRun(text: "第一栏统一承载 PINNED、FILES 树形目录与自定义 CATEGORIES")]),
                    RichParagraph(style: .numberedList, runs: [TextRun(text: "点击任意自定义分类在笔记流中直接筛选跨笔记任务并跳转定位")])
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

        // Scene 01: Clean Prose Note + Files Sidebar with custom CATEGORIES (Light)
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

        // Scene 05: Custom Category selected in Files sidebar -> Category Tasks quick-view strip in NotesListView
        if let researchCat {
            appState.selectTaskCategory(researchCat.id)
        }
        appState.toastItem = nil
        pumpRunLoop(seconds: 0.35)
        captureRetina(
            view: MainWorkspaceView(appState: appState),
            size: windowSize,
            isDark: false,
            to: outURL.appendingPathComponent("05_custom_category_filter_light.png")
        )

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

        print("OFFSCREEN_FUSION_AUDIT_DONE: \(outURL.path)")
    }

    private static func captureEditorBackspaceAndPasteQA(to url: URL) {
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
        let fullStr = tv.textStorage!.string as NSString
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
        tv.setSelectedRange(NSRange(location: tv.textStorage!.length, length: 0))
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

        if let rep = container.bitmapImageRepForCachingDisplay(in: container.bounds) {
            container.cacheDisplay(in: container.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: url, options: .atomic)
            }
        }
        window.close()
    }

    private static func capture<V: View>(view: V, size: CGSize, to url: URL) {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = NSRect(origin: .zero, size: size)
        host.appearance = NSAppearance(named: .aqua)

        // Off-screen borderless window (NEVER ordered front, positioned far off-screen, completely invisible!)
        let window = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: size.width, height: size.height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        window.isReleasedWhenClosed = false

        host.layoutSubtreeIfNeeded()
        pumpRunLoop(seconds: 0.45)
        host.layoutSubtreeIfNeeded()
        pumpRunLoop(seconds: 0.15)

        let bounds = host.bounds
        guard let rep = host.bitmapImageRepForCachingDisplay(in: bounds) else {
            fputs("Failed to create bitmapImageRep for \(url.lastPathComponent)\n", stderr)
            window.close()
            return
        }
        host.cacheDisplay(in: bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url, options: .atomic)
        }
        window.close()
    }

    private static func captureRetina<V: View>(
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
        pumpRunLoop(seconds: 0.35)
        host.layoutSubtreeIfNeeded()
        pumpRunLoop(seconds: 0.20)

        let bounds = host.bounds
        let scale: CGFloat = 2.0
        let pixelW = Int((bounds.width * scale).rounded())
        let pixelH = Int((bounds.height * scale).rounded())

        if let rep = NSBitmapImageRep(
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
        ) {
            rep.size = bounds.size
            host.cacheDisplay(in: bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: url, options: .atomic)
            }
        } else if let fallbackRep = host.bitmapImageRepForCachingDisplay(in: bounds) {
            host.cacheDisplay(in: bounds, to: fallbackRep)
            if let png = fallbackRep.representation(using: .png, properties: [:]) {
                try? png.write(to: url, options: .atomic)
            }
        }

        window.close()
    }

    private static func pumpRunLoop(seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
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
#endif
