#!/usr/bin/env python3
"""Manager-only CLI/RPC edge regressions; standard library, no GUI/build/git.

Required: --cross-cli --reference-cli --work-dir. The work directory and the
reference executable must be inside a real /tmp/aexus-cross-manager-* tree.
Every invocation creates a fresh core-edges-* run directory. All databases,
attachments, hard links, WAVs, logs and reports stay there; nothing is cleaned.

Checks: exact optional updatedAt CAS via two persistent processes; two-way native
WAV audio documents and failed-import rollback; dangerous import layouts and
collision/purge cleanup.

Audio is generated as silent PCM bytes, never played or recorded. Imported
fixtures are produced by the real CLIs, not by a replacement database schema.
CAS and backup safety checks are invariants, not claimed Swift/Rust differentials.
Missing operations, malformed envelopes and unavailable fixtures are BLOCKED.
Exit: 0 all cases pass; 1 any FAIL; 2 any BLOCKED/incomplete/invalid invocation.
Authored without execution: Manager alone owns compilation and validation.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import queue
import re
import sqlite3
import subprocess
import sys
import tempfile
import threading
import time
import wave
from datetime import datetime, timezone
from typing import Any, Callable


GAPS = re.compile(
    r"unknown (?:operation|command|subcommand)|unsupported operation|"
    r"unrecognized subcommand|unexpected argument|not implemented|unimplemented",
    re.IGNORECASE,
)
class Failed(RuntimeError):
    pass


class Blocked(RuntimeError):
    pass


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def encode(value: Any) -> str:
    return json.dumps(value, ensure_ascii=False, sort_keys=True, allow_nan=False)


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def real_number(value: Any) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def task_root(path: Path) -> Path:
    """Resolve /tmp on macOS, then require its immediate real manager child."""
    temporary = Path("/tmp").resolve(strict=True)
    resolved = path.resolve(strict=True)
    try:
        parts = resolved.relative_to(temporary).parts
    except ValueError as exc:
        raise ValueError("Path must be inside /tmp/aexus-cross-manager-*") from exc
    if not parts or not parts[0].startswith("aexus-cross-manager-") or parts[0] == "aexus-cross-manager-":
        raise ValueError("Path needs a dedicated aexus-cross-manager-* temporary root")
    root = temporary / parts[0]
    if not root.is_dir() or root.is_symlink():
        raise ValueError("Manager temporary root must be a real directory")
    return root


class Harness:
    def __init__(self, args: argparse.Namespace) -> None:
        self.args = args
        self.root = Path(tempfile.mkdtemp(prefix="core-edges-", dir=args.work_dir)).resolve()
        self.logs = self.root / "logs"
        self.logs.mkdir()
        (self.root / "OWNED_BY_CORE_EDGES_HARNESS").write_text(
            "Synthetic CLI/RPC fixtures only. Preserve this run for Manager review.\n", encoding="utf-8"
        )
        self.report: dict[str, Any] = {
            "startedAt": utc_now(), "workDirectory": str(self.root),
            "crossCli": str(args.cross_cli), "referenceCli": str(args.reference_cli),
            "scope": "CAS, native audio, source-safe import and attachment purge; no GUI/performance claim",
            "evidenceKinds": {
                "runtime_differential": "Both real Swift and Rust CLIs read the generated document/metadata",
                "invariant": "Required data-safety or protocol behavior, not original-runtime parity",
            },
            "cases": [], "calls": [], "complete": False,
        }
        self.current: dict[str, Any] | None = None
        self.serial = 0
        self.save()

    def owned(self, path: Path) -> Path:
        result = path.resolve()
        if result == self.root or self.root not in result.parents:
            raise Failed("Refused access outside this fresh harness directory: " + str(path))
        return result

    def check(self, name: str, condition: bool, details: Any = None) -> None:
        if self.current is None:
            raise Failed("Assertion was not attached to a test case")
        result: dict[str, Any] = {"name": name, "status": "PASS" if condition else "FAIL"}
        if details is not None:
            result["details"] = details
        self.current["assertions"].append(result)

    def case(self, name: str, evidence: str, function: Callable[[], None]) -> None:
        record: dict[str, Any] = {
            "name": name, "evidenceKind": evidence, "status": "RUNNING", "assertions": []
        }
        self.current = record
        self.report["cases"].append(record)
        started = time.monotonic()
        try:
            function()
            if not record["assertions"]:
                raise Blocked("No runtime assertions were executed")
            record["status"] = "PASS"
        except Blocked as exc:
            record.update(status="BLOCKED", reason=str(exc))
        except Exception as exc:
            record.update(status="FAIL", reason=type(exc).__name__ + ": " + str(exc))
        finally:
            if any(check["status"] == "FAIL" for check in record["assertions"]):
                record["status"] = "FAIL"
            record["elapsedSeconds"] = round(time.monotonic() - started, 3)
            self.current = None
            self.save()

    def next_log(self, label: str) -> Path:
        self.serial += 1
        safe = re.sub(r"[^a-zA-Z0-9_.-]", "_", label)[:90]
        return self.logs / (str(self.serial).zfill(4) + "-" + safe)

    def save(self) -> None:
        destination = self.root / "core-edges-report.json"
        temporary = self.root / "core-edges-report.json.tmp"
        temporary.write_text(json.dumps(self.report, ensure_ascii=False, indent=2, allow_nan=False) + "\n", encoding="utf-8")
        os.replace(temporary, destination)

    def finish(self) -> int:
        states = [case["status"] for case in self.report["cases"]]
        complete = bool(states) and all(state == "PASS" for state in states)
        counts = {state: states.count(state) for state in ("PASS", "FAIL", "BLOCKED")}
        self.report.update(complete=complete, finishedAt=utc_now(), summary=counts)
        self.save()
        print(encode({"complete": complete, **counts, "report": str(self.root / "core-edges-report.json")}))
        return 0 if complete else (1 if "FAIL" in states else 2)


def parse_envelope(text: str, label: str, stderr: str = "") -> dict[str, Any]:
    try:
        result = json.loads(text)
    except json.JSONDecodeError as exc:
        raise Blocked(label + ": no valid JSON response; see retained CLI/RPC logs") from exc
    if not isinstance(result, dict) or not isinstance(result.get("ok"), bool):
        raise Blocked(label + ": missing real {ok,data,error} envelope")
    if not result["ok"] and GAPS.search(encode(result.get("error")) + stderr):
        raise Blocked(label + ": required interface is unavailable: " + encode(result.get("error"))[:500])
    return result


def data_of(result: dict[str, Any], label: str) -> Any:
    if not result["ok"]:
        raise Failed(label + " failed: " + encode(result.get("error"))[:800])
    if "data" not in result:
        raise Blocked(label + ": successful envelope has no data")
    return result["data"]


class Fixture:
    def __init__(self, harness: Harness, name: str, database: Path | None = None) -> None:
        self.h = harness
        self.directory = harness.owned(harness.root / name)
        self.directory.mkdir()
        self.db = harness.owned(database or self.directory / "fixture.sqlite")
        self.db.parent.mkdir(parents=True, exist_ok=True)
        self.attachments = self.directory / "Attachments"
        self.attachments.mkdir()

    def environment(self) -> dict[str, str]:
        result = {key: value for key, value in os.environ.items() if not key.startswith("AEXUS_")}
        result["AEXUS_DB_PATH"] = str(self.db)
        result["AEXUS_ATTACHMENTS_DIR"] = str(self.attachments)
        return result

    def base(self, executable: Path) -> list[str]:
        self.h.owned(self.db)
        self.h.owned(self.attachments)
        return [str(executable), "--db", str(self.db), "--attachments", str(self.attachments), "--json"]

    def cli_raw(self, reference: bool, *arguments: Any) -> tuple[dict[str, Any], int]:
        label = ("reference." if reference else "cross.") + ".".join(str(value) for value in arguments[:2])
        executable = self.h.args.reference_cli if reference else self.h.args.cross_cli
        command = self.base(executable) + [str(value) for value in arguments]
        log = self.h.next_log(label)
        started = time.monotonic()
        try:
            completed = subprocess.run(command, cwd=self.directory, env=self.environment(),
                                       capture_output=True, text=True, timeout=self.h.args.timeout, check=False)
        except subprocess.TimeoutExpired as exc:
            output = {"argv": command, "error": "timeout", "timeoutSeconds": self.h.args.timeout}
            log.with_suffix(".json").write_text(encode(output) + "\n", encoding="utf-8")
            raise Blocked(label + ": CLI timed out; no fallback used") from exc
        except OSError as exc:
            raise Blocked(label + ": cannot start CLI: " + str(exc)) from exc
        log.with_suffix(".stdout.log").write_text(completed.stdout, encoding="utf-8")
        log.with_suffix(".stderr.log").write_text(completed.stderr, encoding="utf-8")
        self.h.report["calls"].append({"fixture": self.directory.name, "label": label,
            "argv": command, "exitCode": completed.returncode, "log": str(log),
            "elapsedSeconds": round(time.monotonic() - started, 4)})
        if completed.returncode != 0 and GAPS.search(completed.stderr):
            raise Blocked(label + ": required CLI interface is unavailable")
        return parse_envelope(completed.stdout, label, completed.stderr), completed.returncode

    def cli(self, reference: bool, *arguments: Any) -> Any:
        response, code = self.cli_raw(reference, *arguments)
        if code != 0:
            raise Failed("CLI returned " + str(code) + ": " + encode(response.get("error"))[:600])
        return data_of(response, "reference CLI" if reference else "cross CLI")

    def sql(self, query: str, parameters: tuple[Any, ...] = ()) -> list[tuple[Any, ...]]:
        self.h.owned(self.db)
        if not self.db.is_file():
            raise Failed("Generated fixture database is missing")
        connection = sqlite3.connect(self.db.as_uri() + "?mode=ro", uri=True, timeout=5)
        try:
            connection.execute("PRAGMA query_only=ON")
            return list(connection.execute(query, parameters))
        finally:
            connection.close()

    def asset_path(self, record: dict[str, Any]) -> Path:
        relative = record.get("relativePath")
        if not isinstance(relative, str):
            raise Blocked("Attachment response has no relativePath")
        relative = relative.replace("\\", "/")
        if relative.startswith("Attachments/"):
            relative = relative[len("Attachments/"):]
        candidate = Path(relative)
        if candidate.is_absolute() or not candidate.parts or any(part in (".", "..") for part in candidate.parts):
            raise Failed("Attachment record contains an unsafe relative path")
        result = self.h.owned(self.attachments / candidate)
        if self.attachments.resolve() not in result.parents:
            raise Failed("Attachment resolved outside its isolated attachment root")
        return result


class RPC:
    """One actual persistent CLI process, with unique logs and bounded requests."""
    def __init__(self, fixture: Fixture, name: str) -> None:
        self.fixture, self.name = fixture, name
        self.lines: queue.Queue[str | None] = queue.Queue()
        self.process: subprocess.Popen[str] | None = None
        self.stderr: Any = None
        self.transcript: Any = None
        self.serial = 0

    def __enter__(self) -> RPC:
        log = self.fixture.h.next_log("rpc-" + self.fixture.directory.name + "-" + self.name)
        self.stderr = log.with_suffix(".stderr.log").open("w", encoding="utf-8")
        self.transcript = log.with_suffix(".jsonl").open("w", encoding="utf-8")
        try:
            self.process = subprocess.Popen(
                self.fixture.base(self.fixture.h.args.cross_cli) + ["rpc-stdio"],
                cwd=self.fixture.directory, env=self.fixture.environment(),
                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=self.stderr,
                text=True, bufsize=1,
            )
        except OSError as exc:
            self.stderr.close()
            self.transcript.close()
            raise Blocked("Persistent rpc-stdio could not start: " + str(exc)) from exc
        process = self.process
        if process.stdout is None:
            raise Blocked("rpc-stdio has no stdout pipe")

        def receive() -> None:
            try:
                for line in process.stdout:
                    self.lines.put(line)
            finally:
                self.lines.put(None)

        threading.Thread(target=receive, daemon=True).start()
        self.fixture.h.report["calls"].append({"label": "rpc-session-start", "session": self.name,
            "fixture": self.fixture.directory.name, "pid": process.pid, "log": str(log)})
        return self

    def raw(self, operation: str, payload: dict[str, Any] | None = None) -> dict[str, Any]:
        if self.process is None or self.process.stdin is None:
            raise Blocked("No persistent RPC process")
        self.serial += 1
        identifier = self.name + ":" + str(self.serial)
        request = {"id": identifier, "operation": operation, "payload": payload or {}}
        self.transcript.write(encode({"request": request}) + "\n")
        self.transcript.flush()
        started = time.monotonic()
        try:
            self.process.stdin.write(encode(request) + "\n")
            self.process.stdin.flush()
            line = self.lines.get(timeout=self.fixture.h.args.timeout)
        except (BrokenPipeError, OSError, queue.Empty) as exc:
            raise Blocked("Persistent request ended or timed out: " + operation) from exc
        if line is None:
            raise Blocked("rpc-stdio exited before replying to " + operation)
        self.transcript.write(encode({"rawResponse": line}) + "\n")
        self.transcript.flush()
        self.fixture.h.report["calls"].append({"label": operation, "session": self.name,
            "requestId": identifier, "fixture": self.fixture.directory.name,
            "elapsedSeconds": round(time.monotonic() - started, 4)})
        result = parse_envelope(line, operation)
        if result.get("id") != identifier:
            raise Blocked("RPC response did not echo its request ID: " + operation)
        return result

    def call(self, operation: str, payload: dict[str, Any] | None = None) -> Any:
        return data_of(self.raw(operation, payload), operation)

    def __exit__(self, *_arguments: Any) -> None:
        if self.process is not None:
            if self.process.stdin is not None:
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
            if self.process.stdout is not None:
                self.process.stdout.close()
        if self.transcript is not None:
            self.transcript.close()
        if self.stderr is not None:
            self.stderr.close()


def fingerprint(path: Path) -> dict[str, Any] | None:
    if not path.exists():
        return None
    if not path.is_file() or path.is_symlink():
        raise Failed("Expected an ordinary isolated fixture file: " + str(path))
    content = path.read_bytes()
    return {"size": len(content), "sha256": digest(content)}


def sidecar_snapshot(database: Path) -> dict[str, Any]:
    return {suffix or "main": fingerprint(Path(str(database) + suffix)) for suffix in ("", "-wal", "-shm", "-journal")}


def files_snapshot(root: Path) -> dict[str, Any]:
    result: dict[str, Any] = {}
    for path in sorted(root.rglob("*")):
        if path.is_symlink():
            raise Failed("Unexpected symlink in isolated fixture tree")
        if path.is_file():
            result[path.relative_to(root).as_posix()] = fingerprint(path)
    return result


def sql_snapshot(fixture: Fixture) -> dict[str, Any]:
    """Read a transactionally consistent logical snapshot; never rewrite a schema."""
    def json_cell(value: Any) -> Any:
        return {"blobHex": value.hex()} if isinstance(value, bytes) else value

    connection = sqlite3.connect(fixture.db.as_uri() + "?mode=ro", uri=True, timeout=5)
    try:
        connection.execute("PRAGMA query_only=ON")
        connection.execute("BEGIN")
        result: dict[str, Any] = {}
        tables = list(connection.execute("SELECT name,sql FROM sqlite_master WHERE type='table' ORDER BY name"))
        for name, schema in tables:
            quoted = '"' + name.replace('"', '""') + '"'
            rows = sorted(encode([json_cell(value) for value in row]) for row in connection.execute("SELECT * FROM " + quoted))
            result[name] = {"schema": schema, "count": len(rows), "rowsSha256": digest("\n".join(rows).encode())}
        return result
    finally:
        connection.close()


def require_entity(value: Any) -> dict[str, Any]:
    if not isinstance(value, dict) or not isinstance(value.get("id"), str):
        raise Blocked("Expected real entity object with an id")
    return value


def token(entity: dict[str, Any]) -> float:
    result = entity.get("updatedAt")
    if not real_number(result):
        raise Blocked("Entity must expose a finite numeric updatedAt token")
    return float(result)


def check_cas(h: Harness, kind: str) -> None:
    fixture = Fixture(h, "cas-" + kind.replace(".", "-"))
    with RPC(fixture, "writer-a") as a, RPC(fixture, "writer-b") as b:
        a.call("status")
        b.call("status")
        payload: dict[str, Any] = {"title": "CAS initial " + kind}
        if kind == "note":
            payload["text"] = "Original synthetic body must survive rejected writes."
        if kind == "workspace.item":
            owner = require_entity(a.call("workspace.database.create", {"title": "CAS owner"}))
            payload.update(databaseId=owner["id"], notes="Original row notes")
        entity = require_entity(a.call(kind + ".create", payload))
        identifier = entity["id"]
        old_a = require_entity(a.call(kind + ".get", {"id": identifier}))
        old_b = require_entity(b.call(kind + ".get", {"id": identifier}))
        original_token = token(old_a)
        h.check("two-independent-processes-read-same-version", a.process.pid != b.process.pid and token(old_b) == original_token)
        time.sleep(0.01)
        winner = a.raw(kind + ".update", {"id": identifier, "title": "CAS accepted winner", "expectedUpdatedAt": original_token})
        h.check("exact-current-token-accepted", winner["ok"], winner.get("error"))
        if not winner["ok"]:
            raise Failed("Cannot establish the winning write")
        before = require_entity(a.call(kind + ".get", {"id": identifier}))
        h.check("winner-persisted", before.get("title") == "CAS accepted winner")
        current_token = token(before)
        h.check("accepted-write-advances-token", current_token != original_token)
        if current_token == original_token:
            raise Failed("No distinct committed token; stale-write scenario cannot be established")
        attempts: list[tuple[str, Any]] = [
            ("stale-other-session", original_token),
            ("adjacent-float-is-not-exact", math.nextafter(current_token, math.inf)),
            ("explicit-null-is-invalid", None),
            ("numeric-string-is-invalid", str(current_token)),
            ("boolean-is-invalid", True),
        ]
        for label, supplied in attempts:
            before = require_entity(a.call(kind + ".get", {"id": identifier}))
            # Use the latest actual timestamp for the one-ULP test even after a failed preceding assertion.
            if label == "adjacent-float-is-not-exact":
                supplied = math.nextafter(token(before), math.inf)
            response = b.raw(kind + ".update", {"id": identifier,
                "title": "REJECTED SENTINEL " + label, "expectedUpdatedAt": supplied})
            after = require_entity(a.call(kind + ".get", {"id": identifier}))
            h.check(label + ".rejected", response["ok"] is False, response.get("error"))
            h.check(label + ".entire-entity-unchanged", after == before,
                    {"beforeUpdatedAt": before.get("updatedAt"), "afterUpdatedAt": after.get("updatedAt")})
        omitted = b.raw(kind + ".update", {"id": identifier, "title": "CAS omitted token compatible"})
        h.check("omitted-token-compatible", omitted["ok"], omitted.get("error"))
        final = require_entity(a.call(kind + ".get", {"id": identifier}))
        h.check("omitted-token-write-visible-in-other-session", final.get("title") == "CAS omitted token compatible")


def silent_wav(path: Path) -> tuple[int, int]:
    sample_rate, frames = 8000, 10000
    with wave.open(str(path), "wb") as output:
        output.setnchannels(1)
        output.setsampwidth(2)
        output.setframerate(sample_rate)
        output.writeframes(b"\x00\x00" * frames)
    return sample_rate, frames


def audio_segment(note: Any, attachment_id: str) -> dict[str, Any]:
    document = note.get("document") if isinstance(note, dict) else None
    if not isinstance(document, dict) or not isinstance(document.get("segments"), list):
        raise Blocked("note.get did not return a rich document")
    matches = [segment["audio"] for segment in document["segments"] if isinstance(segment, dict)
               and isinstance(segment.get("audio"), dict) and segment["audio"].get("attachmentId") == attachment_id]
    if len(matches) != 1:
        raise Failed("Expected exactly one native DocumentSegment.audio for the imported attachment, got " + str(len(matches)))
    return matches[0]


def check_audio_roundtrip(h: Harness, reference_writer: bool) -> None:
    label = "reference-to-cross" if reference_writer else "cross-to-reference"
    fixture = Fixture(h, "audio-" + label)
    wav_path = fixture.directory / "silent-1250ms.wav"
    rate, frames = silent_wav(wav_path)
    transcript = "Synthetic silent recording / 合成静音转写 " + label
    note = require_entity(fixture.cli(reference_writer, "note", "create", "--title", "Audio " + label,
                                      "--body", "Fixture recording; no audio playback."))
    with RPC(fixture, "audio-reader") as session:
        session.call("status")
        added = require_entity(fixture.cli(reference_writer, "attachment", "add", note["id"], wav_path,
                                           "--native-audio", "--transcript", transcript))
        swift_note = fixture.cli(True, "note", "get", note["id"], "--format", "json")
        rust_note = session.call("note.get", {"id": note["id"]})
        swift_audio, rust_audio = audio_segment(swift_note, added["id"]), audio_segment(rust_note, added["id"])
        expected = frames / rate
        for engine, value in (("reference", swift_audio), ("cross", rust_audio)):
            h.check(engine + ".duration-from-real-wav", real_number(value.get("duration"))
                    and abs(float(value["duration"]) - expected) <= 1 / rate, value)
            h.check(engine + ".transcript-preserved", value.get("transcript") == transcript)
            h.check(engine + ".audio-segment-id", isinstance(value.get("id"), str) and bool(value["id"]))
        h.check("audio-segment-roundtrips-with-identical-fields", swift_audio == rust_audio)
        h.check("attachment-kind-audio", added.get("kind") == "audio", added)
        source = require_entity(session.call("attachment.get", {"id": added["id"]}))
        h.check("attachment-bytes-exact", fingerprint(fixture.asset_path(source)) == fingerprint(wav_path))
        reference_records = fixture.cli(True, "attachment", "list", "--note", note["id"])
        h.check("reference-attachment-list-reads-record", isinstance(reference_records, list)
                and any(value.get("id") == added["id"] and value.get("kind") == "audio" for value in reference_records))


def check_audio_rejection(h: Harness, reference_writer: bool, broken_wav: bool) -> None:
    engine = "reference" if reference_writer else "cross"
    label = "corrupt-wav" if broken_wav else "not-audio"
    fixture = Fixture(h, "audio-reject-" + engine + "-" + label)
    source = fixture.directory / ("broken.wav" if broken_wav else "plain.txt")
    source.write_bytes(b"RIFF\x10\x00\x00\x00WAVEthis-is-not-valid-wave-data" if broken_wav else b"Synthetic text, not audio.\n")
    note = require_entity(fixture.cli(True, "note", "create", "--title", "Invalid audio fixture", "--body", "Keep this body."))
    with RPC(fixture, "audio-observer") as session:
        session.call("status")
        before_doc = session.call("note.get", {"id": note["id"]})["document"]
        before_rows = fixture.sql("SELECT * FROM attachments ORDER BY id")
        before_files = files_snapshot(fixture.attachments)
        response, code = fixture.cli_raw(reference_writer, "attachment", "add", note["id"], source,
                                          "--native-audio", "--transcript", "Must never become a recording.")
        after_doc = session.call("note.get", {"id": note["id"]})["document"]
        h.check("invalid-native-audio-rejected", response["ok"] is False and code != 0, response.get("error"))
        h.check("no-residual-attachment-row", fixture.sql("SELECT * FROM attachments ORDER BY id") == before_rows)
        h.check("no-residual-attachment-file", files_snapshot(fixture.attachments) == before_files)
        h.check("original-document-unchanged", after_doc == before_doc)


def reference_note(fixture: Fixture, title: str) -> dict[str, Any]:
    return require_entity(fixture.cli(True, "note", "create", "--title", title, "--body", "Synthetic " + title))


def check_source_inside_attachments(h: Harness) -> None:
    destination = Fixture(h, "backup-source-inside-target")
    reference_note(destination, "Destination must survive rejection")
    source = Fixture(h, "backup-nested-source", destination.attachments / "selected-source.sqlite")
    reference_note(source, "Nested selected source")
    with RPC(destination, "import-target") as session:
        session.call("status")
        keeper = sqlite3.connect(source.db, timeout=5)
        try:
            keeper.execute("PRAGMA wal_autocheckpoint=0")
            keeper.execute("INSERT INTO metadata(key,value) VALUES (?,?)",
                           ("core_edges_nested_source", b"synthetic-source-wal-marker"))
            keeper.commit()
            before_source = sidecar_snapshot(source.db)
            h.check("live-source-sidecars-established", before_source["-wal"] is not None and before_source["-shm"] is not None)
            before_sql = sql_snapshot(destination)
            before_files = files_snapshot(destination.attachments)
            response = session.raw("database.import", {"path": str(source.db), "attachmentsPath": str(source.attachments)})
            # Capture source bytes before another source reader or its close can modify WAL coordination state.
            after_source = sidecar_snapshot(source.db)
            after_files = files_snapshot(destination.attachments)
            after_sql = sql_snapshot(destination)
            h.check("nested-source-layout-rejected-before-mutation", response["ok"] is False, response.get("error"))
            h.check("selected-source-and-sidecars-byte-identical", after_source == before_source,
                    {"before": before_source, "after": after_source})
            h.check("destination-sql-unchanged", after_sql == before_sql)
            h.check("destination-files-unchanged", after_files == before_files)
        finally:
            keeper.close()


def check_same_file_hardlink(h: Harness) -> None:
    fixture = Fixture(h, "backup-hardlink-same-database")
    reference_note(fixture, "Hardlink rejection fixture")
    alternate_attachments = fixture.directory / "IncomingAttachments"
    alternate_attachments.mkdir()
    alias = fixture.directory / "same-inode-source.sqlite"
    with RPC(fixture, "hardlink-target") as session:
        session.call("status")
        connection = sqlite3.connect(fixture.db, timeout=5)
        try:
            checkpoint = connection.execute("PRAGMA wal_checkpoint(TRUNCATE)").fetchone()
            if checkpoint is None or checkpoint[0] != 0:
                raise Blocked("Could not establish a standalone synthetic DB before hardlink creation")
        finally:
            connection.close()
        try:
            os.link(fixture.db, alias)
        except OSError as exc:
            raise Blocked("Hard links unavailable in this isolated filesystem: " + str(exc)) from exc
        h.check("hardlink-really-shares-inode", os.path.samefile(fixture.db, alias))
        before_sql, before_files = sql_snapshot(fixture), files_snapshot(fixture.attachments)
        before_source = sidecar_snapshot(alias)
        response = session.raw("database.import", {"path": str(alias), "attachmentsPath": str(alternate_attachments)})
        after_source = sidecar_snapshot(alias)
        h.check("same-inode-import-rejected", response["ok"] is False, response.get("error"))
        h.check("target-logical-sql-unchanged", sql_snapshot(fixture) == before_sql)
        h.check("target-attachments-unchanged", files_snapshot(fixture.attachments) == before_files)
        h.check("source-alias-and-sidecars-unchanged", after_source == before_source,
                {"before": before_source, "after": after_source})


def add_text_attachment(fixture: Fixture, note_id: str, name: str, content: bytes) -> dict[str, Any]:
    path = fixture.directory / name
    path.write_bytes(content)
    return require_entity(fixture.cli(True, "attachment", "add", note_id, path))


def check_collision_purge(h: Harness) -> None:
    source, destination = Fixture(h, "backup-collision-source"), Fixture(h, "backup-collision-target")
    victim = reference_note(source, "Purge imported collision owner")
    survivor = reference_note(source, "Keep imported survivor")
    victim_bytes = b"Synthetic imported collision payload to purge.\n"
    survivor_bytes = b"Synthetic surviving owner attachment: preserve me.\n"
    victim_attachment = add_text_attachment(source, victim["id"], "victim.txt", victim_bytes)
    survivor_attachment = add_text_attachment(source, survivor["id"], "survivor.txt", survivor_bytes)
    reference_note(destination, "Destination before replacement")
    collision_path = destination.asset_path(victim_attachment)
    collision_path.parent.mkdir(parents=True, exist_ok=True)
    collision_path.write_bytes(b"Different old destination bytes at exactly the incoming relative path.\n")
    source_files_before = files_snapshot(source.attachments)
    with RPC(destination, "collision-target") as session:
        session.call("status")
        h.check("real-collision-established", collision_path.read_bytes() != victim_bytes)
        session.call("database.import", {"path": str(source.db), "attachmentsPath": str(source.attachments)})
        imported = require_entity(session.call("attachment.get", {"id": victim_attachment["id"]}))
        survivor_record = require_entity(session.call("attachment.get", {"id": survivor_attachment["id"]}))
        imported_path, survivor_path = destination.asset_path(imported), destination.asset_path(survivor_record)
        h.check("collision-content-imported-correctly", imported_path.is_file() and imported_path.read_bytes() == victim_bytes)
        h.check("survivor-imported-correctly", survivor_path.is_file() and survivor_path.read_bytes() == survivor_bytes)
        session.call("note.delete", {"id": victim["id"]})
        session.call("trash.purge", {"id": victim["id"], "kind": "notes"})
        h.check("purged-note-row-absent", fixture_count(destination, "notes", "id", victim["id"]) == 0)
        h.check("purged-attachment-rows-absent", fixture_count(destination, "attachments", "note_id", victim["id"]) == 0)
        h.check("actual-collision-file-removed", not imported_path.exists(), {"resolvedRelativePath": imported["relativePath"]})
        remaining = files_snapshot(destination.attachments)
        h.check("no-unreferenced-payload-copy-left", not any(value["sha256"] == digest(victim_bytes) for value in remaining.values()), remaining)
        h.check("other-owner-file-still-readable", survivor_path.is_file() and survivor_path.read_bytes() == survivor_bytes)
        h.check("other-owner-record-still-readable", session.call("attachment.get", {"id": survivor_attachment["id"]})["id"] == survivor_attachment["id"])
        h.check("source-attachment-files-untouched", files_snapshot(source.attachments) == source_files_before)


def fixture_count(fixture: Fixture, table: str, column: str, identifier: str) -> int:
    if (table, column) not in {("notes", "id"), ("attachments", "note_id")}:
        raise Failed("Unapproved fixture count query")
    return int(fixture.sql("SELECT COUNT(*) FROM " + table + " WHERE " + column + "=?", (identifier,))[0][0])


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--cross-cli", type=Path, required=True)
    parser.add_argument("--reference-cli", type=Path, required=True)
    parser.add_argument("--work-dir", type=Path, required=True)
    parser.add_argument("--timeout", type=float, default=45.0, help="Seconds per CLI/RPC request; no build or daemon launch.")
    args = parser.parse_args()
    if not math.isfinite(args.timeout) or not 1 <= args.timeout <= 120:
        parser.error("--timeout must be finite and between 1 and 120 seconds")
    try:
        raw_work = args.work_dir.expanduser()
        if not raw_work.is_absolute() or not raw_work.is_dir():
            raise ValueError("--work-dir must name an existing absolute dedicated temporary directory")
        work_root = task_root(raw_work)
        args.work_dir = raw_work.resolve(strict=True)
        for field in ("cross_cli", "reference_cli"):
            raw = getattr(args, field).expanduser()
            if not raw.is_absolute():
                raise ValueError("--" + field.replace("_", "-") + " must be absolute")
            executable = raw.resolve(strict=True)
            if not executable.is_file() or not os.access(executable, os.X_OK):
                raise ValueError("CLI argument must be an existing executable: " + field)
            if any(parent.suffix == ".app" for parent in executable.parents):
                raise ValueError("Use dedicated CLI binaries, never executables from /Applications app bundles")
            setattr(args, field, executable)
        if task_root(args.reference_cli) != work_root:
            raise ValueError("Reference CLI must be the isolated main-ref executable within this Manager task root")
        protected_main = Path("/Users/djf/develop/CS/Aexus-Notes").resolve()
        if protected_main in args.cross_cli.parents or args.cross_cli == args.reference_cli:
            raise ValueError("Cross executable cannot be the original reference binary/repository")
    except (OSError, ValueError) as exc:
        parser.error(str(exc))
    return args


def main() -> int:
    harness = Harness(parse_args())
    for kind in ("note", "pages", "workspace.database", "workspace.item"):
        harness.case("exact-cas-" + kind, "invariant", lambda kind=kind: check_cas(harness, kind))
    for reference_writer in (True, False):
        engine = "reference" if reference_writer else "cross"
        harness.case("native-audio-" + engine + "-writer", "runtime_differential",
                     lambda reference_writer=reference_writer: check_audio_roundtrip(harness, reference_writer))
        for broken_wav in (False, True):
            label = "corrupt-wav" if broken_wav else "not-audio"
            harness.case("native-audio-reject-" + engine + "-" + label, "invariant",
                         lambda reference_writer=reference_writer, broken_wav=broken_wav:
                         check_audio_rejection(harness, reference_writer, broken_wav))
    harness.case("import-source-inside-destination-attachments", "invariant", lambda: check_source_inside_attachments(harness))
    harness.case("import-source-is-hardlink-of-target", "invariant", lambda: check_same_file_hardlink(harness))
    harness.case("import-collision-then-permanent-owner-purge", "invariant", lambda: check_collision_purge(harness))
    return harness.finish()


if __name__ == "__main__":
    sys.exit(main())
