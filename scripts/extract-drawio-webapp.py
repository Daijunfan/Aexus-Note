#!/usr/bin/env python3
"""
Extracts and prunes the complete offline jgraph/drawio webapp from local
/Applications/draw.io.app/Contents/Resources/app.asar into Resources/drawio-webapp,
then overlays Aexus Notes' tracked bridge files from Resources/drawio-bridge/.
Zero external dependencies (uses Python stdlib struct + json).
"""
import json
import os
import shutil
import struct
import sys

ASAR_CANDIDATES = [
    "/Applications/draw.io.app/Contents/Resources/app.asar",
    os.path.expanduser("~/Applications/draw.io.app/Contents/Resources/app.asar"),
]

EXCLUDED_TOP_ITEMS = {
    "META-INF",
    "WEB-INF",
    "onedrive3.html",
    "teams.html",
    "monday-app-association.json",
    "clear.html",
}

def find_asar() -> str:
    env_path = os.environ.get("DRAWIO_ASAR_PATH")
    if env_path and os.path.isfile(env_path):
        return env_path
    for candidate in ASAR_CANDIDATES:
        if os.path.isfile(candidate):
            return candidate
    raise FileNotFoundError("Could not locate draw.io.app/Contents/Resources/app.asar")

def overlay_bridge_files(repo_root: str, dest_dir: str) -> None:
    bridge_dir = os.path.join(repo_root, "Resources", "drawio-bridge")
    if not os.path.isdir(bridge_dir):
        return
    js_dest = os.path.join(dest_dir, "js")
    os.makedirs(js_dest, exist_ok=True)
    for fname in ("PreConfig.js", "PostConfig.js", "bootstrap.js"):
        src = os.path.join(bridge_dir, fname)
        if os.path.isfile(src):
            shutil.copy2(src, os.path.join(js_dest, fname))
    os.utime(js_dest, None)
    os.utime(dest_dir, None)
    dot_build = os.path.join(repo_root, ".build")
    if os.path.isdir(dot_build):
        for walk_root, dirnames, _ in os.walk(dot_build):
            if "drawio-webapp" in dirnames:
                cached_js = os.path.join(walk_root, "drawio-webapp", "js")
                if os.path.isdir(cached_js):
                    for fname in ("PreConfig.js", "PostConfig.js", "bootstrap.js"):
                        src = os.path.join(bridge_dir, fname)
                        if os.path.isfile(src):
                            shutil.copy2(src, os.path.join(cached_js, fname))

def extract_webapp(repo_root: str, dest_dir: str) -> None:
    required_markers = (
        os.path.join(dest_dir, "index.html"),
        os.path.join(dest_dir, "open.html"),
        os.path.join(dest_dir, "js", "app.min.js"),
        os.path.join(dest_dir, "math4", "es5", "drawio-mathjax.min.js"),
    )
    if all(os.path.isfile(p) for p in required_markers) and "--force" not in sys.argv:
        overlay_bridge_files(repo_root, dest_dir)
        print(f"drawio-webapp ready at {dest_dir} (bridge files synced)")
        return

    asar_path = find_asar()
    unpacked_root = asar_path + ".unpacked"
    with open(asar_path, "rb") as fp:
        _, header_size, _, json_len = struct.unpack("<IIII", fp.read(16))
        tree = json.loads(fp.read(json_len).decode("utf-8").rstrip(chr(0)))
        data_offset = 8 + header_size

        webapp = tree["files"]["drawio"]["files"]["src"]["files"]["main"]["files"]["webapp"]["files"]
        if os.path.exists(dest_dir):
            shutil.rmtree(dest_dir)
        os.makedirs(dest_dir, exist_ok=True)

        count = 0
        total_bytes = 0

        def write_subtree(node_dict: dict, rel_prefix: str = "") -> None:
            nonlocal count, total_bytes
            for name, meta in node_dict.items():
                if not rel_prefix and name in EXCLUDED_TOP_ITEMS:
                    continue
                rel_path = os.path.join(rel_prefix, name) if rel_prefix else name
                out_path = os.path.join(dest_dir, rel_path)
                if "files" in meta:
                    os.makedirs(out_path, exist_ok=True)
                    write_subtree(meta["files"], rel_path)
                elif meta.get("unpacked"):
                    unpacked_src = os.path.join(unpacked_root, "drawio", "src", "main", "webapp", rel_path)
                    if os.path.isfile(unpacked_src):
                        os.makedirs(os.path.dirname(out_path), exist_ok=True)
                        shutil.copy2(unpacked_src, out_path)
                        count += 1
                        total_bytes += os.path.getsize(unpacked_src)
                else:
                    size = int(meta.get("size", 0))
                    offset = int(meta.get("offset", 0))
                    os.makedirs(os.path.dirname(out_path), exist_ok=True)
                    fp.seek(data_offset + offset)
                    payload = fp.read(size)
                    with open(out_path, "wb") as out_fp:
                        out_fp.write(payload)
                    count += 1
                    total_bytes += size

        write_subtree(webapp)
        overlay_bridge_files(repo_root, dest_dir)
        print(f"Extracted {count} files ({total_bytes / (1024 * 1024):.2f} MiB) + bridge overlays -> {dest_dir}")

if __name__ == "__main__":
    root = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
    target = sys.argv[1] if len(sys.argv) > 1 and not sys.argv[1].startswith("--") else os.path.join(root, "Resources", "drawio-webapp")
    extract_webapp(root, target)
