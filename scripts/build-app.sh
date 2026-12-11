#!/usr/bin/env bash
set -euo pipefail

INSTALL_APP=0
for arg in "$@"; do
  case "$arg" in
    --install)
      INSTALL_APP=1
      ;;
    *)
      printf 'usage: %s [--install]\n' "$0" >&2
      exit 2
      ;;
  esac
done

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$project_root"
if [[ "$(uname -s)" != "Darwin" ]]; then
  printf '%s\n' 'On Windows use scripts/build-windows.ps1 for the desktop installer, CLI, and matching PDFium resources.' >&2
  exit 2
fi

python3 scripts/extract-drawio-webapp.py
cargo build --locked --release -p aexus-note-cli
npx tauri build --bundles app
bundle="$project_root/target/release/bundle/macos/Aexus-Note.app"
[[ -d "$bundle/Contents/MacOS" ]] || { printf '%s\n' 'Expected Aexus-Note.app bundle is missing.' >&2; exit 1; }
install -m 755 "$project_root/target/release/aexus" "$bundle/Contents/MacOS/aexus"
codesign --force --deep --sign - "$bundle"
codesign --verify --deep --strict "$bundle"

if [[ "$INSTALL_APP" -eq 1 ]]; then
  dest="/Applications/Aexus-Note.app"
  stage="$(mktemp -d -t aexus-note-install)"
  cleanup() { rm -rf "$stage"; }
  trap cleanup EXIT
  ditto "$bundle" "$stage/Aexus-Note.app"
  if [[ -e "$dest" ]]; then
    mv "$dest" "$stage/Aexus-Note.old.app"
  fi
  if ! mv "$stage/Aexus-Note.app" "$dest"; then
    if [[ -e "$stage/Aexus-Note.old.app" ]]; then
      mv "$stage/Aexus-Note.old.app" "$dest"
    fi
    exit 1
  fi
  mkdir -p "$HOME/.local/bin"
  ln -sfn "$dest/Contents/MacOS/aexus" "$HOME/.local/bin/aexus"
  touch "$dest"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$dest"
  codesign --verify --deep --strict "$dest"
  printf '%s\n' "$dest"
else
  printf '%s\n' "$bundle"
fi
