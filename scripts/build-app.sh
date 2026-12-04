#!/usr/bin/env bash
set -euo pipefail
# Normal tests always use the complete developer graph.
unset AEXUS_DISTRIBUTION_ENGINE_ONLY

SKIP_TESTS=0
KEEP_BUILD=0
NO_RELAUNCH=0
REPOINT_DOCK=0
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
        --repoint-dock)
            REPOINT_DOCK=1
            ;;
        *)
            echo "error: unknown argument: ${arg}" >&2
            echo "usage: $0 [--skip-tests] [--keep-build] [--no-relaunch] [--repoint-dock]" >&2
            exit 1
            ;;
    esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${REPO_ROOT}"

ICON_SCRIPT="${REPO_ROOT}/scripts/generate-icon.swift"
ICON_SOURCE="${REPO_ROOT}/Resources/AppIconSource.jpeg"
ICON_PATH="${REPO_ROOT}/Resources/AppIcon.icns"
INFO_PLIST="${REPO_ROOT}/Resources/Info.plist"
ENTITLEMENTS="${REPO_ROOT}/Resources/AexusNotes.entitlements"
DRAWIO_WEBAPP_DIR="${REPO_ROOT}/Resources/drawio-webapp"
DRAWIO_EXTRACT_SCRIPT="${REPO_ROOT}/scripts/extract-drawio-webapp.py"
DEST_APP="/Applications/Aexus-Note.app"
REPO_ROOT_APP="${REPO_ROOT}/Aexus-Note.app"
USER_APP="${HOME}/Applications/Aexus-Note.app"
STAGE_DIR="$(mktemp -d -t aexus-notes-stage)"

cleanup() {
    rm -rf "${STAGE_DIR}"
}
trap cleanup EXIT

# Optional caller-owned final evidence; keep it outside every cleanup destination.
BUILD_EVIDENCE_DIR=""
if [[ -n "${AEXUS_BUILD_EVIDENCE_DIR:-}" ]]; then
    BUILD_EVIDENCE_DIR="$(python3 - "${AEXUS_BUILD_EVIDENCE_DIR}" "${REPO_ROOT}" "${STAGE_DIR}" "${DEST_APP}" "${USER_APP}" "${REPO_ROOT_APP}" <<'PY'
import sys
from pathlib import Path
candidate = Path(sys.argv[1])
if not candidate.is_absolute():
    raise SystemExit("error: AEXUS_BUILD_EVIDENCE_DIR must be an absolute persistent path")
candidate = candidate.resolve()
repo = Path(sys.argv[2]).resolve()
blocked = [repo / name for name in (".build", "build", "Discussion", "Discussion_V2")]
blocked += [Path(value).resolve() for value in sys.argv[3:]]
if any(candidate == root or root in candidate.parents for root in blocked):
    raise SystemExit("error: AEXUS_BUILD_EVIDENCE_DIR is inside a packaging/final cleanup directory")
candidate.mkdir(parents=True, exist_ok=True)
print(candidate)
PY
)"
fi

if [[ "${SKIP_TESTS}" -eq 0 ]]; then
    echo "==> Running unit tests..."
    swift test --parallel --num-workers "${AEXUS_TEST_WORKERS:-2}"
fi

if [[ ! -f "${ICON_PATH}" || "${ICON_SCRIPT}" -nt "${ICON_PATH}" || ( -f "${ICON_SOURCE}" && "${ICON_SOURCE}" -nt "${ICON_PATH}" ) ]]; then
    echo "==> Generating Resources/AppIcon.icns..."
    swift "${ICON_SCRIPT}"
fi

echo "==> Validating Info.plist and entitlements..."
plutil -lint "${INFO_PLIST}"
plutil -lint "${ENTITLEMENTS}"

echo "==> Building GUI and CLI with one shared Core/Graph engine (release, arm64)..."
DIST_PACKAGE="${STAGE_DIR}/distribution"
DIST_BUILD="${REPO_ROOT}/.build/distribution"
python3 "${REPO_ROOT}/scripts/prepare-distribution-package.py" --repo "${REPO_ROOT}" --output "${DIST_PACKAGE}" >/dev/null
AEXUS_DISTRIBUTION_ENGINE_ONLY=1 swift build --package-path "${DIST_PACKAGE}" --scratch-path "${DIST_BUILD}" -c release

BIN_DIR="$(AEXUS_DISTRIBUTION_ENGINE_ONLY=1 swift build --package-path "${DIST_PACKAGE}" --scratch-path "${DIST_BUILD}" -c release --show-bin-path)"
BINARY_PATH="${BIN_DIR}/AexusNotesApp"
CLI_BINARY_PATH="${BIN_DIR}/aexus"
ENGINE_BINARY_PATH="${BIN_DIR}/libAexusEngine.dylib"
if [[ ! -s "${ENGINE_BINARY_PATH}" ]]; then
    echo "error: expected shared engine at ${ENGINE_BINARY_PATH}" >&2
    exit 1
fi
if [[ ! -x "${BINARY_PATH}" ]]; then
    echo "error: expected built binary at ${BINARY_PATH}" >&2
    exit 1
fi
if [[ ! -x "${CLI_BINARY_PATH}" ]]; then
    echo "error: expected built CLI binary at ${CLI_BINARY_PATH}" >&2
    exit 1
fi

STAGED_APP="${STAGE_DIR}/Aexus-Note.app"

echo "==> Assembling staged app bundle..."
mkdir -p "${STAGED_APP}/Contents/MacOS" "${STAGED_APP}/Contents/Resources" "${STAGED_APP}/Contents/Frameworks"
cp "${BINARY_PATH}" "${STAGED_APP}/Contents/MacOS/AexusNotesApp"
chmod +x "${STAGED_APP}/Contents/MacOS/AexusNotesApp"
cp "${CLI_BINARY_PATH}" "${STAGED_APP}/Contents/MacOS/aexus"
chmod +x "${STAGED_APP}/Contents/MacOS/aexus"
cp "${ENGINE_BINARY_PATH}" "${STAGED_APP}/Contents/Frameworks/libAexusEngine.dylib"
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

echo "==> Verifying shared linkage and removing build-only runpaths..."
python3 "${REPO_ROOT}/scripts/verify-engine-linkage.py" "${STAGED_APP}" --normalize-runpaths --link-directory "${BIN_DIR}"

echo "==> Removing non-runtime debug and local symbols from staged release binaries..."
/usr/bin/strip -S -x "${STAGED_APP}/Contents/MacOS/AexusNotesApp" "${STAGED_APP}/Contents/MacOS/aexus" "${STAGED_APP}/Contents/Frameworks/libAexusEngine.dylib"

echo "==> Ad-hoc codesigning staged bundle..."
codesign --force --sign - "${STAGED_APP}/Contents/Frameworks/libAexusEngine.dylib"
codesign --force --deep --sign - --entitlements "${ENTITLEMENTS}" "${STAGED_APP}"

echo "==> Verifying staged code signature..."
codesign --verify --deep --strict "${STAGED_APP}"

# Freeze the exact replacement/cleanup set once, after staged verification.
# Never discover additional deletion targets after graceful quiescence.
CLEANUP_MANIFEST="${STAGE_DIR}/cleanup-candidates.json"
CLEANUP_PATHS_FILE="${STAGE_DIR}/cleanup-candidates.paths0"
python3 - "${REPO_ROOT}" "${DEST_APP}" "${USER_APP}" "${KEEP_BUILD}" "${STAGE_DIR}" "${BUILD_EVIDENCE_DIR}" > "${CLEANUP_PATHS_FILE}" <<'PY'
import json
import os
import sys
from pathlib import Path

repo = Path(sys.argv[1]).resolve()
stage = Path(sys.argv[5]).resolve()
names = {"Aexus-Note.app", "Aexus Notes.app", "AexusNotes.app", "AexusNotesApp.app"}
cleanup_trees = [repo / "build"]
if sys.argv[4] == "0":
    cleanup_trees.append(repo / ".build")
candidates = set()

def removal_path(path):
    absolute = Path(os.path.abspath(path))
    return absolute.parent.resolve() / absolute.name

def add(path):
    path = removal_path(path)
    if path != stage and stage not in path.parents:
        candidates.add(str(path))

def scan_error(error):
    raise error

def collect_bundles(root, max_depth=None):
    # A final symlink is an unlink-only candidate; never scan its target.
    if root.is_symlink() or not root.is_dir():
        return
    for directory, subdirs, files in os.walk(root, followlinks=False, onerror=scan_error):
        current = Path(directory)
        if current == stage or stage in current.parents:
            subdirs[:] = []
            continue
        depth = len(current.relative_to(root).parts)
        for name in sorted(subdirs + files):
            if name in names:
                add(current / name)
        subdirs[:] = [
            name for name in sorted(subdirs)
            if name not in names and not (current / name).is_symlink()
            and current / name != stage
        ]
        if max_depth is not None and depth + 1 >= max_depth:
            subdirs[:] = []

for explicit in (
    sys.argv[2],
    sys.argv[3],
    "/Applications/Aexus Notes.app",
    os.path.expanduser("~/Applications/Aexus Notes.app"),
    repo / "Aexus-Note.app",
    repo / "Aexus Notes.app",
    *cleanup_trees,
):
    add(explicit)
collect_bundles(repo, max_depth=3)
# Whole-tree cleanup can contain bundles deeper than the ordinary repo scan.
for tree in cleanup_trees:
    collect_bundles(tree)
destination = removal_path(sys.argv[2])
if destination == stage or destination in stage.parents:
    raise SystemExit("error: staging directory is inside the installed replacement destination")
# Canonical parent aliases (for example ~/Applications -> /Applications) must
# deduplicate the installed destination, which is never removed in the late pass.
paths = [str(destination), *sorted(candidates - {str(destination)})]
if sys.argv[6]:
    evidence = Path(sys.argv[6]).resolve()
    for value in paths:
        deletion = Path(value)
        if deletion.is_symlink():
            continue  # Removing this link cannot remove its target's evidence.
        resolved = deletion.resolve()
        if evidence == resolved or resolved in evidence.parents:
            raise SystemExit("error: build evidence is inside a discovered cleanup candidate")
plan = {
    "schema": "aexus.install-cleanup.v1",
    "paths": paths,
    "installed_destination": str(destination),
    "repository_scan_max_depth": 3,
    "recursive_cleanup_roots": [str(path) for path in cleanup_trees],
    "bundle_names": sorted(names),
    "excluded_stage": str(stage),
}
(stage / "cleanup-candidates.json").write_text(
    json.dumps(plan, indent=2, sort_keys=True) + "\n", encoding="utf-8"
)
sys.stdout.buffer.write(b"".join(os.fsencode(path) + b"\0" for path in paths))
PY
CLEANUP_PATHS=()
OLD_CLEANUP_PATHS=()
DEST_REMOVAL_PATH=""
while IFS= read -r -d '' cleanup_path; do
    CLEANUP_PATHS+=("${cleanup_path}")
    if [[ -z "${DEST_REMOVAL_PATH}" ]]; then
        DEST_REMOVAL_PATH="${cleanup_path}"
    else
        OLD_CLEANUP_PATHS+=("${cleanup_path}")
    fi
done < "${CLEANUP_PATHS_FILE}"
if [[ -n "${BUILD_EVIDENCE_DIR}" ]]; then
    cp "${CLEANUP_MANIFEST}" "${BUILD_EVIDENCE_DIR}/installation-cleanup-candidates.json"
fi

echo "==> Gracefully quiescing the frozen replacement/cleanup paths..."
swift "${REPO_ROOT}/scripts/quit-installed-app.swift" "${CLEANUP_PATHS[@]}"

echo "==> Installing staged bundle to ${DEST_APP}..."
swift "${REPO_ROOT}/scripts/quit-installed-app.swift" --remove "${DEST_REMOVAL_PATH}"
ditto "${STAGED_APP}" "${DEST_APP}"

echo "==> Verifying installed code signature..."
codesign --verify --deep --strict "${DEST_APP}"

if [[ -n "${BUILD_EVIDENCE_DIR}" ]]; then
    echo "==> Preserving installed shared-engine linkage evidence..."
    python3 "${REPO_ROOT}/scripts/verify-engine-linkage.py" "${DEST_APP}" \
        --link-directory "${BIN_DIR}" \
        --json-output "${BUILD_EVIDENCE_DIR}/installed-engine-linkage.json"
fi

echo "==> Installing aexus CLI symlink to ~/.local/bin/aexus..."
mkdir -p "${HOME}/.local/bin"
ln -sf "${DEST_APP}/Contents/MacOS/aexus" "${HOME}/.local/bin/aexus"

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "${LSREGISTER}" ]]; then
    echo "==> Registering ${DEST_APP} with LaunchServices..."
    "${LSREGISTER}" -f "${DEST_APP}" >/dev/null 2>&1 || true
fi

if [[ "${NO_RELAUNCH}" -eq 0 && "${REPOINT_DOCK}" -eq 1 ]]; then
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
    "file:///Users/djf/develop/CS/Aexus-Notes/Aexus-Note.app/",
    "file:///Users/djf/develop/CS/Aexus-Notes/Aexus-Note.app",
    "file:///Applications/Aexus%20Notes.app/",
    "file:///Applications/Aexus%20Notes.app",
    f"file://{os.path.expanduser('~/Applications/Aexus%20Notes.app/')}",
    f"file://{os.path.expanduser('~/Applications/Aexus%20Notes.app')}",
    f"file://{os.path.expanduser('~/Applications/Aexus-Note.app/')}",
    f"file://{os.path.expanduser('~/Applications/Aexus-Note.app')}",
}
target_url = "file:///Applications/Aexus-Note.app/"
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
    print("    Updated Dock plist entry to file:///Applications/Aexus-Note.app/ via defaults import")
else:
    print("    Dock plist already up to date.")
PY
else
    echo "==> Skipping Dock modification (--no-relaunch or --repoint-dock not set)."
fi

echo "==> Removing only the frozen old bundle/build candidates..."
# The new installed destination is excluded. Re-quiesce and recheck each removal
# inside the helper; never re-run find or delete a newly discovered bundle here.
swift "${REPO_ROOT}/scripts/quit-installed-app.swift" --remove "${OLD_CLEANUP_PATHS[@]}"

if [[ "${NO_RELAUNCH}" -eq 0 ]]; then
    echo "==> Launching updated ${DEST_APP}..."
    open "${DEST_APP}"
fi

echo "==> Build & install succeeded:"
echo "    - ${DEST_APP}"
