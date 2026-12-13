# Aexus-Note

A cross-platform desktop workspace for macOS and Windows, built with Tauri v2, Rust, React/TypeScript, and SQLite WAL/FTS5. It preserves the Schema v7 storage format (the legacy macOS-only Swift implementation remains tagged at `v1.0.0` in Git history).

## Downloads

Prebuilt installers are published on [GitHub Releases](https://github.com/Daijunfan/Aexus-Note/releases):

- **macOS (Apple Silicon `arm64`)**: [Aexus-Note-macos-arm64.dmg](https://github.com/Daijunfan/Aexus-Note/releases/latest/download/Aexus-Note-macos-arm64.dmg)
- **Windows (`x64`)**: [Aexus-Note-windows-x64-setup.exe](https://github.com/Daijunfan/Aexus-Note/releases/latest/download/Aexus-Note-windows-x64-setup.exe)

Both installers bundle the offline Draw.io Pad engine and the matching `aexus` CLI binary (`Aexus-Note.app/Contents/MacOS/aexus` on macOS, `aexus.exe` next to `Aexus-Note.exe` on Windows).

## Architecture

| Package / directory | Responsibility |
| --- | --- |
| `crates/aexus-note-core` | SQLite repositories, Schema v7 compatibility, documents, encrypted notes, versions, search, tags, folders, pages and relational databases |
| `crates/aexus-note-canvas` | AexusCanvasDSL, Draw.io XML preservation and projections, SVG, graph layout and topology codecs |
| `crates/aexus-note-native-text` | macOS Vision/PDFKit and Windows OCR/PDFium extraction shared by CLI and desktop |
| `crates/aexus-note-cli` | `aexus` command adapters and persistent JSON-lines RPC using the same core |
| `src-tauri/src` | Thin IPC routing, native lifecycle/menu/window integration, offline Draw.io protocol and native platform services |
| `src/api`, `src/types`, `src/store`, `src/styles` | Shared typed contracts, durable-save barrier, navigation state and Light Paper / Dark Aqua theme tokens |
| `src/components` | Notes editor and Inspector; Pad; Map; block Pages and Table/Board/Timeline/List/Calendar/Gallery database views |
| `Resources/drawio-webapp`, `Resources/drawio-bridge` | Bundled offline Draw.io distribution and bridge overlay |
| `scripts/cross` | Isolated real-backend, CLI contract, native and 2x screenshot acceptance tools |

## Data paths

The default database lives at `<local_data_dir>/AexusNotes/aexus_notes.sqlite`:

- **macOS**: `~/Library/Application Support/AexusNotes/aexus_notes.sqlite`
- **Windows**: `%LOCALAPPDATA%\AexusNotes\aexus_notes.sqlite`

Use `--db PATH` / `AEXUS_DB_PATH` and `--attachments PATH` / `AEXUS_ATTACHMENTS_DIR` to target an explicit database. The Schema v7 layout, externally tagged document/property JSON, and AES-256-GCM note locking format remain compatible with `v1.0.0`.

## Development

Prerequisites: Rust 1.95+, Node.js 24, npm, Python 3, Xcode Command Line Tools (macOS) or MSVC C++ Build Tools + WebView2 (Windows), and draw.io Desktop `app.asar` (set `DRAWIO_ASAR_PATH` if installed outside its default path).

```sh
npm ci
python3 scripts/extract-drawio-webapp.py
npm run typecheck
npm run build
cargo clippy --locked --workspace --all-targets -- -D warnings
cargo test --locked --workspace
```

Run `npm run tauri -- dev` for interactive desktop development.

## Packaging

- **macOS**:
  ```sh
  ./scripts/build-app.sh --install
  ./scripts/build-dmg.sh /Applications/Aexus-Note.app /tmp/Aexus-Note-2.0.5-macos-arm64.dmg
  ```
  Produces `Aexus-Note.app` with `Contents/MacOS/aexus` bundled, verifies an ad-hoc signature, installs to `/Applications/Aexus-Note.app` and `~/.local/bin/aexus`, and creates a verified compressed DMG.
- **Windows** (PowerShell on Windows):
  ```powershell
  ./scripts/build-windows.ps1 -Target x86_64-pc-windows-msvc
  ```
  Also supports `-Target aarch64-pc-windows-msvc`. Packages the NSIS `.exe` installer together with the verified PDFium binary and `aexus.exe`.
- **Automated Releases**: Pushing a tag `v*` triggers `.github/workflows/release.yml` to build and upload the Windows `x64` NSIS `.exe` and macOS `arm64` `.dmg` installers.

## CLI

```sh
aexus status --json
aexus doctor --json
aexus --db /absolute/path/to/test.sqlite note list --json
aexus help
```

Supports `note`, `pages` / `workspace`, `folder`, `tag`, `smart-folder`, `attachment`, `trash`, `template`, `settings`, `search`, `canvas`, `topology`, `link`, `backup`, `database`, `gui`, `rpc`, and `rpc-stdio`.
