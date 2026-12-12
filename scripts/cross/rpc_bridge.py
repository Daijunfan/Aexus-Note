#!/usr/bin/env python3
"""Loopback-only acceptance bridge to the production Rust core and offline Draw.io.

Requires an explicit isolated database. It never supplies mock domain data.
"""
from __future__ import annotations
import argparse
import json
import mimetypes
import os
from pathlib import Path
import select
import signal
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import unquote, urlsplit

ALLOWED_ORIGINS = {"http://127.0.0.1:1420", "http://localhost:1420"}
MAX_REQUEST = 32 * 1024 * 1024


class RustSession:
    def __init__(self, executable: Path, database: Path, attachments: Path, log: Path):
        self.lock = threading.Lock()
        self.database = database.resolve()
        self.attachments = attachments.resolve()
        self.executable = executable.resolve()
        self.log = log.open("ab")
        env = dict(os.environ)
        env["AEXUS_DB_PATH"] = str(database)
        env["AEXUS_ATTACHMENTS_DIR"] = str(attachments)
        self.process = subprocess.Popen(
            [str(executable), "--db", str(database), "rpc-stdio"],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=self.log,
            # Buffered readline avoids one system call per byte of a large catalog.
            # Requests stay synchronous because execute() explicitly flushes stdin.
            env=env, bufsize=65536,
        )
        self.counter = 0

    def execute(self, request: dict) -> dict:
        with self.lock:
            if self.process.poll() is not None:
                raise RuntimeError("Rust RPC process exited; inspect the isolated harness log")
            self.counter += 1
            request_id = f"acceptance-{self.counter}"
            wire = {"id": request_id, "operation": request["operation"], "payload": request.get("payload", {})}
            assert self.process.stdin and self.process.stdout
            self.process.stdin.write((json.dumps(wire, ensure_ascii=False) + "\n").encode())
            self.process.stdin.flush()
            ready, _, _ = select.select([self.process.stdout], [], [], 30)
            if not ready:
                raise TimeoutError("Rust RPC timed out after 30 seconds")
            line = self.process.stdout.readline()
            if not line:
                raise RuntimeError("Rust RPC closed its output")
            response = json.loads(line)
            if not isinstance(response, dict) or not isinstance(response.get("ok"), bool):
                raise RuntimeError("Rust RPC returned an invalid response envelope")
            if response.get("id") not in (None, request_id):
                raise RuntimeError("Rust RPC response ID does not match request")
            return response

    def close(self):
        if self.process.stdin:
            self.process.stdin.close()
        try:
            self.process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            self.process.terminate()
            try:
                self.process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait(timeout=5)
        self.log.close()


def build_handler(root: Path, session: RustSession):
    resources = (root / "Resources" / "drawio-webapp").resolve()
    overrides = (root / "Resources" / "drawio-bridge").resolve()
    transport = root / "src" / "api" / "drawio-transport.js"
    # Same source overrides as the original DrawioSchemeHandler.
    override_map = {
        "index.html": "index.html",
        "js/bootstrap.js": "bootstrap.js",
        "js/PreConfig.js": "PreConfig.js",
        "js/PostConfig.js": "PostConfig.js",
    }

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, fmt, *args):
            if args and str(args[1] if len(args) > 1 else "") not in ("200", "304"):
                super().log_message(fmt, *args)

        def send_bytes(self, status, data, content_type):
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            origin = self.headers.get("Origin")
            if origin in ALLOWED_ORIGINS:
                self.send_header("Access-Control-Allow-Origin", origin)
                self.send_header("Vary", "Origin")
            self.end_headers()
            self.wfile.write(data)

        def json_response(self, status, value):
            self.send_bytes(status, json.dumps(value, ensure_ascii=False).encode(), "application/json; charset=utf-8")

        def do_POST(self):
            if urlsplit(self.path).path != "/__aexus_rpc":
                self.json_response(404, {"ok": False, "error": {"message": "Unknown endpoint"}})
                return
            origin = self.headers.get("Origin")
            if origin and origin not in ALLOWED_ORIGINS:
                self.json_response(403, {"ok": False, "error": {"message": "Origin rejected"}})
                return
            try:
                length = int(self.headers.get("Content-Length", "0"))
                if length <= 0 or length > MAX_REQUEST:
                    raise ValueError("Invalid request size")
                request = json.loads(self.rfile.read(length))
                if not isinstance(request, dict) or not isinstance(request.get("operation"), str):
                    raise ValueError("Expected operation and payload")
                if not isinstance(request.get("payload", {}), dict):
                    raise ValueError("Payload must be an object")
                response = session.execute(request)
                self.json_response(200, response)
            except (ValueError, KeyError) as exc:
                self.json_response(400, {"ok": False, "data": None, "error": {"message": str(exc)}})
            except Exception as exc:
                self.json_response(500, {"ok": False, "data": None, "error": {"message": str(exc)}})

        def do_OPTIONS(self):
            self.send_response(204)
            origin = self.headers.get("Origin")
            if origin in ALLOWED_ORIGINS:
                self.send_header("Access-Control-Allow-Origin", origin)
            self.send_header("Access-Control-Allow-Headers", "Content-Type")
            self.send_header("Access-Control-Allow-Methods", "POST, GET, OPTIONS")
            self.end_headers()

        def do_GET(self):
            parsed = urlsplit(self.path)
            if parsed.path == "/__aexus_health":
                self.json_response(200, {"bridge": True, "rustProcessAlive": session.process.poll() is None,
                    "databasePath": str(session.database), "attachmentsPath": str(session.attachments),
                    "executablePath": str(session.executable)})
                return
            prefix = "/__aexus_drawio/"
            if not parsed.path.startswith(prefix):
                self.json_response(404, {"ok": False, "error": {"message": "Unknown endpoint"}})
                return
            relative = unquote(parsed.path[len(prefix):]) or "index.html"
            if "\x00" in relative or "\\" in relative:
                self.send_bytes(400, b"Invalid path", "text/plain")
                return
            if relative in ("__aexus_transport.js", "__aexus_cross_transport.js"):
                target = transport
            else:
                target = (resources / relative).resolve()
                if not target.is_relative_to(resources):
                    self.send_bytes(403, b"Forbidden", "text/plain")
                    return
                override_name = override_map.get(relative)
                if override_name and (overrides / override_name).is_file():
                    target = overrides / override_name
            if not target.is_file():
                self.send_bytes(404, b"Offline asset missing", "text/plain")
                return
            data = target.read_bytes()
            if relative in override_map:
                text = data.decode("utf-8")
                text = text.replace("aexus-drawio://app", "http://127.0.0.1:1420/__aexus_drawio")
                text = text.replace("window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.aexusDrawio", "window.__AEXUS_CROSS_NATIVE__")
                data = text.encode("utf-8")
            content_type = mimetypes.guess_type(target.name)[0] or "application/octet-stream"
            if target.suffix.lower() == ".html":
                if not transport.is_file():
                    self.send_bytes(503, b"Shared Drawio transport is not implemented yet", "text/plain")
                    return
                # Install the same transport before any original bridge code runs.
                marker = b"<head>"
                injection = b'<head><script src="/__aexus_drawio/__aexus_transport.js"></script>'
                if marker in data:
                    data = data.replace(marker, injection, 1)
                else:
                    data = b'<script src="/__aexus_drawio/__aexus_transport.js"></script>' + data
            self.send_bytes(200, data, content_type)

    return Handler


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--db", type=Path, required=True)
    parser.add_argument("--cli", type=Path)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--port", type=int, default=14731)
    args = parser.parse_args()
    root = args.root.resolve()
    database = args.db.expanduser().resolve()
    if "AexusNotes" in database.parts or database == Path.home() / "Library/Application Support/AexusNotes/aexus_notes.sqlite":
        parser.error("This harness refuses the original application data location")
    if not any(part.startswith("aexus-manager-") or part == "test-results" for part in database.parts):
        parser.error("Database must live in an explicitly named isolated acceptance directory")
    database.parent.mkdir(parents=True, exist_ok=True)
    attachments = database.parent / "attachments"
    attachments.mkdir(exist_ok=True)
    cli = (args.cli or root / "target/debug/aexus").resolve()
    if not cli.is_file():
        parser.error(f"Build the real Rust CLI first: {cli}")
    session = RustSession(cli, database, attachments, database.parent / "rpc-stderr.log")
    try:
        server = ThreadingHTTPServer(("127.0.0.1", args.port), build_handler(root, session))
    except BaseException:
        session.close()
        raise
    server.daemon_threads = True

    def stop(_signum, _frame):
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    print(json.dumps({"listen": f"http://127.0.0.1:{args.port}", "database": str(database), "pid": os.getpid()}), flush=True)
    try:
        server.serve_forever(poll_interval=0.25)
    finally:
        server.server_close()
        session.close()


if __name__ == "__main__":
    main()
