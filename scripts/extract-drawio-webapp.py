#!/usr/bin/env python3
"""
Extracts and prunes the offline jgraph/drawio webapp from a local draw.io
desktop installation or DRAWIO_ASAR_PATH into Resources/drawio-webapp,
then overlays Aexus Notes' tracked bridge files from Resources/drawio-bridge/.
Zero external dependencies (uses Python stdlib struct + json).
"""
import json
import os
import shutil
import struct
import sys

def default_asar_candidates() -> list[str]:
    if sys.platform == "win32":
        user_programs = os.path.join(os.environ.get("LOCALAPPDATA", ""), "Programs")
        program_files = os.environ.get("ProgramFiles", "")
        return [os.path.join(base, "draw.io", "resources", "app.asar")
                for base in (user_programs, program_files) if os.path.isabs(base)]
    return ["/Applications/draw.io.app/Contents/Resources/app.asar",
            os.path.expanduser("~/Applications/draw.io.app/Contents/Resources/app.asar")]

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
    for candidate in [env_path] if env_path else default_asar_candidates():
        if os.path.isfile(candidate):
            return candidate
    if env_path:
        raise FileNotFoundError(f"DRAWIO_ASAR_PATH is not a file: {env_path}")
    raise FileNotFoundError("Could not locate draw.io desktop app.asar. Set DRAWIO_ASAR_PATH to its location.")

THIRD_PARTY_BRAND_PATHS = (
    "favicon.ico",
    "images/drawio.svg",
    "images/drawlogo.svg",
    "images/drawlogo-color.svg",
    "images/drawlogo-gray.svg",
    "images/drawlogo-text-bottom.svg",
    "images/drawlogo48.png",
    "images/drawlogo48-gray.png",
    "images/drawlogo80.png",
    "images/drawlogo128.png",
    "images/drawlogo144.png",
    "images/drawlogo256.png",
    "images/logo.png",
    "images/logo-flat.png",
    "images/logo-flat-small.png",
    "images/logo-small.gif",
    "images/logo-white.png",
    "images/apple-touch-icon.png",
    "images/favicon-16x16.png",
    "images/favicon-32x32.png",
    "images/icon-192.png",
    "images/icon-192-maskable.png",
    "images/icon-512.png",
    "images/icon-512-maskable.png",
    "images/manifest.json",
    "images/browserconfig.xml",
    "images/notion-logo.svg",
    "images/notion-logo-white.svg",
    "images/google-drive-logo.svg",
    "images/google-drive-logo-white.svg",
    # draw.io creates its repository footer image even in offline, no-tabs mode.
    # Keep its two local theme variants; no external image requests are required.
    "images/gitlab-logo.svg",
    "images/gitlab-logo-white.svg",
    "images/onedrive-logo.svg",
    "images/onedrive-logo-white.svg",
    "images/trello-logo.svg",
    "images/trello-logo-white.svg",
    "images/logo-confluence.png",
    "images/logo-jira.png",
)

def prune_third_party_brand_assets(dest_dir: str) -> None:
    for rel in THIRD_PARTY_BRAND_PATHS:
        target = os.path.join(dest_dir, rel)
        if os.path.isfile(target):
            os.remove(target)

def overlay_bridge_files(repo_root: str, dest_dir: str) -> None:
    bridge_dir = os.path.join(repo_root, "Resources", "drawio-bridge")
    if not os.path.isdir(bridge_dir):
        return
    index_src = os.path.join(bridge_dir, "index.html")
    if os.path.isfile(index_src):
        shutil.copy2(index_src, os.path.join(dest_dir, "index.html"))
    js_dest = os.path.join(dest_dir, "js")
    os.makedirs(js_dest, exist_ok=True)
    for fname in ("PreConfig.js", "PostConfig.js", "bootstrap.js"):
        src = os.path.join(bridge_dir, fname)
        if os.path.isfile(src):
            shutil.copy2(src, os.path.join(js_dest, fname))
    prune_third_party_brand_assets(dest_dir)
    os.utime(js_dest, None)
    os.utime(dest_dir, None)
    dot_build = os.path.join(repo_root, ".build")
    if os.path.isdir(dot_build):
        for walk_root, dirnames, _ in os.walk(dot_build):
            if "drawio-webapp" in dirnames:
                cached_root = os.path.join(walk_root, "drawio-webapp")
                if os.path.isfile(index_src):
                    shutil.copy2(index_src, os.path.join(cached_root, "index.html"))
                cached_js = os.path.join(cached_root, "js")
                if os.path.isdir(cached_js):
                    for fname in ("PreConfig.js", "PostConfig.js", "bootstrap.js"):
                        src = os.path.join(bridge_dir, fname)
                        if os.path.isfile(src):
                            shutil.copy2(src, os.path.join(cached_js, fname))
                prune_third_party_brand_assets(cached_root)

def extract_webapp(repo_root: str, dest_dir: str) -> None:
    required_markers = (
        os.path.join(dest_dir, "index.html"),
        os.path.join(dest_dir, "open.html"),
        os.path.join(dest_dir, "images", "github-logo.svg"),
        os.path.join(dest_dir, "images", "github-logo-white.svg"),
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
