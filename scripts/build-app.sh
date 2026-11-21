#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${REPO_ROOT}"

ICON_SCRIPT="${REPO_ROOT}/scripts/generate-icon.swift"
ICON_PATH="${REPO_ROOT}/Resources/AppIcon.icns"
INFO_PLIST="${REPO_ROOT}/Resources/Info.plist"
ENTITLEMENTS="${REPO_ROOT}/Resources/AexusNotes.entitlements"

if [[ ! -f "${ICON_PATH}" ]]; then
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

BUILD_DIR="${REPO_ROOT}/build"
BUILD_APP="${BUILD_DIR}/Aexus Notes.app"
ROOT_APP="${REPO_ROOT}/Aexus Notes.app"

echo "==> Assembling app bundle at ${BUILD_APP}..."
rm -rf "${BUILD_APP}"
mkdir -p "${BUILD_APP}/Contents/MacOS" "${BUILD_APP}/Contents/Resources"

cp "${BINARY_PATH}" "${BUILD_APP}/Contents/MacOS/AexusNotesApp"
chmod +x "${BUILD_APP}/Contents/MacOS/AexusNotesApp"
cp "${INFO_PLIST}" "${BUILD_APP}/Contents/Info.plist"
cp "${ICON_PATH}" "${BUILD_APP}/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "${BUILD_APP}/Contents/PkgInfo"

echo "==> Ad-hoc codesigning ${BUILD_APP}..."
codesign --force --deep --sign - --entitlements "${ENTITLEMENTS}" "${BUILD_APP}"

echo "==> Copying bundle to ${ROOT_APP}..."
rm -rf "${ROOT_APP}"
ditto "${BUILD_APP}" "${ROOT_APP}"

echo "==> Verifying code signatures..."
codesign --verify --deep --strict "${BUILD_APP}"
codesign --verify --deep --strict "${ROOT_APP}"

echo "==> Build succeeded:"
echo "    - ${BUILD_APP}"
echo "    - ${ROOT_APP}"
