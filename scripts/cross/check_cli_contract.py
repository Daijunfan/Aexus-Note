#!/usr/bin/env python3
"""Manager-only public CLI contract acceptance; Python standard library only.

Required: --cross-cli --reference-cli --work-dir (an existing owned
/tmp/aexus-cross-manager-* directory). Creates a unique cli-contract-* child;
all DBs, attachments, input/output files and logs remain inside that child.
The Swift reference binary must itself be inside the SAME owned manager tree.
No RPC, mocked storage, GUI launch, build, git, cleanup or real user DB.

Each case runs real public CLI subprocesses. Common syntax uses two independent
real databases and compares the specified observable projections; timestamps
and generated UUID values are normalized only after type/identity checks.
Original UTF-8 export/file bytes are retained and checked, not replaced by a
constructed expectation. JSON stdout must contain exactly one envelope.
Cross-only trash empty is labelled invariant_new_cli, never Swift parity.

Authored from current Rust CLI source, main 91b9caf Sources/AexusCLI, M2_READY.md
and Discussion/spec/cli-rpc.md, without execution. Root owns actual execution.
Exit 0: complete and all PASS. Exit 1: any FAIL. Exit 2: BLOCKED/incomplete/setup.
"""
from __future__ import annotations

import argparse
import base64
from dataclasses import dataclass
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import tempfile
import time
import traceback
import uuid
import xml.etree.ElementTree as ET
from typing import Any, Callable

CORE_GROUPS = ("status", "doctor", "note", "pages", "folder", "tag", "smart-folder",
               "attachment", "trash", "template", "settings", "search", "canvas", "workspace", "link", "backup", "gui")
UUID_RE = re.compile(r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}")
DATE_KEYS = {"createdAt", "updatedAt", "deletedAt", "exportedAt", "completedAt", "dueDate", "lastOpenedAt"}
NOTE_FIELDS = ("title", "plainText", "snippet", "isPinned", "isLocked", "isQuickNote",
               "isDeleted", "tags", "wordCount", "characterCount", "hasChecklist",
               "hasAttachments", "hasTables", "hasSketches", "hasLinks", "hasMath")
BODY = "CLIneedle 合同正文：中文路径、café、emoji 🧩。\n\n- [ ] 完成验收\n- [x] 保留原文"
TITLE = "CLI 合同笔记 中文🧩"
APPEND = "追加段落：不能丢失 CLIneedle 原文。"
TAG = "项目/合同"
RENAMED_TAG = "项目/验收"
ATTACHMENT_BYTES = b"\x00\x01AEXUS CLI binary fixture\n" + "附件字节 中文🧩\n".encode("utf-8") + bytes(range(32))
DRAWIO = """<?xml version="1.0" encoding="UTF-8"?>
<mxfile host="manager-fixture" customAttribute="保留"><diagram id="page-1" name="CLI图页">
<mxGraphModel dx="800" dy="600"><root><mxCell id="0"/><mxCell id="1" parent="0"/>
<mxCell id="n1" value="CLI画布 起点" vertex="1" parent="1" style="rounded=1;whiteSpace=wrap;html=1;"><mxGeometry x="40" y="50" width="150" height="70" as="geometry"/></mxCell>
<mxCell id="n2" value="终点 中文" vertex="1" parent="1" style="rounded=1;whiteSpace=wrap;html=1;"><mxGeometry x="300" y="50" width="150" height="70" as="geometry"/></mxCell>
<mxCell id="e1" value="连接" edge="1" parent="1" source="n1" target="n2"><mxGeometry relative="1" as="geometry"/></mxCell>
</root></mxGraphModel></diagram></mxfile>
"""

class Failed(RuntimeError):
    pass

class Blocked(RuntimeError):
    pass

def check(condition: bool, message: str) -> None:
    if not condition:
        raise Failed(message)

def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()

def dump(value: Any) -> str:
    return json.dumps(value, ensure_ascii=False, sort_keys=True, indent=2, allow_nan=False)

def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()

def file_sha(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()

def manager_root(path: Path) -> Path:
    resolved = path.resolve(strict=True)
    temporary = Path("/tmp").resolve(strict=True)
    try:
        first = resolved.relative_to(temporary).parts[0]
    except (ValueError, IndexError) as exc:
        raise ValueError("work/reference path must be inside /tmp/aexus-cross-manager-*") from exc
    if not first.startswith("aexus-cross-manager-") or first == "aexus-cross-manager-":
        raise ValueError("A dedicated aexus-cross-manager-* root is required")
    root = temporary / first
    info = root.stat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or root.is_symlink():
        raise ValueError("Manager root must be a real directory owned by this user")
    return root

def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cross-cli", required=True, type=Path)
    parser.add_argument("--reference-cli", required=True, type=Path)
    parser.add_argument("--work-dir", required=True, type=Path)
    parser.add_argument("--timeout", type=float, default=30.0)
    args = parser.parse_args()
    if not 1 <= args.timeout <= 120:
        parser.error("--timeout must be between 1 and 120 seconds")
    try:
        original_work = args.work_dir.absolute()
        args.work_dir = args.work_dir.resolve(strict=True)
        root = manager_root(args.work_dir)
        if not args.work_dir.is_dir() or original_work.is_symlink():
            raise ValueError("--work-dir must be an existing real directory")
        for field in ("cross_cli", "reference_cli"):
            executable = getattr(args, field).resolve(strict=True)
            if not executable.is_file() or not os.access(executable, os.X_OK):
                raise ValueError(f"{field} is not an executable file")
            setattr(args, field, executable)
        if manager_root(args.reference_cli) != root:
            raise ValueError("Reference binary and --work-dir must share the same isolated manager root")
        if not args.cross_cli.name.lower().startswith("aexus-cross"):
            raise ValueError("--cross-cli must name the actual aexus-cross CLI, never the GUI app")
        if args.reference_cli.name.lower() not in {"aexus", "aexus.exe"}:
            raise ValueError("--reference-cli must be the isolated aexus CLI, never AexusNotesApp")
        if args.cross_cli == args.reference_cli:
            raise ValueError("Two distinct real CLI executables are required")
    except (OSError, ValueError) as exc:
        parser.error(str(exc))
    return args

@dataclass
class Result:
    data: Any
    stdout: str
    stderr: str
    returncode: int
    log: str

@dataclass
class Case:
    name: str
    groups: tuple[str, ...]
    body: Callable[["Harness", str], Any]
    evidence: str = "runtime_differential"
    engines: tuple[str, ...] = ("reference", "cross")
    compare: bool = True

class Harness:
    def __init__(self, args: argparse.Namespace) -> None:
        self.args = args
        self.root = Path(tempfile.mkdtemp(prefix="cli-contract-", dir=args.work_dir)).resolve()
        self.logs = self.root / "logs"
        self.logs.mkdir()
        self.ids: dict[str, dict[str, str]] = {"reference": {}, "cross": {}}
        self.contexts: dict[str, dict[str, Path]] = {}
        self.secrets: set[str] = set()
        self.counter = 0
        self.active_case = ""
        self.command_evidence: list[dict[str, Any]] = []
        self.cases: list[dict[str, Any]] = []
        for engine in self.ids:
            root = self.root / engine / "资料 空间"
            root.mkdir(parents=True)
            attachments = root / "Attachments 中文"
            attachments.mkdir()
            self.contexts[engine] = {"root": root, "db": root / "合同.sqlite", "attachments": attachments}
        self.input_dir = self.root / "输入 文件"
        self.input_dir.mkdir()
        self.body_file = self.input_dir / "正文 中文.md"
        self.body_file.write_text(BODY, encoding="utf-8")
        self.attachment_file = self.input_dir / "附件 中文.bin"
        self.attachment_file.write_bytes(ATTACHMENT_BYTES)
        self.drawio_file = self.input_dir / "画布 输入.drawio"
        self.drawio_file.write_text(DRAWIO, encoding="utf-8")
        (self.root / "OWNED_BY_CLI_CONTRACT_HARNESS").write_text(
            "Synthetic fixtures only. Preserve for Manager inspection; no cleanup is performed.\n", encoding="utf-8")
        self.report: dict[str, Any] = {
            "schemaVersion": 1, "startedAt": utc_now(), "workDirectory": str(self.root),
            "requiredGroups": list(CORE_GROUPS), "executionMode": "actual public CLI subprocesses; no RPC",
            "knownContractDifferences": [
                "Cross executable/product name and its explicit --version, rpc/rpc-stdio, database/topology additions are not original public CLI parity assertions.",
                "Original trash supports list/restore/delete only; cross trash empty is checked as an explicit cross-only invariant on a separate synthetic DB.",
                "Original Pages body get/update are workspace page-get/page-update; pages itself owns the mixed notes/notion tree.",
                "Public JSON uses success {ok,data} and error {ok,error}; this harness does not demand RPC's fixed {ok,data,error} keys.",
                "Generated IDs/timestamps differ between independently created fixtures; their types and own-engine relationships are validated before explicit projections are compared."
            ],
            "sources": [
                "Sources/AexusCLI/CLIApp.swift",
                "Sources/AexusCLI/Commands/{CoreCommands,NoteCommands,PageTreeCommands,UtilityCommands,CanvasCommands,WorkspaceAndLinkCommands}.swift",
                "crates/aexus-note-cli/src/{args,output,main}.rs",
                "crates/aexus-note-cli/src/commands/",
                "Discussion/status/M2_READY.md", "Discussion/spec/cli-rpc.md"
            ],
            "binaries": {},
            "limitations": "Representative public parser/presentation contracts for the requested groups; not every subcommand combination, UI behavior, OCR platform integration or performance."
        }
        for engine in self.ids:
            executable = getattr(args, engine + "_cli")
            info = executable.stat()
            self.report["binaries"][engine] = {
                "path": str(executable), "bytes": info.st_size,
                "mtimeNs": info.st_mtime_ns, "sha256": file_sha(executable)
            }

    def safe(self, path: Path) -> Path:
        result = path.resolve(strict=False)
        try:
            result.relative_to(self.root)
        except ValueError as exc:
            raise Failed(f"Refused path outside this harness run: {path}") from exc
        return result

    def output(self, engine: str, name: str) -> Path:
        result = self.safe(self.contexts[engine]["root"] / "导出 文件" / name)
        result.parent.mkdir(parents=True, exist_ok=True)
        return result

    def identity(self, engine: str, key: str) -> str:
        try:
            return self.ids[engine][key]
        except KeyError as exc:
            raise Blocked(f"{engine} prerequisite fixture '{key}' was not created successfully") from exc

    def remember(self, engine: str, key: str, value: Any) -> str:
        check(isinstance(value, str) and UUID_RE.fullmatch(value) is not None, f"{key} is not a public UUID")
        self.ids[engine][key] = value
        return value

    def redact(self, text: str) -> str:
        for secret in self.secrets:
            text = text.replace(secret, "<REDACTED_PASSWORD>")
        return text

    def canon(self, engine: str, value: Any, key: str = "") -> Any:
        if isinstance(value, dict):
            return {k: self.canon(engine, v, k) for k, v in value.items()}
        if isinstance(value, list):
            return [self.canon(engine, item, key) for item in value]
        if isinstance(value, str):
            if key in DATE_KEYS:
                check(re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z", value) is not None,
                      f"Public {key} is not ISO8601 UTC: {value!r}")
                return "<ISO8601>"
            mapped = {v.lower(): name for name, v in self.ids[engine].items()}
            value = UUID_RE.sub(lambda m: "<" + mapped.get(m.group(0).lower(), "generated-uuid") + ">", value)
            for label, path in sorted(self.contexts[engine].items(), key=lambda item: -len(str(item[1]))):
                value = value.replace(str(path), f"<{label}>")
            return self.redact(value)
        return value

    def call(self, engine: str, tokens: list[str], *, json_mode: str = "prefix",
             expect: str = "success", exit_code: int | None = None, stdin: str = "",
             database: Path | None = None, attachments: Path | None = None,
             db_flag: bool = True, attachment_flag: bool = True,
             env_database: Path | None = None, env_attachments: Path | None = None,
             inline_paths: bool = False, raw_json: bool = False) -> Result:
        check(not tokens or (tokens[0] not in {"rpc", "rpc-stdio"}
              and (tokens[0] != "gui" or tokens[1:2] == ["reload"])), "This driver forbids GUI launch and RPC commands")
        context = self.contexts[engine]
        database = self.safe(database or context["db"])
        attachments = self.safe(attachments or context["attachments"])
        environment_db = self.safe(env_database or database)
        environment_attachments = self.safe(env_attachments or attachments)
        for path in (database.parent, attachments, environment_db.parent, environment_attachments):
            path.mkdir(parents=True, exist_ok=True)
        command = [str(getattr(self.args, engine + "_cli"))]
        if db_flag:
            command.extend([f"--db={database}"] if inline_paths else ["--db", str(database)])
        if attachment_flag:
            command.extend([f"--attachments={attachments}"] if inline_paths else ["--attachments", str(attachments)])
        if json_mode == "prefix":
            command.append("--json")
        elif json_mode == "format":
            command.append("--format=json")
        command.extend(tokens)
        if json_mode == "suffix":
            command.append("--json")
        for index, token in enumerate(command):
            if token == "--password" and index + 1 < len(command):
                self.secrets.add(command[index + 1])
            elif token.startswith("--password="):
                self.secrets.add(token.split("=", 1)[1])
        env = {key: value for key, value in os.environ.items() if not key.startswith("AEXUS_")}
        env.update(AEXUS_DB_PATH=str(environment_db), AEXUS_ATTACHMENTS_DIR=str(environment_attachments),
                   AEXUS_NO_ACTIVATE="1", AEXUS_SKIP_ONBOARDING="1")
        self.counter += 1
        prefix = f"{self.counter:04d}-{engine}"
        started = time.monotonic()
        record: dict[str, Any] = {
            "id": prefix, "case": self.active_case, "engine": engine,
            "argv": [self.redact(item) for item in command], "cwd": str(self.root),
            "environmentOverrides": {key: value for key, value in env.items() if key.startswith("AEXUS_")},
            "stdinBytes": len(stdin.encode("utf-8")), "stdinSha256": sha(stdin.encode("utf-8")),
            "timeoutSeconds": self.args.timeout, "expected": expect, "expectedExit": exit_code,
            "stdoutFile": f"logs/{prefix}.stdout", "stderrFile": f"logs/{prefix}.stderr"
        }
        stdout_bytes = b""
        stderr_bytes = b""
        returncode: int | None = None
        process_error: str | None = None
        try:
            completed = subprocess.run(command, input=stdin.encode("utf-8"), stdout=subprocess.PIPE,
                                       stderr=subprocess.PIPE, cwd=self.root, env=env,
                                       timeout=self.args.timeout, check=False)
            stdout_bytes, stderr_bytes, returncode = completed.stdout, completed.stderr, completed.returncode
        except subprocess.TimeoutExpired as exc:
            stdout_bytes, stderr_bytes = exc.stdout or b"", exc.stderr or b""
            process_error = "Public CLI timed out"
        except OSError as exc:
            process_error = f"Cannot execute actual CLI: {exc}"
        record.update(returncode=returncode, seconds=time.monotonic() - started,
                      stdoutSha256=sha(stdout_bytes), stderrSha256=sha(stderr_bytes), processError=process_error)
        for suffix, content in (("stdout", stdout_bytes), ("stderr", stderr_bytes)):
            redacted = content
            for secret in self.secrets:
                redacted = redacted.replace(secret.encode("utf-8"), b"<REDACTED_PASSWORD>")
            (self.logs / f"{prefix}.{suffix}").write_bytes(redacted)
        (self.logs / f"{prefix}.json").write_text(dump(record) + "\n", encoding="utf-8")
        self.command_evidence.append(record)
        if process_error:
            raise Failed(f"{engine}: {process_error}; see logs/{prefix}.json")
        try:
            stdout, stderr = stdout_bytes.decode("utf-8"), stderr_bytes.decode("utf-8")
        except UnicodeDecodeError as exc:
            raise Failed(f"{engine}: stdout/stderr is not UTF-8; see {prefix}") from exc
        check(returncode is not None, "Missing child process exit status")
        check(returncode == 0 if expect == "success" else returncode != 0,
              f"{engine}: expected {expect}, exit={returncode}; see logs/{prefix}.json")
        if exit_code is not None:
            check(returncode == exit_code, f"{engine}: expected exit {exit_code}, got {returncode}; see {prefix}")
        data: Any = None
        if json_mode != "none" or raw_json:
            try:
                envelope = json.loads(stdout, parse_constant=lambda value: (_ for _ in ()).throw(ValueError(value)))
            except (json.JSONDecodeError, ValueError) as exc:
                raise Failed(f"{engine}: stdout is not exactly one valid JSON value (noise/empty/malformed); see {prefix}") from exc
            if raw_json:
                data = envelope
            else:
                check(isinstance(envelope, dict) and type(envelope.get("ok")) is bool,
                      f"{engine}: missing public ok boolean; see {prefix}")
                check(set(envelope) <= {"ok", "data", "error"}, f"{engine}: unexpected envelope fields; see {prefix}")
                check(envelope["ok"] is (expect == "success"), f"{engine}: exit/ok mismatch; see {prefix}")
                if expect == "success":
                    check("data" in envelope and envelope.get("error") is None, f"{engine}: invalid success envelope")
                    data = envelope["data"]
                else:
                    error = envelope.get("error")
                    check(isinstance(error, dict) and isinstance(error.get("code"), str)
                          and bool(error["code"]) and isinstance(error.get("message"), str) and bool(error["message"]),
                          f"{engine}: malformed machine error; see {prefix}")
                    check(envelope.get("data") is None, f"{engine}: error response leaked success data")
                    data = error
        return Result(data, stdout, stderr, int(returncode), f"logs/{prefix}.json")

    def run_case(self, case: Case) -> None:
        self.active_case = case.name
        result: dict[str, Any] = {"id": case.name, "groups": case.groups, "evidence": case.evidence,
                                 "status": "RUNNING", "engines": {}, "startedAt": utc_now()}
        begin = len(self.command_evidence)
        for engine in case.engines:
            try:
                observed = case.body(self, engine)
                result["engines"][engine] = {"status": "PASS", "projection": self.canon(engine, observed)}
            except Blocked as exc:
                result["engines"][engine] = {"status": "BLOCKED", "reason": self.redact(str(exc))}
            except Exception as exc:
                result["engines"][engine] = {"status": "FAIL", "reason": self.redact(str(exc)),
                                             "traceback": self.redact(traceback.format_exc())}
        states = [value["status"] for value in result["engines"].values()]
        result["status"] = "FAIL" if "FAIL" in states else "BLOCKED" if "BLOCKED" in states else "PASS"
        if result["status"] == "PASS" and case.compare and len(case.engines) == 2:
            left = result["engines"][case.engines[0]]["projection"]
            right = result["engines"][case.engines[1]]["projection"]
            if left != right:
                result["status"] = "FAIL"
                result["difference"] = "Actual reference/cross observable projections differ"
        result["commands"] = [item["id"] for item in self.command_evidence[begin:]]
        if result["status"] == "PASS" and not result["commands"]:
            result["status"] = "BLOCKED"
            result["reason"] = "Case executed no real command; cannot claim pass"
        result["finishedAt"] = utc_now()
        self.cases.append(result)
        self.save_report(complete=False)

    def save_report(self, *, complete: bool, planned: int | None = None) -> dict[str, Any]:
        counts = {status: sum(case["status"] == status for case in self.cases) for status in ("PASS", "FAIL", "BLOCKED")}
        covered = sorted({group for case in self.cases for group in case["groups"]})
        self.report.update(cases=self.cases, commands=self.command_evidence, complete=complete,
                           counts=counts, plannedCases=planned or self.report.get("plannedCases"),
                           executedCases=len(self.cases), coveredGroups=covered, finishedAt=utc_now())
        self.report["missingGroups"] = sorted(set(CORE_GROUPS) - set(covered))
        temporary = self.root / "report.json.partial"
        temporary.write_text(self.redact(dump(self.report)) + "\n", encoding="utf-8")
        temporary.replace(self.root / "report.json")
        return counts


def object_data(result: Result) -> dict[str, Any]:
    check(isinstance(result.data, dict), f"Expected public object DTO; see {result.log}")
    return result.data

def list_data(result: Result) -> list[Any]:
    check(isinstance(result.data, list), f"Expected public array DTO; see {result.log}")
    return result.data

def selected(value: dict[str, Any], fields: tuple[str, ...]) -> dict[str, Any]:
    check(all(field in value for field in fields), f"Missing public fields: {set(fields) - set(value)}")
    return {field: value[field] for field in fields}

def own_path(value: Any, expected: Path, label: str) -> None:
    check(isinstance(value, str) and Path(value).resolve() == expected.resolve(), f"{label} did not use explicit isolated path")

def note_projection(value: dict[str, Any]) -> dict[str, Any]:
    check(UUID_RE.fullmatch(str(value.get("id", ""))) is not None, "Note ID is not UUID")
    check(UUID_RE.fullmatch(str(value.get("folderId", ""))) is not None, "Note folderId is not UUID")
    check(isinstance(value.get("document"), dict), "Public note document is absent")
    for field in ("title", "plainText", "snippet"):
        check(isinstance(value.get(field), str), f"Note {field} is not text")
    for field in ("isPinned", "isLocked", "isQuickNote", "isDeleted"):
        check(type(value.get(field)) is bool, f"Note {field} is not bool")
    check(isinstance(value.get("tags"), list), "Note tags are not an array")
    return selected(value, ("id", "folderId", "createdAt", "updatedAt", "document") + NOTE_FIELDS)

def status_projection(h: Harness, engine: str, value: dict[str, Any], database: Path | None = None,
                      attachments: Path | None = None) -> dict[str, Any]:
    context = h.contexts[engine]
    own_path(value.get("databasePath"), database or context["db"], "Database")
    own_path(value.get("attachmentsPath"), attachments or context["attachments"], "Attachments")
    check(value.get("schemaVersion") == 7 and str(value.get("journalMode")).lower() == "wal", "Schema v7/WAL required")
    check(type(value.get("dataVersion")) is int, "dataVersion must be integer")
    counts = value.get("counts")
    check(isinstance(counts, dict) and counts and all(type(v) is int and v >= 0 for v in counts.values()),
          "Status count DTO must contain nonnegative integers")
    return {"schemaVersion": value["schemaVersion"], "journalMode": value["journalMode"], "counts": counts}

def doctor(h: Harness, engine: str) -> Any:
    result = object_data(h.call(engine, ["doctor"]))
    check(result.get("healthy") is True and result.get("integrityCheck") == "ok", "Isolated doctor is unhealthy")
    check(result.get("schemaVersion") == 7 and result.get("journalMode") == "wal", "Doctor schema/WAL mismatch")
    check(result.get("missingAttachments") == [] and result.get("brokenCrossLinks") == [], "Doctor found broken owned fixtures")
    return result

def json_positions(h: Harness, engine: str) -> Any:
    values = [status_projection(h, engine, object_data(h.call(engine, ["status"], json_mode=mode)))
              for mode in ("prefix", "suffix")]
    check(values[0] == values[1], "--json position changed observable status")
    return values

def global_format(h: Harness, engine: str) -> Any:
    return status_projection(h, engine, object_data(h.call(engine, ["status"], json_mode="format", inline_paths=True)))

def db_precedence(h: Harness, engine: str) -> Any:
    alternate = h.output(engine, "环境优先级/env.sqlite")
    explicit = object_data(h.call(engine, ["status"], env_database=alternate))
    status_projection(h, engine, explicit)
    check(not alternate.exists(), "--db invocation touched the environment-selected DB")
    environmental = object_data(h.call(engine, ["status"], db_flag=False, env_database=alternate))
    status_projection(h, engine, environmental, database=alternate)
    check(alternate.is_file(), "Environment-only database was not created")
    return {"explicitOverridesEnvironment": True, "environmentOnly": True}

def attachment_precedence(h: Harness, engine: str) -> Any:
    alternate = h.output(engine, "附件环境目录")
    explicit = object_data(h.call(engine, ["status"], env_attachments=alternate))
    status_projection(h, engine, explicit)
    environmental = object_data(h.call(engine, ["status"], attachment_flag=False, env_attachments=alternate))
    status_projection(h, engine, environmental, attachments=alternate)
    return {"explicitOverridesEnvironment": True, "environmentOnly": True}

def quiet_output(h: Harness, engine: str) -> Any:
    quiet = h.call(engine, ["status", "--quiet"], json_mode="none")
    check(quiet.stdout == "", "--quiet emitted text")
    value = status_projection(h, engine, object_data(h.call(engine, ["status", "--quiet"])))
    return {"quietText": quiet.stdout, "quietJSON": value}

def root_json_help(h: Harness, engine: str) -> Any:
    value = object_data(h.call(engine, ["--help"]))
    check(isinstance(value.get("usage"), str), "JSON root help must return data.usage")
    check(all(group in value["usage"] for group in CORE_GROUPS), "Root help omits a required command group")
    return {"usageType": "string", "requiredGroupsPresent": list(CORE_GROUPS)}

def text_status(h: Harness, engine: str) -> Any:
    text = h.call(engine, ["status"], json_mode="none").stdout
    check(text.startswith("Database:    ") and "\nAttachments: " in text and "\nCounts:\n" in text,
          "Status text presentation is not the source contract")
    # Foundation can print /tmp for the same file requested as /private/tmp.
    # Verify both actual paths first, then compare all remaining text including counts.
    for label, prefix in (("db", "Database:    "), ("attachments", "Attachments: ")):
        lines = [line[len(prefix):] for line in text.splitlines() if line.startswith(prefix)]
        check(len(lines) == 1, f"Status must contain exactly one {label} path")
        expected = h.contexts[engine][label]
        own_path(lines[0], expected, label)
        text = text.replace(prefix + lines[0], prefix + str(expected), 1)
    return re.sub(r"data_version=\d+", "data_version=<counter>", text)

def folder_create(h: Harness, engine: str) -> Any:
    root = object_data(h.call(engine, ["folder", "create", "合同资料 中文", "--icon", "folder", "--color", "#007AFF"]))
    root_id = h.remember(engine, "folder", root.get("id"))
    child = object_data(h.call(engine, ["folder", "create", "子目录 Café", "--parent", root_id]))
    h.remember(engine, "child_folder", child.get("id"))
    check(child.get("parentId") == root_id, "Folder --parent did not persist")
    return {"root": root, "child": child}

def folder_mutations(h: Harness, engine: str) -> Any:
    root_id, child_id = h.identity(engine, "folder"), h.identity(engine, "child_folder")
    renamed = object_data(h.call(engine, ["folder", "rename", child_id, "子目录 已更名"]))
    check(renamed.get("name") == "子目录 已更名", "Folder rename did not persist")
    h.call(engine, ["folder", "move", child_id, "--parent", "root"])
    sorted_folder = object_data(h.call(engine, ["folder", "sort", root_id, "title"]))
    check(sorted_folder.get("sortPreference") == "title", "Folder sort option not returned")
    rows = list_data(h.call(engine, ["folder", "list"]))
    child = next((row for row in rows if row.get("id") == child_id), None)
    check(isinstance(child, dict) and child.get("parentId") is None, "Folder move root did not persist")
    return {"renamed": renamed, "sort": sorted_folder, "movedChild": child}

def note_create(h: Harness, engine: str) -> Any:
    folder = h.identity(engine, "folder")
    value = object_data(h.call(engine, ["note", "create", "--title", TITLE, "--file", str(h.body_file),
                                       "--folder", folder, "--pin", "--tag", TAG, "--tag", "研发"]))
    h.remember(engine, "note", value.get("id"))
    check(value.get("title") == TITLE and "CLIneedle" in value.get("plainText", ""), "UTF-8 note input/title lost")
    check(value.get("folderId") == folder and value.get("isPinned") is True, "Note create folder/pin flags lost")
    check(TAG in value.get("tags", []) and "研发" in value.get("tags", []), "Repeated --tag flags lost")
    return note_projection(value)

def note_get(h: Harness, engine: str) -> Any:
    ident = h.identity(engine, "note")
    value = object_data(h.call(engine, ["note", "--json", "get", ident], json_mode="embedded"))
    check(value.get("id") == ident, "Note get returned wrong identity")
    raw = object_data(h.call(engine, ["note", "get", ident, "--format", "json"], json_mode="none", raw_json=True))
    check(value == raw, "Raw JSON representation differs from --json data")
    text = h.call(engine, ["note", "get", ident], json_mode="none").stdout
    markdown = h.call(engine, ["note", "get", ident, "--format", "md"], json_mode="none").stdout
    check(text.startswith("ID:      ") and "\nTitle:   " in text and "CLIneedle" in text, "Note text presentation missing")
    check(TITLE in markdown and "CLIneedle" in markdown, "Note Markdown presentation lost content")
    return {"note": note_projection(value), "text": text, "markdown": markdown}

def note_update(h: Harness, engine: str) -> Any:
    ident = h.identity(engine, "note")
    value = object_data(h.call(engine, ["note", "update", ident, "--append", APPEND]))
    check("CLIneedle" in value.get("plainText", "") and APPEND in value.get("plainText", ""), "--append replaced/lost content")
    updated = object_data(h.call(engine, ["note", "update", ident, "--title", TITLE + " 已更新"]))
    check(updated.get("title") == TITLE + " 已更新" and APPEND in updated.get("plainText", ""), "--title lost appended body")
    return note_projection(updated)

def note_stdin(h: Harness, engine: str) -> Any:
    body = "# CLI stdin 中文\n\n标准输入 保留 --json 原文字面。"
    value = object_data(h.call(engine, ["note", "create", "--file", "-", "--folder", h.identity(engine, "folder"), "--quick-note"], stdin=body))
    h.remember(engine, "stdin_note", value.get("id"))
    check(value.get("isQuickNote") is True and "--json" in value.get("plainText", ""), "stdin or quick-note flag lost")
    return note_projection(value)

def note_filter(h: Harness, engine: str) -> Any:
    ident = h.identity(engine, "note")
    result = list_data(h.call(engine, ["note", "list", "--folder", h.identity(engine, "folder"), "--tag", TAG, "--pinned"]))
    check([item.get("id") for item in result] == [ident], "Combined folder/tag/pinned CLI filters do not isolate the note")
    text = h.call(engine, ["note", "list", "--tag", TAG, "--pinned"], json_mode="none").stdout
    check("[PIN]" in text and ident in text, "Note list text lacks original pin marker/identity")
    return {"rows": [note_projection(item) for item in result], "text": text}

def note_exports(h: Harness, engine: str) -> Any:
    ident = h.identity(engine, "note")
    result = {}
    for fmt in ("md", "text", "html", "json"):
        destination = h.output(engine, f"笔记 导出.{fmt}")
        check(not destination.exists(), "Export fixture path already exists")
        value = object_data(h.call(engine, ["note", "export", ident, "--format", fmt, "--out", str(destination)]))
        check(value.get("noteId") == ident and value.get("format") == fmt, "Export public metadata differs")
        content = value.get("content")
        check(isinstance(content, str) and destination.is_file(), "Export did not create a real file")
        actual = destination.read_bytes()
        check(actual == content.encode("utf-8"), "Exported file bytes differ from public content field")
        if fmt == "json":
            result[fmt] = note_projection(json.loads(actual.decode("utf-8")))
        else:
            check("CLIneedle" in content, "Export omitted UTF-8 source body")
            if fmt == "html":
                check("<html" in content.lower() and "</html>" in content.lower(), "HTML export is not a document")
            result[fmt] = {"sha256": sha(actual), "bytes": len(actual)}
    return result

def note_versions(h: Harness, engine: str) -> Any:
    ident = h.identity(engine, "note")
    created = object_data(h.call(engine, ["note", "versions", ident, "--snapshot", "CLI 明确快照"]))
    version = h.remember(engine, "version", created.get("id"))
    check(created.get("noteId") == ident and created.get("reason") == "CLI 明确快照", "Version snapshot adapter lost owner/reason")
    rows = list_data(h.call(engine, ["note", "versions", ident]))
    check(any(row.get("id") == version for row in rows), "Created public snapshot absent from versions list")
    check(isinstance(created.get("documentJSON"), str) and bool(created["documentJSON"]), "Version documentJSON is not base64 text")
    decoded = json.loads(base64.b64decode(created["documentJSON"], validate=True).decode("utf-8"))
    check(isinstance(decoded, dict) and isinstance(decoded.get("segments"), list), "Version documentJSON does not contain a real encoded NoteDocument")
    return selected(created, ("id", "noteId", "title", "reason", "plainText", "createdAt"))

def note_lock(h: Harness, engine: str) -> Any:
    value = object_data(h.call(engine, ["note", "create", "--title", "CLI 私有测试", "--body", "仅隔离库的加锁正文", "--folder", h.identity(engine, "folder")]))
    ident = h.remember(engine, "lock_note", value.get("id"))
    password = "synthetic-cli-contract-" + uuid.uuid4().hex
    h.secrets.add(password)
    locked = object_data(h.call(engine, ["note", "lock", ident, "--password", password]))
    check(locked.get("isLocked") is True, "CLI lock did not report locked state")
    denied = h.call(engine, ["note", "get", ident], expect="error", exit_code=2)
    check(denied.data.get("code") == "note_locked", "Locked-note public error code changed")
    opened = object_data(h.call(engine, ["note", "get", ident, "--password", password]))
    check("仅隔离库的加锁正文" in opened.get("plainText", ""), "CLI --password did not unlock the isolated note")
    restored = object_data(h.call(engine, ["note", "unlock", ident, "--password", password, "--remove"]))
    check(restored.get("isLocked") is False, "CLI --remove did not remove lock")
    return {"locked": True, "deniedCode": denied.data["code"], "restored": note_projection(restored)}


def tags(h: Harness, engine: str) -> Any:
    ident = h.identity(engine, "note")
    h.call(engine, ["note", "tag", ident, "--add", "测试/嵌套", "--remove", "研发"])
    rows = list_data(h.call(engine, ["tag", "list", "--query", "项目"]))
    check(any(row.get("tag") == TAG and row.get("count") == 1 for row in rows), "Unicode nested tag count/query mismatch")
    owners = list_data(h.call(engine, ["tag", "notes", "项目"]))
    check([row.get("id") for row in owners] == [ident], "Parent tag did not match nested tag")
    renamed = object_data(h.call(engine, ["tag", "rename", TAG, RENAMED_TAG]))
    check(renamed.get("updatedNotes") == 1, "Tag rename did not report one updated note")
    note = object_data(h.call(engine, ["note", "get", ident]))
    check(RENAMED_TAG in note.get("tags", []) and TAG not in note.get("tags", []), "Tag rename did not persist")
    h.call(engine, ["tag", "delete", "测试/嵌套"])
    final = list_data(h.call(engine, ["tag", "list"]))
    check(not any(row.get("tag") == "测试/嵌套" for row in final), "Tag delete left tag visible")
    return {"before": rows, "rename": renamed, "after": final}

def smart_folders(h: Harness, engine: str) -> Any:
    folder = object_data(h.call(engine, ["smart-folder", "create", "--name", "CLI 智能收藏", "--mode", "all",
                                        "--rule", "tag=" + RENAMED_TAG, "--rule", "pinned=true"]))
    ident = h.remember(engine, "smart_folder", folder.get("id"))
    matching = list_data(h.call(engine, ["smart-folder", "notes", ident]))
    check([row.get("id") for row in matching] == [h.identity(engine, "note")], "All smart-folder rules were not applied")
    updated = object_data(h.call(engine, ["smart-folder", "update", ident, "--name", "CLI 智能已更新", "--mode", "any",
                                         "--rule", "text=CLIneedle", "--rule", "tag=不存在/条件"]))
    check(updated.get("matchMode") == "any", "Smart-folder mode update lost")
    rows = list_data(h.call(engine, ["smart-folder", "list"]))
    check(any(row.get("id") == ident and row.get("name") == "CLI 智能已更新" for row in rows), "Updated smart folder absent")
    any_rows = list_data(h.call(engine, ["smart-folder", "notes", ident]))
    check(h.identity(engine, "note") in [row.get("id") for row in any_rows], "Any smart-folder rules were not applied")
    return {"created": folder, "updated": updated, "matchingIDs": [row["id"] for row in any_rows]}

def tree_row(rows: list[Any], ident: str) -> dict[str, Any]:
    result = next((row for row in rows if isinstance(row, dict) and row.get("reference", {}).get("id") == ident), None)
    check(isinstance(result, dict), f"Actual mixed tree did not contain {ident}")
    return result

def pages_create(h: Harness, engine: str) -> Any:
    page = object_data(h.call(engine, ["pages", "create", "notion", "--title", "CLI 块页面", "--body", "CLIpageNeedle 页面正文",
                                      "--folder", h.identity(engine, "folder")]))
    page_id = h.remember(engine, "page", page.get("id"))
    check(page.get("kind") == "notion", "Pages create returned wrong kind")
    child = object_data(h.call(engine, ["pages", "create", "notes", "--title", "CLI 子笔记", "--body", "混合树子页正文",
                                       "--parent", "notion:" + page_id]))
    child_id = h.remember(engine, "page_child", child.get("id"))
    rows = list_data(h.call(engine, ["pages", "tree", "--folder", h.identity(engine, "folder")]))
    child_row = tree_row(rows, child_id)
    check(child_row.get("parent") == {"kind": "notion", "id": page_id}, "Mixed Notes child did not preserve its Notion parent")
    text = h.call(engine, ["pages", "tree", "--folder", h.identity(engine, "folder")], json_mode="none").stdout
    check(f"  notes:{child_id}" in text, "Mixed page tree text indentation/typed reference lost")
    return {"page": tree_row(rows, page_id), "child": child_row, "text": text}

def pages_get_update(h: Harness, engine: str) -> Any:
    ident = h.identity(engine, "page")
    h.call(engine, ["workspace", "page-update", ident, "--title", "CLI 块页面 已更新",
                    "--append", "追加页面段落", "--full-width", "true", "--font", "mono", "--property", "部门=研发"])
    value = object_data(h.call(engine, ["workspace", "page-get", ident, "--format", "json"]))
    check(value.get("id") == ident and value.get("title") == "CLI 块页面 已更新", "Page update/get identity/title mismatch")
    check(value.get("isFullWidth") is True and value.get("properties", {}).get("_fontStyle") == "mono",
          "Page presentation flags isFullWidth/properties._fontStyle not persisted")
    check(value.get("properties", {}).get("部门") == "研发", "Repeated property parser lost Unicode key/value")
    markdown = h.call(engine, ["workspace", "page-get", ident, "--format", "md"], json_mode="none").stdout
    check("CLIpageNeedle" in markdown and "追加页面段落" in markdown, "Page append/export lost source blocks")
    h.output(engine, "块页面.md").write_bytes(markdown.encode("utf-8"))
    return {"page": value, "markdown": markdown}

def pages_move_duplicate(h: Harness, engine: str) -> Any:
    child, page = h.identity(engine, "page_child"), h.identity(engine, "page")
    h.call(engine, ["pages", "move", "notes:" + child, "--folder", h.identity(engine, "folder")])
    rows = list_data(h.call(engine, ["pages", "tree"]))
    check(tree_row(rows, child).get("parent") is None, "pages move --folder kept old parent")
    h.call(engine, ["pages", "move", "notes:" + child, "--parent", "notion:" + page])
    duplicate = object_data(h.call(engine, ["pages", "duplicate", "notion:" + page]))
    copy_id = h.remember(engine, "page_copy", duplicate.get("id"))
    check(copy_id != page, "Pages duplicate reused source identity")
    after = list_data(h.call(engine, ["pages", "tree"]))
    descendants = [row for row in after if row.get("parent") == {"kind": "notion", "id": copy_id}]
    check(len(descendants) == 1 and descendants[0].get("reference", {}).get("kind") == "notes",
          "Pages duplicate did not retain the mixed Notes descendant")
    h.remember(engine, "page_copy_child", descendants[0]["reference"]["id"])
    return {"copy": tree_row(after, copy_id), "descendant": descendants[0]}

def note_trash_restore(h: Harness, engine: str) -> Any:
    ident = h.identity(engine, "stdin_note")
    removed = object_data(h.call(engine, ["note", "delete", ident]))
    check(removed.get("deletedId") == ident and removed.get("permanent") is False, "Note delete public DTO is not soft-delete")
    deleted = list_data(h.call(engine, ["trash", "list", "--kind", "notes"]))
    check(tree_row(deleted, ident).get("isDeleted") is True, "Soft-deleted note absent from trash")
    restored = object_data(h.call(engine, ["trash", "restore", "notes:" + ident]))
    check(restored == {"kind": "notes", "id": ident}, "Trash restore public typed reference mismatch")
    active = object_data(h.call(engine, ["note", "get", ident]))
    check(active.get("isDeleted") is False, "Restored note remains deleted")
    return {"deleted": removed, "restored": restored, "note": note_projection(active)}

def subtree_trash_restore(h: Harness, engine: str) -> Any:
    page, child = h.identity(engine, "page_copy"), h.identity(engine, "page_copy_child")
    h.call(engine, ["pages", "trash", "notion:" + page])
    rows = list_data(h.call(engine, ["pages", "tree", "--trash"]))
    check(tree_row(rows, page).get("isDeleted") is True and tree_row(rows, child).get("isDeleted") is True,
          "Pages subtree trash did not include both entity kinds")
    h.call(engine, ["pages", "restore", "notion:" + page])
    active = list_data(h.call(engine, ["pages", "tree"]))
    check(tree_row(active, child).get("parent") == {"kind": "notion", "id": page},
          "Pages subtree restore did not preserve parent")
    return {"page": tree_row(active, page), "child": tree_row(active, child)}

def permanent_trash(h: Harness, engine: str) -> Any:
    value = object_data(h.call(engine, ["note", "create", "--title", "CLI 可清除样本", "--body", "临时文本"]))
    ident = h.remember(engine, "purged_note", value.get("id"))
    h.call(engine, ["note", "delete", ident])
    deleted = object_data(h.call(engine, ["trash", "delete", "notes:" + ident]))
    rows = list_data(h.call(engine, ["trash", "list"]))
    check(not any(row.get("reference", {}).get("id") == ident for row in rows), "Permanent trash deletion left row visible")
    missing = h.call(engine, ["note", "get", ident], expect="error", exit_code=3)
    check(missing.data.get("code") == "not_found", "Purged note did not return public not_found")
    return {"deleted": deleted, "notFound": missing.data["code"]}

def attachment_add(h: Harness, engine: str) -> Any:
    owner = h.identity(engine, "note")
    value = object_data(h.call(engine, ["attachment", "add", owner, str(h.attachment_file), "--kind", "file"]))
    h.remember(engine, "attachment", value.get("id"))
    check(value.get("noteId") == owner and value.get("kind") == "file", "Attachment owner/kind parser mismatch")
    check(value.get("byteSize") == len(ATTACHMENT_BYTES) and value.get("filename") == h.attachment_file.name,
          "Binary/UTF-8 attachment public metadata lost")
    check(isinstance(value.get("relativePath"), str), "Attachment relativePath missing")
    relative = Path(value["relativePath"])
    check(not relative.is_absolute() and ".." not in relative.parts, "Attachment relativePath escaped its managed root")
    # Schema v7 keeps the logical Attachments/ prefix even with a custom root.
    # AttachmentStore.validatedFileURL strips it before joining --attachments.
    check(relative.parts == ("Attachments", owner, value["id"] + "-" + h.attachment_file.name),
          "Unexpected attachment location, owner, UUID or filename")
    directory = h.contexts[engine]["attachments"]
    source = h.safe(directory / relative.relative_to("Attachments"))
    check(source.parent == directory / owner, "Attachment escaped its configured owner directory")
    check(source.is_file() and source.read_bytes() == ATTACHMENT_BYTES, "Managed attachment bytes not preserved")
    return selected(value, ("id", "noteId", "kind", "filename", "mimeType", "byteSize", "createdAt"))

def attachment_source(h: Harness, engine: str) -> Any:
    ident, owner = h.identity(engine, "attachment"), h.identity(engine, "note")
    rows = list_data(h.call(engine, ["attachment", "list", "--note", owner, "--kind", "file", "--query", "附件 中文"]))
    check([row.get("id") for row in rows] == [ident], "Attachment CLI filters lost Unicode filename")
    anchor = object_data(h.call(engine, ["attachment", "source", ident, "--anchor"]))
    check(anchor.get("noteId") == owner and anchor.get("attachmentId") == ident, "Source anchor owner/attachment mismatch")
    check(UUID_RE.fullmatch(str(anchor.get("segmentId", ""))) is not None, "Source anchor has no real editor segment")
    check(isinstance(anchor.get("uri"), str) and owner.lower() in anchor["uri"].lower(), "Source anchor URI lost owner")
    note = object_data(h.call(engine, ["attachment", "source", ident]))
    check(note.get("id") == owner and note.get("hasAttachments") is True, "Attachment source note adapter wrong")
    return {"anchor": anchor, "noteTitle": note["title"], "filename": rows[0]["filename"]}

def attachment_preview(h: Harness, engine: str) -> Any:
    ident = h.identity(engine, "attachment")
    output = h.output(engine, "附件 原始字节.bin")
    value = object_data(h.call(engine, ["attachment", "preview", ident, "--out", str(output)]))
    own_path(value.get("path"), output, "Attachment preview destination")
    check(output.is_file() and output.read_bytes() == ATTACHMENT_BYTES, "Preview is not an exact byte export")
    return {"filename": value["filename"], "bytes": output.stat().st_size, "sha256": file_sha(output)}

def template_save(h: Harness, engine: str) -> Any:
    value = object_data(h.call(engine, ["template", "save", h.identity(engine, "stdin_note"),
                                       "--name", "CLI 自定义模板", "--description", "中文描述", "--icon", "doc.text"]))
    ident = h.remember(engine, "template", value.get("id"))
    check(value.get("isBuiltIn") is False and value.get("name") == "CLI 自定义模板", "Template save public metadata mismatch")
    rows = list_data(h.call(engine, ["template", "list", "--kind", "custom", "--query", "自定义"]))
    check([row.get("id") for row in rows] == [ident], "Template list kind/query filtering mismatch")
    preview = object_data(h.call(engine, ["template", "preview", ident]))
    check(preview.get("id") == ident and isinstance(preview.get("document"), dict), "Template preview public DTO wrong")
    text = h.call(engine, ["template", "preview", ident], json_mode="none").stdout
    check("标准输入" in text, "Template preview omitted original document")
    return {"template": value, "preview": preview, "text": text}

def template_use(h: Harness, engine: str) -> Any:
    ident = h.identity(engine, "template")
    note = object_data(h.call(engine, ["template", "use", ident, "--folder", h.identity(engine, "folder")]))
    h.remember(engine, "template_note", note.get("id"))
    check(note.get("folderId") == h.identity(engine, "folder") and "标准输入" in note.get("plainText", ""),
          "Template use lost folder/content")
    h.call(engine, ["template", "delete", ident])
    check(not any(row.get("id") == ident for row in list_data(h.call(engine, ["template", "list", "--kind", "custom"]))),
          "Deleted custom template remains listed")
    return note_projection(note)

def settings_roundtrip(h: Harness, engine: str) -> Any:
    original = object_data(h.call(engine, ["settings", "get"]))
    changed = {"appearance": "dark", "accentColorHex": "#007AFF", "defaultFontSize": 18.5, "showWordCountBar": False}
    for key, value in changed.items():
        token = "false" if value is False else str(value)
        result = object_data(h.call(engine, ["settings", "set", key, token]))
        check(result.get(key) == value, f"Settings set did not round-trip {key}")
    final = object_data(h.call(engine, ["settings", "get"]))
    check(all(final.get(key) == value for key, value in changed.items()), "Settings did not persist across real CLI processes")
    check(isinstance(original.get("language"), str), "Settings public language value missing")
    return {"updated": selected(final, tuple(changed)), "languageType": type(original["language"]).__name__}

def search_notes(h: Harness, engine: str) -> Any:
    rows = list_data(h.call(engine, ["search", "CLIneedle", "--scope", "notes",
                                   "--folder", h.identity(engine, "folder"), "--limit", "1"]))
    check(len(rows) == 1 and rows[0].get("id") == h.identity(engine, "note") and rows[0].get("scope") == "note",
          "Scoped/limited FTS public CLI did not return the known note")
    for field in ("title", "snippet", "uri"):
        check(isinstance(rows[0].get(field), str) and bool(rows[0][field]), f"Search DTO missing {field}")
    empty = list_data(h.call(engine, ["search", "zzzz_manager_no_match_998877", "--scope", "notes"]))
    check(empty == [], "No-match search must return an empty public array")
    text = h.call(engine, ["search", "zzzz_manager_no_match_998877", "--scope", "notes"], json_mode="none").stdout
    check(text == "No matches for 'zzzz_manager_no_match_998877'.\n", "No-match text presentation differs")
    return {"hits": rows, "emptyText": text}


def pages_convert(h: Harness, engine: str) -> Any:
    value = object_data(h.call(engine, ["workspace", "page-to-note", h.identity(engine, "page")]))
    h.remember(engine, "converted_page_note", value.get("id"))
    check("CLIpageNeedle" in value.get("plainText", "") and "追加页面段落" in value.get("plainText", ""),
          "Actual Pages Convert to Note CLI adapter lost content")
    return note_projection(value)

def canvas_templates(h: Harness, engine: str) -> Any:
    rows = list_data(h.call(engine, ["canvas", "dsl", "templates"]))
    check(any(row.get("name") == "architecture" and row.get("kind") == "diagram" for row in rows),
          "Original architecture template is absent")
    template = object_data(h.call(engine, ["canvas", "dsl", "template", "architecture", "--var", "title=CLI 架构模板"]))
    code = template.get("dsl")
    check(isinstance(code, str) and "CLI 架构模板" in code, "Canvas template --var substitution did not reach DSL")
    dsl_file = h.output(engine, "真实模板.dsl")
    dsl_file.write_text(code, encoding="utf-8")
    parsed = object_data(h.call(engine, ["canvas", "dsl", "parse", str(dsl_file)]))
    check(parsed.get("kind") == "diagram" and parsed.get("title") == "CLI 架构模板", "Public DSL parse contract differs")
    formatted = h.output(engine, "格式化模板.dsl")
    output = object_data(h.call(engine, ["canvas", "dsl", "format", str(dsl_file), "--out", str(formatted)]))
    check(isinstance(output.get("dsl"), str) and formatted.read_bytes() == output["dsl"].encode("utf-8"), "DSL format --out bytes mismatch")
    return {"templates": rows, "parsed": parsed, "formatted": output["dsl"]}

def canvas_create(h: Harness, engine: str) -> Any:
    results = {}
    for kind, title, key in (("mindmap", "CLI 思维导图", "mindmap"), ("diagram", "CLI 节点画布", "diagram")):
        value = object_data(h.call(engine, ["canvas", "create", "--kind", kind, "--title", title]))
        ident = h.remember(engine, key, value.get("id"))
        check(value.get("kind") == kind and value.get("title") == title, "Canvas create kind/title adapter mismatch")
        document = object_data(h.call(engine, ["canvas", "get", ident]))
        check(document.get("kind") == kind, "Canvas get did not return actual DSL document")
        updated = object_data(h.call(engine, ["canvas", "update", ident, "--title", title + " 已更新"]))
        check(updated.get("title") == title + " 已更新", "Canvas update title not saved")
        results[kind] = {"created": value, "document": document, "updated": updated}
    rows = list_data(h.call(engine, ["canvas", "list", "--kind", "all"]))
    check({h.identity(engine, "diagram"), h.identity(engine, "mindmap")} <= {row.get("id") for row in rows},
          "Canvas list omitted a public create")
    results["list"] = rows
    return results

def canvas_xml_roundtrip(h: Harness, engine: str) -> Any:
    ident = h.identity(engine, "diagram")
    imported = object_data(h.call(engine, ["canvas", "import", str(h.drawio_file), "--id", ident, "--title", "CLI画布 导入"]))
    check(imported.get("id") == ident and imported.get("kind") == "diagram", "Canvas import --id replaced owner identity")
    check(imported.get("nodeCount") == 2 and imported.get("edgeCount") == 1, "Imported actual graph counts mismatch")
    destination = h.output(engine, "画布 原样导出.drawio")
    exported = object_data(h.call(engine, ["canvas", "export", ident, "--format", "drawio", "--out", str(destination)]))
    check(exported.get("id") == ident and exported.get("format") == "drawio", "Canvas export public metadata changed")
    actual = destination.read_bytes()
    check(actual == DRAWIO.encode("utf-8") and actual == exported.get("content", "").encode("utf-8"),
          "Unchanged imported XML was rewritten/truncated or differs from public content")
    root = ET.fromstring(actual)
    check(root.attrib.get("customAttribute") == "保留", "XML unknown attributes were not preserved")
    return {"imported": imported, "bytes": len(actual), "sha256": sha(actual)}

def canvas_render(h: Harness, engine: str) -> Any:
    destination = h.output(engine, "实际画布.svg")
    value = object_data(h.call(engine, ["canvas", "render", h.identity(engine, "diagram"), "--out", str(destination)]))
    actual = destination.read_bytes()
    check(isinstance(value.get("svg"), str) and actual == value["svg"].encode("utf-8"), "SVG file differs from actual CLI payload")
    root = ET.fromstring(actual)
    check(root.tag.endswith("svg") and "CLI画布" in actual.decode("utf-8") and "终点 中文" in actual.decode("utf-8"),
          "SVG export is not a rendered populated source graph")
    return {"kind": value.get("kind"), "title": value.get("title"), "sha256": sha(actual), "bytes": len(actual)}

def canvas_bindings(h: Harness, engine: str) -> Any:
    canvas, note = h.identity(engine, "diagram"), h.identity(engine, "note")
    h.call(engine, ["canvas", "bind", canvas, note, "--page", "page-1", "--cell", "n1"])
    rows = list_data(h.call(engine, ["canvas", "bindings", canvas]))
    match = next((row for row in rows if row.get("noteId") == note and row.get("cellId") == "n1"), None)
    check(isinstance(match, dict) and match.get("canvasId") == canvas and match.get("pageId") == "page-1",
          "Canvas node binding public DTO lost owner/page/cell")
    backlinks = list_data(h.call(engine, ["canvas", "backlinks", note]))
    check(any(row.get("canvasId") == canvas and row.get("cellId") == "n1" for row in backlinks), "Canvas backlinks did not expose actual binding")
    h.call(engine, ["canvas", "unbind", canvas, "--page", "page-1", "--cell", "n1"])
    after = list_data(h.call(engine, ["canvas", "bindings", canvas]))
    check(not any(row.get("cellId") == "n1" for row in after), "Canvas unbind retained cell binding")
    return {"binding": match, "backlinks": backlinks}

def search_other_scopes(h: Harness, engine: str) -> Any:
    checks = (("workspace", "CLIpageNeedle"), ("drawio", "CLI画布"), ("attachments", "附件 中文"))
    result = {}
    for scope, query in checks:
        rows = list_data(h.call(engine, ["search", query, "--scope", scope, "--limit", "10"]))
        check(bool(rows), f"Real {scope} search yielded no synthetic fixture")
        allowed = {"workspace": {"blockPage", "blockPageBlock", "workspaceItem"},
                   "drawio": {"drawio"}, "attachments": {"attachment"}}[scope]
        check(all(row.get("scope") in allowed for row in rows), f"Public --scope {scope} leaked another entity kind")
        result[scope] = rows
    return result

def rejected_inputs_do_not_mutate(h: Harness, engine: str) -> Any:
    before = object_data(h.call(engine, ["status"]))["counts"]
    missing = h.safe(h.input_dir / "不存在的输入.md")
    h.call(engine, ["note", "create", "--file", str(missing)], expect="error")
    h.call(engine, ["attachment", "add", h.identity(engine, "note"), str(missing)], expect="error")
    after = object_data(h.call(engine, ["status"]))["counts"]
    check(before == after, "Rejected input created a partial entity/attachment record")
    return {"countsUnchanged": True}

def expected_error(tokens: list[str], exit_code: int = 2) -> Callable[[Harness, str], Any]:
    def run(h: Harness, engine: str) -> Any:
        value = h.call(engine, tokens, expect="error", exit_code=exit_code)
        return {"code": value.data["code"], "exit": value.returncode}
    return run

def invalid_enum_cases(h: Harness, engine: str) -> Any:
    commands = [
        ["settings", "set", "appearance", "definitely-not-an-appearance"],
        ["settings", "set", "showWordCountBar", "not-a-boolean"],
        ["smart-folder", "create", "--name", "invalid", "--mode", "xor", "--rule", "tag=test"],
        ["canvas", "create", "--kind", "not-a-canvas-kind"],
        ["pages", "create", "not-a-page-kind", "--title", "invalid"],
        ["search", "CLIneedle", "--scope", "not-a-scope"]
    ]
    result = []
    for tokens in commands:
        value = h.call(engine, tokens, expect="error", exit_code=2)
        result.append({"group": tokens[0], "code": value.data["code"], "exit": value.returncode})
    return result

def not_found(h: Harness, engine: str) -> Any:
    value = h.call(engine, ["note", "get", "FFFFFFFF-FFFF-4FFF-8FFF-FFFFFFFFFFFF"], expect="error", exit_code=3)
    check(value.data.get("code") == "not_found", "Public missing entity must report not_found")
    return {"code": value.data["code"], "exit": value.returncode}

def trash_empty_extension(h: Harness, engine: str) -> Any:
    # Fresh alternate library: purge must never share the main fixture's attachment tree.
    directory = h.output(engine, "extension-only/placeholder").parent
    database, attachments = directory / "empty.sqlite", directory / "Attachments"
    created = object_data(h.call(engine, ["note", "create", "--title", "仅扩展清空测试"],
                                 database=database, attachments=attachments))
    ident = created.get("id")
    check(isinstance(ident, str) and UUID_RE.fullmatch(ident) is not None, "Extension fixture did not create a real note")
    h.call(engine, ["note", "delete", ident], database=database, attachments=attachments)
    rows = list_data(h.call(engine, ["trash", "list"], database=database, attachments=attachments))
    check(any(row.get("reference", {}).get("id") == ident for row in rows), "Extension fixture was not actually trashed")
    h.call(engine, ["trash", "empty"], database=database, attachments=attachments)
    check(list_data(h.call(engine, ["trash", "list"], database=database, attachments=attachments)) == [],
          "Cross public trash empty did not empty its isolated library")
    h.call(engine, ["note", "get", ident], database=database, attachments=attachments, expect="error", exit_code=3)
    return {"actualCrossCLITrashEmpty": True, "referenceContract": "unsupported; source UtilityCommands.runTrash has list/restore/delete only"}

def final_integrity(h: Harness, engine: str) -> Any:
    value = doctor(h, engine)
    status = status_projection(h, engine, object_data(h.call(engine, ["status"])))
    # Inspect only this own run; exports/logs remain available, no cleanup and no real database access.
    for path in h.contexts[engine]["root"].rglob("*"):
        check(not path.is_symlink(), f"CLI produced an unexpected symlink in synthetic fixture: {path}")
    return {"doctor": value, "status": status}

def workspace_items(h: Harness, engine: str) -> Any:
    database = object_data(h.call(engine, ["workspace", "db-create", "--title", "合同验收数据库", "--view", "board", "--columns", "Open,Done"]))
    db_id = h.remember(engine, "contract_db", database["id"])
    item = object_data(h.call(engine, ["workspace", "db-item-add", db_id, "--title", "示例任务", "--column", "Open", "--priority", "high"]))
    item_id = h.remember(engine, "contract_item", item["id"])
    h.call(engine, ["workspace", "db-item-move", item_id, "--column", "Done"])
    h.call(engine, ["workspace", "db-item-update", item_id, "--notes", "备注", "--flagged", "true"])
    rows = list_data(h.call(engine, ["workspace", "db-items", db_id]))
    check(len(rows) == 1 and rows[0]["id"] == item_id, "Database should list the updated item")
    row = rows[0]
    check(row.get("notes") == "备注" and row.get("isFlagged") is True, "Item update did not persist")
    h.call(engine, ["workspace", "db-item-delete", item_id])
    check(list_data(h.call(engine, ["workspace", "db-items", db_id])) == [], "Database item was not deleted")
    h.call(engine, ["workspace", "db-delete", db_id])
    return {key: row.get(key) for key in ("title", "notes", "priority", "isFlagged")}

def cross_link_roundtrip(h: Harness, engine: str) -> Any:
    note_id = h.identity(engine, "note")
    target = object_data(h.call(engine, ["workspace", "page-create", "--title", "跨工作区目标"]))
    target_id = h.remember(engine, "link_page", target["id"])
    created = object_data(h.call(engine, ["link", "add", "--from", f"note:{note_id}", "--to", f"aexus://blockPage/{target_id}", "--relation", "embed"]))
    link_id = h.remember(engine, "link", created["id"])
    rows = list_data(h.call(engine, ["link", "list", "--entity", f"aexus://blockPage/{target_id}"]))
    check(len(rows) == 1 and rows[0]["id"] == link_id, "Target entity should resolve one cross-link")
    graph = object_data(h.call(engine, ["link", "graph", "--entity", f"aexus://blockPage/{target_id}"]))
    check(any(edge["id"] == link_id for edge in graph["crossLinks"]), "Scoped graph is missing the cross-link")
    h.call(engine, ["link", "remove", "--id", link_id])
    check(list_data(h.call(engine, ["link", "list", "--kind", "blockPage", "--id", target_id])) == [], "Removed cross-link is still listed")
    return rows[0]

def backup_roundtrip(h: Harness, engine: str) -> Any:
    root = h.output(engine, "backup/fixture").parent
    source, source_files = root / "source.sqlite", root / "SourceAttachments"
    note = object_data(h.call(engine, ["note", "create", "--title", "备份测试", "--body", "保留这段内容"], database=source, attachments=source_files))
    bundle = root / "备份 工作区.aexusbackup"
    for _ in range(2):
        result = object_data(h.call(engine, ["backup", "create", str(bundle)], database=source, attachments=source_files))
        check(Path(result["bundlePath"]).resolve() == bundle, "Backup create did not report its bundle")
    inspected = object_data(h.call(engine, ["backup", "inspect", str(bundle)]))
    check(inspected["counts"]["notes"] == 1, "Backup manifest should contain one note")
    check(Path(inspected.pop("bundlePath")).resolve() == bundle, "Inspection reports the wrong bundle path")
    receiver, receiver_files = root / "receiver.sqlite", root / "ReceiverAttachments"
    restored = object_data(h.call(engine, ["backup", "restore", str(bundle)], database=receiver, attachments=receiver_files))
    check(Path(restored["restoredFrom"]).resolve() == bundle, "Restore reports the wrong bundle path")
    restored_note = object_data(h.call(engine, ["note", "get", note["id"]], database=receiver, attachments=receiver_files))
    check(restored_note["plainText"] == note["plainText"], "Restore lost original note text")
    incomplete = root / "incomplete.aexusbackup"
    incomplete.mkdir()
    errors = []
    for action, path, code in [("restore", root / "absent.aexusbackup", 3), ("restore", incomplete, 2), ("inspect", incomplete, 3)]:
        failed = h.call(engine, ["backup", action, str(path)], expect="error", exit_code=code)
        errors.append(failed.data["code"])
    (incomplete / "manifest.json").write_text("{}", encoding="utf-8")
    invalid = h.call(engine, ["backup", "inspect", str(incomplete)], expect="error", exit_code=1)
    return {"inspection": inspected, "errors": [*errors, invalid.data["code"]]}

def gui_reload(h: Harness, engine: str) -> Any:
    result = object_data(h.call(engine, ["gui", "reload", "--entity", "cli_contract"]))
    check(Path(result.pop("dbPath")).resolve() == h.contexts[engine]["db"], "GUI reload reports the wrong database")
    check(result == {"notified": True, "entity": "cli_contract"}, "GUI reload did not acknowledge the requested entity")
    return result

def build_cases() -> list[Case]:
    return [
        Case("01_json_position_status", ("status",), json_positions),
        Case("02_global_format_inline_paths", ("status",), global_format),
        Case("03_db_flag_over_environment", ("status",), db_precedence),
        Case("04_attachment_flag_over_environment", ("status", "attachment"), attachment_precedence),
        Case("05_quiet_and_json_priority", ("status",), quiet_output),
        Case("06_root_help_json", ("status",), root_json_help),
        Case("07_status_text_presentation", ("status",), text_status),
        Case("08_doctor_initial", ("doctor",), doctor),
        Case("09_folder_create_unicode_parent", ("folder",), folder_create),
        Case("10_folder_rename_move_sort", ("folder",), folder_mutations),
        Case("11_note_create_utf8_file_flags", ("note",), note_create),
        Case("12_note_get_public_json_raw_text_md", ("note",), note_get),
        Case("13_note_update_append_title", ("note",), note_update),
        Case("14_note_stdin_literal_flags", ("note",), note_stdin),
        Case("15_note_list_combined_filters", ("note",), note_filter),
        Case("16_note_real_export_bytes", ("note",), note_exports),
        Case("17_note_versions_public_dto", ("note",), note_versions),
        Case("18_note_lock_public_password_flags", ("note",), note_lock),
        Case("19_tags_unicode_hierarchy_rename_delete", ("tag", "note"), tags),
        Case("20_smart_folder_all_any_rules", ("smart-folder",), smart_folders),
        Case("21_pages_mixed_tree_create", ("pages",), pages_create),
        Case("22_pages_body_update_get_markdown", ("pages",), pages_get_update),
        Case("23_pages_convert_to_note", ("pages", "note"), pages_convert),
        Case("24_pages_move_duplicate_subtree", ("pages",), pages_move_duplicate),
        Case("25_note_trash_restore", ("note", "trash"), note_trash_restore),
        Case("26_pages_subtree_trash_restore", ("pages", "trash"), subtree_trash_restore),
        Case("27_trash_permanent_delete", ("trash", "note"), permanent_trash),
        Case("28_attachment_add_binary_utf8_path", ("attachment",), attachment_add),
        Case("29_attachment_source_anchor_filters", ("attachment",), attachment_source),
        Case("30_attachment_preview_exact_file_bytes", ("attachment",), attachment_preview),
        Case("31_template_save_list_preview", ("template",), template_save),
        Case("32_template_use_delete", ("template",), template_use),
        Case("33_settings_public_roundtrip", ("settings",), settings_roundtrip),
        Case("34_search_fts_scope_folder_limit", ("search",), search_notes),
        Case("35_canvas_templates_dsl_file_outputs", ("canvas",), canvas_templates),
        Case("36_canvas_create_get_update_list", ("canvas",), canvas_create),
        Case("37_canvas_import_id_xml_exact_export", ("canvas",), canvas_xml_roundtrip),
        Case("38_canvas_actual_svg_file", ("canvas",), canvas_render),
        Case("39_canvas_bind_unbind_backlinks", ("canvas",), canvas_bindings),
        Case("40_search_multi_entity_public_scopes", ("search",), search_other_scopes),
        Case("41_missing_input_reject_no_partial_entity", ("note", "attachment"), rejected_inputs_do_not_mutate),
        Case("42_unknown_command_machine_error", ("status",), expected_error(["manager-contract-unknown-command"])),
        Case("43_missing_global_value_machine_error", ("status",), expected_error(["--db"])),
        Case("44_invalid_uuid_machine_error", ("note",), expected_error(["note", "get", "not-a-uuid"])),
        Case("45_unknown_option_machine_error", ("note",), expected_error(["note", "list", "--not-a-real-option"])),
        Case("46_invalid_enum_boolean_machine_errors", ("settings", "smart-folder", "canvas", "pages", "search"), invalid_enum_cases),
        Case("47_not_found_exit_code_3", ("note",), not_found),
        Case("48_cross_trash_empty_extension", ("trash",), trash_empty_extension,
             evidence="invariant_new_cli", engines=("cross",), compare=False),
        Case("49_final_doctor_owned_fixture_integrity", ("doctor", "status"), final_integrity),
        Case("50_workspace_public_database_item_lifecycle", ("workspace",), workspace_items),
        Case("51_public_link_scoped_graph_and_remove", ("link",), cross_link_roundtrip),
        Case("52_public_backup_create_inspect_restore", ("backup",), backup_roundtrip),
        Case("53_public_gui_reload_acknowledgement", ("gui",), gui_reload),
    ]

def main() -> int:
    args = parse_args()
    harness: Harness | None = None
    cases = build_cases()
    complete = False
    fatal: str | None = None
    try:
        harness = Harness(args)
        harness.report["plannedCases"] = len(cases)
        for case in cases:
            harness.run_case(case)
        complete = True
    except (Exception, KeyboardInterrupt) as exc:
        fatal = str(exc) or type(exc).__name__
        if harness is not None:
            done = {case["id"] for case in harness.cases}
            for case in cases:
                if case.name not in done:
                    harness.cases.append({"id": case.name, "groups": case.groups, "evidence": case.evidence,
                                          "status": "BLOCKED", "reason": "Run interrupted: " + harness.redact(fatal),
                                          "commands": [], "engines": {}})
            harness.report["fatalError"] = harness.redact(fatal)
    if harness is None:
        print(json.dumps({"status": "BLOCKED", "complete": False, "reason": fatal, "plannedCases": len(cases)},
                         ensure_ascii=False))
        return 2
    covered = {group for case in harness.cases for group in case["groups"]}
    complete = complete and len(harness.cases) == len(cases) and set(CORE_GROUPS) <= covered
    counts = harness.save_report(complete=complete, planned=len(cases))
    status = "FAIL" if counts["FAIL"] else "BLOCKED" if counts["BLOCKED"] or not complete else "PASS"
    print(json.dumps({"status": status, "complete": complete, "cases": len(cases), **counts,
                      "commands": harness.counter, "report": str(harness.root / "report.json")}, ensure_ascii=False))
    return 1 if counts["FAIL"] else 2 if counts["BLOCKED"] or not complete else 0

if __name__ == "__main__":
    raise SystemExit(main())
