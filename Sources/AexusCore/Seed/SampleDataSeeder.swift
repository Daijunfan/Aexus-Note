import Foundation

/// Seeds welcoming Apple Notes-style sample folders, smart folders, and starter notes on first launch.
public enum SampleDataSeeder {
    @discardableResult
    public static func seedIfNeeded(repository: NoteRepository) throws -> Bool {
        let existingNotes = try repository.fetchAllNotes(includeDeleted: true)
        guard existingNotes.isEmpty else {
            return false
        }

        _ = try repository.defaultNotesFolder()
        let workFolder = try repository.createFolder(name: "Work", icon: "briefcase.fill", colorHex: "#E5A900")
        let personalFolder = try repository.createFolder(name: "Personal", icon: "person.fill", colorHex: "#34C759")
        let ideasFolder = try repository.createFolder(name: "Ideas", icon: "lightbulb.fill", colorHex: "#AF52DE")

        // 2 Smart Folders
        let openChecklists = SmartFolder(
            name: "Open Checklists",
            icon: "checklist",
            matchMode: .all,
            rules: [.checklist(.hasUnchecked)]
        )
        let workAndEngineering = SmartFolder(
            name: "Work & Engineering",
            icon: "hammer.fill",
            matchMode: .any,
            rules: [.tag("architecture"), .tag("work"), .tag("roadmap")]
        )
        try repository.saveSmartFolder(openChecklists)
        try repository.saveSmartFolder(workAndEngineering)

        // 1. Welcome to Aexus Notes
        let welcomeDoc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "Welcome to Aexus Notes")]),
                RichParagraph(style: .body, runs: [
                    TextRun(text: "Aexus Notes brings native macOS speed, rich formatting, Math Notes, and a linked knowledge graph together. "),
                    TextRun(text: "#welcome", tagName: "welcome"),
                    TextRun(text: " "),
                    TextRun(text: "#guide", tagName: "guide")
                ]),
                RichParagraph(style: .heading, runs: [TextRun(text: "Highlights & Formatting")]),
                RichParagraph(style: .body, runs: [
                    TextRun(text: "Five Sequoia highlight tints: "),
                    TextRun(text: "Purple", highlight: .purple),
                    TextRun(text: ", "),
                    TextRun(text: "Pink", highlight: .pink),
                    TextRun(text: ", "),
                    TextRun(text: "Orange", highlight: .orange),
                    TextRun(text: ", "),
                    TextRun(text: "Mint", highlight: .mint),
                    TextRun(text: ", and "),
                    TextRun(text: "Blue", highlight: .blue),
                    TextRun(text: ".")
                ]),
                RichParagraph(style: .heading, runs: [TextRun(text: "Getting Started Checklist")]),
                RichParagraph(style: .checklist, runs: [TextRun(text: "Explore collapsible headings and checklists")], isChecked: true),
                RichParagraph(style: .checklist, runs: [TextRun(text: "Try live inline calculations in Math Notes")], isChecked: false),
                RichParagraph(style: .checklist, runs: [TextRun(text: "Open [[Architecture & Knowledge Graph]] to see backlinks")], isChecked: false)
            ])
        ])
        _ = try repository.createNote(inFolder: personalFolder.id, document: welcomeDoc, isPinned: true)

        // 2. Product Roadmap & Sprint Table
        let roadmapDoc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "Product Roadmap & Sprint Table")]),
                RichParagraph(style: .body, runs: [
                    TextRun(text: "Q4 delivery milestones across Core, Rich Editor, and Knowledge Graph. #roadmap #work")
                ])
            ]),
            .table(id: UUID(), data: TableData(
                rows: [
                    ["Milestone", "Owner", "Status", "Target"],
                    ["SQLite + FTS5 Core", "Core Eng", "Complete", "Wave 1"],
                    ["Rich Text & Math Canvas", "Editor Eng", "In Progress", "Wave 2"],
                    ["Backlinks & Graph View", "Graph Eng", "In Progress", "Wave 2"],
                    ["3-Pane macOS Shell", "UI Eng", "Planned", "Wave 2"]
                ],
                hasHeaderRow: true
            ))
        ])
        _ = try repository.createNote(inFolder: workFolder.id, document: roadmapDoc)

        // 3. Monthly Budget (Math Notes)
        let budgetDoc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "Monthly Budget (Math Notes)")]),
                RichParagraph(style: .body, runs: [TextRun(text: "Type an expression ending with = to evaluate inline. #finance")]),
                RichParagraph(style: .heading, runs: [TextRun(text: "Recurring Expenses")]),
                RichParagraph(style: .body, runs: [TextRun(text: "rent = 2400")]),
                RichParagraph(style: .body, runs: [TextRun(text: "utilities = 185")]),
                RichParagraph(style: .body, runs: [TextRun(text: "total = rent + utilities + 650 =", mathResult: "3235")]),
                RichParagraph(style: .body, runs: [TextRun(text: "15% of 3235 =", mathResult: "485.25")])
            ])
        ])
        _ = try repository.createNote(inFolder: personalFolder.id, document: budgetDoc)

        // 4. Architecture & Knowledge Graph
        let architectureDoc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "Architecture & Knowledge Graph")]),
                RichParagraph(style: .body, runs: [
                    TextRun(text: "Bi-directional links connect [[Welcome to Aexus Notes]] and [[Product Roadmap & Sprint Table]]. #architecture #swift")
                ]),
                RichParagraph(style: .blockQuote, runs: [
                    TextRun(text: "Local-first storage with SQLite WAL, FTS5 full-text search, and AES-GCM encrypted locked notes.")
                ]),
                RichParagraph(style: .monostyled, runs: [
                    TextRun(text: "let metrics = LinkAndTagParser.analyze(document: note.document)")
                ], codeLanguage: "swift")
            ])
        ])
        _ = try repository.createNote(inFolder: workFolder.id, document: architectureDoc)

        // 5. Quick Idea Scratchpad
        let quickIdeaDoc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .title, runs: [TextRun(text: "Quick Idea Scratchpad")]),
                RichParagraph(style: .body, runs: [TextRun(text: "Capture fleeting thoughts with Quick Note before organizing them. #ideas")]),
                RichParagraph(style: .bulletList, runs: [TextRun(text: "Global keyboard shortcut for instant capture")]),
                RichParagraph(style: .bulletList, runs: [TextRun(text: "Drag-and-drop PDF & image OCR indexing")])
            ])
        ])
        _ = try repository.createNote(inFolder: ideasFolder.id, document: quickIdeaDoc, isQuickNote: true)

        // Re-sync outgoing links across all seeded notes so bidirectional edges resolve regardless of creation order.
        let seededNotes = try repository.fetchAllNotes(includeDeleted: false)
        for note in seededNotes {
            try repository.syncLinks(for: note)
        }
        return true
    }
}
