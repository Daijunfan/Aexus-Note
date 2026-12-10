#!/usr/bin/env python3
"""Differential Canvas/CLI acceptance against the original Aexus CLI.

Manager-only execution. This file is written without running it.
Requires Python 3.9+ and two already-built CLI executables; never builds or launches
a GUI. All subprocesses receive an explicit, separate --db and --attachments.
The required work directory must be new or empty. Nothing is deleted.

Runtime oracle:
  Sources/AexusCLI/Commands/CanvasCommands.swift
  Sources/AexusCore/Engines/AexusCanvasDSL*.swift (main 91b9caf)
Source-fixture oracle where the original CLI has no pure endpoint:
  Sources/AexusCore/Engines/TopologyCodeCodec.swift
  Tests/AexusCoreTests/TopologyMapAndCodeTests.swift
  Sources/AexusGraph/GraphModels.swift

Exit: 0 all cases PASS, 1 at least one FAIL, 2 BLOCKED without a FAIL.
Full stdout/stderr, fixtures and report.json remain in --work-dir for review.
A PASS here is scoped to these CLI cases, not UI pixels, bridge delivery or FPS.
"""

from __future__ import annotations

import argparse
import base64
import copy
import hashlib
import json
import math
import os
from pathlib import Path
import re
import subprocess
import sys
import time
import traceback
import urllib.parse
import uuid
import xml.etree.ElementTree as ET
import zlib
from collections import Counter
from datetime import datetime, timezone
from typing import Any, Callable

REFERENCE_ROOT = "/Users/djf/develop/CS/Aexus-Notes"
REFERENCE_REVISION = "91b9caff0e3fe088fb2ae338228c955e65e33515"
SOURCE_FILES = [
    "Sources/AexusCLI/Commands/CanvasCommands.swift",
    "Sources/AexusCore/Engines/AexusCanvasDSL.swift",
    "Sources/AexusCore/Engines/CanvasDSLModels.swift",
    "Sources/AexusCore/Engines/AexusCanvasDSL+Canonical.swift",
    "Sources/AexusCore/Engines/AexusCanvasDSL+DrawioCodec.swift",
    "Sources/AexusCore/Engines/AexusCanvasDSL+SVG.swift",
    "Sources/AexusCore/Engines/AexusCanvasDSL+Templates.swift",
    "Sources/AexusCore/Engines/TopologyCodeCodec.swift",
    "Tests/AexusCoreTests/TopologyMapAndCodeTests.swift",
    "Sources/AexusGraph/GraphModels.swift",
]
UUID_FIELDS = {
    "linkedNoteId", "linkedStudyDocumentId", "linkedStudyExcerptId",
    "linkedBlockPageId", "linkedStudyDocId", "noteId", "mapNoteId",
    "sourceNodeId", "targetNodeId", "centerNoteId", "folderId",
}
DIAGRAM = """aexus-canvas v1
kind: diagram
title: "Architecture"
direction: LR

page system "System" {
  group services "Services" [x:40, y:40, w:520, h:260, fill:#F8FAFC] {
    node api "API" [x:30, y:70, w:180, h:64, shape:roundedRect]
    node store "Storage" [x:270, y:70, w:180, h:64, note:[[Storage Design]], noteId:11111111-1111-1111-1111-111111111111]
  }
  edge api -> store : "SQL" [id:e1, color:#64748B, arrow:classic]
}
"""
MULTIPAGE = """aexus-canvas v1
kind: diagram
title: "多页与嵌套"
direction: TB
page p1 "主系统" {
  group outer "外层" [cellId:g1, x:20, y:30, w:680, h:420] {
    group inner "内层" [cellId:g2, x:20, y:40, w:320, h:240] {
      node alpha "甲" [cellId:shared, x:40, y:70, w:180, h:64]
    }
    node beta "乙" [cellId:beta, x:390, y:110, w:180, h:64]
  }
  edge alpha -> beta : "同页链接" [id:ab, cellId:ab-edge]
}
page p2 "第二页" {
  node second "相同本地 cell ID" [cellId:shared, x:120, y:80, w:210, h:64]
  node second_end "终点" [x:420, y:80, w:180, h:64]
  edge second -> second_end : "第二页" [id:second-edge]
}
"""
RICH = r'''aexus-canvas v1
kind: diagram
title: "中文 / Unicode / 属性"
direction: RL
node c1 "研究，设计 | αβ" [x:80, y:96, w:220, h:72, shape:roundedRect, color:#1D4ED8, fill:#EFF6FF, stroke:#2563EB, fontColor:#172554, tag:"研究/中文", tag:Unicode, label:"A,B", note:[[研究笔记,含逗号|管道]], noteId:22222222-2222-2222-2222-222222222222, url:"https://example.invalid/研究?a=1,b=2", latex:"\\frac{1}{2}", callout:"提醒，下一步", marker:question, sticker:idea, side:left, collapsed:true, start:2026-12-10, end:2026-12-20, progress:75, assignee:"团队甲", milestone:true, style:"rounded=1;html=1;custom=a|b,c;"]
node c2 "保存 \"引号\" 与换行\n第二行" [x:420, y:96, w:220, h:72, style:"shape=ellipse;customToken=keep-me;"]
edge c1 -> c2 : "传递：值" [id:rich-edge, color:#64748B, dashed:true, arrow:classic, bendX:330, bendY:160, style:"edgeStyle=orthogonalEdgeStyle;customEdge=x|y;"]
'''
MINDMAP = """aexus-canvas v1
kind: mindmap
title: "Research"
direction: LR
structure: mindMap
theme: classicPaper
lineStyle: tapered
branchColor: rainbow
numbering: none
- "Research" [id:root]
  - "Question" [id:q, color:#2563EB, marker:question, tag:研究]
    > Supporting note line
    > 第二行中文
    >> "Quoted evidence" [page:2]
  - "Method" [id:m, tag:Research, collapsed:true, start:2026-12-10, end:2026-12-20, progress:50, assignee:"团队", milestone:true]
floating "Later" [id:later, x:280, y:-140, w:160, h:48]
boundary b1 "Scope" nodes:[q, m] [root:root, color:#3B82F6, dashed:true]
summary s1 "Summary" parent:root nodes:[q, m] [color:#8B5CF6]
link q -> m : "informs" [id:e1, dashed:true]
"""
FIXTURES = {
    "documented_diagram": DIAGRAM,
    "multipage_nested_groups": MULTIPAGE,
    "unicode_rich_attributes": RICH,
    "documented_mindmap_annotations": MINDMAP,
}
BAD_DSL = {
    "empty": "",
    "missing_magic": 'kind: diagram\nnode a "A"\n',
    "missing_kind": 'aexus-canvas v1\nnode a "A"\n',
    "invalid_kind": "aexus-canvas v1\nkind: mermaid\n",
    "duplicate_node": 'aexus-canvas v1\nkind: diagram\nnode a "A"\nnode a "Again"\n',
    "dangling_edge": 'aexus-canvas v1\nkind: diagram\nnode a "A"\nedge a -> missing\n',
    "unclosed_page": 'aexus-canvas v1\nkind: diagram\npage p "Page" {\nnode a "A"\n',
    "cross_page_edge": 'aexus-canvas v1\nkind: diagram\npage p1 "One" {\nnode a "A"\nedge a -> b\n}\npage p2 "Two" {\nnode b "B"\n}\n',
    "reserved_cell_id": 'aexus-canvas v1\nkind: diagram\nnode a "A" [cellId:0]\n',
    "indented_root": 'aexus-canvas v1\nkind: mindmap\n  - "Root" [id:r]\n',
    "inconsistent_indent": 'aexus-canvas v1\nkind: mindmap\n- "Root" [id:r]\n    - "A" [id:a]\n  - "B" [id:b]\n',
    "unterminated_quote": 'aexus-canvas v1\nkind: diagram\nnode a "No ending\n',
}
XML_FIXTURE = """<?xml version="1.0" encoding="UTF-8"?>
<mxfile host="external-editor" version="99.1" type="device" customFile="keep-file">
  <!-- file-level comment must survive a no-op -->
  <externalMetadata vendor="test-vendor"><value>中文 metadata / opaque</value></externalMetadata>
  <diagram id="p1" name="Primary 页面" customPage="keep-primary">
    <mxGraphModel dx="1260" dy="720" grid="1" gridSize="10" customGraph="keep-graph">
      <root>
        <mxCell id="0"/>
        <mxCell id="1" parent="0"/>
        <mxCell id="external-cell" parent="1" customOpaque="no-vertex-or-edge"><foreignData>retain me</foreignData></mxCell>
        <mxCell id="group1" value="Nested group" style="group;customGroup=opaque;" vertex="1" connectable="0" parent="1">
          <mxGeometry x="40" y="300" width="360" height="220" as="geometry"/>
        </mxCell>
        <mxCell id="nested" value="Nested child" style="rounded=1;html=1;" vertex="1" parent="group1">
          <mxGeometry x="50" y="80" width="180" height="64" as="geometry"/>
        </mxCell>
        <mxCell id="keep" value="Keep me 中文" style="rounded=1;html=1;customToken=a|b,c;fillColor=#EFF6FF;" customCell="preserve" vertex="1" parent="1">
          <mxGeometry x="80" y="80" width="180" height="64" as="geometry"><mxPoint x="12" y="34" as="offset"/></mxGeometry>
          <externalPayload key="opaque">Do not regenerate this cell.</externalPayload>
        </mxCell>
        <mxCell id="change" value="Change me" style="rounded=1;html=1;fillColor=#F8FAFC;" vertex="1" parent="1">
          <mxGeometry x="340" y="80" width="180" height="64" as="geometry"/>
        </mxCell>
        <mxCell id="delete-me" value="Delete me" style="rounded=1;html=1;" vertex="1" parent="1">
          <mxGeometry x="600" y="80" width="180" height="64" as="geometry"/>
        </mxCell>
        <mxCell id="delete-edge" value="remove with node" style="endArrow=classic;" edge="1" source="change" target="delete-me" parent="1">
          <mxGeometry relative="1" as="geometry"/>
        </mxCell>
      </root>
    </mxGraphModel>
  </diagram>
  <diagram id="p2" name="Untouched 第二页" customPage="keep-secondary">
    <mxGraphModel dx="800" dy="600" grid="0" customGraph="keep-second-graph">
      <root>
        <mxCell id="0"/>
        <mxCell id="1" parent="0"/>
        <mxCell id="keep" value="Duplicate page-local ID" style="shape=ellipse;html=1;alienStyle=x:y|z;" unknownCellAttr="do-not-drop" vertex="1" parent="1">
          <mxGeometry x="120" y="140" width="200" height="80" as="geometry"/>
        </mxCell>
      </root>
    </mxGraphModel>
  </diagram>
</mxfile>
"""
CONNECTORS = [
    ("->", "solid", "directed"), ("<->", "solid", "bidirectional"),
    ("--", "solid", "undirected"), ("-.->", "dashed", "directed"),
    ("<-.->", "dashed", "bidirectional"), ("-.-", "dashed", "undirected"),
]


class CaseBlocked(Exception):
    pass


class CaseFailure(Exception):
    pass


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def dumps(value: Any, pretty: bool = False) -> str:
    return json.dumps(value, ensure_ascii=False, sort_keys=True,
                      allow_nan=False, indent=2 if pretty else None)


def reject_constant(value: str) -> None:
    raise ValueError("Non-finite JSON number: " + value)


def normalize(value: Any, key: str = "") -> Any:
    if isinstance(value, dict):
        return {k: normalize(v, k) for k, v in value.items() if v is not None}
    if isinstance(value, (list, tuple)):
        return [normalize(v, key) for v in value]
    if isinstance(value, set):
        return sorted((normalize(v, key) for v in value), key=lambda item: dumps(item))
    if isinstance(value, str) and key in UUID_FIELDS:
        try:
            return str(uuid.UUID(value))
        except ValueError:
            return value
    return value


def digest_bytes(raw: bytes) -> str:
    return hashlib.sha256(raw).hexdigest()


def digest_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()


def parse_xml(text: str) -> ET.Element:
    parser = ET.XMLParser(target=ET.TreeBuilder(insert_comments=True, insert_pis=True))
    return ET.fromstring(text, parser=parser)


def local_tag(element: ET.Element) -> str:
    if not isinstance(element.tag, str):
        return "#comment" if element.tag is ET.Comment else "#processing-instruction"
    return element.tag.rsplit("}", 1)[-1]


def xml_signature(element: ET.Element) -> Any:
    attrs: dict[str, Any] = {}
    for key, value in element.attrib.items():
        if key in {"x", "y", "width", "height", "dx", "dy", "gridSize"}:
            try:
                numeric = float(value)
                attrs[key] = numeric if math.isfinite(numeric) else value
            except ValueError:
                attrs[key] = value
        else:
            attrs[key] = value
    text = element.text or ""
    tail = element.tail or ""
    return [local_tag(element), attrs, "" if not text.strip() else text,
            [xml_signature(child) for child in element],
            "" if not tail.strip() else tail]


def find_page(root: ET.Element, page_id: str) -> ET.Element:
    for child in root:
        if local_tag(child) == "diagram" and child.get("id") == page_id:
            return child
    raise CaseFailure("Missing diagram page " + page_id)


def find_cell(page: ET.Element, cell_id: str) -> ET.Element:
    for element in page.iter():
        if local_tag(element) == "mxCell" and element.get("id") == cell_id:
            return element
    raise CaseFailure("Missing mxCell " + cell_id)


def compression_fixture(xml: str, wrapper: str) -> str:
    """Create an interoperable wire fixture, not a replacement codec oracle."""
    root = parse_xml(xml)
    for diagram in list(root):
        if local_tag(diagram) != "diagram":
            continue
        model = next((c for c in diagram if local_tag(c) == "mxGraphModel"), None)
        if model is None:
            raise CaseBlocked("Internal fixture does not contain mxGraphModel")
        inner = ET.tostring(model, encoding="unicode")
        encoded = urllib.parse.quote(inner, safe="~()*!.'-").encode("ascii")
        if wrapper == "raw-deflate":
            compressor = zlib.compressobj(level=6, wbits=-15)
            packed = compressor.compress(encoded) + compressor.flush()
        elif wrapper == "rfc1950":
            packed = zlib.compress(encoded, level=6)
        else:
            raise CaseBlocked("Unknown fixture compression mode")
        diagram.remove(model)
        payload = base64.b64encode(packed).decode("ascii")
        diagram.text = "\n" + "\n".join(payload[i:i + 76] for i in range(0, len(payload), 76)) + "\n"
    return ET.tostring(root, encoding="unicode")


class Harness:
    def __init__(self, args: argparse.Namespace):
        self.timeout = args.timeout
        self.binaries = self.check_binaries(args)
        self.work = self.prepare_work_dir(args.work_dir)
        self.started_at = utc_now()
        self.start = time.monotonic()
        self.commands: list[dict[str, Any]] = []
        self.cases: list[dict[str, Any]] = []
        self.cache: dict[str, Any] = {}
        self.case_id = "setup"
        self.checks = 0
        self.input_seq = 0
        for name in ("inputs", "commands", "cross", "reference"):
            (self.work / name).mkdir()
        for role in self.binaries:
            (self.work / role / "attachments").mkdir()

    @staticmethod
    def check_binaries(args: argparse.Namespace) -> dict[str, Path]:
        result: dict[str, Path] = {}
        for role, raw in (("cross", args.cross_cli), ("reference", args.reference_cli)):
            path = Path(raw).expanduser()
            if not path.is_absolute():
                raise CaseBlocked(role + " CLI must be an absolute executable path")
            path = path.resolve(strict=True)
            if not path.is_file() or not os.access(path, os.X_OK):
                raise CaseBlocked(role + " CLI is not an executable regular file: " + str(path))
            result[role] = path
        if result["cross"].samefile(result["reference"]):
            raise CaseBlocked("Cross and reference must not be the same executable")
        return result

    @staticmethod
    def prepare_work_dir(raw: str) -> Path:
        path = Path(raw).expanduser()
        if not path.is_absolute():
            raise CaseBlocked("--work-dir must be an absolute new or empty directory")
        if path.is_symlink():
            raise CaseBlocked("--work-dir itself must not be a symbolic link")
        resolved = path.resolve()
        protected = [
            Path("/Applications"), Path(REFERENCE_ROOT),
            Path("/Users/djf/Library"), Path("/Users/djf/.local/bin"),
            Path.home() / "Library", Path.home() / ".local" / "bin",
        ]
        for root in protected:
            root = root.resolve()
            if resolved == root or root in resolved.parents:
                raise CaseBlocked("Refusing a work directory in a protected original/user location")
        if resolved == Path("/") or resolved in {Path.home().resolve(), Path("/Users/djf")}:
            raise CaseBlocked("Refusing root or the user's home as --work-dir")
        if resolved.exists():
            if not resolved.is_dir() or any(resolved.iterdir()):
                raise CaseBlocked("--work-dir must be empty; this script never cleans old work")
        else:
            resolved.mkdir(parents=True, exist_ok=False)
        return resolved

    def expect(self, condition: bool, message: str) -> None:
        self.checks += 1
        if not condition:
            raise CaseFailure(message)

    def equal(self, actual: Any, expected: Any, message: str) -> None:
        actual, expected = normalize(actual), normalize(expected)
        self.checks += 1
        if actual != expected:
            raise CaseFailure(
                message + "\nexpected=" + dumps(expected)[:1800] +
                "\nactual=" + dumps(actual)[:1800]
            )

    def input_file(self, label: str, text: str, suffix: str = ".dsl") -> Path:
        self.input_seq += 1
        safe = re.sub(r"[^A-Za-z0-9_-]", "_", label)
        path = self.work / "inputs" / ("%03d_%s%s" % (self.input_seq, safe, suffix))
        path.write_text(text, encoding="utf-8")
        return path

    def call(self, role: str, arguments: list[str]) -> dict[str, Any]:
        db = self.work / role / "aexus_notes.sqlite"
        attachments = self.work / role / "attachments"
        argv = [str(self.binaries[role]), "--db", str(db),
                "--attachments", str(attachments), "--json"] + list(arguments)
        environment = os.environ.copy()
        environment["AEXUS_DB_PATH"] = str(db)
        environment["AEXUS_ATTACHMENTS_DIR"] = str(attachments)
        number = len(self.commands) + 1
        prefix = self.work / "commands" / ("%04d_%s" % (number, role))
        started = time.monotonic()
        record: dict[str, Any] = {
            "index": number, "case": self.case_id, "role": role,
            "argv": argv, "db": str(db), "attachments": str(attachments),
            "stdout_path": str(prefix) + ".stdout",
            "stderr_path": str(prefix) + ".stderr",
        }
        stdout, stderr = b"", b""
        try:
            result = subprocess.run(
                argv, cwd=str(self.work), env=environment, stdin=subprocess.DEVNULL,
                stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                timeout=self.timeout, shell=False, check=False,
            )
            stdout, stderr = result.stdout, result.stderr
            record["returncode"] = result.returncode
        except subprocess.TimeoutExpired as error:
            stdout = error.stdout or b""
            stderr = error.stderr or b""
            record["timeout"] = True
            record["issue"] = "CLI exceeded %.2f seconds" % self.timeout
        except OSError as error:
            record["issue"] = "Cannot execute CLI: " + str(error)
        record["elapsed_ms"] = round((time.monotonic() - started) * 1000, 3)
        Path(record["stdout_path"]).write_bytes(stdout)
        Path(record["stderr_path"]).write_bytes(stderr)
        record["stdout_sha256"] = digest_bytes(stdout)
        record["stderr_sha256"] = digest_bytes(stderr)
        record["stderr_excerpt"] = stderr.decode("utf-8", errors="replace")[-1200:]
        if "issue" not in record:
            try:
                envelope = json.loads(stdout.decode("utf-8"), parse_constant=reject_constant)
                if not isinstance(envelope, dict) or not isinstance(envelope.get("ok"), bool):
                    raise ValueError("Expected a single {ok,data,error} JSON envelope")
                record["envelope"] = envelope
            except (ValueError, UnicodeError) as error:
                record["issue"] = "Invalid JSON envelope: " + str(error)
        self.commands.append(record)
        return record

    def success(self, role: str, arguments: list[str]) -> Any:
        record = self.call(role, arguments)
        envelope = record.get("envelope", {})
        if "issue" in record or record.get("returncode") != 0 or envelope.get("ok") is not True:
            detail = record.get("issue") or dumps(envelope.get("error"))
            message = "%s CLI command %d failed: %s" % (role, record["index"], detail)
            if role == "reference":
                raise CaseBlocked(message)
            raise CaseFailure(message)
        if "data" not in envelope:
            if role == "reference":
                raise CaseBlocked("Reference success envelope is missing data")
            raise CaseFailure("Cross success envelope is missing data")
        return envelope["data"]

    def rpc(self, operation: str, payload: Any) -> Any:
        data = self.success("cross", ["rpc", "--operation", operation, "--payload", dumps(payload)])
        catalog = operation == "canvas.dsl.template" and not payload.get("name")
        self.expect(isinstance(data, dict) or (catalog and isinstance(data, list)),
                    "Cross RPC returned an invalid result shape for " + operation)
        return data

    def cross_xml(self, text: str) -> ET.Element:
        self.expect(isinstance(text, str) and bool(text), "Cross XML output is empty/non-string")
        try:
            return parse_xml(text)
        except (ET.ParseError, ValueError) as error:
            raise CaseFailure("Cross returned malformed XML: " + str(error)) from error

    def rpc_raw(self, operation: str, payload: Any) -> dict[str, Any]:
        return self.call("cross", ["rpc", "--operation", operation, "--payload", dumps(payload)])

    def reference_parse(self, source: str, label: str) -> dict[str, Any]:
        path = self.input_file(label, source)
        data = self.success("reference", ["canvas", "dsl", "parse", str(path)])
        if not isinstance(data, dict) or "nodes" not in data or "kind" not in data:
            raise CaseBlocked("Reference parse did not return CanvasDSLDocument")
        return data

    def reference_compile(self, source: str, target: str, label: str, suffix: str = ".dsl") -> str:
        path = self.input_file(label, source, suffix)
        data = self.success("reference", ["canvas", "dsl", "compile", str(path), "--to", target])
        if not isinstance(data, dict) or not isinstance(data.get("output"), str):
            raise CaseBlocked("Reference compile did not return {to,output}")
        return data["output"]

    def reference_decode(self, xml: str, label: str) -> dict[str, Any]:
        path = self.input_file(label, xml, ".drawio")
        # convert without --save returns the parser's diagram AST, without a DB mutation.
        data = self.success("reference", ["canvas", "convert", str(path), "--to", "diagram"])
        if not isinstance(data, dict) or data.get("kind") != "diagram" or "nodes" not in data:
            raise CaseBlocked("Reference XML conversion did not return a diagram AST")
        return data

    def cross_parse(self, source: str) -> dict[str, Any]:
        data = self.rpc("canvas.dsl.parse", {"source": source})
        self.expect(isinstance(data, dict) and data.get("valid") is True,
                    "Cross parser rejected a reference-valid document")
        self.expect(isinstance(data.get("document"), dict), "Cross parse has no document")
        self.expect(isinstance(data.get("diagnostics"), list), "Cross parse lacks diagnostics array")
        self.expect(not any(d.get("severity") == "error" for d in data["diagnostics"]
                            if isinstance(d, dict)), "Valid parse also returned error diagnostics")
        self.cache["positive_parser"] = True
        return data["document"]

    def run_case(self, name: str, oracle: str, fn: Callable[[], Any]) -> None:
        self.case_id, self.checks = name, 0
        start, first_command = time.monotonic(), len(self.commands) + 1
        result: dict[str, Any] = {"name": name, "oracle": oracle}
        try:
            detail = fn()
            if self.checks == 0:
                raise CaseBlocked("Harness case did not execute any assertion")
            result.update(status="PASS", detail=detail)
        except CaseFailure as error:
            result.update(status="FAIL", reason=str(error))
        except CaseBlocked as error:
            result.update(status="BLOCKED", reason=str(error))
        except Exception as error:
            result.update(status="BLOCKED", reason="Harness/oracle exception: " + repr(error),
                          traceback=traceback.format_exc())
        result["checks"] = self.checks
        result["elapsed_ms"] = round((time.monotonic() - start) * 1000, 3)
        result["command_indices"] = list(range(first_command, len(self.commands) + 1))
        self.cases.append(result)

    def case_dsl(self, name: str, source: str) -> dict[str, Any]:
        reference = self.reference_parse(source, name + "_reference")
        cross = self.cross_parse(source)
        self.equal(cross, reference, "Parsed AST differs from original CLI")
        path = self.input_file(name + "_format", source)
        ref_formatted = self.success("reference", ["canvas", "dsl", "format", str(path)])
        if not isinstance(ref_formatted, dict) or not isinstance(ref_formatted.get("dsl"), str):
            raise CaseBlocked("Reference formatter did not return {dsl}")
        formatted = self.rpc("canvas.dsl.format", {"document": cross})
        self.expect(isinstance(formatted, dict) and isinstance(formatted.get("dsl"), str),
                    "Cross formatter did not return {dsl}")
        self.equal(formatted["dsl"], ref_formatted["dsl"], "Canonical DSL is not identical")
        canonical_reference = self.reference_parse(ref_formatted["dsl"], name + "_oracle_canonical")
        self.equal(self.cross_parse(formatted["dsl"]), canonical_reference,
                   "Cross canonical round trip differs from original canonical round trip")
        ref_reparsed = self.reference_parse(formatted["dsl"], name + "_cross_output")
        self.equal(ref_reparsed, canonical_reference,
                   "Original parser sees different cross canonical DSL")
        again = self.rpc("canvas.dsl.format", {"source": formatted["dsl"]})
        self.equal(again.get("dsl"), formatted["dsl"], "Canonical format is not idempotent")
        validated = self.rpc("canvas.dsl.validate", {"source": source})
        self.expect(validated.get("valid") is True, "Validation rejects a known valid source")
        self.equal(validated.get("document"), reference, "Validation AST differs from parsing")
        self.cache[name] = {"source": source, "document": reference, "dsl": ref_formatted["dsl"]}
        return {"nodes": len(reference["nodes"]), "edges": len(reference.get("edges", [])),
                "reference_canonical_ast_changed": normalize(canonical_reference) != normalize(reference)}

    def case_invalid(self, name: str, source: str) -> dict[str, Any]:
        if not self.cache.get("positive_parser"):
            raise CaseBlocked("No positive cross parser result; rejection cannot prove validation")
        path = self.input_file("bad_" + name, source)
        original = self.call("reference", ["canvas", "dsl", "parse", str(path)])
        error = original.get("envelope", {}).get("error") or {}
        if (original.get("issue") or original.get("returncode") == 0
                or original.get("envelope", {}).get("ok") is not False
                or not isinstance(error, dict) or error.get("code") != "dsl_validation_error"):
            raise CaseBlocked("Fixture was not rejected by the original DSL validator")
        ref_diagnostics = error.get("details")
        if not isinstance(ref_diagnostics, list) or not ref_diagnostics:
            raise CaseBlocked("Original invalid fixture has no structured DSL diagnostics")
        data = self.rpc("canvas.dsl.parse", {"source": source})
        self.expect(data.get("valid") is False, "Cross accepted original-invalid DSL")
        self.expect(data.get("document") is None, "Invalid DSL returned a usable document")
        diagnostics = data.get("diagnostics")
        self.expect(isinstance(diagnostics, list) and len(diagnostics) > 0,
                    "Invalid DSL must return structured diagnostics")
        for diagnostic in diagnostics:
            self.expect(isinstance(diagnostic, dict), "Diagnostic must be an object")
            for key in ("line", "column"):
                self.expect(isinstance(diagnostic.get(key), int)
                            and not isinstance(diagnostic[key], bool) and diagnostic[key] >= 1,
                            "Diagnostic " + key + " is not a 1-based integer")
            self.expect(diagnostic.get("severity") in {"error", "warning"},
                        "Diagnostic severity is not error/warning")
            self.expect(isinstance(diagnostic.get("message"), str) and bool(diagnostic["message"]),
                        "Diagnostic has no message")
        self.expect(any(d["severity"] == "error" for d in diagnostics), "No error diagnostic")
        expected_locations = {(d.get("line"), d.get("column")) for d in ref_diagnostics
                              if isinstance(d, dict) and d.get("severity") == "error"}
        actual_locations = {(d["line"], d["column"]) for d in diagnostics if d["severity"] == "error"}
        self.expect(bool(expected_locations & actual_locations),
                    "No error location agrees with the original validator")
        validated = self.rpc("canvas.dsl.validate", {"source": source})
        self.expect(validated.get("valid") is False and validated.get("document") is None,
                    "validate and parse disagree on invalid DSL")
        return {"reference_error_locations": sorted(expected_locations),
                "cross_error_locations": sorted(actual_locations)}

    def case_compile(self, name: str, source: str) -> None:
        original_xml = self.reference_compile(source, "drawio", name + "_compile")
        data = self.rpc("canvas.dsl.compile", {"source": source, "kind": "diagram"})
        self.expect(isinstance(data, dict) and isinstance(data.get("xml"), str),
                    "Diagram compile did not return XML")
        self.expect(isinstance(data.get("document"), dict) and isinstance(data.get("dsl"), str),
                    "Compile must return document and canonical DSL")
        self.equal(xml_signature(self.cross_xml(data["xml"])), xml_signature(parse_xml(original_xml)),
                   "Generated Draw.io XML differs from the original (attribute order ignored)")
        self.equal(self.reference_decode(data["xml"], name + "_cross_xml"),
                   self.reference_decode(original_xml, name + "_oracle_xml"),
                   "Original XML decoder sees different cross compile semantics")
        self.equal(data["document"], self.reference_parse(source, name + "_compile_document"),
                   "Compile returned a different parsed document from the original")
        self.equal(data["dsl"], self.reference_compile(source, "dsl", name + "_compile_canonical"),
                   "Compile returned a different canonical DSL from the original")

    def case_diff(self) -> None:
        before = 'aexus-canvas v1\nkind: diagram\ntitle: "Diff"\nnode a "A"\nnode b "B"\nedge a -> b [id:e]\n'
        after = 'aexus-canvas v1\nkind: diagram\ntitle: "Diff changed"\nnode a "A changed"\nnode c "C"\nedge a -> c [id:f]\n'
        lhs, rhs = self.input_file("diff_before", before), self.input_file("diff_after", after)
        reference = self.success("reference", ["canvas", "diff", str(lhs), str(rhs)])
        if not isinstance(reference, dict) or "modifiedNodeIds" not in reference:
            raise CaseBlocked("Reference diff is not CanvasDSLDiff")
        actual = self.rpc("canvas.dsl.diff", {"before": before, "after": after})
        self.expect(isinstance(actual, dict), "Cross diff must be an object")
        self.equal({k: actual.get(k) for k in reference}, reference,
                   "Diff fields do not match the original engine")
        self.expect("a" in actual.get("modifiedNodeIds", []), "Label modification absent from diff")
        self.expect("b" in actual.get("removedNodeIds", []) and "c" in actual.get("addedNodeIds", []),
                    "Node add/delete absent from diff")

    def case_template_catalog(self) -> None:
        reference = self.success("reference", ["canvas", "dsl", "templates"])
        if not isinstance(reference, list) or not reference:
            raise CaseBlocked("Original template catalog is empty or invalid")
        data = self.rpc("canvas.dsl.template", {})
        actual = data.get("templates") if isinstance(data, dict) else data
        self.expect(isinstance(actual, list), "Template metadata must be a list or {templates:[]}")
        expected = {item["name"]: item["kind"] for item in reference}
        self.equal({item.get("name"): item.get("kind") for item in actual}, expected,
                   "Built-in template names/kinds differ from the original")

    def case_template(self, name: str) -> None:
        variables = {"title": '验收 "Title" / 中文', "owner": "研发团队", "quarter": "Q4"}
        args = ["canvas", "dsl", "template", name]
        for key, value in variables.items():
            args.extend(["--var", key + "=" + value])
        reference = self.success("reference", args)
        if not isinstance(reference, dict) or "document" not in reference or "dsl" not in reference:
            raise CaseBlocked("Original template result lacks document/DSL")
        actual = self.rpc("canvas.dsl.template", {"name": name, "variables": variables})
        self.equal(actual.get("document"), reference["document"], "Template AST differs")
        self.equal(actual.get("dsl"), reference["dsl"], "Template canonical DSL differs")
        self.equal(self.cross_parse(actual["dsl"]), reference["document"],
                   "Template DSL is not parser-compatible")

    def case_xml_decode(self, name: str, xml: str) -> None:
        reference = self.reference_decode(xml, name + "_original")
        actual = self.rpc("canvas.xml.decode", {"xml": xml})
        self.expect(isinstance(actual, dict) and actual.get("kind") == "diagram",
                    "XML decoder must return CanvasDSLDocument directly")
        self.equal(actual, reference, "Draw.io XML projection differs from original")
        self.cache["positive_xml_decoder"] = True
        encoded = self.rpc("canvas.xml.encode", {"document": actual})
        self.expect(isinstance(encoded.get("xml"), str), "XML encoder did not return {xml}")
        regenerated_ref = self.reference_compile(xml, "drawio", name + "_regenerate", ".drawio")
        self.equal(xml_signature(self.cross_xml(encoded["xml"])), xml_signature(parse_xml(regenerated_ref)),
                   "Decode/encode regenerated different XML from the original codec")
        self.equal(self.rpc("canvas.xml.decode", {"xml": encoded["xml"]}),
                   self.reference_decode(regenerated_ref, name + "_roundtrip_reference"),
                   "Decode/encode/decode does not retain canonical projection")

    def import_reference(self, xml: str, name: str) -> tuple[str, str, dict[str, Any], str]:
        path = self.input_file(name + "_import", xml, ".drawio")
        imported = self.success("reference", ["canvas", "import", str(path), "--kind", "diagram"])
        if not isinstance(imported, dict) or not isinstance(imported.get("id"), str):
            raise CaseBlocked("Reference import lacks a canvas ID")
        canvas_id = imported["id"]
        baseline = self.export_reference(canvas_id, name + "_baseline")
        document = self.success("reference", ["canvas", "get", canvas_id, "--format", "dsl"])
        formatted = self.success("reference", ["canvas", "dsl", "compile", canvas_id, "--to", "dsl"])
        if not isinstance(document, dict) or not isinstance(formatted, dict) or "output" not in formatted:
            raise CaseBlocked("Reference stored canvas/DSL is invalid")
        return canvas_id, baseline, document, formatted["output"]

    def export_reference(self, canvas_id: str, name: str) -> str:
        path = self.work / "inputs" / (re.sub(r"[^A-Za-z0-9_-]", "_", name) + ".drawio")
        result = self.success("reference", ["canvas", "export", canvas_id,
                                            "--format", "drawio", "--out", str(path)])
        if not path.is_file():
            raise CaseBlocked("Reference export did not create its requested output")
        text = path.read_text(encoding="utf-8")
        if not isinstance(result, dict) or result.get("content") != text:
            raise CaseBlocked("Reference export file disagrees with JSON content")
        return text

    def case_xml_noop(self, name: str, xml: str) -> None:
        canvas_id, baseline, document, dsl = self.import_reference(xml, name)
        path = self.input_file(name + "_noop", dsl)
        self.success("reference", ["canvas", "update", canvas_id, "--dsl", str(path)])
        expected = self.export_reference(canvas_id, name + "_after_noop")
        if expected != baseline:
            raise CaseBlocked("Original no-op did not preserve original bytes for this fixture")
        actual = self.rpc("canvas.xml.encode", {"document": document, "existingXml": baseline})
        self.equal(actual.get("xml"), expected,
                   "No-op XML merge lost original bytes/comments/unknown metadata")
        compiled = self.rpc("canvas.dsl.compile", {"source": dsl, "existingXml": baseline,
                                                   "kind": "diagram"})
        self.equal(compiled.get("xml"), expected, "compile(existingXml) bypasses preservation merge")

    def case_xml_incremental(self) -> None:
        canvas_id, baseline, document, dsl = self.import_reference(XML_FIXTURE, "incremental")
        deleted = next((n for n in document.get("nodes", [])
                        if n.get("pageId") == "p1" and n.get("title") == "Delete me"), None)
        if deleted is None:
            raise CaseBlocked("Reference fixture projection cannot locate deletion target")
        delete_id = deleted["id"]
        delete_edges = {e["id"] for e in document.get("edges", [])
                        if e.get("sourceId") == delete_id or e.get("targetId") == delete_id}
        kept_lines: list[str] = []
        removed_nodes = 0
        for line in dsl.splitlines():
            if re.match(r"^\s*node\s+" + re.escape(delete_id) + r"\s", line):
                removed_nodes += 1
                continue
            if line.lstrip().startswith("edge ") and any(
                re.search(r"\bid\s*:\s*" + re.escape(edge_id) + r"(?:\s*[,|\]]|$)", line)
                for edge_id in delete_edges
            ):
                continue
            kept_lines.append(line)
        edited = "\n".join(kept_lines) + "\n"
        if removed_nodes != 1 or edited.count('"Change me"') != 1:
            raise CaseBlocked("Canonical fixture editing assumptions do not match original output")
        edited = edited.replace('"Change me"', '"Changed 中文"', 1)
        addition = '  node new_node "Added 新节点" [cellId:new-cell, x:600, y:180, w:180, h:64]\n'
        edited, count = re.subn(r'(?m)^(page p1 "[^"]*" \{\n)', lambda m: m.group(1) + addition,
                               edited, count=1)
        if count != 1:
            raise CaseBlocked("Reference canonical DSL has no first-page insertion point")
        desired = self.reference_parse(edited, "incremental_desired")
        path = self.input_file("incremental_update", edited)
        self.success("reference", ["canvas", "update", canvas_id, "--dsl", str(path)])
        expected_xml = self.export_reference(canvas_id, "incremental_oracle")
        expected_doc = self.success("reference", ["canvas", "get", canvas_id])
        result = self.rpc("canvas.xml.encode", {"document": desired, "existingXml": baseline})
        self.expect(isinstance(result.get("xml"), str), "Incremental encode lacks XML")
        actual_xml = result["xml"]
        original, expected = parse_xml(baseline), parse_xml(expected_xml)
        actual = self.cross_xml(actual_xml)
        self.equal(xml_signature(actual), xml_signature(expected),
                   "Incremental merge differs structurally from the real original CLI")
        self.equal(actual.attrib, original.attrib, "External mxfile attributes were lost")
        self.equal(xml_signature(find_page(actual, "p2")), xml_signature(find_page(original, "p2")),
                   "Untouched page or duplicate page-local cell IDs were altered")
        actual_p1, original_p1 = find_page(actual, "p1"), find_page(original, "p1")
        self.equal(actual_p1.attrib, original_p1.attrib, "Custom diagram attributes were lost")
        for cell_id in ("keep", "external-cell", "group1", "nested"):
            self.equal(xml_signature(find_cell(actual_p1, cell_id)),
                       xml_signature(find_cell(original_p1, cell_id)),
                       "Untouched cell/style/geometry/unknown metadata changed: " + cell_id)
        old_metadata = next((c for c in original if local_tag(c) == "externalMetadata"), None)
        new_metadata = next((c for c in actual if local_tag(c) == "externalMetadata"), None)
        self.expect(old_metadata is not None and new_metadata is not None,
                    "Unknown mxfile metadata element was dropped")
        self.equal(xml_signature(new_metadata), xml_signature(old_metadata),
                   "Unknown mxfile metadata content changed")
        ids = {e.get("id") for e in actual_p1.iter() if local_tag(e) == "mxCell"}
        self.expect("delete-me" not in ids and "delete-edge" not in ids, "Deleted cells survived")
        self.expect("new-cell" in ids, "New cell is missing")
        self.equal(self.rpc("canvas.xml.decode", {"xml": actual_xml}), expected_doc,
                   "Merged XML decodes to different semantics from original persisted result")

    def case_invalid_xml(self) -> None:
        if not self.cache.get("positive_xml_decoder"):
            raise CaseBlocked("No positive cross XML decoder result; rejection is not meaningful")
        invalid = [
            '<mxfile><diagram id="p">This-is-not-base64-!!</diagram></mxfile>',
            '<mxfile><diagram id="p"><mxGraphModel><root></mxGraphModel></diagram></mxfile>',
            '<notDrawio><mxCell id="a" vertex="1"/></notDrawio>',
        ]
        for index, xml in enumerate(invalid):
            path = self.input_file("invalid_xml_" + str(index), xml, ".drawio")
            original = self.call("reference", ["canvas", "convert", str(path), "--to", "diagram"])
            if (original.get("issue") or original.get("returncode") == 0
                    or original.get("envelope", {}).get("ok") is not False):
                raise CaseBlocked("Original did not reject invalid XML fixture " + str(index))
            result = self.rpc_raw("canvas.xml.decode", {"xml": xml})
            self.expect("issue" not in result, "Invalid-XML handling returned malformed/no JSON")
            self.expect(result["envelope"].get("ok") is False and result.get("returncode") != 0,
                        "Cross accepted corrupt or non-Draw.io XML")
            self.expect(bool(result["envelope"].get("error")), "Invalid XML has no error detail")

    def check_svg(self, svg: str) -> tuple[list[float], list[str]]:
        self.expect(isinstance(svg, str) and bool(svg), "SVG output is empty")
        root = self.cross_xml(svg)
        self.expect(local_tag(root) == "svg", "SVG root element is not svg")
        try:
            view_box = [float(v) for v in re.split(r"[\s,]+", root.get("viewBox", "").strip())]
        except ValueError as error:
            raise CaseFailure("SVG viewBox is not numeric") from error
        self.expect(len(view_box) == 4 and all(math.isfinite(v) for v in view_box),
                    "SVG has no finite four-number viewBox")
        self.expect(view_box[2] > 0 and view_box[3] > 0, "SVG viewBox has non-positive size")
        labels = [" ".join("".join(e.itertext()).split()) for e in root.iter()
                  if local_tag(e) == "text"]
        self.expect(len(labels) > 0, "SVG contains no rendered text labels")
        return view_box, sorted(labels)

    def case_svg(self, name: str, source: str, dark: bool) -> None:
        path = self.input_file(name + "_svg", source)
        arguments = ["canvas", "render", str(path)] + (["--dark"] if dark else [])
        reference = self.success("reference", arguments)
        if not isinstance(reference, dict) or not isinstance(reference.get("svg"), str):
            raise CaseBlocked("Reference render did not return SVG")
        try:
            ref_root = parse_xml(reference["svg"])
            ref_view = [float(v) for v in re.split(r"[\s,]+", ref_root.get("viewBox", "").strip())]
            ref_labels = sorted(" ".join("".join(e.itertext()).split()) for e in ref_root.iter()
                                if local_tag(e) == "text")
        except (ValueError, ET.ParseError) as error:
            raise CaseBlocked("Reference SVG is not parseable: " + str(error)) from error
        cross = self.rpc("canvas.dsl.svg", {"source": source, "isDark": dark})
        self.expect(isinstance(cross, dict) and isinstance(cross.get("svg"), str),
                    "Cross renderer did not return {svg}")
        self.input_file(name + ("_dark" if dark else "_light") + "_cross", cross["svg"], ".svg")
        actual_view, actual_labels = self.check_svg(cross["svg"])
        self.equal(actual_view, ref_view, "SVG viewport dimensions differ from original")
        self.equal(actual_labels, ref_labels, "SVG rendered labels differ from original")

    def case_topology(self) -> None:
        linked_id = "11111111-2222-3333-4444-555555555555"
        detached_id = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
        source = ('map "System Architecture"\n'
                  'node n1 "API Gateway" @ (140, 180)\n'
                  'node n2 "Auth Service" @ (420, 100) [note: "Auth Spec"]\n'
                  'node n3 "Local Notes" @ (420, 260) [map-note]\n'
                  'node n4 "Database" @ (700, 180) [color: #34C759]\n'
                  'n1 -> n2 : "JWT"\nn1 -> n3\nn2 -> n4 : "SQL"\nn3 -> n4\n')
        self.input_file("topology_source_example", source, ".map.txt")
        parsed = self.rpc("topology.dsl.parse", {"source": source,
                                                "noteIdsByTitle": {"Auth Spec": linked_id}})
        self.expect(isinstance(parsed, dict), "Map parse did not return an object")
        nodes, edges = parsed.get("nodes"), parsed.get("edges")
        self.expect(isinstance(nodes, list) and isinstance(edges, list), "Map node/edge arrays missing")
        by_code = {n.get("code"): n for n in nodes}
        self.equal(set(by_code), {"n1", "n2", "n3", "n4"}, "Map example node codes differ")
        self.equal(parsed.get("title"), "System Architecture", "Map title lost")
        for code, title, x, y in [
            ("n1", "API Gateway", 140, 180), ("n2", "Auth Service", 420, 100),
            ("n3", "Local Notes", 420, 260), ("n4", "Database", 700, 180),
        ]:
            node = by_code[code]
            self.equal((node.get("title"), node.get("x"), node.get("y")), (title, x, y),
                       "Explicit Map title/coordinates changed: " + code)
            try:
                uuid.UUID(node["id"])
            except (KeyError, ValueError, TypeError) as error:
                raise CaseFailure("Map node ID is not a UUID") from error
        self.equal(by_code["n2"].get("noteBinding"),
                   {"kind": "linkedNote", "noteId": linked_id}, "Named note resolution failed")
        self.equal(by_code["n4"].get("colorHex"), "#34C759", "Map color lost")
        self.equal(parsed.get("nodeIdsNeedingDetachedNote"), [by_code["n3"]["id"]],
                   "map-note request did not request a detached note")
        self.expect(len(edges) == 4, "Map example edge count differs")
        code_by_id = {node["id"]: node["code"] for node in nodes}
        projected = sorted((code_by_id.get(e.get("sourceNodeId")),
                            code_by_id.get(e.get("targetNodeId")), e.get("label"),
                            e.get("style"), e.get("arrowStyle")) for e in edges)
        self.equal(projected, sorted([
            ("n1", "n2", "JWT", "solid", "directed"),
            ("n1", "n3", "", "solid", "directed"),
            ("n2", "n4", "SQL", "solid", "directed"),
            ("n3", "n4", "", "solid", "directed"),
        ]), "Map example edges differ from audited source")
        existing = {"id": "99999999-8888-7777-6666-555555555555", "title": parsed["title"],
                    "nodes": copy.deepcopy(nodes), "edges": copy.deepcopy(edges),
                    "folderId": None, "sortOrder": 0, "createdAt": 0, "updatedAt": 0}
        for node in existing["nodes"]:
            if node["code"] == "n3":
                node["noteBinding"] = {"kind": "detachedMapNote", "mapNoteId": detached_id}
        serialized = self.rpc("topology.dsl.serialize",
                              {"map": existing, "noteTitlesById": {linked_id: "Auth Spec"}})
        self.expect(isinstance(serialized.get("code"), str), "Map serializer returned no code")
        self.expect('[map-note]' in serialized["code"] and 'note: "Auth Spec"' in serialized["code"],
                    "Map serialization lost detached/linked note directives")
        reparsed = self.rpc("topology.dsl.parse",
                            {"source": serialized["code"], "existingMap": existing,
                             "noteIdsByTitle": {"Auth Spec": linked_id}})
        stable = {node["code"]: node for node in reparsed.get("nodes", [])}
        for node in existing["nodes"]:
            self.equal(stable.get(node["code"]), node, "Map reparse changed UUID/binding/geometry")
        self.equal(reparsed.get("nodeIdsNeedingDetachedNote"), [],
                   "Existing detached note was requested again")
        self.cache["positive_topology"] = True

    def case_topology_connectors(self) -> None:
        lines = ['map "Connector parity"']
        expected: list[tuple[str, str, str]] = []
        for index, (token, style, arrow) in enumerate(CONNECTORS):
            lines.extend(['s%sl["源%s"] %s d%sl["目标%s"] : "label-%s"' %
                          (index, index, token, index, index, index),
                          's%su["源%s"] %s d%su["目标%s"]' %
                          (index, index, token, index, index)])
            expected.extend([(style, arrow, "label-" + str(index)), (style, arrow, "")])
        source = "\n".join(lines) + "\n"
        self.input_file("topology_six_connectors", source, ".map.txt")
        parsed = self.rpc("topology.dsl.parse", {"source": source})
        self.expect(len(parsed.get("nodes", [])) == 24, "Inline Map endpoints were not created")
        self.equal(sorted((e.get("style"), e.get("arrowStyle"), e.get("label"))
                          for e in parsed.get("edges", [])),
                   sorted(expected), "One or more of the six connectors changed meaning")
        positions: set[tuple[float, float]] = set()
        for node in parsed["nodes"]:
            x, y = node.get("x"), node.get("y")
            self.expect(isinstance(x, (int, float)) and isinstance(y, (int, float))
                        and math.isfinite(x) and math.isfinite(y), "Map autolayout has nonfinite data")
            self.expect(abs(x) < 100000 and abs(y) < 100000, "Map autolayout is unbounded")
            positions.add((x, y))
        self.expect(len(positions) == 24, "Minimal-code nodes overlap at identical positions")
        document = {"id": "99999999-8888-7777-6666-555555555554", "title": parsed["title"],
                    "nodes": parsed["nodes"], "edges": parsed["edges"], "sortOrder": 0,
                    "createdAt": 0, "updatedAt": 0}
        code = self.rpc("topology.dsl.serialize", {"map": document}).get("code")
        self.expect(isinstance(code, str), "Connector serializer did not return code")
        for index, (token, _style, _arrow) in enumerate(CONNECTORS):
            self.expect(('s%sl %s d%sl : "label-%s"' % (index, token, index, index)) in code,
                        "Labeled connector was not serialized canonically: " + token)
            self.expect(("s%su %s d%su" % (index, token, index)) in code,
                        "Unlabeled connector was not serialized canonically: " + token)

    def case_topology_invalid(self) -> None:
        if not self.cache.get("positive_topology"):
            raise CaseBlocked("Positive Map grammar not established")
        for source in ('map "Empty"\n', 'map "Bad"\nthis is not a topology statement\n'):
            result = self.rpc_raw("topology.dsl.parse", {"source": source})
            self.expect("issue" not in result, "Map rejection returned invalid JSON")
            self.expect(result["envelope"].get("ok") is False and result.get("returncode") != 0,
                        "Invalid Map language was accepted")
            self.expect(bool(result["envelope"].get("error")), "Map rejection lacks diagnostics/error")

    def case_layout(self, mode: str, count: int = 12) -> dict[str, Any]:
        ids = [str(uuid.UUID(int=index + 1)) for index in range(count)]
        nodes = [{"id": node_id, "title": "节点 " + str(index), "x": 480, "y": 320,
                  "code": "n" + str(index), "degree": 2, "tags": [],
                  "isLocked": False, "isPinned": False}
                 for index, node_id in enumerate(ids)]
        edges = [{"id": str(uuid.UUID(int=1000 + index)), "sourceId": ids[index],
                  "targetId": ids[index + 1], "kind": "explicitLink", "weight": 1.0}
                 for index in range(max(0, count - 2))]
        if count > 3:
            edges.append({"id": str(uuid.UUID(int=2000)), "sourceId": ids[2],
                          "targetId": ids[0], "kind": "explicitLink", "weight": 1.0})
        payload = {"mode": mode, "nodes": nodes, "edges": edges, "width": 960, "height": 640,
                   "centerNoteId": ids[0] if ids else None, "iterations": 60,
                   "preserveExistingPositions": False}
        data = self.rpc("graph.layout", payload)
        self.expect(isinstance(data, dict) and isinstance(data.get("nodes"), list),
                    "graph.layout did not return nodes")
        self.expect(isinstance(data.get("edges"), list), "graph.layout did not return edges")
        actual = data["nodes"]
        self.equal(sorted(str(n.get("id")).lower() for n in actual), sorted(ids),
                   "Layout dropped, duplicated or replaced nodes")
        actual_ids = {str(node["id"]).lower() for node in actual}
        positions: set[tuple[float, float]] = set()
        extent = max(960, 640) * max(8, count * 2)
        for node in actual:
            position = node.get("position") if isinstance(node.get("position"), dict) else node
            x, y = position.get("x"), position.get("y")
            self.expect(isinstance(x, (int, float)) and not isinstance(x, bool)
                        and isinstance(y, (int, float)) and not isinstance(y, bool)
                        and math.isfinite(x) and math.isfinite(y), "Layout coordinates are nonfinite")
            self.expect(abs(x) <= extent and abs(y) <= extent,
                        "Layout exceeds the documented test safety envelope")
            positions.add((round(x, 6), round(y, 6)))
        if count > 1:
            self.expect(len(positions) > 1, "Layout left every node coincident")
        self.expect(len(data["edges"]) == len(edges), "Layout dropped graph edges")
        for edge in data["edges"]:
            source = edge.get("sourceId", edge.get("sourceNodeId", edge.get("source")))
            target = edge.get("targetId", edge.get("targetNodeId", edge.get("target")))
            self.expect(str(source).lower() in actual_ids and str(target).lower() in actual_ids,
                        "Layout returned an edge with a missing endpoint")
        return {"nodes": count, "edges": len(edges), "coordinate_bound": extent,
                "bounds_are_safety_invariants": True, "fps_measured": False}

    def run(self) -> dict[str, Any]:
        for name, source in FIXTURES.items():
            self.run_case("dsl_" + name, "runtime_differential",
                          lambda n=name, s=source: self.case_dsl(n, s))
        for name, source in BAD_DSL.items():
            self.run_case("invalid_dsl_" + name, "runtime_differential",
                          lambda n=name, s=source: self.case_invalid(n, s))
        for name, source in FIXTURES.items():
            if name != "documented_mindmap_annotations":
                self.run_case("compile_" + name, "runtime_differential",
                              lambda n=name, s=source: self.case_compile(n, s))
        self.run_case("dsl_structural_diff", "runtime_differential", self.case_diff)
        self.run_case("template_catalog", "runtime_differential", self.case_template_catalog)
        for name in ("architecture", "flowchart", "product-mindmap", "study-tree",
                     "sequence", "erd", "swot", "okr", "roadmap"):
            self.run_case("template_" + name, "runtime_differential",
                          lambda n=name: self.case_template(n))
        variants = {"uncompressed": XML_FIXTURE}
        for wrapper in ("raw-deflate", "rfc1950"):
            variants[wrapper] = compression_fixture(XML_FIXTURE, wrapper)
        bare = next(c for c in find_page(parse_xml(XML_FIXTURE), "p1")
                    if local_tag(c) == "mxGraphModel")
        variants["bare_mxGraphModel"] = ET.tostring(bare, encoding="unicode")
        for name, xml in variants.items():
            self.run_case("xml_decode_roundtrip_" + name, "runtime_differential",
                          lambda n=name, x=xml: self.case_xml_decode(n, x))
            if name != "bare_mxGraphModel":
                self.run_case("xml_noop_preservation_" + name, "runtime_differential",
                              lambda n=name, x=xml: self.case_xml_noop(n, x))
        self.run_case("xml_incremental_delete_add_metadata", "runtime_differential",
                      self.case_xml_incremental)
        self.run_case("xml_invalid_rejection", "runtime_differential", self.case_invalid_xml)
        for name, source in FIXTURES.items():
            for dark in (False, True):
                self.run_case("svg_" + name + ("_dark" if dark else "_light"),
                              "runtime_differential",
                              lambda n=name, s=source, d=dark: self.case_svg(n, s, d))
        self.run_case("topology_documented_example_bindings_identity", "source_fixture",
                      self.case_topology)
        self.run_case("topology_six_connectors_autolayout", "source_fixture",
                      self.case_topology_connectors)
        self.run_case("topology_invalid_rejection", "source_fixture", self.case_topology_invalid)
        for mode in ("forceGraph", "radialLocal", "mindmapReady", "topology"):
            for count in (0, 1, 12):
                self.run_case("layout_%s_%d_nodes" % (mode, count), "source_invariant",
                              lambda m=mode, c=count: self.case_layout(m, c))
        return self.report()

    def report(self) -> dict[str, Any]:
        counts = Counter(case["status"] for case in self.cases)
        status = "FAIL" if counts["FAIL"] else ("BLOCKED" if counts["BLOCKED"] else "PASS")
        commands = [{k: v for k, v in command.items() if k != "envelope"}
                    for command in self.commands]
        report: dict[str, Any] = {
            "schema_version": 1, "suite": "canvas_cli_parity", "status": status,
            "started_at_utc": self.started_at, "finished_at_utc": utc_now(),
            "elapsed_ms": round((time.monotonic() - self.start) * 1000, 3),
            "work_dir": str(self.work),
            "summary": {key: counts[key] for key in ("PASS", "FAIL", "BLOCKED")},
            "assertions_executed": sum(case["checks"] for case in self.cases),
            "executables": {role: {"path": str(path), "sha256": digest_file(path)}
                            for role, path in self.binaries.items()},
            "oracle": {
                "audited_source_revision": REFERENCE_REVISION,
                "source_root_read_only": REFERENCE_ROOT,
                "source_files": SOURCE_FILES,
                "runtime_reference_binary_revision_attested": False,
                "cross_contract": "Discussion/spec/canvas-api.md, published 2026-12-10",
                "normalization": "omit null object members; typed UUID case; XML attribute order and numeric geometry",
            },
            "limitations": [
                "The original CLI build revision is not inferred from its path; Manager must confirm it matches the audited reference. Binary SHA-256 is recorded.",
                "Map grammar uses audited source examples/invariants because the original CLI has no pure topology parser endpoint. These cases are labeled source_fixture.",
                "Graph layout checks finite bounded positions, identities and edges; it is not a pixel/deterministic-coordinate or 60–120 FPS claim.",
                "SVG tests compare parseability, viewBox and text to actual reference output; they do not replace 2x rendered visual review.",
                "No GUI, offline iframe bridge, linked-note privacy UI, or Windows-native execution is tested by this CLI-only script.",
                "Unknown metadata preservation is asserted on untouched cells/pages and unprojected XML. Changed projected cells follow the actual original merge result.",
                "All test artifacts/databases are retained inside work-dir. Manager must remove that directory after reviewing evidence.",
            ],
            "cases": self.cases, "commands": commands,
        }
        (self.work / "report.json").write_text(dumps(report, pretty=True) + "\n", encoding="utf-8")
        return report


class JSONArgumentParser(argparse.ArgumentParser):
    def error(self, message: str) -> None:
        print(dumps({"suite": "canvas_cli_parity", "status": "BLOCKED",
                     "reason": "Invalid arguments: " + message}, pretty=True))
        raise SystemExit(2)


def main() -> int:
    parser = JSONArgumentParser(description=__doc__)
    parser.add_argument("--cross-cli", required=True, help="Absolute path to built aexus-cross CLI")
    parser.add_argument("--reference-cli", required=True, help="Absolute path to original aexus CLI")
    parser.add_argument("--work-dir", required=True, help="Absolute new/empty isolated evidence directory")
    parser.add_argument("--timeout", type=float, default=30.0, help="Per CLI command timeout in seconds")
    args = parser.parse_args()
    if not math.isfinite(args.timeout) or args.timeout <= 0 or args.timeout > 300:
        parser.error("--timeout must be finite and between 0 and 300 seconds")
    harness = None
    try:
        harness = Harness(args)
        report = harness.run()
    except KeyboardInterrupt:
        if harness is not None:
            harness.cases.append({"name": "interrupted", "oracle": "harness", "status": "BLOCKED",
                                  "reason": "Interrupted by user", "checks": 0,
                                  "command_indices": []})
            report = harness.report()
        else:
            report = {"suite": "canvas_cli_parity", "status": "BLOCKED", "reason": "Interrupted"}
    except Exception as error:
        if harness is not None:
            harness.cases.append({"name": "harness_setup_or_generation", "oracle": "harness",
                                  "status": "BLOCKED", "reason": repr(error), "checks": 0,
                                  "command_indices": [], "traceback": traceback.format_exc()})
            report = harness.report()
        else:
            report = {"suite": "canvas_cli_parity", "status": "BLOCKED",
                      "reason": str(error), "finished_at_utc": utc_now()}
    print(dumps(report, pretty=True))
    return 1 if report["status"] == "FAIL" else (2 if report["status"] == "BLOCKED" else 0)


if __name__ == "__main__":
    raise SystemExit(main())
