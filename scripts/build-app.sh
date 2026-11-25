#!/usr/bin/env bash
set -euo pipefail

KEEP_CACHE=0
NO_RELAUNCH=0
for arg in "$@"; do
    case "${arg}" in
        --keep-cache)
            KEEP_CACHE=1
            ;;
        --no-relaunch)
            NO_RELAUNCH=1
            ;;
        *)
            echo "error: unknown argument: ${arg}" >&2
            echo "usage: $0 [--keep-cache] [--no-relaunch]" >&2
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
STAGE_DIR="$(mktemp -d -t aexus-notes-stage)"

cleanup() {
    rm -rf "${STAGE_DIR}"
}
trap cleanup EXIT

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
ROOT_APP="${REPO_ROOT}/Aexus Notes.app"

echo "==> Assembling app bundle..."
mkdir -p "${STAGED_APP}/Contents/MacOS" "${STAGED_APP}/Contents/Resources"
cp "${BINARY_PATH}" "${STAGED_APP}/Contents/MacOS/AexusNotesApp"
chmod +x "${STAGED_APP}/Contents/MacOS/AexusNotesApp"
cp "${INFO_PLIST}" "${STAGED_APP}/Contents/Info.plist"
cp "${ICON_PATH}" "${STAGED_APP}/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "${STAGED_APP}/Contents/PkgInfo"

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

echo "==> Cleaning old app bundles and duplicate build directory..."
rm -rf "${REPO_ROOT}/build"
find "${REPO_ROOT}" -maxdepth 3 -name "*.app" -prune -exec rm -rf {} +

echo "==> Installing latest bundle to ${ROOT_APP}..."
ditto "${STAGED_APP}" "${ROOT_APP}"

echo "==> Ad-hoc codesigning ${ROOT_APP}..."
codesign --force --deep --sign - --entitlements "${ENTITLEMENTS}" "${ROOT_APP}"

echo "==> Verifying code signature..."
codesign --verify --deep --strict "${ROOT_APP}"

if [[ "${KEEP_CACHE}" -eq 0 ]]; then
    echo "==> Cleaning SwiftPM .build intermediate cache to reclaim disk space..."
    rm -rf "${REPO_ROOT}/.build"
fi

if [[ "${NO_RELAUNCH}" -eq 0 ]]; then
    echo "==> Launching updated ${ROOT_APP}..."
    open "${ROOT_APP}"
fi

echo "==> Build succeeded (single clean app bundle):"
echo "    - ${ROOT_APP}"
