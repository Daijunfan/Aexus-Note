#!/usr/bin/env bash
set -euo pipefail
unset AEXUS_DISTRIBUTION_ENGINE_ONLY

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${REPO_ROOT}"

APP_BUNDLE="/Applications/Aexus-Note.app"
DIAG_DIR="${HOME}/Library/Logs/DiagnosticReports"
MARKER_FILE="$(mktemp -t aexus-notes-verify)"
ICONSET_TMP_DIR="$(mktemp -d -t aexus-iconset-verify)"
VERIFY_TMP_DIR="$(mktemp -d -t aexus-headless-verify)"

cleanup() {
    rm -f "${MARKER_FILE}"
    rm -rf "${ICONSET_TMP_DIR}" "${VERIFY_TMP_DIR}"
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
swift test --parallel --num-workers "${AEXUS_TEST_WORKERS:-2}"

echo "==> Step 2: Building, signing, and installing ${APP_BUNDLE} (--no-relaunch)..."
"${REPO_ROOT}/scripts/build-app.sh" --skip-tests --no-relaunch

echo "==> Step 3: Validating installed app bundle & CLI..."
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
cli_path="${APP_BUNDLE}/Contents/MacOS/aexus"
icon_path="${APP_BUNDLE}/Contents/Resources/AppIcon.icns"

if [[ ! -x "${bin_path}" ]]; then
    echo "error: missing executable in ${APP_BUNDLE}" >&2
    exit 1
fi
if [[ ! -x "${cli_path}" ]]; then
    echo "error: missing aexus CLI executable in ${APP_BUNDLE}" >&2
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

python3 "${REPO_ROOT}/scripts/verify-engine-linkage.py" "${APP_BUNDLE}"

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
if [[ ! -d "/Applications/Aexus-Note.app" ]]; then
    echo "error: expected /Applications/Aexus-Note.app to exist" >&2
    exit 1
fi
if [[ -e "${REPO_ROOT}/Aexus-Note.app" || -e "${REPO_ROOT}/Aexus Notes.app" ]]; then
    echo "error: stale repo-root bundle found in ${REPO_ROOT}" >&2
    exit 1
fi
if [[ -e "${REPO_ROOT}/.build" || -e "${REPO_ROOT}/build" ]]; then
    echo "error: expected ${REPO_ROOT}/.build and ${REPO_ROOT}/build to be cleaned after packaging" >&2
    exit 1
fi
echo "Verified /Applications/Aexus-Note.app installed with zero residual repo bundle, .build, or build directories."

echo "==> Step 5: Headless isolated-DB aexus CLI smoke checks..."
touch "${MARKER_FILE}"
SMOKE_DB="${VERIFY_TMP_DIR}/smoke.sqlite"
SMOKE_ATTACHMENTS="${VERIFY_TMP_DIR}/attachments"
mkdir -p "${SMOKE_ATTACHMENTS}"

CLI_LINK="${HOME}/.local/bin/aexus"
if [[ ! -L "${CLI_LINK}" || ! -x "${CLI_LINK}" ]]; then
    echo "error: missing or non-executable installed CLI symlink at ${CLI_LINK}" >&2
    exit 1
fi
if [[ "$(readlink "${CLI_LINK}")" != "${cli_path}" ]]; then
    echo "error: installed CLI symlink does not target ${cli_path}" >&2
    exit 1
fi
AEXUS_DB_PATH="${SMOKE_DB}" AEXUS_ATTACHMENTS_DIR="${SMOKE_ATTACHMENTS}" "${CLI_LINK}" status --json >/dev/null
AEXUS_DB_PATH="${SMOKE_DB}" AEXUS_ATTACHMENTS_DIR="${SMOKE_ATTACHMENTS}" "${CLI_LINK}" doctor --json >/dev/null
AEXUS_DB_PATH="${SMOKE_DB}" AEXUS_ATTACHMENTS_DIR="${SMOKE_ATTACHMENTS}" "${CLI_LINK}" note create --title "Headless Smoke Note" --body "M2 isolated CLI verification" --json >/dev/null
SEARCH_OUT="$(AEXUS_DB_PATH="${SMOKE_DB}" AEXUS_ATTACHMENTS_DIR="${SMOKE_ATTACHMENTS}" "${CLI_LINK}" search "Headless Smoke" --json)"
if [[ "${SEARCH_OUT}" != *"Headless Smoke Note"* ]]; then
    echo "error: aexus CLI search smoke check did not return created note" >&2
    exit 1
fi
echo "Confirmed isolated-DB aexus CLI smoke checks passed."

echo "==> Step 6: Running static UI consistency audit..."
python3 "${REPO_ROOT}/scripts/ui-consistency-audit.py" --repo "${REPO_ROOT}" --output "${VERIFY_TMP_DIR}/ui_audit.md" --json > "${VERIFY_TMP_DIR}/ui_audit.json"
python3 - "${VERIFY_TMP_DIR}/ui_audit.json" <<'PY'
import json, sys
report = json.load(open(sys.argv[1]))
print(json.dumps(report, indent=2))
if report.get("total_issues") != 0:
    raise SystemExit("error: static UI consistency audit reported issues")
PY

echo "==> Step 7: Running 100% headless OffscreenVisualAudit (AEXUS_NO_ACTIVATE=1, zero desktop windows)..."
OFFSCREEN_SCRATCH="${VERIFY_TMP_DIR}/swift-scratch"
OFFSCREEN_OUT="${VERIFY_TMP_DIR}/offscreen-audit"
mkdir -p "${OFFSCREEN_OUT}"
OFFSCREEN_PACKAGE="${VERIFY_TMP_DIR}/distribution"
python3 "${REPO_ROOT}/scripts/prepare-distribution-package.py" --repo "${REPO_ROOT}" --output "${OFFSCREEN_PACKAGE}" >/dev/null
AEXUS_DISTRIBUTION_ENGINE_ONLY=1 swift build --package-path "${OFFSCREEN_PACKAGE}" --scratch-path "${OFFSCREEN_SCRATCH}" -c debug
DEBUG_BIN_DIR="$(AEXUS_DISTRIBUTION_ENGINE_ONLY=1 swift build --package-path "${OFFSCREEN_PACKAGE}" --scratch-path "${OFFSCREEN_SCRATCH}" -c debug --show-bin-path)"
DEBUG_AUDIT_APP="${VERIFY_TMP_DIR}/Aexus Audit.app"
mkdir -p "${DEBUG_AUDIT_APP}/Contents/MacOS" "${DEBUG_AUDIT_APP}/Contents/Frameworks"
cp "${DEBUG_BIN_DIR}/AexusNotesApp" "${DEBUG_AUDIT_APP}/Contents/MacOS/AexusNotesApp"
cp "${DEBUG_BIN_DIR}/aexus" "${DEBUG_AUDIT_APP}/Contents/MacOS/aexus"
cp "${DEBUG_BIN_DIR}/libAexusEngine.dylib" "${DEBUG_AUDIT_APP}/Contents/Frameworks/libAexusEngine.dylib"
cp "${APP_BUNDLE}/Contents/Info.plist" "${DEBUG_AUDIT_APP}/Contents/Info.plist"
ditto "${APP_BUNDLE}/Contents/Resources" "${DEBUG_AUDIT_APP}/Contents/Resources"
python3 "${REPO_ROOT}/scripts/verify-engine-linkage.py" "${DEBUG_AUDIT_APP}" --normalize-runpaths --link-directory "${DEBUG_BIN_DIR}"
codesign --force --sign - "${DEBUG_AUDIT_APP}/Contents/Frameworks/libAexusEngine.dylib"
codesign --force --deep --sign - --entitlements "${REPO_ROOT}/Resources/AexusNotes.entitlements" "${DEBUG_AUDIT_APP}"
DEBUG_APP_BIN="${DEBUG_AUDIT_APP}/Contents/MacOS/AexusNotesApp"

python3 - "${DEBUG_APP_BIN}" "${OFFSCREEN_OUT}" "${SMOKE_DB}" "${SMOKE_ATTACHMENTS}" <<'PY'
import os
import subprocess
import sys

# Same selector policy as scripts/acceptance/lib/offscreen_audit.py.
env = os.environ.copy()
for key in tuple(env):
    if key.startswith(("AEXUS_AUDIT_", "AEXUS_APPSTATE_BENCH_")) or key in {
        "AEXUS_FUSION_AUDIT_DIR", "AEXUS_COMMERCIAL_AUDIT_DIR",
        "AEXUS_PAGE_LIBRARY_AUDIT_DB",
    }:
        env.pop(key, None)
env.update({
    "AEXUS_NO_ACTIVATE": "1",
    "AEXUS_DB_PATH": sys.argv[3],
    "AEXUS_ATTACHMENTS_DIR": sys.argv[4],
    "AEXUS_AUDIT_SIZES": "1440x900,1220x780,1050x700,860x540",
    "AEXUS_AUDIT_DIR": sys.argv[2],
})
result = subprocess.run([sys.argv[1]], env=env, capture_output=True, text=True, check=False)
if result.returncode != 0 or "OFFSCREEN_VISUAL_AUDIT_DONE" not in result.stdout:
    sys.stderr.write(result.stdout)
    sys.stderr.write(result.stderr)
    raise SystemExit(result.returncode or "error: requested standard offscreen audit did not complete")
PY

png_count=0
for png_file in "${OFFSCREEN_OUT}"/*.png; do
    [[ -e "${png_file}" ]] || continue
    png_size="$(stat -f%z "${png_file}")"
    if [[ "${png_size}" -le 4096 ]]; then
        echo "error: offscreen PNG too small (${png_size} bytes): ${png_file}" >&2
        exit 1
    fi
    png_count=$((png_count + 1))
done
if [[ "${png_count}" -ne 26 ]]; then
    echo "error: expected all 26 offscreen audit PNGs, found ${png_count}" >&2
    exit 1
fi
echo "Verified ${png_count} non-empty headless offscreen PNGs in temp audit dir."

check_crash_reports
echo "No new crash reports detected in ${DIAG_DIR}."

echo "==> Headless verification passed!"
