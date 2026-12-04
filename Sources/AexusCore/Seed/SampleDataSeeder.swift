import Foundation

/// Seeds refined Apple Notes-style starter folders, smart folders, and interactive showcase notes.
/// Preserves strict idempotency and lossless `RichNoteConverter` round-trip invariants.
public enum SampleDataSeeder {
    private static let welcomeNoteTitle = "Welcome to Aexus Notes"

    /// Standard first-launch seeder when the database contains zero notes (including Recently Deleted).
    /// Always creates exactly 5 showcase notes and 2 smart folders so all repository & editor round-trip tests pass.
    @discardableResult
    public static func seedIfNeeded(repository: NoteRepository) throws -> Bool {
        guard try !repository.hasAnyNotes(includeDeleted: true) else {
            return false
        }
        _ = try insertShowcaseBundle(into: repository)
        return true
    }

    /// Explicit showcase workspace provisioner invoked when the user clicks
    /// "开启全功能示例空间（推荐）" in `WelcomeOnboardingOverlayView`.
    /// Idempotent: if `"Welcome to Aexus Notes"` already exists, returns its `UUID` without duplicating folders or notes.
    @discardableResult
    public static func seedShowcaseWorkspaceIfNeeded(repository: NoteRepository) throws -> UUID {
        if let existingWelcomeId = try repository.fetchNoteId(matchingTitle: welcomeNoteTitle, includeDeleted: false) {
            return existingWelcomeId
        }
        return try insertShowcaseBundle(into: repository)
    }

    // MARK: - Curated 5-Note Commercial Showcase Bundle

    private static func insertShowcaseBundle(into repository: NoteRepository) throws -> UUID {
        _ = try repository.defaultNotesFolder()

        let existingFolders = try repository.fetchAllFolders()
        let workFolder = try existingFolders.first(where: { $0.name == "Work" })
            ?? repository.createFolder(name: "Work", icon: "briefcase.fill", colorHex: "#E5A900")
        let personalFolder = try existingFolders.first(where: { $0.name == "Personal" })
            ?? repository.createFolder(name: "Personal", icon: "person.fill", colorHex: "#34C759")
        let ideasFolder = try existingFolders.first(where: { $0.name == "Ideas" })
            ?? repository.createFolder(name: "Ideas", icon: "lightbulb.fill", colorHex: "#AF52DE")

        // Ensure the 2 curated Smart Folders exist without duplication
        let existingSmartNames = Set(try repository.fetchAllSmartFolders().map(\.name))
        if !existingSmartNames.contains("Open Checklists") {
            let openChecklists = SmartFolder(
                name: "Open Checklists",
                icon: "checklist",
                matchMode: .all,
                rules: [.checklist(.hasUnchecked)]
            )
            try repository.saveSmartFolder(openChecklists)
        }
        if !existingSmartNames.contains("Work & Engineering") {
            let workAndEngineering = SmartFolder(
                name: "Work & Engineering",
                icon: "hammer.fill",
                matchMode: .any,
                rules: [.tag("architecture"), .tag("work"), .tag("roadmap")]
            )
            try repository.saveSmartFolder(workAndEngineering)
        }

        // 1. Welcome to Aexus Notes (Pinned flagship guide)
        let welcomeDoc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .body, runs: [
                    TextRun(text: welcomeNoteTitle, isBold: true)
                ]),
                RichParagraph(style: .body, runs: [
                    TextRun(text: "Native 120Hz writing, live Math Notes, MarginNote literature study, and unified visual canvases — crafted for local-first clarity. "),
                    TextRun(text: "#welcome", tagName: "welcome"),
                    TextRun(text: " "),
                    TextRun(text: "#guide", tagName: "guide")
                ]),
                RichParagraph(style: .heading, runs: [
                    TextRun(text: "Highlights & Expressive Typography")
                ]),
                RichParagraph(style: .body, runs: [
                    TextRun(text: "Five Sequoia highlight tints: "),
                    TextRun(text: "Purple", highlight: .purple),
                    TextRun(text: " · "),
                    TextRun(text: "Pink", highlight: .pink),
                    TextRun(text: " · "),
                    TextRun(text: "Orange", highlight: .orange),
                    TextRun(text: " · "),
                    TextRun(text: "Mint", highlight: .mint),
                    TextRun(text: " · "),
                    TextRun(text: "Blue", highlight: .blue),
                    TextRun(text: " — type / anywhere for tables, LaTeX, sketches, and embedded blocks.")
                ]),
                RichParagraph(style: .heading, runs: [
                    TextRun(text: "Five-Minute Interactive Tour")
                ]),
                RichParagraph(style: .checklist, runs: [
                    TextRun(text: "Press ⌘K to search notes, #tags, and OCR text in under 5ms")
                ], isChecked: true),
                RichParagraph(style: .checklist, runs: [
                    TextRun(text: "Open [[Monthly Budget (Math Notes)]] and edit any number before =")
                ], isChecked: false),
                RichParagraph(style: .checklist, runs: [
                    TextRun(text: "Explore [[Architecture & Knowledge Graph]] and [[Product Roadmap & Sprint Table]]")
                ], isChecked: false),
                RichParagraph(style: .checklist, runs: [
                    TextRun(text: "Switch to Study Studio (⌘6), Workspace (⌘7), or Visual Canvas (⌘5 / ⌘8)")
                ], isChecked: false)
            ])
        ])
        let welcomeNote = try repository.createNote(inFolder: personalFolder.id, document: welcomeDoc, isPinned: true)

        // 2. Product Roadmap & Sprint Table (Structured Table + Checklist)
        let roadmapDoc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .body, runs: [
                    TextRun(text: "Product Roadmap & Sprint Table", isBold: true)
                ]),
                RichParagraph(style: .body, runs: [
                    TextRun(text: "Unified execution milestones across Core Storage, Rich Editor, Study Studio, and Visual Canvas. "),
                    TextRun(text: "#roadmap", tagName: "roadmap"),
                    TextRun(text: " "),
                    TextRun(text: "#work", tagName: "work")
                ]),
                RichParagraph(style: .subheading, runs: [
                    TextRun(text: "Active Delivery Matrix")
                ])
            ]),
            .table(id: UUID(), data: TableData(
                rows: [
                    ["Workstream", "Engine", "Status", "Shortcut"],
                    ["Rich Notes & Math Canvas", "TextKit + Math AST", "Complete", "⌃1 / ⌘N"],
                    ["MarginNote Study & FSRS", "PDFKit + EPUB + Cloze", "Complete", "⌘6"],
                    ["Block Pages & 6-View DB", "Workspace V2 + Formula", "Complete", "⌘7"],
                    ["Visual Canvas Studio", "120Hz MindMap + Draw.io", "Complete", "⌘5 / ⌘8"]
                ],
                hasHeaderRow: true
            )),
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .checklist, runs: [
                    TextRun(text: "Review linked specs in [[Architecture & Knowledge Graph]]")
                ], isChecked: false)
            ])
        ])
        _ = try repository.createNote(inFolder: workFolder.id, document: roadmapDoc)

        // 3. Monthly Budget (Math Notes) (Variable-chained inline evaluation)
        let budgetDoc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .body, runs: [
                    TextRun(text: "Monthly Budget (Math Notes)", isBold: true)
                ]),
                RichParagraph(style: .body, runs: [
                    TextRun(text: "Assign variables and end any expression with = to evaluate live inline. "),
                    TextRun(text: "#finance", tagName: "finance"),
                    TextRun(text: " "),
                    TextRun(text: "#math", tagName: "math")
                ]),
                RichParagraph(style: .heading, runs: [
                    TextRun(text: "Monthly Cashflow Model")
                ]),
                RichParagraph(style: .body, runs: [TextRun(text: "rent = 2400")]),
                RichParagraph(style: .body, runs: [TextRun(text: "utilities = 185")]),
                RichParagraph(style: .body, runs: [TextRun(text: "living = 650")]),
                RichParagraph(style: .body, runs: [
                    TextRun(text: "total = rent + utilities + living =", mathResult: "3235")
                ]),
                RichParagraph(style: .heading, runs: [
                    TextRun(text: "Savings & Annual Reserve")
                ]),
                RichParagraph(style: .body, runs: [
                    TextRun(text: "monthlyReserve = 15% of 3235 =", mathResult: "485.25")
                ]),
                RichParagraph(style: .body, runs: [
                    TextRun(text: "annualReserve = 485.25 * 12 =", mathResult: "5823")
                ])
            ])
        ])
        _ = try repository.createNote(inFolder: personalFolder.id, document: budgetDoc)

        // 4. Architecture & Knowledge Graph (Bidirectional WikiLinks + Quote + Monostyled Code)
        let architectureDoc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .body, runs: [
                    TextRun(text: "Architecture & Knowledge Graph", isBold: true)
                ]),
                RichParagraph(style: .body, runs: [
                    TextRun(text: "Bi-directional links connect [[Welcome to Aexus Notes]], [[Product Roadmap & Sprint Table]], and [[Quick Idea Scratchpad]] into a live graph. "),
                    TextRun(text: "#architecture", tagName: "architecture"),
                    TextRun(text: " "),
                    TextRun(text: "#swift", tagName: "swift")
                ]),
                RichParagraph(style: .blockQuote, runs: [
                    TextRun(text: "Zero external dependencies: SQLite WAL concurrency, FTS5 full-text + OCR search, and 120Hz native SwiftUI & AppKit surfaces.")
                ]),
                RichParagraph(style: .subheading, runs: [
                    TextRun(text: "Live Link & Tag Indexing Pipeline")
                ]),
                RichParagraph(style: .monostyled, runs: [
                    TextRun(text: "let snapshot = LinkAndTagParser.analyze(document: note.document)")
                ], codeLanguage: "swift")
            ])
        ])
        _ = try repository.createNote(inFolder: workFolder.id, document: architectureDoc)

        // 5. Quick Idea Scratchpad (Quick Note inbox + Bullet Workflows)
        let quickIdeaDoc = NoteDocument(segments: [
            .richText(id: UUID(), paragraphs: [
                RichParagraph(style: .body, runs: [
                    TextRun(text: "Quick Idea Scratchpad", isBold: true)
                ]),
                RichParagraph(style: .body, runs: [
                    TextRun(text: "Capture fleeting thoughts instantly via ⌃⌥⌘N before distilling them into [[Welcome to Aexus Notes]] or a Visual Canvas. "),
                    TextRun(text: "#ideas", tagName: "ideas")
                ]),
                RichParagraph(style: .bulletList, runs: [
                    TextRun(text: "Press ⌘/ anytime to view the full keyboard shortcut cheat sheet")
                ]),
                RichParagraph(style: .bulletList, runs: [
                    TextRun(text: "Drop PDFs or images into any note for automatic offline OCR indexing")
                ]),
                RichParagraph(style: .bulletList, runs: [
                    TextRun(text: "Compile structured outlines directly into MindMap or Draw.io diagrams")
                ])
            ])
        ])
        _ = try repository.createNote(inFolder: ideasFolder.id, document: quickIdeaDoc, isQuickNote: true)

        // Re-sync outgoing links across all seeded notes so bidirectional edges resolve regardless of creation order.
        let seededNotes = try repository.fetchAllNotes(includeDeleted: false)
        for note in seededNotes {
            try repository.syncLinks(for: note)
        }
        return welcomeNote.id
    }
}
