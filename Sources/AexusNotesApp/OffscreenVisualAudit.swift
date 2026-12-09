#if DEBUG
import Foundation
import AppKit
import SwiftUI
import AexusCore
import AexusEditor
import AexusGraph
import AexusWorkspace

/// Lean invisible offscreen Retina visual QA renderer (`.prohibited` activation policy,
/// zero visible windows, zero focus steal, isolated temporary SQLite database).
@MainActor
enum OffscreenVisualAudit {
    static func run(outputDirectory: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let outURL = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("aexus-qa-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let appState = AppState(
            databaseURL: tempRoot.appendingPathComponent("qa.sqlite"),
            attachmentsBaseURL: tempRoot
        )
        appState.settings.zoomScale = 1.0
        appState.sidebarStore.zoomScale = 1.0
        appState.sidebarStore.isOnboardingPresented = false

        let suite = ProcessInfo.processInfo.environment["AEXUS_AUDIT_SUITE"] ?? "all"
        let size = CGSize(width: 1440, height: 900)

        // Seed Notes + Folder
        let folder = appState.createFolder(name: "架构设计", parentId: nil)
        let note1 = appState.createNewNote(inFolder: folder?.id, isQuickNote: false)
        if let note1 {
            appState.updateNoteDocument(
                noteId: note1.id,
                document: .fromPlainText("认证服务设计文档\n采用 JWT + Refresh Token 双令牌机制，保障零延迟高并发。")
            )
            appState.selectedNoteId = note1.id
            appState.selectedNoteIds = [note1.id]
        }
        appState.flushPendingSaves()
        pumpRunLoop(seconds: 0.15)

        if suite == "all" || suite == "notes_qa" {
            if let note1 {
                _ = appState.createPage(.notion, in: .page(.init(kind: .notes, id: note1.id)))
                _ = appState.createPage(.notes, in: .page(.init(kind: .notes, id: note1.id)))
                appState.reloadPageTree()
                appState.openPage(.init(kind: .notes, id: note1.id))
            }
            appState.selectSidebarTab(.explorer)
            appState.sidebarStore.centerMode = .noteEditor
            pumpRunLoop(seconds: 0.25)
            captureRetina(view: MainWorkspaceView(appState: appState), size: size, isDark: false,
                          to: outURL.appendingPathComponent("01_notes_light.png"))
            captureRetina(view: MainWorkspaceView(appState: appState), size: size, isDark: true,
                          to: outURL.appendingPathComponent("01_notes_dark.png"))
        }

        if suite == "all" || suite == "notion_qa" || suite == "db_views_qa" {
            appState.selectSidebarTab(.explorer)
            let db = appState.workspaceStore.createDatabase(
                title: "季度研发路线图",
                icon: "tablecells",
                colorHex: "#007AFF",
                defaultView: .table
            )
            let emptyDb = appState.workspaceStore.createDatabase(
                title: "空时间轴测试",
                icon: "tablecells",
                colorHex: "#007AFF",
                defaultView: .table
            )
            if let emptyDb {
                DatabaseV2Controller.shared(for: appState.workspaceStore).selectViewType(databaseId: emptyDb.id, viewType: .timeline)
            }
            if let db {
                _ = appState.workspaceStore.createItem(inDatabase: db.id, title: "子页面索引与拖拽数据库打磨", dueDate: Date().addingTimeInterval(86400 * 2), priority: .high)
                _ = appState.workspaceStore.createItem(inDatabase: db.id, title: "120Hz 拓扑图连线引擎", dueDate: Date().addingTimeInterval(86400 * 5), priority: .high, forceCompleted: true)
                _ = appState.workspaceStore.createItem(inDatabase: db.id, title: "离线绘图画板零闪屏启动", dueDate: Date().addingTimeInterval(86400 * 8), priority: .medium, forceCompleted: true)
            }
            var dbBlock = PageBlock(type: .inlineDatabase, text: db?.title ?? "数据库")
            dbBlock.inlineDatabaseId = db?.id
            let page = appState.blockWorkspaceStore.createPage(
                title: "产品架构规划",
                icon: "doc.richtext",
                blocks: [
                    PageBlock(type: .heading1, text: "核心架构原则"),
                    PageBlock(type: .callout, text: "极致精简、120Hz 响应、零技术债。"),
                    dbBlock
                ]
            )
            _ = appState.createPage(.notion, in: .page(.init(kind: .notion, id: page.id)))
            _ = appState.createPage(.notes, in: .page(.init(kind: .notion, id: page.id)))
            appState.reloadPageTree()
            appState.openBlockWorkspace(pageId: page.id)
            pumpRunLoop(seconds: 0.3)
            captureRetina(view: MainWorkspaceView(appState: appState), size: size, isDark: false,
                          to: outURL.appendingPathComponent("02_notion_page_light.png"))
            captureRetina(view: MainWorkspaceView(appState: appState), size: size, isDark: true,
                          to: outURL.appendingPathComponent("02_notion_page_dark.png"))
            captureRetina(
                view: ZStack(alignment: .topLeading) {
                    Color(nsColor: .windowBackgroundColor)
                    SlashCommandMenu(
                        query: "",
                        selectedCategory: .constant(.all),
                        selectedIndex: .constant(1),
                        accentColor: Color(hex: "#007AFF"),
                        onSelectAction: { _ in },
                        onDismiss: {}
                    )
                    .padding(24)
                },
                size: CGSize(width: 440, height: 460),
                isDark: false,
                to: outURL.appendingPathComponent("02b_slash_menu_light.png")
            )

            if suite == "db_views_qa", let db, let emptyDb {
                // Capture empty Timeline view inside page
                var emptyDbBlock = PageBlock(type: .inlineDatabase, text: emptyDb.title)
                emptyDbBlock.inlineDatabaseId = emptyDb.id
                let emptyPage = appState.blockWorkspaceStore.createPage(title: "New Page", icon: "", blocks: [emptyDbBlock])
                appState.openBlockWorkspace(pageId: emptyPage.id)
                pumpRunLoop(seconds: 0.3)
                captureRetina(view: MainWorkspaceView(appState: appState), size: size, isDark: false,
                              to: outURL.appendingPathComponent("db_01_timeline_empty.png"))

                // Capture populated Board, Timeline, Calendar, Gallery, List
                let v2Controller = DatabaseV2Controller.shared(for: appState.workspaceStore)
                let views: [(String, DatabaseViewTypeV2)] = [
                    ("db_02_board", .board),
                    ("db_03_timeline", .timeline),
                    ("db_04_calendar", .calendar),
                    ("db_05_gallery", .gallery),
                    ("db_06_list", .list)
                ]
                appState.openBlockWorkspace(pageId: page.id)
                for (name, vt) in views {
                    v2Controller.selectViewType(databaseId: db.id, viewType: vt)
                    pumpRunLoop(seconds: 0.25)
                    captureRetina(view: MainWorkspaceView(appState: appState), size: size, isDark: false,
                                  to: outURL.appendingPathComponent("\(name).png"))
                }
            }
        }

        if suite == "all" || suite == "pad_qa" {
            appState.selectSidebarTab(.drawio)
            let padFolder = appState.drawioStore.createPadFolder(name: "系统蓝图", parentId: nil)
            if let diag = appState.drawioStore.createBlankDiagram(title: "微服务流图", folderId: nil), let pf = padFolder {
                appState.drawioStore.moveDiagram(id: diag.id, toPadFolder: pf.id)
            }
            pumpRunLoop(seconds: 0.35)
            captureRetina(view: MainWorkspaceView(appState: appState), size: size, isDark: false,
                          to: outURL.appendingPathComponent("03_pad_light.png"))
        }

        if suite == "all" || suite == "map_qa" {
            appState.selectSidebarTab(.graph)
            let mapStore = appState.topologyMapStore
            let archFolder = mapStore.createFolder(name: "系统架构", parentId: nil)
            _ = mapStore.createMap(title: "微服务拓扑", folderId: archFolder?.id)
            let n1 = mapStore.addNode(title: "API 网关", at: CGPoint(x: 150, y: 240), colorHex: "#007AFF", binding: .unbound)
            let n2 = mapStore.addNode(title: "认证服务", at: CGPoint(x: 440, y: 150), colorHex: "#34C759",
                                      binding: note1.map { .existingNote($0.id) } ?? .unbound)
            let n3 = mapStore.addNode(title: "独立设计草稿", at: CGPoint(x: 440, y: 330), colorHex: "#AF52DE",
                                      binding: .newDecoupledMapNote)
            if let n1, let n2, let n3 {
                let e1 = mapStore.connectNodes(sourceId: n1.id, targetId: n2.id, label: "JWT 校验")
                if let e2 = mapStore.connectNodes(sourceId: n1.id, targetId: n3.id, label: "备忘") {
                    mapStore.updateEdgeStyle(edgeId: e2.id, style: .dashed)
                    mapStore.updateEdgeArrowStyle(edgeId: e2.id, arrowStyle: .bidirectional)
                    mapStore.updateEdgeColor(edgeId: e2.id, colorHex: "#AF52DE")
                }
                mapStore.selectedNodeId = n3.id
                pumpRunLoop(seconds: 0.25)
                captureRetina(view: MainWorkspaceView(appState: appState), size: size, isDark: false,
                              to: outURL.appendingPathComponent("04_map_node_selected.png"))

                mapStore.openBoundNote(forNode: n3.id)
                pumpRunLoop(seconds: 0.25)
                captureRetina(view: MainWorkspaceView(appState: appState), size: size, isDark: false,
                              to: outURL.appendingPathComponent("04b_map_split_note_open.png"))
                mapStore.closeNotePane()
                assert(mapStore.openNoteNodeId == nil)

                if let e1 {
                    mapStore.selectedNodeId = nil
                    mapStore.selectedEdgeId = e1.id
                    pumpRunLoop(seconds: 0.2)
                    captureRetina(view: MainWorkspaceView(appState: appState), size: size, isDark: false,
                                  to: outURL.appendingPathComponent("05_map_edge_selected.png"))
                    captureRetina(view: MainWorkspaceView(appState: appState), size: size, isDark: true,
                                  to: outURL.appendingPathComponent("06_map_dark.png"))
                }
            }
        }

        print("OFFSCREEN_QA_PASSED: \(outURL.path)")
        Foundation.exit(0)
    }

    static func pumpRunLoop(seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    static func captureRetina<V: View>(view: V, size: CGSize, isDark: Bool, to url: URL) {
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = NSRect(origin: .zero, size: size)
        host.appearance = appearance

        let window = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: -10000, y: -10000), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.contentView = host
        window.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        pumpRunLoop(seconds: 0.15)

        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * 2),
            pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )
        if let rep {
            rep.size = size
            NSGraphicsContext.saveGraphicsState()
            if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
                NSGraphicsContext.current = ctx
                host.cacheDisplay(in: host.bounds, to: rep)
            }
            NSGraphicsContext.restoreGraphicsState()
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: url)
            }
        }
        window.orderOut(nil)
    }
}
#endif
