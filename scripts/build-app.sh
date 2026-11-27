#!/usr/bin/env bash
set -euo pipefail

SKIP_TESTS=0
KEEP_BUILD=0
NO_RELAUNCH=0
for arg in "$@"; do
    case "${arg}" in
        --skip-tests)
            SKIP_TESTS=1
            ;;
        --keep-build|--keep-cache)
            KEEP_BUILD=1
            ;;
        --no-relaunch)
            NO_RELAUNCH=1
            ;;
        *)
            echo "error: unknown argument: ${arg}" >&2
            echo "usage: $0 [--skip-tests] [--keep-build] [--no-relaunch]" >&2
            exit 1
            ;;
    esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${REPO_ROOT}"

ICON_SCRIPT="${REPO_ROOT}/scripts/generate-icon.swift"
ICON_PATH="${REPO_ROOT}/Resources/AppIcon.icns"
INFO_PLIST="${REPO_ROOT}/Resources/Info.plist"
ENTITLEMENTS="${REPO_ROOT}/Resources/AexusNotes.entitlements"
DRAWIO_WEBAPP_DIR="${REPO_ROOT}/Resources/drawio-webapp"
DRAWIO_EXTRACT_SCRIPT="${REPO_ROOT}/scripts/extract-drawio-webapp.py"
DEST_APP="/Applications/Aexus Notes.app"
REPO_ROOT_APP="${REPO_ROOT}/Aexus Notes.app"
USER_APP="${HOME}/Applications/Aexus Notes.app"
STAGE_DIR="$(mktemp -d -t aexus-notes-stage)"

cleanup() {
    rm -rf "${STAGE_DIR}"
}
trap cleanup EXIT

if [[ "${SKIP_TESTS}" -eq 0 ]]; then
    echo "==> Running unit tests..."
    swift test --parallel
fi

if [[ ! -f "${ICON_PATH}" || "${ICON_SCRIPT}" -nt "${ICON_PATH}" ]]; then
    echo "==> Generating Resources/AppIcon.icns..."
    swift "${ICON_SCRIPT}"
fi

echo "==> Validating Info.plist and entitlements..."
plutil -lint "${INFO_PLIST}"
plutil -lint "${ENTITLEMENTS}"

echo "==> Building AexusNotesApp (release, arm64)..."
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
BINARY_PATH="${BIN_DIR}/AexusNotesApp"
if [[ ! -x "${BINARY_PATH}" ]]; then
    echo "error: expected built binary at ${BINARY_PATH}" >&2
    exit 1
fi

STAGED_APP="${STAGE_DIR}/Aexus Notes.app"

echo "==> Assembling staged app bundle..."
mkdir -p "${STAGED_APP}/Contents/MacOS" "${STAGED_APP}/Contents/Resources"
cp "${BINARY_PATH}" "${STAGED_APP}/Contents/MacOS/AexusNotesApp"
chmod +x "${STAGED_APP}/Contents/MacOS/AexusNotesApp"
cp "${INFO_PLIST}" "${STAGED_APP}/Contents/Info.plist"
cp "${ICON_PATH}" "${STAGED_APP}/Contents/Resources/AppIcon.icns"
if [[ -f "${DRAWIO_EXTRACT_SCRIPT}" ]]; then
    echo "==> Syncing offline draw.io webapp & Aexus bridge overlays..."
    python3 "${DRAWIO_EXTRACT_SCRIPT}"
fi
if [[ -d "${DRAWIO_WEBAPP_DIR}" ]]; then
    echo "==> Bundling offline draw.io engine into app Resources..."
    ditto "${DRAWIO_WEBAPP_DIR}" "${STAGED_APP}/Contents/Resources/drawio-webapp"
fi
printf 'APPL????' > "${STAGED_APP}/Contents/PkgInfo"

echo "==> Ad-hoc codesigning staged bundle..."
codesign --force --deep --sign - --entitlements "${ENTITLEMENTS}" "${STAGED_APP}"

echo "==> Verifying staged code signature..."
codesign --verify --deep --strict "${STAGED_APP}"

quit_running_app_safely() {
    if ! pgrep -x AexusNotesApp >/dev/null 2>&1; then
        return 0
    fi
    echo "==> Gracefully quitting running Aexus Notes so pending edits flush safely..."
    swift -e 'import AppKit; for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.aexus.notes") { _ = app.terminate() }' >/dev/null 2>&1 || true

    local waited=0
    while pgrep -x AexusNotesApp >/dev/null 2>&1 && [[ "${waited}" -lt 20 ]]; do
        sleep 0.2
        waited=$((waited + 1))
    done

    if pgrep -x AexusNotesApp >/dev/null 2>&1; then
        echo "==> Sending SIGTERM for autosave flush..."
        pkill -TERM -x AexusNotesApp >/dev/null 2>&1 || true
        waited=0
        while pgrep -x AexusNotesApp >/dev/null 2>&1 && [[ "${waited}" -lt 15 ]]; do
            sleep 0.2
            waited=$((waited + 1))
        done
    fi

    if pgrep -x AexusNotesApp >/dev/null 2>&1; then
        echo "==> Force-quitting unresponsive AexusNotesApp..."
        pkill -KILL -x AexusNotesApp >/dev/null 2>&1 || true
        sleep 0.3
    fi
}

quit_running_app_safely

echo "==> Installing staged bundle to ${DEST_APP}..."
rm -rf "${DEST_APP}"
ditto "${STAGED_APP}" "${DEST_APP}"

echo "==> Verifying installed code signature..."
codesign --verify --deep --strict "${DEST_APP}"

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "${LSREGISTER}" ]]; then
    echo "==> Registering ${DEST_APP} with LaunchServices..."
    "${LSREGISTER}" -f "${DEST_APP}" >/dev/null 2>&1 || true
fi

echo "==> Repointing Dock icon to ${DEST_APP} (if present)..."
python3 - <<'PY'
import os, plistlib, subprocess, tempfile

export_proc = subprocess.run(
    ["defaults", "export", "com.apple.dock", "-"],
    capture_output=True,
    check=False,
)
if export_proc.returncode != 0 or not export_proc.stdout:
    raise SystemExit(0)

data = plistlib.loads(export_proc.stdout)

old_urls = {
    "file:///Users/djf/develop/CS/Aexus-Notes/Aexus%20Notes.app/",
    "file:///Users/djf/develop/CS/Aexus-Notes/Aexus%20Notes.app",
    f"file://{os.path.expanduser('~/Applications/Aexus%20Notes.app/')}",
    f"file://{os.path.expanduser('~/Applications/Aexus%20Notes.app')}",
}
target_url = "file:///Applications/Aexus%20Notes.app/"
changed = False

for entry in data.get("persistent-apps", []):
    tile = entry.get("tile-data", {})
    file_data = tile.get("file-data", {})
    url = file_data.get("_CFURLString", "")
    if url in old_urls:
        file_data["_CFURLString"] = target_url
        tile.pop("book", None)
        changed = True

if changed:
    with tempfile.NamedTemporaryFile(suffix=".plist", delete=False) as tmp:
        plistlib.dump(data, tmp, fmt=plistlib.FMT_BINARY)
        tmp_path = tmp.name
    try:
        subprocess.run(["defaults", "import", "com.apple.dock", tmp_path], check=True)
    finally:
        if os.path.exists(tmp_path):
            os.remove(tmp_path)
    subprocess.run(["killall", "Dock"], check=False)
    print("    Updated Dock plist entry to file:///Applications/Aexus%20Notes.app/ via defaults import")
else:
    print("    Dock plist already up to date.")
PY

echo "==> Cleaning old repo/user app bundles and build directories..."
rm -rf "${REPO_ROOT_APP}" "${USER_APP}" "${REPO_ROOT}/build"
find "${REPO_ROOT}" -maxdepth 3 -name "*.app" -prune -exec rm -rf {} +

if [[ "${KEEP_BUILD}" -eq 0 ]]; then
    echo "==> Cleaning SwiftPM .build intermediate cache..."
    rm -rf "${REPO_ROOT}/.build"
fi

if [[ "${NO_RELAUNCH}" -eq 0 ]]; then
    echo "==> Launching updated ${DEST_APP}..."
    open "${DEST_APP}"
fi

echo "==> Build & install succeeded:"
echo "    - ${DEST_APP}"
