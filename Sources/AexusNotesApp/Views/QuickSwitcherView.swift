import SwiftUI
import AppKit
import AexusCore
import AexusWorkspace
import AexusStudy
import AexusGraph

// MARK: - Quick Switcher Overlay (`⌘O`)

/// Instant, Raycast/Obsidian-grade Light Paper command & note switcher (`⌘O`).
/// Fuzzy-searches notes, folders, task categories, in-page tasks, Kanban boards/databases, and core workspace commands
/// with zero-latency `↑`/`↓`/`↵`/`Esc` keyboard navigation.
public struct QuickSwitcherOverlay: View {
    public let appState: AppState
    @ObservedObject private var sidebarStore: SidebarStore
    @ObservedObject private var workspaceStore: WorkspaceStore
    public let onDismiss: () -> Void

    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @FocusState private var isQueryFocused: Bool

    public init(appState: AppState, onDismiss: @escaping () -> Void) {
        self.appState = appState
        self._sidebarStore = ObservedObject(wrappedValue: appState.sidebarStore)
        self._workspaceStore = ObservedObject(wrappedValue: appState.workspaceStore)
        self.onDismiss = onDismiss
    }

    private enum EntryKind: Equatable {
        case note(UUID, folderColorHex: String?, isPinned: Bool, isLocked: Bool)
        case folder(UUID, icon: String, colorHex: String?)
        case taskCategory(TaskCategory)
        case inPageTask(IndexedNoteTask)
        case studyDocument(UUID, format: String)
        case blockPage(UUID, icon: String)
        case mindMap(UUID, icon: String)
        case database(UUID, icon: String, colorHex: String)
        case drawioDiagram(UUID, icon: String, colorHex: String)
        case drawioNode(diagramId: UUID, pageId: String, cellId: String, noteId: UUID, colorHex: String)
        case command(QuickCommandAction)
    }

    private enum QuickCommandAction: String, Equatable {
        case newNote
        case newFolder
        case openStudyStudio
        case openBlockWorkspace
        case openMindMapStudio
        case openDrawioStudio
        case openFlowDiagram
        case openGallery
        case openAttachments
        case toggleFocusMode
        case toggleInspector
        case zoomIn
        case zoomOut
        case resetZoom
    }

    private struct SwitcherItem: Identifiable, Equatable {
        let id: String
        let title: String
        let subtitle: String
        let badge: String?
        let kind: EntryKind
        let score: Int
        let sortDate: Date
    }

    private var rankedItems: [SwitcherItem] {
        let snapshot = sidebarStore.snapshot
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var results: [SwitcherItem] = []

        // 1. Notes (all active notes, prioritizing pinned & recently edited)
        let allNotes = snapshot.directNotesByFolder.values.flatMap { $0 }
        for note in allNotes where !note.isDeleted {
            let displayTitle = note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Untitled Note"
                : note.title
            let subtitle = note.folderName
            if let score = QuickSwitcherMatcher.score(
                query: trimmed,
                title: displayTitle,
                subtitle: note.isLocked ? subtitle : "\(subtitle) \(note.snippet)",
                tags: note.isLocked ? [] : note.tags,
                keywords: note.isQuickNote ? ["quick"] : [],
                isPinned: note.isPinned
            ) {
                let recencyBoost = trimmed.isEmpty ? 200 : 120
                results.append(
                    SwitcherItem(
                        id: "note-\(note.id.uuidString)",
                        title: displayTitle,
                        subtitle: subtitle,
                        badge: note.formattedCompactDate,
                        kind: .note(
                            note.id,
                            folderColorHex: note.folderColorHex,
                            isPinned: note.isPinned,
                            isLocked: note.isLocked
                        ),
                        score: score + recencyBoost,
                        sortDate: note.updatedAt
                    )
                )
            }
        }

        // 2. Databases & Kanban Boards
        for db in workspaceStore.databases {
            if let score = QuickSwitcherMatcher.score(
                query: trimmed,
                title: db.title,
                subtitle: "Tasks & Databases · \(db.defaultViewType.displayName)",
                keywords: ["database", "board", "kanban", "trello", "notion", "tasks", db.defaultViewType.displayName.lowercased()]
            ) {
                results.append(
                    SwitcherItem(
                        id: "db-\(db.id.uuidString)",
                        title: db.title,
                        subtitle: "Database · \(db.defaultViewType.displayName)",
                        badge: db.defaultViewType.displayName,
                        kind: .database(db.id, icon: db.icon, colorHex: db.colorHex),
                        score: score + (trimmed.isEmpty ? 30 : 80),
                        sortDate: db.updatedAt
                    )
                )
            }
        }

        // 2.1 Study Studio Documents
        for doc in appState.studyStore.documents {
            if let score = QuickSwitcherMatcher.score(
                query: trimmed,
                title: doc.title,
                subtitle: "Study Studio · \(doc.format.rawValue.uppercased()) · \(doc.pageCount)p",
                keywords: ["study", "marginnote", "pdf", "epub", "精读", "文献", doc.format.rawValue]
            ) {
                results.append(
                    SwitcherItem(
                        id: "study-doc-\(doc.id.uuidString)",
                        title: doc.title,
                        subtitle: "Study Studio · P.\(doc.currentPage + 1)/\(max(1, doc.pageCount))",
                        badge: doc.format.rawValue.uppercased(),
                        kind: .studyDocument(doc.id, format: doc.format.rawValue),
                        score: score + (trimmed.isEmpty ? 32 : 88),
                        sortDate: doc.updatedAt
                    )
                )
            }
        }

        // 2.2 Notion Block Pages
        for page in appState.blockWorkspaceStore.pages where !page.isDeleted && !page.isTemplate {
            if let score = QuickSwitcherMatcher.score(
                query: trimmed,
                title: page.displayTitle,
                subtitle: "Block Page",
                keywords: ["page", "block", "notion", "workspace", "块页面"],
                isPinned: page.isFavorite
            ) {
                results.append(
                    SwitcherItem(
                        id: "block-page-\(page.id.uuidString)",
                        title: page.displayTitle,
                        subtitle: "Pages & Databases · \(page.blocks.count) blocks",
                        badge: "Page",
                        kind: .blockPage(page.id, icon: page.icon),
                        score: score + (trimmed.isEmpty ? 34 : 90),
                        sortDate: page.updatedAt
                    )
                )
            }
        }

        // 2.3 XMind Standalone Mind Maps
        for mm in appState.mindMapStore.documents {
            if let score = QuickSwitcherMatcher.score(
                query: trimmed,
                title: mm.title,
                subtitle: "Mind Maps · \(mm.nodeCount) topics",
                keywords: ["mindmap", "xmind", "map", "脑图", "思维导图", mm.structureRaw],
                isPinned: mm.isFavorite
            ) {
                results.append(
                    SwitcherItem(
                        id: "mindmap-\(mm.id.uuidString)",
                        title: mm.title,
                        subtitle: "Mind Map · \(mm.nodeCount) topics",
                        badge: "MindMap",
                        kind: .mindMap(mm.id, icon: mm.icon),
                        score: score + (trimmed.isEmpty ? 34 : 92),
                        sortDate: mm.updatedAt
                    )
                )
            }
        }

        // 2.5 Draw.io Diagrams & Bound Canvas Nodes
        let diagramsById = Dictionary(uniqueKeysWithValues: appState.drawioStore.diagrams.map { ($0.id, $0) })
        for diagram in appState.drawioStore.diagrams {
            if let score = QuickSwitcherMatcher.score(
                query: trimmed,
                title: diagram.title,
                subtitle: "Draw.io Studio · \(diagram.nodeCount) nodes",
                keywords: ["drawio", "draw.io", "diagram", "flowchart", "architecture", "流程图", "架构图"]
            ) {
                results.append(
                    SwitcherItem(
                        id: "drawio-\(diagram.id.uuidString)",
                        title: diagram.title,
                        subtitle: "Draw.io · \(diagram.nodeCount) nodes · \(diagram.pageCount)p",
                        badge: "Draw.io",
                        kind: .drawioDiagram(diagram.id, icon: diagram.icon, colorHex: diagram.accentHex),
                        score: score + (trimmed.isEmpty ? 35 : 95),
                        sortDate: diagram.updatedAt
                    )
                )
            }
        }

        if !trimmed.isEmpty {
            for binding in appState.drawioStore.allBindings {
                guard let diagram = diagramsById[binding.diagramId] else { continue }
                let linkedNote = appState.note(for: binding.noteId)
                if linkedNote?.isDeleted == true { continue }
                let isRedacted = linkedNote.map { $0.isLocked && !appState.isNoteUnlocked($0.id) } ?? false
                let nodeTitle: String
                if let linkedNote, !linkedNote.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    nodeTitle = linkedNote.title
                } else if isRedacted {
                    nodeTitle = "Locked Note"
                } else {
                    nodeTitle = binding.cellLabel.isEmpty ? "Diagram Node" : binding.cellLabel
                }
                if let score = QuickSwitcherMatcher.score(
                    query: trimmed,
                    title: nodeTitle,
                    subtitle: "\(diagram.title) · \(binding.pageName)",
                    keywords: ["node", "drawio", "diagram", "节点"]
                ) {
                    results.append(
                        SwitcherItem(
                            id: "drawio-node-\(binding.id)",
                            title: nodeTitle,
                            subtitle: "Draw.io Node · \(diagram.title) (\(binding.pageName))",
                            badge: "Locate",
                            kind: .drawioNode(
                                diagramId: binding.diagramId,
                                pageId: binding.pageId,
                                cellId: binding.cellId,
                                noteId: binding.noteId,
                                colorHex: diagram.accentHex
                            ),
                            score: score + 75,
                            sortDate: binding.updatedAt
                        )
                    )
                }
            }
        }

        // 3. Task Categories & In-Page Tasks
        if !trimmed.isEmpty {
            let categoriesById = Dictionary(uniqueKeysWithValues: snapshot.taskCategories.map { ($0.id, $0) })
            for category in snapshot.taskCategories {
                if let score = QuickSwitcherMatcher.score(
                    query: trimmed,
                    title: category.name,
                    subtitle: "Task Category",
                    keywords: ["category", "tasks", "todo", "checklist"]
                ) {
                    let count = snapshot.incompleteTaskCountByCategoryId[category.id, default: 0]
                    results.append(
                        SwitcherItem(
                            id: "cat-\(category.id.uuidString)",
                            title: category.name,
                            subtitle: "Task Category",
                            badge: count > 0 ? "\(count)" : nil,
                            kind: .taskCategory(category),
                            score: score + 70,
                            sortDate: category.updatedAt
                        )
                    )
                }
            }

            for task in appState.indexedTasks {
                let categoryName = task.categoryId.flatMap { categoriesById[$0]?.name }
                let subtitle = [task.noteTitle.isEmpty ? "New Note" : task.noteTitle, categoryName]
                    .compactMap { $0 }
                    .joined(separator: " · ")
                if let score = QuickSwitcherMatcher.score(
                    query: trimmed,
                    title: task.title,
                    subtitle: subtitle,
                    keywords: ["task", "todo", "checklist"]
                ) {
                    results.append(
                        SwitcherItem(
                            id: "task-\(task.id)",
                            title: task.title.isEmpty ? "Untitled Task" : task.title,
                            subtitle: subtitle,
                            badge: task.isChecked ? "Done" : (task.priority.badgeSymbol ?? "Task"),
                            kind: .inPageTask(task),
                            score: score + (task.isChecked ? 40 : 85),
                            sortDate: task.dueDate ?? .distantPast
                        )
                    )
                }
            }
        }

        // 4. Folders
        if !trimmed.isEmpty {
            for folder in snapshot.folders {
                let count = snapshot.folderRowsById[folder.id]?.noteCount ?? 0
                if let score = QuickSwitcherMatcher.score(
                    query: trimmed,
                    title: folder.name,
                    subtitle: "Folder",
                    keywords: ["folder", "directory"]
                ) {
                    results.append(
                        SwitcherItem(
                            id: "folder-\(folder.id.uuidString)",
                            title: folder.name,
                            subtitle: "Folder · \(count) \(count == 1 ? "note" : "notes")",
                            badge: "Folder",
                            kind: .folder(folder.id, icon: folder.icon, colorHex: folder.colorHex),
                            score: score + 50,
                            sortDate: folder.createdAt
                        )
                    )
                }
            }
        }

        // 5. Workspace Commands
        let commandDefs: [(QuickCommandAction, String, String, String?, [String])] = [
            (.newNote, "New Note", "Create a new note in the active folder", "⌘N", ["create", "new", "note", "write"]),
            (.openStudyStudio, "Study Studio (MarginNote)", "PDF/EPUB/MD reader, excerpt outline, ink & FSRS flashcards", "⌘6", ["study", "marginnote", "pdf", "epub", "flashcard", "fsrs", "excerpt", "精读", "文献", "闪卡"]),
            (.openBlockWorkspace, "Pages & Databases (Notion)", "Multi-column block pages, subpages & multi-view databases", "⌘7", ["notion", "workspace", "block", "pages", "database", "timeline", "formula", "块页面", "多视图", "数据库"]),
            (.openMindMapStudio, "Mind Maps (XMind)", "Standalone mind maps, 7 structures, Outliner, Gantt & Pitch", "⌘8", ["xmind", "mindmap", "mind", "map", "outliner", "gantt", "pitch", "思维导图", "脑图"]),
            (.openDrawioStudio, "Draw.io Studio", "Open full offline Draw.io with 1:1 Note binding", "⌘5", ["drawio", "draw.io", "diagram", "flowchart", "architecture", "流程图", "架构图"]),
            (.openFlowDiagram, "Notes Flow Diagram", "Open Draw.io-style LR / TB note flow canvas", "⌘4", ["graph", "diagram", "flow", "map", "visualize"]),
            (.newFolder, "New Folder", "Create a new folder in Explorer", "⇧⌘N", ["folder", "create", "new"]),
            (.openGallery, "Notes Gallery View", "Browse notes as visual cards", "⌘2", ["gallery", "cards", "grid"]),
            (.openAttachments, "Attachments Browser", "Inspect images, PDFs, audio, and files", "⌘3", ["attachments", "files", "media", "pdf", "images"]),
            (.toggleFocusMode, appState.isFocusMode ? "Exit Focus Mode" : "Enter Focus Mode", "Distraction-free writing canvas", "⌥⌘D", ["focus", "zen", "distraction"]),
            (.toggleInspector, appState.isInspectorVisible ? "Hide Inspector" : "Show Inspector", "Outline, stats, tags, backlinks & versions", "⌥⌘I", ["inspector", "outline", "toc", "backlinks", "versions"]),
            (.zoomIn, "Zoom In", "Increase display or diagram scale", "⌘+", ["zoom", "bigger", "scale", "font"]),
            (.zoomOut, "Zoom Out", "Decrease display or diagram scale", "⌘-", ["zoom", "smaller", "scale", "font"]),
            (.resetZoom, "Actual Size (100%)", "Reset display zoom to default", "⌘0", ["zoom", "reset", "100", "actual"])
        ]

        for (action, title, subtitle, shortcut, keywords) in commandDefs {
            if trimmed.isEmpty && (action != .newNote && action != .openFlowDiagram) {
                continue
            }
            if let score = QuickSwitcherMatcher.score(
                query: trimmed,
                title: title,
                subtitle: subtitle,
                keywords: keywords
            ) {
                results.append(
                    SwitcherItem(
                        id: "cmd-\(action.rawValue)",
                        title: title,
                        subtitle: subtitle,
                        badge: shortcut,
                        kind: .command(action),
                        score: score + (trimmed.isEmpty ? 15 : 40),
                        sortDate: .distantPast
                    )
                )
            }
        }

        results.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.sortDate != rhs.sortDate { return lhs.sortDate > rhs.sortDate }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }

        return Array(results.prefix(16))
    }

    public var body: some View {
        let items = rankedItems
        let accentColor = sidebarStore.accentColor
        let accessibleAccent = sidebarStore.accessibleAccentColor

        ZStack(alignment: .top) {
            // Subtle click-outside scrim
            Color.black.opacity(0.18)
                .ignoresSafeArea()
                .onTapGesture {
                    onDismiss()
                }

            VStack(spacing: 0) {
                // Search Input Bar
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(accentColor)

                    TextField("Jump to note, folder, board, or command…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15.5, weight: .regular))
                        .foregroundStyle(AppleNotesTheme.primaryText)
                        .focused($isQueryFocused)
                        .onSubmit {
                            activateSelectedItem(from: items)
                        }

                    if !query.isEmpty {
                        Button {
                            query = ""
                            selectedIndex = 0
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(AppleNotesTheme.tertiaryText)
                        }
                        .buttonStyle(.plain)
                    }

                    Text("⌘O")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(AppleNotesTheme.secondarySurface)
                        )
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)

                HairlineDivider(axis: .horizontal)

                // Ranked Results Stream
                if items.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(AppleNotesTheme.tertiaryText)
                        Text("No matches for \"\(query)\"")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(AppleNotesTheme.secondaryText)
                        Button {
                            let title = query.trimmingCharacters(in: .whitespacesAndNewlines)
                            onDismiss()
                            _ = appState.createNewNote(initialTitle: title.isEmpty ? nil : title)
                        } label: {
                            Label("Create note \"\(query.trimmingCharacters(in: .whitespacesAndNewlines))\"", systemImage: "square.and.pencil")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(accentColor)
                        .controlSize(.small)
                        .padding(.top, 2)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 34)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                    switcherRow(
                                        item: item,
                                        isSelected: index == clampedIndex(for: items),
                                        accentColor: accentColor,
                                        accessibleAccent: accessibleAccent
                                    )
                                    .id(item.id)
                                    .onTapGesture {
                                        activate(item)
                                    }
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 8)
                        }
                        .frame(maxHeight: 360)
                        .onChange(of: selectedIndex) { _, newIdx in
                            let safe = clampedIndex(for: items, index: newIdx)
                            if safe < items.count {
                                proxy.scrollTo(items[safe].id, anchor: .center)
                            }
                        }
                    }
                }

                HairlineDivider(axis: .horizontal)

                // Calm Keyboard Ergonomics Footer
                HStack(spacing: 14) {
                    keyHint(keys: "↑↓", label: "Navigate")
                    keyHint(keys: "↵", label: "Open")
                    keyHint(keys: "Esc", label: "Close")
                    Spacer()
                    Text("\(items.count) \(items.count == 1 ? "result" : "results")")
                        .font(.system(size: 11))
                        .foregroundStyle(AppleNotesTheme.tertiaryText)
                        .monospacedDigit()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(AppleNotesTheme.sidebarBackground.opacity(0.65))
            }
            .frame(width: 560)
            .background(AppleNotesTheme.editorBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(AppleNotesTheme.hairlineDivider, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.22), radius: 28, x: 0, y: 14)
            .padding(.top, 64)
            .onKeyPress(.downArrow) {
                if !items.isEmpty {
                    selectedIndex = (clampedIndex(for: items) + 1) % items.count
                }
                return .handled
            }
            .onKeyPress(.upArrow) {
                if !items.isEmpty {
                    let current = clampedIndex(for: items)
                    selectedIndex = (current - 1 + items.count) % items.count
                }
                return .handled
            }
            .onKeyPress(.escape) {
                onDismiss()
                return .handled
            }
            .onExitCommand {
                onDismiss()
            }
        }
        .onAppear {
            appState.drawioStore.bootstrapIfNeeded()
            selectedIndex = 0
            DispatchQueue.main.async {
                isQueryFocused = true
            }
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
    }

    private func clampedIndex(for items: [SwitcherItem], index: Int? = nil) -> Int {
        guard !items.isEmpty else { return 0 }
        return min(max(0, index ?? selectedIndex), items.count - 1)
    }

    private func switcherRow(
        item: SwitcherItem,
        isSelected: Bool,
        accentColor: Color,
        accessibleAccent: Color
    ) -> some View {
        HStack(spacing: 10) {
            rowIcon(for: item.kind, isSelected: isSelected, accentColor: accentColor)
                .frame(width: 26, height: 26)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(item.title)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(AppleNotesTheme.primaryText)
                    .lineLimit(1)

                Text(item.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(AppleNotesTheme.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let badge = item.badge, !badge.isEmpty {
                Text(badge)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(isSelected ? accessibleAccent : AppleNotesTheme.tertiaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(isSelected ? accentColor.opacity(0.14) : AppleNotesTheme.secondarySurface)
                    )
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7.5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? AppleNotesTheme.sidebarSelectedFill(accent: accentColor) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isSelected ? AppleNotesTheme.sidebarSelectedBorder(accent: accentColor) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func rowIcon(for kind: EntryKind, isSelected: Bool, accentColor: Color) -> some View {
        switch kind {
        case .note(_, let folderColorHex, let isPinned, let isLocked):
            let tint = isLocked
                ? accentColor
                : (Color.fromHex(folderColorHex) ?? accentColor)
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(tint.opacity(isSelected ? 0.18 : 0.11))
                Image(systemName: isLocked ? "lock.fill" : (isPinned ? "pin.fill" : "doc.text"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
            }

        case .folder(_, let icon, let colorHex):
            let tint = Color.fromHex(colorHex) ?? accentColor
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(tint.opacity(0.14))
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
            }

        case .taskCategory(let category):
            let tint = Color.fromHex(category.colorHex) ?? accentColor
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(tint.opacity(0.14))
                Image(systemName: category.icon.isEmpty ? "folder.badge.gearshape" : category.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
            }

        case .inPageTask(let task):
            let tint = task.priority != .none ? Color(hex: task.priority.colorHex) : accentColor
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(tint.opacity(0.14))
                Image(systemName: task.isChecked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
            }

        case .drawioNode(_, _, _, _, let colorHex):
            let tint = Color.fromHex(colorHex) ?? accentColor
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(tint.opacity(0.14))
                Image(systemName: "scope")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
            }

        case .studyDocument:
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(accentColor.opacity(0.14))
                Image(systemName: "book.pages")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accentColor)
            }

        case .blockPage(_, let icon):
            let resolvedIcon = icon.count <= 2 ? "doc.richtext" : icon
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(Color.blue.opacity(0.14))
                Image(systemName: resolvedIcon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.blue)
            }

        case .mindMap(_, let icon):
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(Color.purple.opacity(0.14))
                Image(systemName: icon.isEmpty ? "arrow.triangle.branch" : icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.purple)
            }

        case .database(_, let icon, let colorHex),
             .drawioDiagram(_, let icon, let colorHex):
            let tint = Color.fromHex(colorHex) ?? accentColor
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(tint.opacity(0.14))
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
            }

        case .command(let action):
            let icon: String = {
                switch action {
                case .newNote: return "square.and.pencil"
                case .newFolder: return "folder.badge.plus"
                case .openStudyStudio: return "book.pages"
                case .openBlockWorkspace: return "square.grid.2x2"
                case .openMindMapStudio: return "arrow.triangle.branch"
                case .openDrawioStudio: return "flowchart"
                case .openFlowDiagram: return "rectangle.3.group"
                case .openGallery: return "square.grid.2x2"
                case .openAttachments: return "paperclip"
                case .toggleFocusMode: return "arrow.up.left.and.arrow.down.right"
                case .toggleInspector: return "sidebar.trailing"
                case .zoomIn: return "plus.magnifyingglass"
                case .zoomOut: return "minus.magnifyingglass"
                case .resetZoom: return "magnifyingglass"
                }
            }()
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(AppleNotesTheme.secondarySurface)
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSelected ? accentColor : AppleNotesTheme.secondaryText)
            }
        }
    }

    private func keyHint(keys: String, label: String) -> some View {
        HStack(spacing: 4) {
            Text(keys)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(AppleNotesTheme.secondaryText)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(AppleNotesTheme.secondarySurface)
                )
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(AppleNotesTheme.tertiaryText)
        }
    }

    private func activateSelectedItem(from items: [SwitcherItem]) {
        guard !items.isEmpty else { return }
        let idx = clampedIndex(for: items)
        activate(items[idx])
    }

    private func activate(_ item: SwitcherItem) {
        onDismiss()
        switch item.kind {
        case .note(let noteId, _, _, _):
            appState.navigateToNote(id: noteId)
            Task { @MainActor in
                appState.editorCommandController.send(.focusEditor)
            }

        case .folder(let folderId, _, _):
            appState.isFocusMode = false
            sidebarStore.centerMode = .noteEditor
            sidebarStore.activeSidebarTab = .explorer
            sidebarStore.isSidebarPanelExpanded = true
            sidebarStore.explorerScope = .tree
            sidebarStore.selectedDestination = .folder(folderId)
            if sidebarStore.viewMode == .attachments || sidebarStore.viewMode == .graph {
                sidebarStore.viewMode = .list
            }

        case .taskCategory(let category):
            appState.selectTaskCategory(category.id)

        case .inPageTask(let task):
            appState.openTaskInNote(task)

        case .studyDocument(let docId, _):
            appState.openStudyStudio(documentId: docId)

        case .blockPage(let pageId, _):
            appState.openBlockWorkspace(pageId: pageId)

        case .mindMap(let mapId, _):
            appState.openMindMapStudio(documentId: mapId)

        case .database(let dbId, _, _):
            appState.openBlockWorkspace(databaseId: dbId)

        case .drawioDiagram(let diagId, _, _):
            appState.openDrawioStudio(diagramId: diagId)

        case .drawioNode(let diagId, let pageId, let cellId, let noteId, _):
            appState.openDrawioStudio(
                diagramId: diagId,
                pageId: pageId,
                cellId: cellId,
                spotlightNoteId: noteId
            )

        case .command(let action):
            switch action {
            case .newNote:
                _ = appState.createNewNote()
            case .newFolder:
                _ = appState.createFolder(name: "New Folder")
            case .openStudyStudio:
                appState.openStudyStudio()
            case .openBlockWorkspace:
                appState.openBlockWorkspace()
            case .openMindMapStudio:
                appState.openMindMapStudio()
            case .openDrawioStudio:
                appState.openDrawioStudio()
            case .openFlowDiagram:
                appState.isFocusMode = false
                sidebarStore.centerMode = .noteEditor
                sidebarStore.viewMode = .graph
            case .openGallery:
                appState.isFocusMode = false
                sidebarStore.centerMode = .noteEditor
                sidebarStore.viewMode = .gallery
            case .openAttachments:
                appState.isFocusMode = false
                sidebarStore.centerMode = .noteEditor
                sidebarStore.viewMode = .attachments
            case .toggleFocusMode:
                appState.toggleFocusMode()
            case .toggleInspector:
                appState.toggleInspector()
            case .zoomIn:
                appState.zoomIn()
            case .zoomOut:
                appState.zoomOut()
            case .resetZoom:
                appState.resetZoom()
            }
        }
    }
}
