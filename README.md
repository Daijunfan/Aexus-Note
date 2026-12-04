# Aexus-Note

**Aexus-Note** is a native macOS note-taking, task management, and personal knowledge workspace built with Swift, SwiftUI, AppKit (TextKit 1), and SQLite FTS5. Designed around the speed, warmth, and Light Paper polish of Apple Notes on macOS, it combines full Apple Notes parity with bidirectional wiki-linking, an interactive knowledge graph, live Math Notes evaluation, slash commands, version history diffs, **Apple Reminders smart lists**, **Trello-style Kanban boards**, **Notion-style multi-view databases**, and local-first storage with **zero external dependencies**.

---

## Requirements

- **OS**: macOS 14.0 (Sonoma) or later (native Apple Silicon `arm64` build)
- **Toolchain**: Xcode / Swift 6 toolchain (Swift Package Manager, `swift-tools-version: 6.0`, Swift 5 language mode)
- **System Frameworks**: SwiftUI, AppKit, SQLite3 (`libsqlite3`), CryptoKit, CommonCrypto, LocalAuthentication, Vision, PDFKit, QuickLookUI, AVFoundation, Speech (all built into macOS)

---

## Quick Start: Build, Test, Package & Run

### 1. Run the Unit Test Suite
```bash
swift test
```
Runs 138 unit tests across `AexusCoreTests` (55), `AexusEditorTests` (52), `AexusGraphTests` (21), and `AexusWorkspaceTests` (10).

### 2. Build & Package `Aexus-Note.app`
```bash
./scripts/build-app.sh
```
This script:
1. Generates `Resources/AppIcon.icns` via `scripts/generate-icon.swift` if missing.
2. Lints `Resources/Info.plist` and `Resources/AexusNotes.entitlements` with `plutil -lint`.
3. Compiles the native `arm64` release binary via `swift build -c release`.
4. Stages the bundle cleanly, removes any older/duplicate `build/` directory and stale `.app` bundles, and installs the latest `/Applications/Aexus-Note.app`.
5. Ad-hoc signs the bundle with `codesign --force --deep --sign - --entitlements Resources/AexusNotes.entitlements` and verifies with `codesign --verify --deep --strict`.
6. Removes the SwiftPM `.build/` intermediate cache to keep disk usage minimal (pass `--keep-cache` to retain `.build/` for rapid incremental rebuilds).

### 3. End-to-End Verification Gate
```bash
./scripts/verify-app.sh
```
Runs `swift test`, invokes `./scripts/build-app.sh`, validates the single `./Aexus Notes.app` bundle (`plutil -lint`, `codesign --verify --deep --strict`, `lipo -archs` confirming `arm64`, `otool -L` confirming system-only frameworks/libraries with no broken `@rpath`, and `iconutil -c iconset` validating all 10 icon PNG resolutions), verifies no duplicate `.app` bundles or leftover `build/` / `.build/` directories remain, performs a 4-second live launch smoke test checking `~/Library/Logs/DiagnosticReports/` for crashes and open windows, and quits cleanly.

### 4. Launch the App
Double-click `/Applications/Aexus-Note.app` in Finder, or run:
```bash
open "/Applications/Aexus-Note.app"
```
URL scheme deep links are also supported:
- `aexus-notes://note/<uuid>` — jump directly to a note
- `aexus-notes://new` — create a new note
- `aexus-notes://quick-note` — open Quick Notes

---

## Architecture

```text
Aexus-Notes/
├── Package.swift                      # Swift Package manifest (macOS 14+, zero external deps, sqlite3)
├── Resources/
│   ├── Info.plist                     # Bundle metadata, aexus-notes:// URL scheme, .md/.txt/.rtf document types, privacy keys
│   ├── AexusNotes.entitlements        # Local macOS entitlements (non-sandboxed + audio input)
│   └── AppIcon.icns                   # Generated macOS squircle app icon (10 iconset sizes)
├── scripts/
│   ├── generate-icon.swift            # Programmatic CoreGraphics/AppKit .icns generator
│   ├── build-app.sh                   # Release arm64 build + .app bundler + ad-hoc codesign
│   └── verify-app.sh                  # Tests + packaging + binary/icon/codesign/launch verification
├── Sources/
│   ├── AexusCore/
│   │   ├── Models/                    # Note, NoteDocument, DocumentSegment (incl. .database), Folder, SmartFolder, Attachment, NoteLink, NoteVersion, NoteTemplate, AppSettings, WorkspaceModels
│   │   ├── Storage/                   # DatabaseManager (SQLite3 WAL v2 + FTS5), NoteRepository, WorkspaceRepository & WorkspaceSeeder, AttachmentStore, BackupManager
│   │   ├── Security/                  # NoteCryptoService (AES-GCM, PBKDF2-HMAC-SHA256, Keychain, Touch ID)
│   │   ├── Engines/                   # SearchEngine, SmartFolderEvaluator, LinkAndTagParser, MathNotesEngine, OCRService, ImportExportService
│   │   └── Seed/                      # SampleDataSeeder (first-launch starter notes, folders, smart folders)
│   ├── AexusEditor/
│   │   ├── EditorCommands.swift       # EditorCommand, TextColorPreset, ActiveFormattingState, EditorCommandController, FocusedValues routing
│   │   ├── RichNoteConverter.swift    # Lossless NoteDocument <-> NSAttributedString converter + syntax highlighting, text color, & inline LaTeX runs
│   │   ├── LaTeXMathEngine.swift      # Native offline STIXGeneral LaTeX AST parser, Retina CoreGraphics renderer, inline attachments, & LaTeXBlockView
│   │   ├── AppleNotesTextView.swift   # TextKit 1 NSTextView (clipboard image/file/Markdown/LaTeX paste, checklists, collapsible headings, Math Notes, drag-drop)
│   │   ├── NoteEditorView.swift       # Hybrid multi-block canvas (incl. inline database blocks), Find & Replace, slash/wiki autocomplete popovers, FormattingPopoverView, AddLinkSheet
│   │   ├── TableEditorView.swift      # Editable Apple Notes grid with sort, row/col menus, Markdown/CSV copy, Convert to Text
│   │   ├── SketchCanvasView.swift     # SwiftUI Canvas drawing studio + Retina PNG snapshot export
│   │   ├── AudioRecorderView.swift    # AVAudioRecorder .m4a capture, waveform, variable-speed playback, Speech transcription
│   │   └── AttachmentCardView.swift   # Image/PDFKit/File attachment cards + WebBookmarkCardView
│   ├── AexusGraph/
│   │   ├── GraphModels.swift          # KnowledgeGraph, ForceDirected/Radial/Mindmap layouts, OutlineExtractor, VersionDiffEngine
│   │   ├── KnowledgeGraphView.swift   # Interactive SwiftUI Canvas (Global/Local, pan/zoom, drag/pin, Force/Radial/Mindmap)
│   │   └── NoteInspectorView.swift    # 6-section Inspector (Outline, Stats, Tags, Links/Backlinks, Mini Graph, Version History)
│   ├── AexusWorkspace/
│   │   ├── WorkspaceStore.swift       # @MainActor unified store, Smart List counts, filtering/sorting, bi-directional checklist sync callbacks
│   │   ├── RemindersListView.swift    # Apple Reminders Light Paper checklist with Smart Lists, quick-add presets, priority, flags, due dates & subtasks
│   │   ├── KanbanBoardView.swift      # Trello-style Kanban board with WIP limits, drag-and-drop columns, 1-click stage moves & Done sync
│   │   ├── DatabaseTableView.swift    # Notion-style relational table with sortable headers, inline custom property editors & schema popover
│   │   ├── DatabaseCalendarView.swift # Monthly 7-column calendar grid, overdue/stage chips, day quick-add & unscheduled drawer
│   │   ├── DatabaseGalleryView.swift  # Responsive card gallery with cover banners, custom property pills, subtask progress & linked notes
│   │   ├── ItemDetailSheet.swift      # Full item inspector modal (status stage, priority, due date/time, cover, tags, custom properties, subtasks, linked note)
│   │   └── DatabaseStudioView.swift   # 5-view DatabaseStudioView (Reminders/Board/Table/Calendar/Gallery) & InlineDatabaseBlockView for notes
│   └── AexusNotesApp/
│       ├── AexusNotesApp.swift        # App lifecycle, Menu Bar commands (incl. Text Color, Insert Database Blocks, Studio ⌥⌘5), Main / Quick Note / Detached Note / Settings scenes
│       ├── AppState.swift             # @MainActor state store, 300ms autosave, WorkspaceStore sync wiring, auto-lock, async Vision/PDFKit OCR, deep links
│       ├── SidebarStore.swift         # Decoupled sidebar & WorkspaceCenterMode (.noteEditor / .databaseStudio) snapshot store
│       ├── Theme/AppleNotesTheme.swift# Dynamic Light Paper / Dark palette, Golden Yellow (#E5A900), contrast-aware foregrounds
│       ├── Utilities/WindowManager.swift # Float on Top, Quick Look (QLPreviewPanel), NSOpenPanel/NSSavePanel, Printing
│       └── Views/                     # MainWorkspaceView, ActivityRailView, SidebarView, WorkspaceSidebarPanel, ExplorerSidebarPanel,
│                                      # SearchSidebarPanel, TagsAndSmartSidebarPanel, UtilitySidebarPanels, NotesListView, NoteDetailView,
│                                      # NotesGalleryView, AttachmentBrowserView, QuickNoteWindowView, LockNoteViews, SmartFolderEditorSheet,
│                                      # TemplatePickerSheet, SettingsView
└── Tests/
    ├── AexusCoreTests/                # CryptoAndPrivacy, DatabaseAndRepository, EdgeCaseAndAudit, Engines, MathAndImportExport, WorkspaceRepositoryTests
    ├── AexusEditorTests/              # RichEditorTests, MediaAndTableTests
    ├── AexusGraphTests/               # GraphAndInspectorTests
    └── AexusWorkspaceTests/           # WorkspaceEngineTests
```

---

## Features

### Apple Notes Parity
- **Multi-Mode Workspace**: Switch seamlessly between **List View** (`⌘1`), **Gallery View** (`⌘2`), **Attachments Browser** (`⌘3`), **Knowledge Graph** (`⌘4`), **Tasks & Databases Studio** (`⌥⌘5`), and distraction-free **Focus Mode** (`⌥⌘D`).
- **Multi-Window Support**: Dedicated floating **Quick Note** window (`⌃⌥⌘N`), **Detached Note** windows (double-click any note or **File → Open Note in New Window**), and **Window → Float on Top**.
- **Hierarchical Folders & Smart Folders**: Nested folders with custom SF Symbol icons, colors, drag-and-drop reparenting (with cycle protection), and per-folder sort preferences (`Date Edited`, `Date Created`, `Title`). Rule-based **Smart Folders** support `All` / `Any` matching across tags, date windows, checklists, attachments, folders, pins, locks, quick notes, links, and text predicates.
- **Rich Text, Right-Click Font Color & Highlight (TextKit 1)**: `Title`, `Heading`, `Subheading`, `Body`, `Monostyled` (syntax-highlighted code cards for `Swift`, `Python`, `JavaScript`/`TypeScript`, `JSON`, `SQL`, `Rust`, and `Shell` with lightweight auto-detection), `Block Quote`, `Checklist`, `Bulleted List`, `Dashed List`, and `Numbered List`. Inline formatting includes Bold, Italic, Underline, Strikethrough, Inline Code, Clear Formatting, all 5 Apple Notes Sequoia **Highlight** presets (`Purple`, `Pink`, `Orange`, `Mint`, `Blue`), and **Right-Click Font Color** — accessible via the editor context menu (`Text Color` curated swatch presets + native `NSColorPanel` **Custom Color…** + **Reset to Default**), the `Format → Text Color` menu, and `Aa` formatting popover swatches with full undo/redo support.
- **Interactive Checklists & Collapsible Headings**: Circular golden checkboxes with optional auto-sort of checked items to the bottom plus `Check All`, `Uncheck All`, and `Delete Checked Items`; glyph-level collapsible `Heading` and `Subheading` sections with `Collapse All` / `Expand All`.
- **Tables**: Structured editable grid with `Tab`/`Shift-Tab`/`Return`/arrow navigation, row and column insert/duplicate/reorder/sort/delete menus, header row toggle, **Copy as Markdown** / **Copy as CSV**, and **Convert to Text**.
- **Inline Sketches**: SwiftUI `Canvas` studio featuring Pen, Marker, Highlighter, and object-level Eraser, 8 dark-mode-adaptive ink colors, stroke width control, 4 paper styles (`Blank`, `Lined`, `Grid`, `Dotted`), Undo/Redo, resizable height, and Retina PNG snapshot previews.
- **Audio Recording & Transcription**: In-note `.m4a` voice capture via `AVAudioRecorder` with live waveform metering, `AVAudioPlayer` scrubbing and `1x`/`1.5x`/`2x` playback speed, and on-device `SFSpeechRecognizer` transcription in a collapsible drawer.
- **Attachments, Web Bookmarks & OCR**: Drag-and-drop images, PDFs (with inline `PDFKit` preview), and generic files with Small/Large display sizes, Quick Look, Reveal in Finder, Copy Image, and rich Web Bookmark cards. Added images and PDFs run background **Vision OCR** (`VNRecognizeTextRequest`) and `PDFKit` text extraction indexed into search.
- **Locked Notes (Privacy-First)**: End-to-end local encryption using **AES-256-GCM** (`CryptoKit`) + **PBKDF2-HMAC-SHA256** (100,000 iterations, random 16-byte salt), **Touch ID** (`LAContext`) unlock, macOS Keychain integration, configurable inactivity auto-lock, and instant **Close All Locked Notes** (`⌘L`). Locked notes store zero plaintext on disk, are scrubbed from `notes_fts`, and are redacted across List, Gallery, Attachments, Graph, Inspector, Quick Note, and Detached Note windows.
- **Search & Filter Chips**: Instant SQLite FTS5 (`unicode61`) prefix search + Unicode/CJK/emoji matching paired with filter chips (`Locked`, `Checklists`, `Attachments`, `Tables`, `Drawings`, `Links`, `Math`, `Pinned`, `#tag`) and In-Note **Find & Replace** (`⌘F`).
- **Recently Deleted, Import, Export & Backups**: 30-day soft-delete trash with restore; import `.md`, `.txt`, `.rtf`, `.rtfd`, `.html`, or folder trees; export notes to **Markdown (`.md`)**, **HTML (`.html`)**, **PDF (`.pdf`)**, **Rich Text (`.rtf`)**, **Plain Text (`.txt`)**, or folder Markdown; full `.aexusbackup` archive creation and restoration; native macOS **Print / Save as PDF** (`⌘P`).

### Beyond Apple Notes
- **Apple Reminders Smart Lists (`⌥⌘5`)**: Built-in cross-database Smart Lists (**Today**, **Scheduled**, **Flagged**, **All**, **Completed**) in the Tasks & Databases sidebar and Studio, featuring circular completion checkmarks, priority levels (`!` / `!!` / `!!!`), flags, due dates and optional times (with overdue highlighting), quick-add smart presets, and interactive subtasks.
- **Trello-Style Kanban Boards & Live Note Sync**: Drag-and-drop cards across customizable workflow stages with color accents, optional **WIP limits**, and 1-click **Move to…** stage transitions. Moving a card into/out of a `Done` stage automatically toggles completion — with **live bi-directional sync** between Note checklists (right-click or **Format → Checklist Actions → Send to Reminders & Board**), Reminders lists, and Kanban board columns.
- **Notion-Style Multi-View Databases & Inline Note Blocks**: View and edit any workspace database across **5 synchronized views** (**Reminders**, **Board**, **Table**, **Calendar**, **Gallery**) backed by SQLite, complete with user-defined typed properties (`Text`, `Number`, `Select`, `Multi-Select`, `Date`, `Checkbox`, `URL`), sortable/filterable headers, an item inspector sheet with linked-note navigation, and **inline embedded database blocks** inside any note via `/database`, `/board`, `/reminders`, or **Format → Insert**.
- **Bidirectional Wiki Links & Smart Autocomplete**: Type `[[` or `>>` to link existing notes or create a new note inline; type `#` for nested/Unicode tag autocomplete (`#work/swift`, `#中文标签`).
- **Slash Commands (`/`)**: Type `/` inside any note for quick keyboard-navigable insertion (`↑`/`↓`, `↵`/`Tab`, `Esc`):
  `/title`, `/heading`, `/subheading`, `/checklist`, `/bullet`, `/dashed`, `/numbered`, `/table`, `/sketch`, `/audio`, `/code`, `/quote`, `/divider`, `/database`, `/board`, `/reminders`, `/link`.
- **6-Section Right-Hand Inspector (`⌥⌘I`)**:
  1. **Outline (TOC)** — clickable heading hierarchy that scrolls directly to the target section
  2. **Stats & Progress** — word/character counts, reading time, checklist completion bar, timestamps
  3. **Tags** — interactive `#tag` pill management
  4. **Links & Backlinks** — outgoing links and backlinks with context snippets
  5. **Local Graph** — embedded 1-hop neighborhood preview with one-click **Open Full Graph**
  6. **Version History** — manual/automatic snapshots, expandable LCS line diffs, and 1-click Restore
- **Draw.io-Style Notes Flow Diagram (`⌘4`)**: Structured multi-zone note cards on an infinite dot-grid canvas supporting both **Left → Right (`LR`)** and **Top → Down (`TB`)** Sugiyama layered layouts, native 2-finger trackpad panning + pinch/`⌘`-scroll cursor-anchored zoom, Manhattan orthogonal rounded-elbow connectors with glowing edge ports and pill labels, spotlight focus dimming on selection, drag-and-drop card positioning with Snap-to-Grid, optional dashed `#tag` connectors, Light Paper / Dark Blueprint canvas theme switch, and 1-click Auto Layout.
- **Quick Open (`⌘O`) & Navigation History (`⌥⌘←` / `⌥⌘→`)**: Instant Raycast/Obsidian-style floating Quick Switcher fuzzy-searching notes, folders, Reminders smart lists, Kanban boards/databases, and workspace commands (`↑`/`↓`/`↵`/`Esc`), paired with a Back/Forward note history stack for effortless wiki-link exploration.
- **Global & Context-Aware Zoom (`⌘+` / `⌘-` / `⌘0`)**: Smoothly scales typography across the Note Editor (including Quick Note & Detached windows), checklists, inline tables, and sidebar/list chrome (75%–180%, persisted in Settings), and directly zooms the Draw.io Flow Diagram canvas when viewing `⌘4`.
- **Built-in & Custom Templates**: Ships with 6 built-in templates (*Meeting Notes*, *Daily Journal*, *Project Brief*, *Cornell Notes*, *Bug Report*, *Weekly Review*) plus saving any note as a custom template.

---

## Live Math Notes

End any mathematical expression with `=` to evaluate inline in golden text across multi-line notes (spanning sibling text segments):

- **Arithmetic & Operators**: `+`, `-`/`−`, `*`/`×`, `/`/`÷`, `^`, `%` (modulo or percentage), `()`, implicit multiplication (`2(3+4)`, `2pi`), thousands separators (`1,200`)
- **Constants**: `pi` / `π`, `e`, `tau`
- **Functions**: `sqrt`, `abs`, `sin`, `cos`, `tan`, `log` (base 10), `ln`, `exp`, `round`, `floor`, `ceil`, `min`, `max`
- **Percentages**: `15% of 240 =` (`36`), `200 + 15% =` (`230`), `200 - 15% =` (`170`)
- **Per-Note Variables**:
  ```text
  rent = 2400
  utilities = 185
  total = rent + utilities + 650 =
  ```
- **Unit Conversions** (`to` or `in`):
  - **Length**: `mm`, `cm`, `m`, `km`, `in`, `ft`, `yd`, `mi` (e.g., `10 km to mi =`)
  - **Mass**: `mg`, `g`, `kg`, `oz`, `lb`/`lbs` (e.g., `5 kg to lb =`)
  - **Temperature**: `c`/`°c`/`celsius`, `f`/`°f`/`fahrenheit`, `k`/`kelvin` (e.g., `100 f to c =`)
  - **Data (binary 1024)**: `b`/`byte`, `kb`, `mb`, `gb`, `tb` (e.g., `2 gb to mb =`)
  - **Time**: `ms`, `s`/`sec`, `min`, `h`/`hr`, `d`/`day` (e.g., `90 min to hr =`)
  - **Volume**: `ml`, `l`/`liter`, `gal`/`gallon`, `cup`/`cups`

---

## Markdown Smart Input

When **Markdown Shortcuts** are enabled in Settings:

| Trigger | Result |
| --- | --- |
| `# ` + Space | Title |
| `## ` + Space | Heading |
| `### ` + Space | Subheading |
| `- ` or `* ` + Space | Bulleted List |
| `-- ` + Space | Dashed List |
| `1. ` + Space | Numbered List |
| `[] ` or `[ ] ` + Space | Unchecked Checklist Item |
| `[x] ` or `[X] ` + Space | Checked Checklist Item |
| `> ` + Space | Block Quote |
| ```` ``` ```` or ```` ```swift ```` + Return | Syntax-Highlighted Code Block |
| `---` or `***` + Return | Horizontal Divider Block |
| `**text**` / `*text*` / `` `code` `` / `~~text~~` | Bold / Italic / Inline Code / Strikethrough |

---

## Keyboard Shortcuts

| Category | Shortcut | Action |
| --- | --- | --- |
| **File & Windows** | `⌘O` | Quick Open (Fuzzy Jump to Notes, Folders, Boards & Commands) |
| | `⌘N` / `⌃⌥⌘N` / `⇧⌘N` | New Note / New Quick Note / New Folder |
| | `⌘L` / `⌘P` / `⌘,` | Close All Locked Notes / Print or Save as PDF / Settings |
| **Search & Find** | `⌘F` / `⌥⌘F` / `⇧⌘F` | Find in Note / Search Notes / Search All Notes |
| **Navigation** | `⌥⌘←` / `⌥⌘→` | Navigate Back / Forward in Note History |
| **Paragraph Styles** | `⇧⌘T` / `⇧⌘H` / `⇧⌘J` | Title / Heading / Subheading |
| | `⇧⌘B` / `⇧⌘M` / `⌘'` / `⇧⌘L` | Body / Monostyled / Block Quote / Checklist |
| **Inline & Insert** | `⌘B` / `⌘I` / `⌘U` | Bold / Italic / Underline |
| | `⌘K` / `⌥⌘T` | Add Link (Note or Web URL) / Insert Table |
| **Outline & Lines** | `⌘]` / `⌘[` | Indent / Outdent |
| | `⌃⌘↑` / `⌃⌘↓` | Move Line Up / Move Line Down |
| **Views & Panes** | `⌘1` / `⌘2` / `⌘3` / `⌘4` | List / Gallery / Attachments Browser / Draw.io Flow Diagram |
| | `⌥⌘5` | Tasks & Databases Studio (Reminders, Kanban, Multi-View Databases) |
| | `⌘+` / `⌘-` / `⌘0` | Zoom In / Zoom Out / Actual Size (Editor, UI & Diagram Canvas) |
| | `⌥⌘S` / `⌥⌘I` / `⌥⌘D` | Toggle Sidebar / Toggle Inspector / Focus Mode |

---

## Roadmap: Phase 2 — Obsidian-Grade Mindmap & Graph Studio

`AexusGraph` already lays the architectural foundation for Phase 2 via `GraphVisualizationMode` (`.forceGraph`, `.radialLocal`, `.mindmapReady`), the pluggable `GraphLayoutStrategy` protocol, and `MindmapPreviewLayout` (spanning-tree horizontal layout with S-curve branches). Phase 2 expands this preview into a full interactive mindmap studio:

- **Direct Canvas Authoring**: Double-click empty space to create linked child notes, drag handles between nodes to author `[[wiki links]]`, and reparent branches directly in the mindmap tree.
- **Collapsible Branches & Subtree Focus**: Fold/unfold subtrees in mindmap view, isolate local sub-branches, and navigate siblings/children via keyboard (`Tab`, `Return`, arrow keys).
- **Pathfinder & Orphan Explorer**: Highlight shortest link paths between any two notes, surface unlinked orphan notes, and inspect hub/cluster centrality metrics.
- **Rich Visual Grouping & Saved Views**: Group hulls by folder or `#tag`, customize node color/size rules, and save named graph camera & filter presets.
- **Inline Transclusion Cards**: Hover or expand mindmap nodes into miniature rich-note preview cards without leaving the canvas.
