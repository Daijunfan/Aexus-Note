# Aexus-Note

**Aexus-Note** is a native macOS note-taking, visual diagramming, and personal knowledge workspace built with Swift, SwiftUI, AppKit (TextKit 1), and local-first SQLite WAL + FTS5 (Schema v7) with **zero external dependencies**.

Designed around the speed, warmth, and Light Paper / Dark Aqua polish of Apple Notes on macOS, Aexus-Note unifies **3 core pillars** — **Notes**, **Pad** (Node Flow visual diagramming), and **Map** (Note Topology knowledge graph) — alongside **Pages** (Block Workspace & 6-View Databases), **Tags & Smart Folders**, **Attachments**, **Recently Deleted**, and the full-featured **`aexus` CLI**.

---

## Requirements

- **OS**: macOS 14.0 (Sonoma) or later (native Apple Silicon `arm64` build)
- **Toolchain**: Xcode / Swift 6 toolchain (Swift Package Manager, `swift-tools-version: 6.0`, Swift 5 language mode)
- **System Frameworks**: SwiftUI, AppKit, WebKit, SQLite3 (`libsqlite3`), CryptoKit, CommonCrypto, LocalAuthentication, Vision, PDFKit, QuickLookUI, AVFoundation, Speech (all built into macOS)

---

## Quick Start: Build, Test, Package & Run

### 1. Run the Unit Test Suite
```bash
swift test
```
Runs unit tests across `AexusCoreTests`, `AexusEditorTests`, `AexusGraphTests`, and `AexusWorkspaceTests`.

### 2. Build & Package `Aexus-Note.app`
```bash
./scripts/build-app.sh
```
This script:
1. Generates `Resources/AppIcon.icns` via `scripts/generate-icon.swift` if missing.
2. Lints `Resources/Info.plist` and `Resources/AexusNotes.entitlements` with `plutil -lint`.
3. Compiles the native `arm64` release binary (`AexusNotesApp` & `aexus` CLI) via `swift build -c release`.
4. Stages the bundle cleanly and installs the latest `/Applications/Aexus-Note.app`.
5. Ad-hoc signs the bundle with `codesign --force --deep --sign - --entitlements Resources/AexusNotes.entitlements` and verifies with `codesign --verify --deep --strict`.
6. Removes the SwiftPM `.build/` intermediate cache to keep disk usage minimal (pass `--keep-cache` to retain `.build/` for rapid incremental rebuilds).

### 3. End-to-End Verification Gate
```bash
./scripts/verify-app.sh
```
Runs `swift test`, invokes `./scripts/build-app.sh`, validates the signed app bundle (`plutil -lint`, `codesign --verify --deep --strict`, `lipo -archs`, `otool -L`, `iconutil`), performs a live launch smoke test checking `~/Library/Logs/DiagnosticReports/`, and quits cleanly.

### 4. Launch the App
Double-click `/Applications/Aexus-Note.app` in Finder, or run:
```bash
open "/Applications/Aexus-Note.app"
```
URL scheme deep links are supported via both `aexus://` and `aexus-notes://`:
- `aexus://note/<uuid>` — jump directly to a note
- `aexus://drawio/<uuid>` — open a Node Flow diagram in **Pad**
- `aexus://new` / `aexus://quick-note` — create a new note or open Quick Notes

---

## Core Workspace Architecture

### The 3 Core Pillars
1. **Notes** — Fast, Apple Notes-native rich text editor (TextKit 1) with folders, checklists, collapsible headings, syntax-highlighted code cards, inline tables, sketches, audio recording & transcription, Vision/PDFKit OCR attachments, live Math Notes, offline STIXGeneral LaTeX math, bidirectional `[[wiki links]]`, slash commands (`/`), AES-256-GCM locked notes, version history diffs, and 6-section Inspector.
2. **Pad (Node Flow)** — Visual diagramming studio powered by Draw.io (`DrawioStudioWorkspaceView`) with live bidirectional **`AexusCanvasDSL`** editing, `.drawio` XML import/export, SVG previews, split-pane note preview with locked-note privacy gating, and direct node-to-note bindings.
3. **Map (Note Topology)** — Interactive knowledge graph (`KnowledgeGraphView`) visualizing note connections, tags, folders, and cross-links across Force-Directed, Radial Local, and layered flow layouts with 2-finger trackpad panning, cursor-anchored zoom, spotlight focus, and instant navigation.

### Integrated Workspace Modules
- **Pages (Block Workspace & 6-View Databases)** — Multi-column nested block pages paired with SQLite-backed relational databases supporting **Table**, **Board (Kanban)**, **Timeline**, **List (Reminders)**, **Calendar**, and **Gallery** views, custom typed properties, compound filters, sorts, formulas, and 1-click **Convert to Note**.
- **Tags & Smart Folders** — Nested `#tag` hierarchy (including Unicode/CJK) and rule-based Smart Folders (`All` / `Any` matching across tags, dates, checklists, attachments, folders, pins, locks, quick notes, and links).
- **Attachments** — Unified browser across images, PDFs, audio recordings, sketches, and files with background Vision OCR / PDFKit indexing, Quick Look, and Reveal in Finder.
- **Recently Deleted** — 30-day soft-delete trash with 1-click restore and safe permanent purge.
- **`aexus` CLI** — Scriptable, JSON-capable command-line interface sharing the same SQLite WAL database and live-reload notification bus (`com.aexus.notes.databaseDidMutate`).

---

## `aexus` CLI Overview

```bash
aexus status                                  # DB path, Schema v7, WAL status, and entity counts
aexus doctor [--prune-links]                  # PRAGMA integrity_check, attachment & cross-link audit/pruning
aexus note <list|get|create|update|delete|...>
aexus folder <list|create|rename|move|delete|sort>
aexus tag <list|notes|rename|delete>
aexus search <query> [--scope all|notes|attachments|workspace|mindmap|drawio]
aexus workspace <pages|page-create|db-list|db-create|db-item-add|db-item-move|...>
aexus canvas <import|export|convert|...>      # AexusCanvasDSL & Draw.io XML workflows
aexus link <list|add|remove|...>              # Bidirectional EntityCrossLink graph management
aexus backup <create|restore|inspect>         # Full .aexusbackup archive management
aexus gui <open|reload|focus>                 # Deep-link & live GUI reload triggers
```

---

## Source Layout

```text
Aexus-Notes/
├── Package.swift                      # Swift Package manifest (macOS 14+, zero external deps, sqlite3)
├── Resources/                         # Info.plist, entitlements, AppIcon.icns
├── scripts/                           # build-app.sh, verify-app.sh, acceptance/
├── Sources/
│   ├── AexusCore/                     # Schema v7 SQLite WAL + FTS5, Repositories, CrossLinks, Crypto, Math, OCR, CanvasDSL, Backup
│   ├── AexusEditor/                   # TextKit 1 Rich Editor, LaTeXMathEngine, Tables, SketchCanvas, AudioRecorder, Attachments
│   ├── AexusGraph/                    # Map (KnowledgeGraphView), NoteInspectorView, MindMap core/codec
│   ├── AexusWorkspace/                # Pages (BlockWorkspaceStudioView) & 6-View Databases (Reminders, Board, Table, Timeline, Calendar, Gallery)
│   ├── AexusCLI/                      # `aexus` CLI commands & JSON/text output engine
│   └── AexusNotesApp/                 # Main macOS App Shell, ActivityRailView, VisualCanvasStudioView (Pad), OmniSearch, QuickNote, Settings
└── Tests/
    ├── AexusCoreTests/
    ├── AexusEditorTests/
    ├── AexusGraphTests/
    └── AexusWorkspaceTests/
```

---

## Live Math Notes & Markdown Smart Input

- **Live Math Notes**: End any mathematical expression with `=` to evaluate inline (`+`, `-`, `*`, `/`, `^`, `%`, `pi`, `e`, `sqrt`, `sin`/`cos`/`tan`, `log`/`ln`, per-note variables, percentages like `15% of 240 =`, and unit conversions across length, mass, temperature, binary data, time, and volume).
- **Markdown Shortcuts**: `# ` Title, `## ` Heading, `### ` Subheading, `- ` / `* ` Bulleted List, `-- ` Dashed List, `1. ` Numbered List, `[] ` / `[x] ` Checklist, `> ` Block Quote, ```` ```lang ```` Syntax-Highlighted Code Block, `---` Divider, and inline `**bold**`, `*italic*`, `` `code` ``, `~~strikethrough~~`.
- **Slash Commands (`/`)**: `/title`, `/heading`, `/subheading`, `/checklist`, `/bullet`, `/dashed`, `/numbered`, `/table`, `/sketch`, `/audio`, `/code`, `/quote`, `/divider`, `/database`, `/board`, `/reminders`, `/link`.

---

## Keyboard Shortcuts

| Category | Shortcut | Action |
| --- | --- | --- |
| **File & Windows** | `⌘O` | Quick Open (Fuzzy Jump to Notes, Folders, Pages, Diagrams & Commands) |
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
| **Views & Panes** | `⌘1` / `⌘2` / `⌘3` / `⌘4` | List / Gallery / Attachments / Map (Note Topology) |
| | `⌥⌘5` | Pages & Databases Studio |
| | `⌘+` / `⌘-` / `⌘0` | Zoom In / Zoom Out / Actual Size |
| | `⌥⌘S` / `⌥⌘I` / `⌥⌘D` | Toggle Sidebar / Toggle Inspector / Focus Mode |
