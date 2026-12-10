# Aexus-Note-cross

A cross-platform desktop workspace for macOS and Windows, built with Tauri v2, Rust, React/TypeScript, and SQLite WAL/FTS5. This worktree is the cross-platform port of Aexus-Note at Schema v7. The original macOS repository and installed application are separate.

## Architecture

| Package / directory | Responsibility |
| --- | --- |
| `crates/aexus-note-core` | SQLite repositories, Schema v7 compatibility, documents, encrypted notes, versions, search, tags, folders, pages and relational databases |
| `crates/aexus-note-canvas` | AexusCanvasDSL, Draw.io XML preservation and projections, SVG, graph layout and topology codecs |
| `crates/aexus-note-native-text` | macOS Vision/PDFKit and Windows OCR/PDFium extraction shared by CLI and desktop |
| `crates/aexus-note-cli` | `aexus-cross` command adapters and persistent JSON-lines RPC using the same core |
| `src-tauri/src` | Thin IPC routing, native lifecycle/menu/window integration, offline Draw.io protocol and native platform services |
| `src/api`, `src/types`, `src/store`, `src/styles` | Shared typed contracts, durable-save barrier, navigation state and Light Paper / Dark Aqua theme tokens |
| `src/components` | Notes editor and Inspector; Pad; Map; block Pages and Table/Board/Timeline/List/Calendar/Gallery database views |
| `Resources/drawio-webapp`, `Resources/drawio-bridge` | Bundled offline Draw.io distribution and original bridge resources |
| `scripts/cross` | Isolated real-backend, original-CLI differential, native and 2x screenshot acceptance tools |

Business operations reside in Rust core/canvas modules. The desktop shell and CLI share those modules. Browser acceptance uses a loopback bridge to the actual persistent Rust CLI, with an explicit synthetic database; it does not substitute a browser database.

## Data paths

The default application data directory is independently named `Aexus-Note-cross`. The original application's default data directory is never selected implicitly. `--db PATH` and `AEXUS_DB_PATH` select an explicit database; `--attachments PATH` and `AEXUS_ATTACHMENTS_DIR` select its attachment directory. Opening an existing original-format database is an explicit user action. Prefer the import workflow when a separate working copy is desired.

The storage format preserves Schema v7 tables and externally tagged Swift-compatible document/property JSON. Timestamps in ordinary persisted JSON use Unix seconds. Locked-document compatibility includes the original encryption framing and its historical date encoding boundary. Session unlock does not remove persistent note encryption.

## Development

Use Rust 1.95 or newer with Clippy, Node.js 24, and npm. Desktop prerequisites are Xcode command-line tools on macOS and the MSVC C++ toolchain plus WebView2 on Windows. The offline Pad engine is extracted from draw.io Desktop using Python 3. Set `DRAWIO_ASAR_PATH` if `app.asar` is outside its default installation directory.

```sh
npm ci
python3 scripts/extract-drawio-webapp.py # On Windows use python or py -3.
npm run typecheck
npm run build
cargo clippy --locked --workspace --all-targets -- -D warnings
cargo test --locked --workspace
```

`npm run tauri -- dev` starts the normal interactive desktop development application. Do not use it for a background acceptance run.

## Packaging

On macOS, `./scripts/build-app.sh` builds the release CLI and Tauri `.app`, embeds the CLI in `Contents/MacOS/aexus-cross`, and verifies an ad-hoc signature. It produces `target/release/bundle/macos/Aexus-Note-cross.app`. The script does not launch an application or replace the original installation.

On Windows run `./scripts/build-windows.ps1` from PowerShell in the checkout after `npm ci`. It selects the installed Rust host or accepts `-Target aarch64-pc-windows-msvc` or `-Target x86_64-pc-windows-msvc`. The Windows bundle includes the matching verified PDFium library and licenses as well as the release CLI.

The dedicated installation destinations for this product are `/Applications/Aexus-Note-cross.app` and `~/.local/bin/aexus-cross`. The corresponding original paths retain their separate names.

## CLI

```sh
aexus-cross --db /absolute/path/to/test.sqlite status --json
aexus-cross --db /absolute/path/to/test.sqlite doctor --json
aexus-cross help
```

Command families include `note`, `pages`/`workspace`, `folder`, `tag`, `smart-folder`, `attachment`, `trash`, `template`, `settings`, `search`, `canvas`, `link`, and backup/import operations. `rpc` provides one operation and `rpc-stdio` preserves one store/session across JSON-lines requests. Errors are explicit; failed mutations are not automatically retried by the frontend transport.

## Acceptance evidence

Acceptance passed on macOS arm64 and Windows x64 using isolated workspaces. The same 45 functional scenarios passed in both Chromium and WebKit. The macOS run passed 10 hidden native UI checks and 53 CLI contract cases against the Swift build.

The Windows run passed 104 Rust tests, strict Clippy, nine hidden UI checks and 21 CLI groups covering 48 commands. The native checks also exercised file associations, PDF export and preview, offline Draw.io, long-path OCR and window floating. Both desktop packages were built with their CLI bundled.

Use explicit isolated paths for acceptance runs. The scripts retain per-case results and 2x comparison captures for review. System authentication prompts, live microphone capture and the printer dialog remain outside the hidden-window checks.
