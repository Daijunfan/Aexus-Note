#!/usr/bin/env bash
set -euo pipefail

SOURCE_APP="${1:-/Applications/Aexus-Note.app}"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${SOURCE_APP}/Contents/Info.plist")"
ARCH="$(lipo -archs "${SOURCE_APP}/Contents/MacOS/AexusNotesApp" | tr ' ' '-')"
OUTPUT_DMG="${2:-/tmp/Aexus-Note-${VERSION}-${ARCH}.dmg}"

if [[ ! -d "${SOURCE_APP}" ]]; then
    echo "error: app bundle not found at ${SOURCE_APP}" >&2
    exit 1
fi

STAGE_DIR="$(mktemp -d -t aexus-notes-dmg)"
cleanup() {
    rm -rf "${STAGE_DIR}"
}
trap cleanup EXIT

mkdir -p "$(dirname "${OUTPUT_DMG}")"
echo "==> Staging ${SOURCE_APP} for DMG packaging..."
ditto "${SOURCE_APP}" "${STAGE_DIR}/Aexus-Note.app"
ln -s /Applications "${STAGE_DIR}/Applications"

echo "==> Creating compressed disk image at ${OUTPUT_DMG}..."
/usr/bin/hdiutil create \
    -volname "Aexus-Note" \
    -srcfolder "${STAGE_DIR}" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "${OUTPUT_DMG}" >/dev/null

echo "==> Verifying disk image integrity..."
/usr/bin/hdiutil verify "${OUTPUT_DMG}" >/dev/null

echo "==> DMG ready:"
ls -lh "${OUTPUT_DMG}"
shasum -a 256 "${OUTPUT_DMG}"
