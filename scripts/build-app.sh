#!/usr/bin/env bash
set -euo pipefail
project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$project_root"
if [[ "$(uname -s)" != "Darwin" ]]; then
  printf '%s\n' 'On Windows use scripts/build-windows.ps1 for the CLI and matching PDFium resources.' >&2
  exit 2
fi
python3 scripts/extract-drawio-webapp.py
cargo build --locked --release -p aexus-note-cli
npx tauri build --bundles app
bundle="$project_root/target/release/bundle/macos/Aexus-Note-cross.app"
[[ -d "$bundle/Contents/MacOS" ]] || { printf '%s\n' 'Expected cross bundle is missing.' >&2; exit 1; }
install -m 755 "$project_root/target/release/aexus-cross" "$bundle/Contents/MacOS/aexus-cross"
codesign --force --deep --sign - "$bundle"
codesign --verify --deep --strict "$bundle"
printf '%s\n' "$bundle"
