#!/usr/bin/env python3
"""Verify the deployed GUI/CLI share exactly the bundled Aexus engine."""
import argparse
import json
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("bundle", type=Path)
parser.add_argument("--normalize-runpaths", action="store_true",
                    help="Remove build-toolchain runpaths before stripping and signing staged files.")
parser.add_argument("--link-directory", type=Path,
                    help="Also prove neither launcher statically links Core/Graph object files.")
parser.add_argument("--json-output", type=Path)
args = parser.parse_args()
bundle = args.bundle.resolve()
engine_id = "@rpath/libAexusEngine.dylib"
required_runpath = "@executable_path/../Frameworks"
artifacts = {
    "AexusNotesApp": bundle / "Contents/MacOS/AexusNotesApp",
    "aexus": bundle / "Contents/MacOS/aexus",
    "libAexusEngine.dylib": bundle / "Contents/Frameworks/libAexusEngine.dylib",
}

def tool(*command):
    return subprocess.check_output(command, text=True)

def dependencies(path):
    return [line.split(" (compatibility version ", 1)[0].strip()
            for line in tool("/usr/bin/otool", "-L", str(path)).splitlines()[1:]
            if " (compatibility version " in line]

def runpaths(path):
    result = []
    waiting = False
    for line in tool("/usr/bin/otool", "-l", str(path)).splitlines():
        line = line.strip()
        if line == "cmd LC_RPATH":
            waiting = True
        elif waiting and line.startswith("path "):
            result.append(line[5:].rsplit(" (offset ", 1)[0])
            waiting = False
    return result

report = {"schema": "aexus.shared-linkage.v1", "artifacts": {}}
for name, path in artifacts.items():
    if not path.is_file() or path.stat().st_size == 0:
        raise SystemExit(f"Missing deployed binary: {path}")
    paths = runpaths(path)
    if args.normalize_runpaths:
        for entry in paths:
            if entry.startswith("/") and not entry.startswith("/usr/lib/"):
                subprocess.run(["/usr/bin/install_name_tool", "-delete_rpath", entry, str(path)], check=True)
        paths = runpaths(path)
    for entry in paths:
        if entry.startswith("/") and not entry.startswith(("/usr/lib/", "/System/Library/")):
            raise SystemExit(f"{name}: external build runpath: {entry}")
    linked = dependencies(path)
    if name.endswith(".dylib"):
        identity = tool("/usr/bin/otool", "-D", str(path)).splitlines()[1:]
        if identity != [engine_id] or not linked or linked[0] != engine_id:
            raise SystemExit(f"{name}: unexpected install identity")
        effective = linked[1:]
    else:
        if linked.count(engine_id) != 1 or required_runpath not in paths:
            raise SystemExit(f"{name}: expected exactly one bundled engine and its relative runpath")
        effective = [entry for entry in linked if entry != engine_id]
    if not effective:
        raise SystemExit(f"{name}: no linked system dependencies")
    for entry in effective:
        if not entry.startswith(("/System/Library/", "/usr/lib/")):
            raise SystemExit(f"{name}: unexpected load dependency {entry}")
    architectures = tool("/usr/bin/lipo", "-archs", str(path)).split()
    if "arm64" not in architectures:
        raise SystemExit(f"{name}: missing arm64 architecture")
    value = {"bytes": path.stat().st_size, "dependencies": linked,
             "runpaths": paths, "architectures": architectures}
    if args.link_directory and not name.endswith(".dylib"):
        listing = args.link_directory / (name + ".product") / "Objects.LinkFileList"
        objects = listing.read_text().splitlines()
        duplicates = [entry for entry in objects
                      if "/AexusCore.build/" in entry or "/AexusGraph.build/" in entry]
        if duplicates:
            raise SystemExit(f"{name}: engine objects were statically linked: {duplicates}")
        value["static_engine_objects"] = duplicates
    report["artifacts"][name] = value
if args.json_output:
    args.json_output.parent.mkdir(parents=True, exist_ok=True)
    args.json_output.write_text(json.dumps(report, indent=2) + "\n")
print("Verified GUI and CLI share the bundled engine with no external build dependencies.")
