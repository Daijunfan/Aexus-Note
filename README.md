# Aexus Notes

**Aexus Notes** is a native macOS note-taking and personal knowledge management application built with Swift, SwiftUI, AppKit, and SQLite FTS5. Designed around the speed, warmth, and polish of Apple Notes on macOS, it adds bidirectional wiki-linking, an interactive knowledge graph, live Math Notes evaluation, version snapshots, and rich local-first storage with zero external dependencies.

---

## Requirements

- **OS**: macOS 14.0 (Sonoma) or later (native Apple Silicon `arm64` build)
- **Toolchain**: Xcode / Swift 6 toolchain (Swift Package Manager)
- **System Frameworks**: SwiftUI, AppKit, SQLite3, CryptoKit, CommonCrypto, LocalAuthentication, Vision, PDFKit, AVFoundation, Speech (all built into macOS)

---

## Quick Start: Build, Package & Run

### 1. Run Unit Tests
```bash
swift test
```

### 2. Build & Package `Aexus Notes.app`
```bash
./scripts/build-app.sh
```
This script:
1. Generates `Resources/AppIcon.icns` via `scripts/generate-icon.swift` if needed.
2. Validates `Resources/Info.plist` and `Resources/AexusNotes.entitlements`.
3. Builds the release binary via `swift build -c release`.
4. Assembles `build/Aexus Notes.app` with `PkgInfo`, `Info.plist`, and `AppIcon.icns`.
5. Ad-hoc signs the bundle with `codesign` and copies `Aexus Notes.app` to the repository root so you can double-click `Aexus Notes.app` directly from Finder.

### 3. End-to-End Verification
```bash
./scripts/verify-app.sh
```
Runs `swift test`, executes `./scripts/build-app.sh`, verifies bundle structure, `plutil -lint`, and `codesign --verify --deep --strict`, launches `build/Aexus Notes.app` for a smoke check, checks `~/Library/Logs/DiagnosticReports/` for crashes, attempts an AppleScript window check, and cleanly quits the app.

### 4. Launch the App
Double-click `./Aexus Notes.app` in Finder, or run:
```bash
open "Aexus Notes.app"
```

---

## Architecture

```text
Aexus-Notes/
├── Package.swift                      # Swift Package manifest (macOS 14+, zero external deps)
├── Resources/
│   ├── Info.plist                     # Bundle metadata, aexus-notes:// URL scheme, .md/.txt/.rtf document types, privacy descriptions
│   ├── AexusNotes.entitlements        # Local macOS entitlements (audio input for voice notes)
│   └── AppIcon.icns                   # Generated macOS squircle app icon
├── scripts/
│   ├── generate-icon.swift            # Programmatic CoreGraphics/AppKit .icns generator
│   ├── build-app.sh                   # Release build + .app bundler + ad-hoc codesign
│   └── verify-app.sh                  # Tests + packaging + launch/crash verification
├── Sources/
│   ├── AexusCore/                     # Models, SQLite3 + FTS5 storage, AES-GCM/PBKDF2 crypto, Search, Math, OCR, Import/Export
│   ├── AexusEditor/                   # Rich document editor, formatting toolbar, tables, sketches, audio notes
│   ├── AexusGraph/                    # Backlinks inspector, outline, version history, interactive knowledge graph
│   └── AexusNotesApp/                 # Main SwiftUI app lifecycle, 3-column workspace, Quick Note, settings
└── Tests/
    ├── AexusCoreTests/
    ├── AexusEditorTests/
    └── AexusGraphTests/
```

---

## Features

### Apple Notes Parity
- **Three-Column Workspace**: Folders & Smart Folders sidebar, Date-grouped & pinned Notes list (list & gallery views), and focused Rich Note Editor.
- **Folders & Subfolders**: Hierarchical folders with custom SF Symbol icons, colors, and per-folder sorting (`Date Edited`, `Date Created`, `Title`).
- **Smart Folders**: Dynamic rule-based collections matching tags, date windows, checklists, attachments, tables, sketches, links, pins, locks, and text queries (`All` / `Any` matching).
- **Rich Paragraph & Inline Formatting**: Title, Heading, Subheading, Body, Monostyled code blocks, Block Quotes, Bold, Italic, Underline, Strikethrough, Inline Code, and 5 Apple Notes Sequoia highlight colors (`Purple`, `Pink`, `Orange`, `Mint`, `Blue`).
- **Interactive Checklists & Lists**: Checklists with optional automatic sorting of checked items to the bottom, plus bulleted, dashed, and numbered lists with indent/outdent.
- **Collapsible Headings**: Expand/collapse sections under headings to focus on long notes.
- **Tables**: Embedded editable tables with header row support and column resizing.
- **Sketches & Handwriting**: Inline drawing canvas supporting pen, marker, and highlighter tools with blank, lined, grid, or dotted paper styles.
- **Voice Notes & Transcription**: In-note audio recording with speech-to-text transcription.
- **Attachments & OCR**: Drag-and-drop images, PDFs, and files stored locally with Vision OCR (`VNRecognizeTextRequest`) and `PDFKit` text extraction indexed into search.
- **Math Notes**: Live evaluation of inline math expressions (`+`, `-`, `*`, `/`, `^`, `%`, functions like `sqrt`/`sin`/`log`, percentages like `15% of 240 =`, per-note variable bindings, and unit conversions such as `10 km to mi` or `100 f to c`).
- **Locked Notes (Privacy-First)**: AES-256-GCM encryption with PBKDF2-HMAC-SHA256 (100,000 iterations) and Touch ID (`LAContext`) unlock; locked note plaintext is scrubbed from `notes_fts` so locked content never leaks into search indexes.
- **Quick Notes & Recently Deleted**: Dedicated Quick Note workflow and soft-delete trash with 30-day retention and restore.
- **Full-Text Search**: Instant SQLite FTS5 (`unicode61`) prefix search paired with filter chips (`Locked`, `Checklists`, `Attachments`, `Tables`, `Drawings`, `Links`, `Math`, `Pinned`, `#tag`).
- **Import & Export**: Import `.md`, `.txt`, `.rtf`, `.rtfd`, and `.html` files or folder trees; export notes to Markdown, styled HTML, RTF, plain text, vector PDF, or full `.aexusbackup` archives.

### Beyond Apple Notes
- **Bidirectional Wiki Links**: Link notes with `[[Note Title]]` or `>>Note Title` with autocomplete and automatic link graph synchronization.
- **Inspector Sidebar**: Outgoing links, backlinks with context snippets, clickable heading Table of Contents outline, tag management, and version snapshots.
- **Nested `#Tags`**: Hierarchical tags (`#work/swift`, Unicode/CJK tags supported) with global tag rename/delete and sidebar filtering.
- **Note Version History**: Capture manual or automatic snapshots and inspect/restore prior versions.
- **Built-in Templates**: Ready-to-use templates including *Meeting Notes*, *Daily Journal*, *Project Brief*, *Cornell Notes*, *Bug Report*, and *Weekly Review*.
- **Interactive Knowledge Graph**: Mini neighborhood graph in the inspector plus full interactive graph canvas visualizing note connections.

---

## Roadmap: Phase 2 — Obsidian-Grade Mindmap & Graph Studio

Planned Phase 2 enhancements expand `AexusGraph` into a full visual thinking environment:
- **Force-Directed & Hierarchical Mindmap Modes**: Toggle seamlessly between organic force-directed clusters and structured mindmap trees.
- **Live Graph Editing**: Double-click canvas space to create notes, drag edges to establish `[[wiki links]]`, and group clusters by folder or `#tag` color palettes.
- **Local Depth & Path Explorer**: Adjustable 1-hop / 2-hop / N-hop local graph radius, orphan-note discovery, and shortest-path highlighting between two ideas.
- **Canvas Filtering & Search**: Real-time graph filtering by folder, tag, date range, and attachment/link predicates with saved graph camera presets.
- **Backlink Transclusion Previews**: Hover or expand connected node cards directly inside the mindmap canvas.
