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

if [[ -x "$project_root/node_modules/.bin/tauri" ]]; then
  "$project_root/node_modules/.bin/tauri" build --bundles app -- --locked
else
  npx tauri build --bundles app -- --locked
fi

bundle="$project_root/target/release/bundle/macos/Aexus-Note.app"
[[ -d "$bundle/Contents/MacOS" ]] || { printf '%s\n' 'Expected Aexus-Note.app bundle is missing.' >&2; exit 1; }
install -m 755 "$project_root/target/release/aexus" "$bundle/Contents/MacOS/aexus"
codesign --force --deep --sign - "$bundle"
codesign --verify --deep --strict "$bundle"

verify_bundle_versions() {
  local app_path="$1"
  local plist="$app_path/Contents/Info.plist"
  local cli_bin="$app_path/Contents/MacOS/aexus"
  [[ -f "$plist" ]] || { printf 'Missing Info.plist at %s\n' "$plist" >&2; exit 1; }
  [[ -x "$cli_bin" ]] || { printf 'Missing executable CLI at %s\n' "$cli_bin" >&2; exit 1; }
  local plist_ver
  plist_ver="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")"
  local cli_ver_output
  cli_ver_output="$("$cli_bin" --version)"
  if [[ -z "$plist_ver" || "$cli_ver_output" != *"$plist_ver"* ]]; then
    printf 'Version mismatch: Info.plist=%s vs aexus --version="%s"\n' "$plist_ver" "$cli_ver_output" >&2
    exit 1
  fi
  printf 'Verified %s (Info.plist=%s, cli=%s)\n' "$app_path" "$plist_ver" "$cli_ver_output" >&2
}

if [[ "$INSTALL_APP" -eq 1 ]]; then
  dest="/Applications/Aexus-Note.app"
  if pgrep -x "Aexus-Note" >/dev/null 2>&1; then
    printf 'Notice: Aexus-Note is currently running; replacing %s in place (restart the app to load the new version).\n' "$dest" >&2
  fi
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
  verify_bundle_versions "$dest"
  "$HOME/.local/bin/aexus" --version >/dev/null
  printf '%s\n' "$dest"
else
  verify_bundle_versions "$bundle"
  printf '%s\n' "$bundle"
fi
