#!/usr/bin/env python3
"""Source-backed, isolated Swift/Rust persistence parity checks (Manager only).

REQUIRES explicit --cross-cli, --reference-cli, --work-dir. No default database.
All commands receive an absolute synthetic --db and --attachments; no GUI command,
build, git operation, live database discovery, or cleanup is performed.
Every run creates its own directory under --work-dir and leaves a JSON report.

The checks use original CLI-generated fixtures, not a hand-authored replacement
schema or fake backend. They compare required SQLite columns/FKs, semantic rich
documents, two-way AES/date interoperability, real privacy scrubbing, mixed-tree
trash roots, CJK substring search, seven typed properties and six saved views.
Extra helper tables/indexes are allowed. This is not a GUI/performance/Windows
build acceptance test. RPC/interface gaps are BLOCKED, never PASS.

Contracts: Discussion/spec/core-api.md (v1), schema-reference.md, and original
Sources/AexusCLI/CLIApp.swift / Commands/{Note,PageTree,WorkspaceAndLink,
WorkspaceView,Core,Utility}Commands.swift.

Exit: 0 all suites pass; 1 at least one failed assertion; 2 blocked/incomplete.
This script was authored without executing it; Manager owns runtime validation.
"""
from __future__ import annotations

import argparse
import copy
import hashlib
import hmac
import json
import math
import os
from pathlib import Path
import queue
import re
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import threading
import time
from datetime import datetime, timezone
from typing import Any
import uuid


TEST_PASSWORD = "aexus-cross-fixture-only-2026"
WRONG_PASSWORD = "incorrect-aexus-fixture-password"
SECRET = "synthetic-lock-sentinel-研究跨端"
VIEW_TYPES = {"list", "board", "table", "calendar", "gallery", "timeline"}
DATE_KEYS = {
    "createdAt", "updatedAt", "deletedAt", "dueDate", "completedAt",
    "startDate", "endDate",
}
INTERFACE_GAPS = re.compile(
    r"unknown operation|unsupported operation|unimplemented|not implemented|"
    r"unrecognized subcommand|unexpected argument|unknown subcommand|"
    r"unknown command|missing rpc|not yet implemented",
    re.IGNORECASE,
)


class Failed(RuntimeError):
    """A supported operation violated a concrete parity requirement."""


class Blocked(RuntimeError):
    """The binary/interface/precondition needed to establish parity is absent."""


def uid(name: str) -> str:
    return str(uuid.uuid5(uuid.NAMESPACE_URL, "aexus-cross-parity/" + name)).upper()


def json_dump(value: Any) -> str:
    return json.dumps(value, ensure_ascii=False, sort_keys=True, indent=2, allow_nan=False)


def timestamp(value: Any) -> Any:
    if isinstance(value, str):
        try:
            parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
            if parsed.tzinfo is None:
                raise Failed("Date fixture unexpectedly has no timezone")
            return parsed.timestamp()
        except ValueError as exc:
            raise Failed("Unparseable date in a date-bearing field: " + value) from exc
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        if not math.isfinite(value):
            raise Failed("Non-finite persisted date")
        return float(value)
    return value


def semantic(value: Any, field: str = "", parent: str = "") -> Any:
    """Normalize documented encoding differences, never discard content or IDs."""
    if value is None:
        return None
    if field in DATE_KEYS or (field == "_0" and parent == "date"):
        return timestamp(value)
    if isinstance(value, dict):
        normalized = {
            key: semantic(item, key, field)
            for key, item in value.items() if item is not None
        }
        if field in {"runs", "richRuns"}:
            for key in ("isBold", "isItalic", "isUnderline", "isStrikethrough", "isInlineCode"):
                normalized.setdefault(key, False)
            normalized.setdefault("fontSizeDelta", 0)
        if field == "paragraphs":
            for key, default in {
                "isChecked": False, "indentLevel": 0, "isCollapsed": False,
                "alignment": "leading",
            }.items():
                normalized.setdefault(key, default)
        return normalized
    if isinstance(value, list):
        result = [semantic(item, field, parent) for item in value]
        return sorted(result) if field == "hiddenPropertyKeys" else result
    return value


def property_map(value: Any) -> dict[str, Any]:
    """Swift UUID Dictionary may be an alternating array; API may use an object."""
    if isinstance(value, dict):
        return value
    if isinstance(value, list) and len(value) % 2 == 0:
        result: dict[str, Any] = {}
        for index in range(0, len(value), 2):
            key = value[index]
            if not isinstance(key, str) or key in result:
                raise Failed("Invalid or duplicate UUID dictionary key")
            result[key] = value[index + 1]
        return result
    raise Failed("propertyValues is neither an object nor a Swift UUID dictionary array")


def quote_identifier(value: str) -> str:
    return '"' + value.replace('"', '""') + '"'


def normalize_default(value: Any) -> Any:
    if value is None:
        return None
    text = str(value).strip()
    while len(text) >= 2 and text.startswith("(") and text.endswith(")"):
        text = text[1:-1].strip()
    if len(text) >= 2 and text[0] == text[-1] and text[0] in {"'", '"'}:
        return ("literal", text[1:-1].replace(text[0] * 2, text[0]))
    try:
        return ("number", float(text))
    except ValueError:
        return ("expression", re.sub(r"\s+", "", text).upper())


class Harness:
    def __init__(self, args: argparse.Namespace) -> None:
        self.args = args
        self.root = Path(tempfile.mkdtemp(prefix="core-parity-", dir=str(args.work_dir))).resolve()
        self.report: dict[str, Any] = {
            "startedAt": datetime.now(timezone.utc).isoformat(),
            "referenceCli": str(args.reference_cli), "crossCli": str(args.cross_cli),
            "workDirectory": str(self.root), "contract": "core-api.md v1",
            "scope": "SQLite/CLI persistence parity; no GUI or performance acceptance",
            "suites": [], "calls": [], "complete": False,
        }
        self.current: dict[str, Any] | None = None
        (self.root / "OWNED_BY_CORE_PARITY_HARNESS").write_text(
            "Synthetic fixtures only. No live user database is used.\n", encoding="utf-8"
        )

    def owned(self, path: Path) -> Path:
        resolved = path.resolve()
        if resolved == self.root or self.root not in resolved.parents:
            raise Failed("Refused access outside the unique harness run directory")
        return resolved

    def check(self, name: str, condition: bool, meaning: str, details: Any = None) -> None:
        assert self.current is not None
        record: dict[str, Any] = {
            "assertion": name, "status": "PASS" if condition else "FAIL", "meaning": meaning,
        }
        if details is not None:
            record["details"] = details
        self.current["assertions"].append(record)
        if not condition:
            raise Failed(name + ": " + meaning)

    def equal(self, name: str, actual: Any, expected: Any, meaning: str) -> None:
        self.check(name, semantic(actual) == semantic(expected), meaning)

    def suite(self, name: str, function: Any) -> None:
        suite: dict[str, Any] = {"name": name, "assertions": [], "status": "RUNNING"}
        self.current = suite
        self.report["suites"].append(suite)
        started = time.monotonic()
        try:
            function(self)
            if not suite["assertions"]:
                raise Blocked("Suite executed no assertions")
            suite["status"] = "PASS"
        except Blocked as exc:
            suite["status"], suite["reason"] = "BLOCKED", str(exc)
        except Failed as exc:
            suite["status"], suite["reason"] = "FAIL", str(exc)
        except Exception as exc:
            suite["status"], suite["reason"] = "FAIL", type(exc).__name__ + ": " + str(exc)
        finally:
            suite["elapsedSeconds"] = round(time.monotonic() - started, 3)
            self.current = None
            self.save()
            print(suite["status"] + " " + name, flush=True)

    def save(self) -> None:
        report_path = self.root / "core-parity-report.json"
        report_path.write_text(json_dump(self.report) + "\n", encoding="utf-8")

    def finish(self) -> int:
        statuses = [item["status"] for item in self.report["suites"]]
        self.report["complete"] = bool(statuses) and all(item == "PASS" for item in statuses)
        self.report["finishedAt"] = datetime.now(timezone.utc).isoformat()
        self.report["summary"] = {status: statuses.count(status) for status in ("PASS", "FAIL", "BLOCKED")}
        self.save()
        print("Report: " + str(self.root / "core-parity-report.json"), flush=True)
        return 0 if self.report["complete"] else (1 if "FAIL" in statuses else 2)


class Fixture:
    def __init__(self, harness: Harness, name: str) -> None:
        self.h = harness
        self.directory = harness.owned(harness.root / name)
        self.directory.mkdir()
        self.db = self.directory / "fixture.sqlite"
        self.attachments = self.directory / "Attachments"
        self.attachments.mkdir()

    def environment(self) -> dict[str, str]:
        environment = dict(os.environ)
        environment["AEXUS_DB_PATH"] = str(self.db)
        environment["AEXUS_ATTACHMENTS_DIR"] = str(self.attachments)
        return environment

    def base(self, executable: Path) -> list[str]:
        return [
            str(executable), "--db", str(self.db), "--attachments",
            str(self.attachments), "--json",
        ]

    def decode(self, stdout: str, returncode: int | None, label: str, expect_error: bool) -> Any:
        try:
            envelope = json.loads(stdout)
        except json.JSONDecodeError as exc:
            if INTERFACE_GAPS.search(stdout):
                raise Blocked(label + ": required CLI/RPC interface is unavailable") from exc
            raise Blocked(label + ": no valid JSON envelope; interface cannot be validated") from exc
        if not isinstance(envelope, dict) or not isinstance(envelope.get("ok"), bool):
            raise Blocked(label + ": missing {ok,data,error} envelope")
        error = envelope.get("error")
        if INTERFACE_GAPS.search(json.dumps(error, ensure_ascii=False)):
            raise Blocked(label + ": " + json.dumps(error, ensure_ascii=False)[:600])
        if expect_error:
            self.h.check(
                label + ".rejected", envelope["ok"] is False and (returncode is None or returncode != 0),
                "Invalid password/cyclic mutation is rejected rather than accepted or stubbed.",
            )
            return error
        if not envelope["ok"] or returncode not in (None, 0):
            raise Failed(label + " failed: " + json.dumps(error, ensure_ascii=False)[:800])
        if "data" not in envelope:
            raise Failed(label + ": success envelope has no data")
        return envelope["data"]

    def invoke(self, executable: Path, arguments: list[str], label: str, expect_error: bool = False) -> Any:
        started = time.monotonic()
        try:
            completed = subprocess.run(
                self.base(executable) + arguments, cwd=str(self.directory),
                env=self.environment(), capture_output=True, text=True, check=False,
                timeout=self.h.args.timeout,
            )
        except subprocess.TimeoutExpired as exc:
            raise Blocked(label + ": CLI timed out; no parity result established") from exc
        except OSError as exc:
            raise Blocked(label + ": CLI could not start: " + str(exc)) from exc
        self.h.report["calls"].append({
            "operation": label, "fixture": self.directory.name,
            "exitCode": completed.returncode,
            "elapsedSeconds": round(time.monotonic() - started, 4),
        })
        if completed.returncode != 0 and INTERFACE_GAPS.search(completed.stderr):
            raise Blocked(label + ": " + completed.stderr.strip()[:600])
        return self.decode(completed.stdout, completed.returncode, label, expect_error)

    def ref(self, *arguments: Any, expect_error: bool = False) -> Any:
        args = [str(item) for item in arguments]
        label = "reference." + ".".join(args[:2])
        return self.invoke(self.h.args.reference_cli, args, label, expect_error)

    def rpc(self, operation: str, payload: dict[str, Any] | None = None, expect_error: bool = False) -> Any:
        return self.invoke(
            self.h.args.cross_cli,
            ["rpc", "--operation", operation, "--payload", json.dumps(payload or {}, ensure_ascii=False)],
            "cross." + operation, expect_error,
        )

    def connection(self, writable: bool = False) -> sqlite3.Connection:
        self.h.owned(self.db)
        if not self.db.is_file():
            raise Failed("Expected generated fixture database does not exist")
        mode = "rw" if writable else "ro"
        connection = sqlite3.connect(self.db.as_uri() + "?mode=" + mode, uri=True, timeout=5)
        connection.row_factory = sqlite3.Row
        return connection

    def rows(self, sql: str, params: tuple[Any, ...] = ()) -> list[dict[str, Any]]:
        connection = self.connection()
        try:
            return [dict(row) for row in connection.execute(sql, params)]
        finally:
            connection.close()

    def scalar(self, sql: str, params: tuple[Any, ...] = ()) -> Any:
        rows = self.rows(sql, params)
        return next(iter(rows[0].values())) if rows else None

    def write_fixture_sql(self, sql: str, params: tuple[Any, ...] = ()) -> None:
        """Only explicit synthetic OCR/config fixture mutation, never live data."""
        connection = self.connection(writable=True)
        try:
            with connection:
                connection.execute(sql, params)
        finally:
            connection.close()

    def json_file(self, name: str, content: Any) -> Path:
        destination = self.h.owned(self.directory / name)
        destination.write_text(json_dump(content) + "\n", encoding="utf-8")
        return destination

    def clone(self, name: str) -> Fixture:
        destination = Fixture(self.h, name)
        source_connection = self.connection()
        target_connection = sqlite3.connect(str(destination.db))
        try:
            source_connection.backup(target_connection)
        finally:
            source_connection.close()
            target_connection.close()
        shutil.copytree(self.attachments, destination.attachments, dirs_exist_ok=True)
        return destination


class RPCSession:
    """Bounded JSON-lines session; no silent fallback to stateless fake sessions."""
    def __init__(self, fixture: Fixture) -> None:
        self.fixture = fixture
        self.process: subprocess.Popen[str] | None = None
        self.lines: queue.Queue[str | None] = queue.Queue()
        self.stderr_handle: Any = None

    def __enter__(self) -> RPCSession:
        self.stderr_handle = (self.fixture.directory / "rpc-stdio-stderr.log").open("w", encoding="utf-8")
        try:
            self.process = subprocess.Popen(
                self.fixture.base(self.fixture.h.args.cross_cli) + [self.fixture.h.args.rpc_stdio_command],
                cwd=str(self.fixture.directory), env=self.fixture.environment(),
                stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                stderr=self.stderr_handle, text=True, bufsize=1,
            )
        except OSError as exc:
            self.stderr_handle.close()
            raise Blocked("Persistent rpc-stdio could not start: " + str(exc)) from exc
        process = self.process
        assert process.stdout is not None

        def receive() -> None:
            try:
                for line in process.stdout:
                    self.lines.put(line)
            finally:
                self.lines.put(None)

        threading.Thread(target=receive, daemon=True).start()
        return self

    def request(self, operation: str, payload: dict[str, Any]) -> Any:
        assert self.process is not None and self.process.stdin is not None
        started = time.monotonic()
        try:
            self.process.stdin.write(json.dumps({"operation": operation, "payload": payload}) + "\n")
            self.process.stdin.flush()
            line = self.lines.get(timeout=self.fixture.h.args.timeout)
        except (BrokenPipeError, queue.Empty) as exc:
            raise Blocked("rpc-stdio request failed/timed out: " + operation) from exc
        if line is None:
            raise Blocked("rpc-stdio ended before replying to " + operation)
        self.fixture.h.report["calls"].append({
            "operation": "cross.session." + operation, "fixture": self.fixture.directory.name,
            "elapsedSeconds": round(time.monotonic() - started, 4),
        })
        return self.fixture.decode(line, None, "cross.session." + operation, False)

    def __exit__(self, *_args: Any) -> None:
        if self.process is not None:
            if self.process.stdin:
                try:
                    self.process.stdin.close()
                except (BrokenPipeError, OSError):
                    pass
            try:
                self.process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                self.process.terminate()
                try:
                    self.process.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    self.process.kill()
                    self.process.wait(timeout=3)
            if self.process.stdout:
                self.process.stdout.close()
        if self.stderr_handle is not None:
            self.stderr_handle.close()


def fixture_document(target_id: str) -> dict[str, Any]:
    def run(name: str, text: str, **extras: Any) -> dict[str, Any]:
        return {"id": uid(name), "text": text, **extras}
    return {
        "schemaVersion": 1,
        "segments": [
            {"richText": {"id": uid("rich"), "paragraphs": [
                {"id": uid("title"), "style": "title", "runs": [run("title-run", "Parity fixture")]},
                {"id": uid("todo"), "style": "checklist", "isChecked": True, "indentLevel": 1,
                 "runs": [
                     run("secret-run", SECRET + " #研究/跨端 ", isBold=True, highlight="mint"),
                     run("link-run", "Fixture target", link={"note": {"noteId": target_id, "title": "Fixture target"}}),
                 ],
                 "taskMeta": {"dueDate": "2026-12-12T04:00:00Z", "hasTime": True, "priority": 3,
                              "isFlagged": True, "completedAt": "2026-12-10T03:00:00Z"}},
                {"id": uid("code"), "style": "monostyled", "codeLanguage": "rust",
                 "runs": [run("code-run", "let value = 2 + 3;", isInlineCode=True)]},
            ]}},
            {"table": {"id": uid("table"), "data": {"rows": [["字段", "Value"], ["保存", "2.5"]],
                                                       "hasHeaderRow": True, "columnWidths": [120, 180]}}},
            {"latex": {"id": uid("latex"), "expression": r"\frac{x^2+y^2}{z}"}},
            {"sketch": {"id": uid("sketch"), "sketchData": {
                "strokes": [{"id": uid("stroke"), "tool": "pen", "colorHex": "#1C1C1E",
                             "lineWidth": 2.5, "opacity": 1,
                             "points": [{"x": 4, "y": 5, "pressure": 0.75}, {"x": 8, "y": 9, "pressure": 1}]}],
                "paperStyle": "grid", "canvasHeight": 240,
            }}},
        ],
    }


def seed_rich_fixture(fixture: Fixture) -> tuple[str, dict[str, Any]]:
    fixture.ref("status")
    target = fixture.ref("note", "create", "--title", "Fixture target", "--body", "Synthetic target")
    note = fixture.ref("note", "create", "--title", "Parity fixture", "--body", "Synthetic body")
    note_id = note["id"]
    path = fixture.json_file("note-document.json", fixture_document(target["id"]))
    fixture.ref("note", "update", note_id, "--document", path)
    attachment_path = fixture.directory / "synthetic-attachment.txt"
    attachment_path.write_text("Only synthetic attachment content.\n", encoding="utf-8")
    fixture.ref("attachment", "add", note_id, attachment_path)
    fixture.ref("note", "versions", note_id, "--snapshot", "Parity pre-lock snapshot")
    fixture.write_fixture_sql("UPDATE attachments SET ocr_text=? WHERE note_id=?", (SECRET, note_id))
    complete = fixture.ref("note", "get", note_id, "--format", "json")
    fixture.h.check(
        "fixture.real-indexes",
        all(fixture.scalar(sql, (note_id,)) > 0 for sql in (
            "SELECT COUNT(*) FROM notes_fts WHERE note_id=?",
            "SELECT COUNT(*) FROM note_tasks_index WHERE note_id=?",
            "SELECT COUNT(*) FROM note_links WHERE source_note_id=?",
            "SELECT COUNT(*) FROM note_versions WHERE note_id=?",
        )),
        "Original-generated note really has FTS/tasks/links/history before lock; cleanup tests cannot pass vacuously.",
    )
    return note_id, complete["document"]


def assert_health(fixture: Fixture, label: str) -> None:
    fixture.h.check(label + ".version", fixture.scalar("PRAGMA user_version") == 7, "Schema remains v7.")
    fixture.h.check(label + ".wal", str(fixture.scalar("PRAGMA journal_mode")).lower() == "wal", "WAL is enabled.")
    fixture.h.check(label + ".integrity", fixture.scalar("PRAGMA integrity_check") == "ok", "SQLite structural integrity is sound.")
    fixture.h.check(label + ".foreign-keys", not fixture.rows("PRAGMA foreign_key_check"), "No dangling relational references.")


def assert_locked_storage(fixture: Fixture, note_id: str, label: str) -> bytes:
    note = fixture.rows("SELECT * FROM notes WHERE id=?", (note_id,))[0]
    flags = ["has_checklist", "has_attachments", "has_tables", "has_sketches",
             "has_links", "has_math", "word_count", "character_count"]
    fixture.h.check(
        label + ".plaintext-scrub",
        note["is_locked"] == 1 and note["document_json"] is None
        and note["plain_text"] == "" and note["snippet"] == ""
        and json.loads(note["tags_json"]) == [] and all(note[key] == 0 for key in flags)
        and note["thumbnail_attachment_id"] is None,
        "Locked SQL rows contain ciphertext plus metadata, with no body/snippet/tags/content-derived values.",
    )
    counts = {
        name: fixture.scalar(sql, (note_id,)) for name, sql in (
            ("fts", "SELECT COUNT(*) FROM notes_fts WHERE note_id=?"),
            ("tasks", "SELECT COUNT(*) FROM note_tasks_index WHERE note_id=?"),
            ("links", "SELECT COUNT(*) FROM note_links WHERE source_note_id=?"),
            ("history", "SELECT COUNT(*) FROM note_versions WHERE note_id=?"),
            ("ocr", "SELECT COUNT(*) FROM attachments WHERE note_id=? AND ocr_text IS NOT NULL"),
        )
    }
    fixture.h.check(label + ".index-scrub", all(value == 0 for value in counts.values()),
                    "Lock removes FTS/tasks/outgoing links/history and attachment OCR.", counts)
    payload = note["encrypted_payload"]
    fixture.h.check(
        label + ".payload-layout",
        isinstance(payload, bytes) and len(payload) >= 44 and note["salt"] == payload[:16],
        "Ciphertext has salt+nonce+GCM-tag framing and the separate salt column matches.",
    )
    return payload


def assert_verifier(fixture: Fixture, label: str) -> None:
    salt = fixture.scalar("SELECT value FROM metadata WHERE key='master_password_salt'")
    verifier = fixture.scalar("SELECT value FROM metadata WHERE key='master_password_verifier'")
    fixture.h.check(label + ".records", isinstance(salt, bytes) and len(salt) == 16
                    and isinstance(verifier, bytes) and len(verifier) == 32,
                    "Master password salt/verifier use the original binary metadata records.")
    derived = hashlib.pbkdf2_hmac("sha256", TEST_PASSWORD.encode(), salt, 100000, dklen=32)
    expected = hashlib.sha256(b"AexusNotes-Verifier-v1:" + derived).digest()
    fixture.h.check(label + ".pbkdf2", hmac.compare_digest(verifier, expected),
                    "Independent Python PBKDF2/SHA256 reproduces the Swift master-password verifier.")


def schema_description(fixture: Fixture) -> dict[str, Any]:
    raw = fixture.rows("SELECT name,sql FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'")
    virtual = [row["name"] for row in raw if "CREATE VIRTUAL TABLE" in (row["sql"] or "").upper()]
    shadow_names = {
        name + suffix for name in virtual
        for suffix in ("_data", "_idx", "_content", "_docsize", "_config")
    }
    result: dict[str, Any] = {}
    for table in raw:
        name = table["name"]
        if name in shadow_names:
            continue
        quoted = quote_identifier(name)
        columns = {
            row["name"]: {
                "type": (row["type"] or "").upper().strip(), "notnull": row["notnull"],
                "default": normalize_default(row["dflt_value"]), "pk": row["pk"],
            }
            for row in fixture.rows("PRAGMA table_info(" + quoted + ")")
        }
        grouped: dict[int, list[dict[str, Any]]] = {}
        for row in fixture.rows("PRAGMA foreign_key_list(" + quoted + ")"):
            grouped.setdefault(row["id"], []).append(row)
        foreign_keys = set()
        for rows in grouped.values():
            ordered = sorted(rows, key=lambda row: row["seq"])
            first = ordered[0]
            foreign_keys.add((
                first["table"], first["on_update"], first["on_delete"], first["match"],
                tuple((row["from"], row["to"]) for row in ordered),
            ))
        result[name] = {"columns": columns, "foreignKeys": foreign_keys, "sql": table["sql"]}
    return result


def check_schema(h: Harness) -> None:
    reference = Fixture(h, "schema-reference")
    cross = Fixture(h, "schema-cross")
    reference.ref("status")
    cross.rpc("status")
    source = schema_description(reference)
    candidate = schema_description(cross)
    h.check("schema.required-tables", set(source) <= set(candidate),
            "Every original Schema v7 table/FTS surface exists; additional helper tables are allowed.",
            {"missing": sorted(set(source) - set(candidate)), "additional": sorted(set(candidate) - set(source))})
    for table, definition in source.items():
        current = candidate[table]
        missing = sorted(set(definition["columns"]) - set(current["columns"]))
        mismatches = [
            name for name, properties in definition["columns"].items()
            if name in current["columns"] and current["columns"][name] != properties
        ]
        h.check(
            "schema." + table + ".columns", not missing and not mismatches,
            "Required names/types/nullability/defaults/primary-key positions match the original; extra columns are tolerated.",
            {"missing": missing, "incompatible": mismatches},
        )
        h.check(
            "schema." + table + ".foreign-keys",
            definition["foreignKeys"] <= current["foreignKeys"],
            "Original foreign-key targets, compound columns and delete/update actions are preserved.",
        )
    fts_sql = candidate["notes_fts"]["sql"] or ""
    h.check("schema.fts-tokenizer", bool(re.search(r"tokenize\s*=\s*['\"]unicode61['\"]", fts_sql, re.I)),
            "notes_fts uses the original unicode61 tokenizer.")
    h.check("schema.fts-id-unindexed", bool(re.search(r"note_id\s+UNINDEXED", fts_sql, re.I)),
            "Entity identity is not indexed as searchable content.")
    assert_health(reference, "reference")
    assert_health(cross, "cross")
    h.check("schema.original-doctor-on-cross", cross.ref("doctor")["healthy"] is True,
            "Original CLI can open and validate the cross-created schema, not only its own schema.")
    cross.rpc("doctor")


def check_note_and_lock(h: Harness) -> None:
    source = Fixture(h, "note-source")
    note_id, expected_document = seed_rich_fixture(source)
    fixture = source.clone("note-cross-roundtrip")
    got = fixture.rpc("note.get", {"id": note_id})
    h.equal("note.swift-to-rust", got["document"], expected_document,
            "Cross decodes original runs/paragraphs/table/LaTeX/sketch/attachment and Unix task dates.")
    fixture.rpc("note.update", {"id": note_id, "document": semantic(expected_document)})
    original_read = fixture.ref("note", "get", note_id, "--format", "json")
    h.equal("note.rust-to-swift", original_read["document"], expected_document,
            "Saving through cross retains an original-readable semantic NoteDocument and stable segment IDs.")
    fixture.ref("note", "lock", note_id, "--password", TEST_PASSWORD)
    before_payload = assert_locked_storage(fixture, note_id, "lock.original")
    assert_verifier(fixture, "lock.original-verifier")
    fixture.rpc("note.unlock", {"id": note_id, "password": WRONG_PASSWORD}, expect_error=True)
    h.check("lock.wrong-password-no-write",
            fixture.scalar("SELECT encrypted_payload FROM notes WHERE id=?", (note_id,)) == before_payload,
            "A failed cross decryption cannot mutate the original ciphertext.")
    unlocked = fixture.rpc("note.unlock", {"id": note_id, "password": TEST_PASSWORD})
    h.equal("lock.swift-aes-to-rust", unlocked["document"], expected_document,
            "Cross decrypts Swift AES-GCM including the encrypted 2001 epoch task dates.")
    h.check("lock.session-flag", unlocked["isLocked"] is True,
            "Session unlock does not pretend the persistent note has lost its lock.")
    assert_locked_storage(fixture, note_id, "lock.after-session-unlock")
    valid = fixture.rpc("security.verifyPassword", {"password": TEST_PASSWORD})
    invalid = fixture.rpc("security.verifyPassword", {"password": WRONG_PASSWORD})
    h.check("lock.master-verifier-api", valid.get("valid") is True and invalid.get("valid") is False,
            "Cross verifies the original PBKDF2/master metadata and rejects the wrong password.")
    fixture.rpc("note.removeLock", {"id": note_id, "password": TEST_PASSWORD})
    unlocked_ref = fixture.ref("note", "get", note_id, "--format", "json")
    h.equal("lock.remove-retains-body", unlocked_ref["document"], expected_document,
            "Explicit removeLock persists a fully original-readable plaintext document.")
    h.check("lock.remove-state", fixture.scalar("SELECT is_locked FROM notes WHERE id=?", (note_id,)) == 0,
            "Only explicit removeLock changes persistent lock state.")
    fixture.rpc("note.history.snapshot", {"id": note_id, "reason": "Cross pre-lock fixture"})
    fixture.write_fixture_sql("UPDATE attachments SET ocr_text=? WHERE note_id=?", (SECRET, note_id))
    h.check("lock.cross-history-populated", fixture.scalar(
        "SELECT COUNT(*) FROM note_versions WHERE note_id=?", (note_id,)) > 0,
        "Cross has actual persisted history before its lock scrub is exercised.")
    fixture.rpc("note.lock", {"id": note_id, "password": TEST_PASSWORD})
    after_payload = assert_locked_storage(fixture, note_id, "lock.cross")
    h.check("lock.fresh-randomness", before_payload[:28] != after_payload[:28],
            "Re-encryption generates a fresh salt/nonce rather than replaying the imported payload.")
    decoded = fixture.ref("note", "get", note_id, "--password", TEST_PASSWORD, "--format", "json")
    h.equal("lock.rust-aes-to-swift", decoded["document"], expected_document,
            "Original Swift decrypts cross-produced ciphertext with all content/task dates intact.")
    fixture.ref("note", "get", note_id, "--password", WRONG_PASSWORD, "--format", "json", expect_error=True)
    assert_locked_storage(fixture, note_id, "lock.after-original-read")
    assert_health(fixture, "lock.roundtrip-health")

    fresh = Fixture(h, "lock-cross-created")
    fresh.rpc("status")
    fresh.rpc("security.setPassword", {"password": TEST_PASSWORD, "hint": "Synthetic fixture only"})
    target = fresh.rpc("note.create", {"title": "Fixture target", "text": "Synthetic target"})
    document = semantic(fixture_document(target["id"]))
    created = fresh.rpc("note.create", {"title": "Parity fixture", "document": document})
    fresh.rpc("note.lock", {"id": created["id"], "password": TEST_PASSWORD})
    assert_verifier(fresh, "lock.cross-created-verifier")
    cross_origin = fresh.ref("note", "get", created["id"], "--password", TEST_PASSWORD, "--format", "json")
    h.equal("lock.cross-created-swift-read", cross_origin["document"], document,
            "A cross-created password/database/document is independently decryptable by the original CLI.")


def check_persistent_session(h: Harness) -> None:
    fixture = Fixture(h, "session-cross")
    note_id, document = seed_rich_fixture(fixture)
    fixture.ref("note", "lock", note_id, "--password", TEST_PASSWORD)
    original_payload = assert_locked_storage(fixture, note_id, "session.before")
    changed_document = semantic(copy.deepcopy(document))
    changed_document["segments"][0]["richText"]["paragraphs"][1]["runs"][0]["text"] = SECRET + " session edited"
    with RPCSession(fixture) as session:
        response = session.request("note.unlock", {"id": note_id, "password": TEST_PASSWORD})
        h.equal("session.unlock-body", response["document"], document,
                "Persistent RPC session unlocks the genuine encrypted document.")
        fetched = session.request("note.get", {"id": note_id})
        h.equal("session.cached-get", fetched["document"], document,
                "Subsequent get uses the same real unlocked store session.")
        session.request("note.update", {"id": note_id, "document": changed_document})
        payload = assert_locked_storage(fixture, note_id, "session.after-edit")
        h.check("session.edit-reencrypts", payload != original_payload,
                "Editing an unlocked-in-memory locked note persists newly encrypted content, never plaintext.")
        session.request("note.close", {"id": note_id})
        closed = session.request("note.get", {"id": note_id})
        h.check("session.close-redacts", SECRET not in json.dumps(closed, ensure_ascii=False),
                "Closing the unlocked session removes body content from subsequent API responses.")
    original = fixture.ref("note", "get", note_id, "--password", TEST_PASSWORD, "--format", "json")
    h.equal("session.original-sees-edit", original["document"], changed_document,
            "Original Swift independently decrypts the session-edited ciphertext.")
    assert_locked_storage(fixture, note_id, "session.final")


def tree_state(fixture: Fixture, kind: str, entity_id: str) -> dict[str, Any]:
    table = {"notes": "notes", "notion": "block_pages"}[kind]
    records = fixture.rows(
        "SELECT id,folder_id,parent_note_id,parent_page_id,page_trash_root_id,is_deleted,sort_order FROM "
        + table + " WHERE id=?", (entity_id,),
    )
    if len(records) != 1:
        raise Failed("Expected one tree node " + kind + ":" + entity_id)
    return records[0]


def original_tree_ids(entries: Any) -> set[tuple[str, str]]:
    if not isinstance(entries, list):
        raise Failed("Original pages tree did not return an array")
    return {(entry["reference"]["kind"], entry["reference"]["id"]) for entry in entries}


def check_mixed_tree(h: Harness) -> None:
    fixture = Fixture(h, "mixed-tree")
    root = fixture.ref("pages", "create", "notes", "--title", "Root note")["id"]
    page = fixture.ref("pages", "create", "notion", "--title", "Child page", "--body", "# Heading\n\nBlock body",
                       "--parent", "notes:" + root)["id"]
    child = fixture.ref("pages", "create", "notes", "--title", "Nested note", "--parent", "notion:" + page)["id"]
    earlier = fixture.ref("pages", "create", "notes", "--title", "Previously deleted", "--parent", "notion:" + page)["id"]
    fixture.ref("pages", "trash", "notes:" + earlier)
    fixture.rpc("tree.delete", {"kind": "notes", "id": root})
    for kind, entity_id in (("notes", root), ("notion", page), ("notes", child)):
        row = tree_state(fixture, kind, entity_id)
        h.check("tree.trash." + kind + "." + entity_id[:8],
                row["is_deleted"] == 1 and row["page_trash_root_id"] == root,
                "Cross trash marks every active mixed-kind descendant with the common trash root.")
    h.check("tree.prior-root-preserved", tree_state(fixture, "notes", earlier)["page_trash_root_id"] == earlier,
            "An independently deleted child retains its own deletion cohort.")
    fixture.rpc("tree.restore", {"kind": "notes", "id": root})
    visible = original_tree_ids(fixture.ref("pages", "tree"))
    h.check("tree.original-observes-restore",
            {("notes", root), ("notion", page), ("notes", child)} <= visible and ("notes", earlier) not in visible,
            "Original CLI sees the restored mixed subtree while the earlier-deleted child stays in Trash.")
    h.check("tree.prior-child-stays-deleted", tree_state(fixture, "notes", earlier)["is_deleted"] == 1,
            "Restoration does not resurrect unrelated prior deletions.")
    before = tree_state(fixture, "notes", root)
    fixture.rpc("tree.move", {"kind": "notes", "id": root, "parent": {"kind": "notes", "id": child}},
                expect_error=True)
    h.equal("tree.cycle-no-mutation", tree_state(fixture, "notes", root), before,
            "Rejected cyclic moves leave placement and trash metadata untouched.")
    before_ids = {
        ("notes", row["id"]) for row in fixture.rows("SELECT id FROM notes WHERE is_deleted=0")
    } | {("notion", row["id"]) for row in fixture.rows("SELECT id FROM block_pages WHERE is_deleted=0")}
    fixture.rpc("tree.duplicate", {"kind": "notes", "id": root})
    after_entries = fixture.ref("pages", "tree")
    after_ids = original_tree_ids(after_entries)
    added = after_ids - before_ids
    h.check("tree.duplicate-descendants",
            sum(kind == "notes" for kind, _ in added) == 2 and sum(kind == "notion" for kind, _ in added) == 1,
            "Duplicate copies the active mixed subtree with fresh IDs and does not copy previously deleted children.")
    new_refs = {kind + ":" + entity_id for kind, entity_id in added}
    copied_children = []
    for entry in after_entries:
        reference = entry["reference"]
        if (reference["kind"], reference["id"]) in added and entry.get("parent"):
            parent = entry["parent"]
            copied_children.append(parent["kind"] + ":" + parent["id"])
    h.check("tree.duplicate-remaps-parents",
            len(copied_children) == 2 and all(parent in new_refs for parent in copied_children),
            "Copied descendants reference copied parents instead of the source subtree.")
    fixture.ref("pages", "trash", "notes:" + root)
    fixture.rpc("tree.restore", {"kind": "notes", "id": root})
    assert_health(fixture, "tree.health")


def cross_search_ids(result: Any) -> set[str]:
    if not isinstance(result, dict) or not isinstance(result.get("results"), list):
        raise Blocked("search result contract differs from core-api.md: expected {results:[...]}")
    return {
        item["id"] for item in result["results"]
        if item.get("kind") == "note" and isinstance(item.get("id"), str)
    }


def check_cjk_search(h: Harness) -> None:
    fixture = Fixture(h, "cjk-search")
    visible = fixture.ref("note", "create", "--title", "Visible fixture",
                          "--body", "计划进行知识拓扑迁移验证。 #研究/跨端")["id"]
    deleted = fixture.ref("note", "create", "--title", "Deleted fixture",
                          "--body", "另一份知识拓扑迁移验证。")["id"]
    locked = fixture.ref("note", "create", "--title", "Locked fixture",
                         "--body", "私密青蓝蚀刻测试，仅限加密正文。")["id"]
    fixture.ref("note", "delete", deleted)
    fixture.ref("note", "lock", locked, "--password", TEST_PASSWORD)
    found = cross_search_ids(fixture.rpc("search", {"query": "拓扑", "limit": 100}))
    h.check("search.cjk-substring", visible in found and deleted not in found,
            "An interior CJK substring is found and a soft-deleted matching note is excluded.")
    secret_search = fixture.rpc("search", {"query": "蚀刻", "limit": 100})
    h.check("search.locked-excluded", locked not in cross_search_ids(secret_search)
            and "私密青蓝蚀刻测试" not in json.dumps(secret_search, ensure_ascii=False),
            "Search neither returns locked body matches nor leaks their content in snippets.")
    tags = fixture.rpc("tag.list")
    h.check("search.unicode-nested-tag",
            any(tag.get("name") == "研究/跨端" and tag.get("count", 0) >= 1 for tag in tags),
            "Unicode/nested tag metadata from the original document survives import.")
    created = fixture.rpc("note.create", {"title": "Cross search fixture", "text": "跨端中文回写能力验证。"})
    original_hits = fixture.ref("search", "回写", "--scope", "notes", "--limit", "100")
    h.check("search.cross-index-readable",
            any(hit.get("id") == created["id"] for hit in original_hits),
            "Original search finds a cross-created note via its real persisted body/index.")
    assert_health(fixture, "search.health")


def view_projection(tabs: Any) -> dict[str, Any]:
    if not isinstance(tabs, list):
        raise Failed("Saved viewTabs must be an array")
    result: dict[str, Any] = {}
    for tab in tabs:
        view_type = tab["viewType"]
        if view_type in result:
            raise Failed("Fixture unexpectedly contains duplicate saved view type " + view_type)
        result[view_type] = semantic({
            key: tab.get(key, default) for key, default in (
                ("id", None), ("name", ""), ("viewType", None), ("filterGroup", {}),
                ("sortRules", []), ("groupBy", {}), ("columnSummaries", {}),
                ("timelineScale", "month"), ("showCompleted", True),
                ("hiddenPropertyKeys", []), ("columnWidths", {}),
            )
        })
    return result


def original_item(fixture: Fixture, database_id: str, item_id: str) -> dict[str, Any]:
    items = fixture.ref("workspace", "db-items", database_id)
    matches = [item for item in items if item["id"] == item_id]
    if len(matches) != 1:
        raise Failed("Original CLI did not decode the requested workspace item")
    return matches[0]


def check_workspace(h: Harness) -> None:
    fixture = Fixture(h, "workspace")
    database = fixture.ref("workspace", "db-create", "--title", "Fixture database",
                           "--view", "table", "--columns", "Todo,Doing,Done")
    database_id = database["id"]
    schemas = [
        "Effort:number", "Stage:select=Draft,Ready", "Labels:multiSelect=A,B",
        "Verified:checkbox", "Target:date", "URL:url", "Description:text",
    ]
    options = [token for schema in schemas for token in ("--property", schema)]
    database = fixture.ref("workspace", "db-update", database_id, *options)
    item = fixture.ref("workspace", "db-item-add", database_id, "--title", "Release fixture",
                      "--column", "Todo", "--priority", "high", "--due-date", "2026-12-12T04:00:00Z")
    item_id = item["id"]
    fixture.ref("workspace", "db-item-add", database_id, "--title", "Unrelated fixture", "--column", "Todo")
    assignments = [
        "Effort=2.5", "Stage=Ready", "Labels=A,B", "Verified=true",
        "Target=2026-12-13T08:30:00Z", "URL=https://example.invalid/fixture",
        "Description=中文 typed fixture",
    ]
    options = [token for assignment in assignments for token in ("--property", assignment)]
    fixture.ref("workspace", "db-item-update", item_id, *options)
    reference_item = original_item(fixture, database_id, item_id)
    reference_values = property_map(reference_item["propertyValues"])
    h.check("workspace.seven-types-fixture",
            {prop["type"] for prop in database["properties"]} ==
            {"number", "select", "multiSelect", "checkbox", "date", "url", "text"}
            and len(reference_values) == 7,
            "Original fixture contains all seven real typed properties with populated values.")

    for index, view_type in enumerate(("list", "board", "table", "calendar", "gallery", "timeline")):
        patch = {
            "filterGroup": {"id": uid("filter-" + view_type), "conjunction": "and",
                            "rules": [{"id": uid("rule-" + view_type), "field": "builtin:title",
                                       "op": "contains", "value": "Release", "isEnabled": True}],
                            "subgroups": []},
            "sortRules": [{"id": uid("sort-" + view_type), "field": "builtin:dueDate",
                           "ascending": index % 2 == 0}],
            "showCompleted": view_type != "board",
        }
        fixture.ref("workspace", "db-view", database_id, "--view", view_type,
                    "--file", fixture.json_file("view-" + view_type + ".json", patch))
    original_tabs = fixture.ref("workspace", "db-views", database_id)
    h.check("workspace.six-source-views", set(view_projection(original_tabs)) == VIEW_TYPES,
            "Original CLI creates/decodes six persisted view configurations including Timeline.")
    imported = fixture.rpc("workspace.database.get", {"id": database_id})
    h.equal("workspace.schema-preserved", imported["properties"], database["properties"],
            "Cross preserves property IDs/options/types, rather than flattening typed columns.")
    h.equal("workspace.six-view-import", view_projection(imported["advancedConfig"]["viewTabs"]),
            view_projection(original_tabs), "Each original saved view retains its independent filter/sort/layout state.")
    fetched = fixture.rpc("workspace.item.get", {"id": item_id})
    h.equal("workspace.values-swift-to-rust", semantic(property_map(fetched["propertyValues"])),
            semantic(reference_values), "Cross reads Swift external-tag property values and date payloads.")

    values = semantic(copy.deepcopy(reference_values))
    property_ids = {prop["name"]: prop["id"] for prop in database["properties"]}
    values[property_ids["Effort"]] = {"number": {"_0": 9.75}}
    values[property_ids["Verified"]] = {"checkbox": {"_0": False}}
    fixture.rpc("workspace.item.update", {"id": item_id, "propertyValues": values})
    reread = original_item(fixture, database_id, item_id)
    h.equal("workspace.values-rust-to-swift", semantic(property_map(reread["propertyValues"])), values,
            "Original reads cross-written numeric/boolean changes and all unchanged select/list/date/URL/text values.")

    config = json.loads(fixture.scalar(
        "SELECT advanced_config_json FROM workspace_databases WHERE id=?", (database_id,)))
    timeline = next(tab for tab in config["viewTabs"] if tab["viewType"] == "timeline")
    timeline["timelineScale"] = "week"
    timeline["hiddenPropertyKeys"] = ["builtin:isFlagged"]
    timeline["columnWidths"] = {"builtin:title": 317.0}
    config["activeViewType"] = "timeline"
    config["activeViewTabId"] = timeline["id"]
    config["timelineScale"] = "week"
    config["filterGroup"] = copy.deepcopy(timeline["filterGroup"])
    config["sortRules"] = copy.deepcopy(timeline["sortRules"])
    config["groupBy"] = copy.deepcopy(timeline["groupBy"])
    config["wrapTableCells"] = True
    config["timelineSpansByKey"] = {
        item_id: {"startDate": timestamp("2026-12-11T04:00:00Z"),
                  "endDate": timestamp("2026-12-13T04:00:00Z")}
    }
    fixture.rpc("workspace.view.update", {"databaseId": database_id, "config": config})
    fixture.rpc("workspace.database.update", {"id": database_id, "title": "Fixture database cross"})
    stored = json.loads(fixture.scalar(
        "SELECT advanced_config_json FROM workspace_databases WHERE id=?", (database_id,)))
    h.equal("workspace.six-view-save", view_projection(stored["viewTabs"]), view_projection(config["viewTabs"]),
            "Saving configuration and unrelated database metadata preserves all six independent tabs.")
    h.check("workspace.timeline-active",
            stored.get("activeViewType") == "timeline" and stored.get("activeViewTabId") == timeline["id"],
            "Timeline is selected in V2 advanced config with a valid saved-tab ID.")
    h.check("workspace.legacy-view-readable",
            fixture.scalar("SELECT default_view FROM workspace_databases WHERE id=?", (database_id,)) in
            {"list", "board", "table", "calendar", "gallery"},
            "Timeline does not corrupt the legacy five-value default_view enum.")
    h.equal("workspace.timeline-dates", stored.get("timelineSpansByKey"), config["timelineSpansByKey"],
            "Timeline ranges persist numeric Unix dates for the original epoch decoder.")
    h.equal("workspace.original-decodes-cross-views",
            view_projection(fixture.ref("workspace", "db-views", database_id)),
            view_projection(config["viewTabs"]),
            "Original Swift decodes cross-written advanced config rather than silently replacing it with defaults.")
    groups = fixture.ref("workspace", "db-view-items", database_id, "--view", "timeline")
    expected_ids = {entry["id"] for group in groups for entry in group["items"]}
    queried = fixture.rpc("workspace.query", {"databaseId": database_id, "viewId": timeline["id"],
                                             "showCompleted": True})
    if not isinstance(queried, dict) or not isinstance(queried.get("items"), list):
        raise Blocked("workspace.query must return {items,...} as documented in core-api.md")
    h.check("workspace.real-filter-query",
            {entry["id"] for entry in queried["items"]} == expected_ids == {item_id},
            "Saved compound filter is actually evaluated by both implementations; unrelated row is excluded.")
    done = next(column["id"] for column in database["columns"] if column["name"] == "Done")
    todo = next(column["id"] for column in database["columns"] if column["name"] == "Todo")
    fixture.rpc("workspace.item.move", {"id": item_id, "columnId": done})
    completed = original_item(fixture, database_id, item_id)
    h.check("workspace.stage-completes",
            completed["isCompleted"] is True and completed.get("completedAt") is not None,
            "Moving into completed Board stage synchronizes task completion and timestamp.")
    fixture.rpc("workspace.item.move", {"id": item_id, "columnId": todo})
    reopened = original_item(fixture, database_id, item_id)
    h.check("workspace.stage-reopens",
            reopened["isCompleted"] is False and reopened.get("completedAt") is None,
            "Moving back out of completed stage clears completion consistently.")
    assert_health(fixture, "workspace.health")


def check_database_import(h: Harness) -> None:
    source = Fixture(h, "import-source")
    note_id, document = seed_rich_fixture(source)
    page = source.ref("pages", "create", "notion", "--title", "Imported block page",
                      "--body", "# Source heading\n\nRetained body")
    database = source.ref("workspace", "db-create", "--title", "Imported database", "--view", "table")
    source_rows = source.rows("SELECT id,title,document_json,encrypted_payload FROM notes ORDER BY id")
    destination = Fixture(h, "import-destination")
    destination.rpc("status")
    # Keep a committed synthetic record in WAL so a naive main-file copy fails.
    wal_marker = b"synthetic-committed-wal-import-probe"
    keeper = source.connection(writable=True)
    try:
        keeper.execute("PRAGMA wal_autocheckpoint=0")
        keeper.execute("INSERT INTO metadata(key,value) VALUES (?,?)",
                       ("core_parity_wal_probe", wal_marker))
        keeper.commit()
        wal_path = Path(str(source.db) + "-wal")
        h.check("import.live-wal-fixture", wal_path.is_file() and wal_path.stat().st_size > 32,
                "The disposable source has committed WAL content; import is not tested only against a cold file.")
        destination.rpc("database.import", {"path": str(source.db)})
    finally:
        keeper.close()
    h.check("import.includes-committed-wal",
            destination.scalar("SELECT value FROM metadata WHERE key='core_parity_wal_probe'") == wal_marker,
            "Import includes committed WAL pages via a consistent SQLite snapshot.")
    h.equal("import.note-document", destination.rpc("note.get", {"id": note_id})["document"], document,
            "Explicit import copies original Schema v7 documents into the independent destination.")
    h.check("import.page-and-database",
            destination.rpc("pages.get", {"id": page["id"]})["title"] == "Imported block page"
            and destination.rpc("workspace.database.get", {"id": database["id"]})["title"] == "Imported database",
            "Import preserves page/workspace entities in addition to Notes.")
    h.equal("import.source-unchanged", source.rows(
        "SELECT id,title,document_json,encrypted_payload FROM notes ORDER BY id"), source_rows,
        "Import does not mutate the source fixture's content or ciphertext.")
    h.check("import.attachments", destination.ref("doctor")["healthy"] is True,
            "Original doctor verifies imported attachment paths/files and cross-entity references.")
    assert_health(destination, "import.health")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--cross-cli", type=Path, required=True, help="Built aexus-cross CLI binary; never builds it.")
    parser.add_argument("--reference-cli", type=Path, required=True, help="Original headless aexus CLI binary.")
    parser.add_argument("--work-dir", type=Path, required=True, help="Parent for a new, uniquely owned synthetic run directory.")
    parser.add_argument("--timeout", type=float, default=45, help="Maximum seconds per CLI request (default: 45).")
    parser.add_argument("--rpc-stdio-command", default="rpc-stdio",
                        help="Persistent JSON-lines command; protocol is {operation,payload} → {ok,data,error}.")
    args = parser.parse_args()
    if args.timeout <= 0 or not math.isfinite(args.timeout):
        parser.error("--timeout must be a positive finite number")
    for field in ("cross_cli", "reference_cli"):
        path = getattr(args, field).expanduser().resolve()
        if not path.is_file() or not os.access(path, os.X_OK):
            parser.error("--" + field.replace("_", "-") + " must name an existing executable")
        setattr(args, field, path)
    args.work_dir = args.work_dir.expanduser().resolve()
    protected = [
        Path("/Applications"),
        Path("/Users/djf/develop/CS/Aexus-Notes"),
        Path.home() / "Library/Application Support/AexusNotes",
    ]
    protected.extend(parent for parent in args.reference_cli.parents if parent.suffix == ".app")
    if args.work_dir in {Path("/"), Path.home(), Path("/Users")}:
        parser.error("--work-dir must be a dedicated task directory, not a broad user/system root")
    for path in protected:
        path = path.resolve()
        if args.work_dir == path or path in args.work_dir.parents:
            parser.error("--work-dir cannot be inside a protected reference application/repository/data directory")
    if args.work_dir.exists() and not args.work_dir.is_dir():
        parser.error("--work-dir must be a directory")
    args.work_dir.mkdir(parents=True, exist_ok=True)
    return args


def main() -> int:
    harness = Harness(parse_args())
    suites = [
        ("schema-v7-required-columns-and-foreign-keys", check_schema),
        ("note-json-and-two-way-aes-date-roundtrip", check_note_and_lock),
        ("persistent-unlock-edit-close-privacy", check_persistent_session),
        ("mixed-notes-pages-trash-restore-and-duplicate", check_mixed_tree),
        ("cjk-search-and-lock-deletion-exclusion", check_cjk_search),
        ("typed-workspace-and-six-saved-views", check_workspace),
        ("explicit-isolated-v7-database-import", check_database_import),
    ]
    for name, function in suites:
        harness.suite(name, function)
    return harness.finish()


if __name__ == "__main__":
    sys.exit(main())
