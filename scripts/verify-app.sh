#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${REPO_ROOT}"

APP_BUNDLE="/Applications/Aexus Notes.app"
DIAG_DIR="${HOME}/Library/Logs/DiagnosticReports"
MARKER_FILE="$(mktemp -t aexus-notes-verify)"
ICONSET_TMP_DIR="$(mktemp -d -t aexus-iconset-verify)"
LAUNCHED_BY_SCRIPT=0

cleanup() {
    rm -f "${MARKER_FILE}"
    rm -rf "${ICONSET_TMP_DIR}"
    if [[ "${LAUNCHED_BY_SCRIPT}" -eq 1 ]]; then
        if pgrep -x AexusNotesApp >/dev/null 2>&1; then
            osascript -e 'tell application "Aexus Notes" to quit' >/dev/null 2>&1 || true
            sleep 1
            if pgrep -x AexusNotesApp >/dev/null 2>&1; then
                killall AexusNotesApp >/dev/null 2>&1 || true
            fi
        fi
    fi
}
trap cleanup EXIT

check_crash_reports() {
    if [[ -d "${DIAG_DIR}" ]]; then
        local new_crashes
        new_crashes="$(find "${DIAG_DIR}" -maxdepth 2 -type f -name 'AexusNotesApp*' -newer "${MARKER_FILE}" 2>/dev/null || true)"
        if [[ -n "${new_crashes}" ]]; then
            echo "error: new crash report(s) detected in ${DIAG_DIR}:" >&2
            echo "${new_crashes}" >&2
            return 1
        fi
    fi
    return 0
}

echo "==> Step 1: Running Swift unit tests..."
swift test --parallel

echo "==> Step 2: Building, signing, and installing ${APP_BUNDLE}..."
"${REPO_ROOT}/scripts/build-app.sh" --no-relaunch

echo "==> Step 3: Validating installed app bundle..."
EXPECTED_ICON_PNGS=(
    "icon_16x16.png"
    "icon_16x16@2x.png"
    "icon_32x32.png"
    "icon_32x32@2x.png"
    "icon_128x128.png"
    "icon_128x128@2x.png"
    "icon_256x256.png"
    "icon_256x256@2x.png"
    "icon_512x512.png"
    "icon_512x512@2x.png"
)

if [[ ! -d "${APP_BUNDLE}" ]]; then
    echo "error: missing app bundle at ${APP_BUNDLE}" >&2
    exit 1
fi

bin_path="${APP_BUNDLE}/Contents/MacOS/AexusNotesApp"
icon_path="${APP_BUNDLE}/Contents/Resources/AppIcon.icns"

if [[ ! -x "${bin_path}" ]]; then
    echo "error: missing executable in ${APP_BUNDLE}" >&2
    exit 1
fi
if [[ ! -s "${icon_path}" ]]; then
    echo "error: missing or empty AppIcon.icns in ${APP_BUNDLE}" >&2
    exit 1
fi

for drawio_asset in \
    "Contents/Resources/drawio-webapp/index.html" \
    "Contents/Resources/drawio-webapp/js/app.min.js" \
    "Contents/Resources/drawio-webapp/js/bootstrap.js" \
    "Contents/Resources/drawio-webapp/js/PreConfig.js" \
    "Contents/Resources/drawio-webapp/js/PostConfig.js" \
    "Contents/Resources/drawio-webapp/js/stencils.min.js" \
    "Contents/Resources/drawio-webapp/js/extensions.min.js" \
    "Contents/Resources/drawio-webapp/math4/es5/startup.js"; do
    if [[ ! -s "${APP_BUNDLE}/${drawio_asset}" ]]; then
        echo "error: missing or empty bundled Draw.io asset ${drawio_asset} in ${APP_BUNDLE}" >&2
        exit 1
    fi
done
echo "Verified bundled offline Draw.io engine & Aexus bridge overlays in ${APP_BUNDLE}."

plutil -lint "${APP_BUNDLE}/Contents/Info.plist"
codesign --verify --deep --strict "${APP_BUNDLE}"

archs="$(lipo -archs "${bin_path}")"
if [[ ! " ${archs} " =~ " arm64 " ]]; then
    echo "error: expected arm64 architecture in ${bin_path}, found: ${archs}" >&2
    exit 1
fi
echo "Verified arm64 architecture (${APP_BUNDLE}): ${archs}"

lib_count=0
while IFS= read -r lib_path; do
    [[ -z "${lib_path}" ]] && continue
    lib_count=$((lib_count + 1))
    if [[ "${lib_path}" == @* ]] || [[ "${lib_path}" != /System/Library/* && "${lib_path}" != /usr/lib/* ]]; then
        echo "error: unexpected non-system or @rpath dependency in ${bin_path}: ${lib_path}" >&2
        exit 1
    fi
done < <(otool -L "${bin_path}" | sed -n '2,$s/^[[:space:]]*\(.*\) (compatibility version.*$/\1/p')
if [[ "${lib_count}" -eq 0 ]]; then
    echo "error: otool -L reported 0 linked libraries for ${bin_path}" >&2
    exit 1
fi
echo "Verified ${lib_count} linked system libraries via otool -L (${APP_BUNDLE})."

extracted_iconset="${ICONSET_TMP_DIR}/AppIcon.iconset"
rm -rf "${extracted_iconset}"
/usr/bin/iconutil -c iconset "${icon_path}" -o "${extracted_iconset}"
for png_name in "${EXPECTED_ICON_PNGS[@]}"; do
    if [[ ! -s "${extracted_iconset}/${png_name}" ]]; then
        echo "error: missing or empty ${png_name} in extracted iconset for ${icon_path}" >&2
        exit 1
    fi
done
echo "Verified all ${#EXPECTED_ICON_PNGS[@]} iconset PNGs via iconutil (${APP_BUNDLE})."

echo "==> Step 4: Checking zero-residual repository policy..."
if [[ ! -d "/Applications/Aexus Notes.app" ]]; then
    echo "error: expected /Applications/Aexus Notes.app to exist" >&2
    exit 1
fi
if [[ -e "${REPO_ROOT}/Aexus Notes.app" ]]; then
    echo "error: stale repo-root bundle found at ${REPO_ROOT}/Aexus Notes.app" >&2
    exit 1
fi
if [[ -e "${REPO_ROOT}/.build" || -e "${REPO_ROOT}/build" ]]; then
    echo "error: expected ${REPO_ROOT}/.build and ${REPO_ROOT}/build to be cleaned after packaging" >&2
    exit 1
fi
echo "Verified /Applications/Aexus Notes.app installed with zero residual repo bundle, .build, or build directories."

echo "==> Step 5: Launch smoke test..."
touch "${MARKER_FILE}"
open -n "${APP_BUNDLE}"
LAUNCHED_BY_SCRIPT=1

sleep 4

if ! pgrep -x AexusNotesApp >/dev/null 2>&1; then
    echo "error: AexusNotesApp process is not running 4 seconds after launch" >&2
    check_crash_reports || true
    exit 1
fi
echo "Confirmed AexusNotesApp is running (PID(s): $(pgrep -x AexusNotesApp | tr '\n' ' ' | sed 's/ $//'))."

check_crash_reports
echo "No new crash reports detected in ${DIAG_DIR}."

echo "==> Step 6: Checking window count via osascript (best-effort)..."
set +e
WIN_OUTPUT="$(osascript -e 'tell application "System Events" to tell process "Aexus Notes" to count windows' 2>&1)"
WIN_STATUS=$?
if [[ ${WIN_STATUS} -ne 0 ]]; then
    WIN_OUTPUT_ALT="$(osascript -e 'tell application "System Events" to tell process "AexusNotesApp" to count windows' 2>&1)"
    WIN_STATUS_ALT=$?
    if [[ ${WIN_STATUS_ALT} -eq 0 ]]; then
        WIN_OUTPUT="${WIN_OUTPUT_ALT}"
        WIN_STATUS=0
    fi
fi
set -e
if [[ ${WIN_STATUS} -eq 0 ]]; then
    echo "Window count check succeeded: ${WIN_OUTPUT} window(s) open."
else
    echo "Note: osascript window check tolerated non-zero exit (${WIN_STATUS}); macOS Accessibility/Automation access may be restricted: ${WIN_OUTPUT}"
fi

echo "==> Step 7: Terminating Aexus Notes cleanly..."
osascript -e 'tell application "Aexus Notes" to quit' >/dev/null 2>&1 || true
for _ in 1 2 3 4 5; do
    if ! pgrep -x AexusNotesApp >/dev/null 2>&1; then
        break
    fi
    sleep 0.4
done
if pgrep -x AexusNotesApp >/dev/null 2>&1; then
    echo "osascript quit timed out; using killall AexusNotesApp fallback..."
    killall AexusNotesApp >/dev/null 2>&1 || true
    sleep 0.5
fi
LAUNCHED_BY_SCRIPT=0

echo "==> Verification passed!"
