#!/usr/bin/env python3
"""Manager-only, real RPC formula/query parity checks; no default user database.

Required: --cross-cli --work-dir. Optional: --reference-cli.
All processes receive an isolated --db and --attachments below a fresh run folder.
Exit 0 means all populated source-backed assertions passed; 1 FAIL; 2 BLOCKED.
Detailed report: formula-query-report.json. No build, git, GUI, or cleanup action.
Authored without executing this script; Manager owns its runtime validation.
"""
from __future__ import annotations

import argparse
import copy
from datetime import datetime, timezone
import json
import math
import os
from pathlib import Path
import queue
import re
import statistics
import sqlite3
import subprocess
import sys
import tempfile
import threading
import time
from typing import Any, Callable
import uuid

REFERENCE_ROOT = "/Users/djf/develop/CS/Aexus-Notes"
REFERENCE_REVISION = "91b9caff0e3fe088fb2ae338228c955e65e33515"
GAPS = re.compile(r"unknown operation|unsupported operation|unimplemented|not implemented|"
                  r"unrecognized subcommand|unexpected argument|unknown command", re.I)


class Failed(RuntimeError):
    pass


class Blocked(RuntimeError):
    pass


def uid(name: str) -> str:
    return str(uuid.uuid5(uuid.NAMESPACE_URL, "aexus-formula-query/" + name)).upper()


def encoded(value: Any) -> str:
    return json.dumps(value, ensure_ascii=False, allow_nan=False)


def same(actual: Any, expected: Any, label: str = "") -> None:
    if isinstance(expected, dict):
        if not isinstance(actual, dict) or actual.keys() != expected.keys():
            raise Failed(f"{label}: expected object keys {list(expected)!r}, got {actual!r}")
        for key, value in expected.items():
            same(actual[key], value, label + "." + str(key))
    elif isinstance(expected, list):
        if not isinstance(actual, list) or len(actual) != len(expected):
            raise Failed(f"{label}: expected list {expected!r}, got {actual!r}")
        for index, value in enumerate(expected):
            same(actual[index], value, f"{label}[{index}]")
    elif isinstance(expected, float):
        valid = isinstance(actual, (int, float)) and not isinstance(actual, bool)
        if not valid or not math.isfinite(float(actual)) or not math.isclose(
                float(actual), expected, rel_tol=1e-10, abs_tol=1e-8):
            raise Failed(f"{label}: expected {expected!r}, got {actual!r}")
    elif type(actual) is not type(expected) and isinstance(expected, (bool, int)):
        raise Failed(f"{label}: expected typed value {expected!r}, got {actual!r}")
    elif actual != expected:
        raise Failed(f"{label}: expected {expected!r}, got {actual!r}")


def source(path: str, lines: str, name: str, kind: str = "original_test") -> dict[str, str]:
    return {"repository": REFERENCE_ROOT, "revision": REFERENCE_REVISION,
            "path": path, "lines": lines, "name": name, "kind": kind}


class RPC:
    def __init__(self, binary: Path, root: Path, timeout: float, calls: list[dict[str, Any]]) -> None:
        self.root, self.timeout, self.calls = root, timeout, calls
        self.db = root / "synthetic.sqlite"
        self.attachments = root / "Attachments"
        self.attachments.mkdir()
        self.env = os.environ.copy()
        self.env.update(AEXUS_DB_PATH=str(self.db),
                        AEXUS_ATTACHMENTS_DIR=str(self.attachments), TZ="UTC")
        self.sequence = 0
        self.lines: queue.Queue[str | None] = queue.Queue()
        self.stderr = (root / "rpc-stderr.log").open("w", encoding="utf-8")
        try:
            self.process = subprocess.Popen(
                [str(binary), "--db", str(self.db), "--attachments", str(self.attachments), "rpc-stdio"],
                cwd=str(root), env=self.env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                stderr=self.stderr, text=True, encoding="utf-8", bufsize=1)
        except OSError as exc:
            self.stderr.close()
            raise Blocked("Cannot start actual cross CLI: " + str(exc)) from exc
        def receive() -> None:
            assert self.process.stdout is not None
            try:
                for line in self.process.stdout:
                    self.lines.put(line)
            finally:
                self.lines.put(None)
        threading.Thread(target=receive, daemon=True).start()

    def call(self, operation: str, payload: dict[str, Any] | None = None) -> Any:
        self.sequence += 1
        request = {"id": self.sequence, "operation": operation, "payload": payload or {}}
        started = time.perf_counter()
        assert self.process.stdin is not None
        try:
            self.process.stdin.write(encoded(request) + "\n")
            self.process.stdin.flush()
            line = self.lines.get(timeout=self.timeout)
        except (BrokenPipeError, OSError, queue.Empty) as exc:
            raise Blocked(f"RPC transport failed or timed out: {operation}") from exc
        if line is None:
            raise Blocked(f"RPC exited before replying to {operation}; inspect rpc-stderr.log")
        try:
            envelope = json.loads(line)
        except json.JSONDecodeError as exc:
            raise Blocked(f"Non-JSON RPC reply for {operation}: {line[:240]}") from exc
        if not isinstance(envelope, dict) or "ok" not in envelope:
            raise Blocked(f"Unexpected RPC envelope for {operation}: {envelope!r}")
        if envelope.get("id") != self.sequence:
            raise Blocked(f"Mismatched RPC response ID for {operation}")
        self.calls.append({"operation": operation, "milliseconds": (time.perf_counter() - started) * 1000,
                           "ok": envelope.get("ok") is True})
        if envelope.get("ok") is not True:
            message = encoded(envelope.get("error", envelope))
            if GAPS.search(message):
                raise Blocked(operation + ": " + message)
            raise Failed(operation + ": " + message)
        return envelope.get("data")

    def close(self) -> None:
        try:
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
        finally:
            self.stderr.close()


class Checks:
    def __init__(self, report: dict[str, Any]) -> None:
        self.report = report

    def run(self, name: str, oracle: dict[str, Any] | list[dict[str, Any]],
            expected: Any, observe: Callable[[], Any],
            compare: Callable[[Any, Any], None] = same) -> None:
        started = time.perf_counter()
        entry: dict[str, Any] = {"name": name, "source_fixture": oracle, "expected": expected}
        try:
            actual = observe()
            entry["actual"] = actual
            compare(actual, expected)
            entry["status"] = "PASS"
        except Blocked as exc:
            entry.update(status="BLOCKED", error=str(exc))
        except (Failed, KeyError, TypeError, ValueError, IndexError) as exc:
            entry.update(status="FAIL", error=str(exc))
        entry["milliseconds"] = (time.perf_counter() - started) * 1000
        self.report["cases"].append(entry)


EVALUATOR = "Sources/AexusCore/Engines/DatabaseFormulaEvaluator.swift"
VALUES = "Sources/AexusCore/Models/DatabaseComputedPropertyModels.swift"
QUERY = "Sources/AexusCore/Engines/DatabaseV2QueryEngine.swift"
CONFIG = "Sources/AexusCore/Models/DatabaseAdvancedConfig.swift"
INTEGRATION = "Tests/AexusWorkspaceTests/BlockWorkspaceIntegrationTests.swift"
PREPARED = "Tests/AexusCoreTests/V2Lane06PreparedQueryTests.swift"


def typed(kind: str, value: Any) -> dict[str, Any]:
    return {kind: {"_0": value}}


def rule(name: str, field: str, op: str, value: str, enabled: bool = True) -> dict[str, Any]:
    return {"id": uid("rule/" + name), "field": field, "op": op,
            "value": value, "isEnabled": enabled}


def group(name: str, rules: list[dict[str, Any]] | None = None,
          children: list[dict[str, Any]] | None = None, conjunction: str = "and") -> dict[str, Any]:
    return {"id": uid("group/" + name), "conjunction": conjunction,
            "rules": rules or [], "subgroups": children or []}


def sort(name: str, field: str, ascending: bool = True) -> dict[str, Any]:
    return {"id": uid("sort/" + name), "field": field, "ascending": ascending}


def property_schema(name: str, kind: str, options: list[dict[str, Any]] | None = None,
                    key: str | None = None) -> dict[str, Any]:
    return {"id": uid("property/" + (key or name)), "name": name, "type": kind,
            "options": options or [], "isVisibleInTable": True, "isVisibleInCard": False}


def bare_config(name: str, **changes: Any) -> dict[str, Any]:
    # Disables active-tab projection for an explicit transient query configuration.
    value = {"activeViewTabId": None, "activeViewType": "table", "viewTabs": [],
             "filterGroup": group(name), "sortRules": [],
             "groupBy": {"field": "none", "ascending": True, "hideEmptyGroups": False,
                         "collapsedGroupKeys": []},
             "columnSummaries": {}, "formulas": [], "relations": [], "rollups": [],
             "itemRelationsByKey": {}, "timelineScale": "month",
             "timelineStartPropertyId": None, "timelineEndPropertyId": None,
             "timelineSpansByKey": {}, "dependencies": [], "templates": [],
             "defaultTemplateId": None, "columnWidths": {}, "wrapTableCells": False}
    value.update(changes)
    return value


def titles(reply: dict[str, Any]) -> list[str]:
    return [item["title"] for item in reply["items"]]


def query(rpc: RPC, database: dict[str, Any], config: dict[str, Any]) -> dict[str, Any]:
    return rpc.call("workspace.query", {"databaseId": database["id"], "config": config})


def create_database(rpc: RPC, key: str, properties: list[dict[str, Any]],
                    **fields: Any) -> dict[str, Any]:
    payload = {"id": uid("database/" + key), "title": key, "properties": properties,
               "defaultView": "table"}
    payload.update(fields)
    return rpc.call("workspace.database.create", payload)


def create_item(rpc: RPC, database: dict[str, Any], title: str,
                values: dict[str, Any] | None = None, **fields: Any) -> dict[str, Any]:
    payload = {"id": uid(database["id"] + "/" + title), "databaseId": database["id"],
               "title": title, "propertyValues": values or {}}
    payload.update(fields)
    return rpc.call("workspace.item.create", payload)


def formula_value(rpc: RPC, expression: str, **context: Any) -> dict[str, Any]:
    payload = {"expression": expression}
    payload.update(context)
    result = rpc.call("workspace.formula.evaluate", payload)
    return {"type": result["type"], "value": result["value"]}


def reference_view_titles(rpc: RPC, args: argparse.Namespace,
                          database_id: str, view_id: str) -> list[str]:
    """Run the real reference CLI on a one-time online backup of OUR fixture DB."""
    reference = rpc.root / "reference-copy"
    reference.mkdir(exist_ok=True)
    destination = reference / "synthetic.sqlite"
    attachments = reference / "Attachments"
    attachments.mkdir(exist_ok=True)
    if not destination.exists():
        started = time.perf_counter()

        def deadline(status: int, remaining: int, total: int) -> None:
            if time.perf_counter() - started > args.timeout:
                raise Blocked("Synthetic reference snapshot exceeded --timeout")
        try:
            src = sqlite3.connect(rpc.db.as_uri() + "?mode=ro", uri=True)
            try:
                dst = sqlite3.connect(destination)
                try:
                    src.backup(dst, pages=256, progress=deadline)
                finally:
                    dst.close()
            finally:
                src.close()
        except sqlite3.Error as exc:
            raise Blocked("Cannot snapshot owned synthetic database: " + str(exc)) from exc
    env = rpc.env.copy()
    env.update(AEXUS_DB_PATH=str(destination), AEXUS_ATTACHMENTS_DIR=str(attachments))
    command = [str(args.reference_cli), "--db", str(destination),
               "--attachments", str(attachments), "--json", "workspace",
               "db-view-items", database_id, "--view", view_id]
    started = time.perf_counter()
    try:
        completed = subprocess.run(command, cwd=reference, env=env, capture_output=True,
                                   text=True, encoding="utf-8", timeout=args.timeout, check=False)
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise Blocked("Original CLI comparison unavailable: " + str(exc)) from exc
    rpc.calls.append({"operation": "reference.workspace.db-view-items",
                      "viewId": view_id, "returnCode": completed.returncode,
                      "milliseconds": (time.perf_counter() - started) * 1000})
    log = reference / (view_id + ".json")
    log.write_text(completed.stdout, encoding="utf-8")
    (reference / (view_id + ".stderr")).write_text(completed.stderr, encoding="utf-8")
    try:
        envelope = json.loads(completed.stdout)
    except json.JSONDecodeError as exc:
        raise Blocked("Original CLI did not emit JSON; inspect " + str(log)) from exc
    if completed.returncode or envelope.get("ok") is not True:
        message = encoded(envelope.get("error", envelope))
        if GAPS.search(message):
            raise Blocked("Original CLI comparison: " + message)
        raise Failed("Original CLI cannot read/query cross fixture: " + message)
    groups = envelope["data"]
    if not isinstance(groups, list):
        raise Blocked("Original db-view-items contract differs from its checked source")
    return [item["title"] for item_group in groups for item in item_group["items"]]


def run_source_fixtures(rpc: RPC, checks: Checks, args: argparse.Namespace) -> None:
    checks.report["oraclePolicy"] = (
        "Expected values come from the pinned original XCTest or explicit source branches. "
        "source_contract_derived means a new expression/input derived from those branches, "
        "not a claim that the expression appeared verbatim in XCTest. No stub backend.")
    checks.report["excludedCases"] = [{
        "source_fixture": source(PREPARED, "49-67", "subnanosecond Date ordering"),
        "reason": "Original Date stores 0.5 ns near Swift's reference epoch; the public Unix "
                  "f64 CLI boundary cannot preserve that delta. This in-memory assertion "
                  "is not represented as PASS and needs a lower-level native fixture."}]
    checks.report["referenceComparison"] = {
        "requested": bool(args.reference_cli),
        "scope": "Six saved-view queries on a copy of this run's synthetic database",
        "formulaLimit": "Original CLI has no direct formula-evaluate command."}

    # Source-contract-derived expressions: explicit constants make the oracle reviewable.
    # UTC avoids Calendar.current/day formatting differences caused only by the host zone.
    pure = [
        ("month-end-nonleap", 'formatDate(dateAdd(parseDate("2025-01-31"), 1, "months"), "YYYY-MM-DD")',
         "text", "2025-02-28", "514-535", "Calendar month addition clamps end of month"),
        ("month-end-leap", 'formatDate(dateAdd(parseDate("2024-01-31"), 1, "months"), "YYYY-MM-DD")',
         "text", "2024-02-29", "514-535", "Calendar month addition respects leap February"),
        ("month-subtract-leap", 'formatDate(dateSubtract(parseDate("2024-03-31"), 1, "months"), "YYYY-MM-DD")',
         "text", "2024-02-29", "514-535", "Calendar month subtraction clamps end of month"),
        ("calendar-month-difference", 'dateBetween(parseDate("2025-04-15"), parseDate("2025-01-15"), "months")',
         "number", 3.0, "519-525", "Calendar components supply month difference"),
        ("trimmed-numeric-text", 'toNumber(" 02 ")',
         "number", 2.0, "397-432", "toNumber uses trimmed text numberValue"),
        ("recursive-numeric-list", 'sum([1, " 2 ", true, [3, null, "not-a-number"]])',
         "number", 7.0, "433-443,549-553", "flattenNumbers recursively converts numbers/text/bools"),
        ("text-number-plus", '"2" + 3',
         "text", "23", "339-342", "Text operand selects display concatenation"),
        ("includes-preserves-value-type", 'includes([2], "2")',
         "boolean", False, "358-361,506-508", "includes uses typed valuesEqual"),
        ("contains-folds-list-text-case", 'contains(["Core", "UI"], "core")',
         "boolean", True, "459-465", "contains list compares full display text case-insensitively"),
        ("list-display-empty-and-rounding", 'format([1, null, "", 2.346])',
         "text", "1, 2.35", "446", "List display drops empty entries and uses automatic decimals"),
        ("lazy-if-unselected-error", "if(false, 1 / 0, 7)",
         "number", 7.0, "380-383", "if evaluates only its selected branch"),
        ("if-without-else", "if(false, 7)",
         "null", None, "380-383", "Unselected two-argument if returns null"),
        ("false-is-not-empty", "empty(false)",
         "boolean", False, "400-402", "Boolean false is not an empty value"),
        ("null-arithmetic-default", "null + 4",
         "number", 4.0, "339-342", "Non-text missing numberValue defaults to zero"),
        ("division-by-zero-error", "1 / 0",
         "error", "Division by zero", "345-347", "Zero divisor yields a typed error"),
    ]
    for name, expression, kind, expected, lines, meaning in pure:
        oracle = [source(EVALUATOR, lines, meaning, "source_contract_derived")]
        oracle[0]["expression"] = expression
        if name in {"trimmed-numeric-text", "recursive-numeric-list", "false-is-not-empty",
                    "list-display-empty-and-rounding"}:
            oracle.append(source(VALUES, "139-171,190-216", "Typed conversion and display branches",
                                 "source_contract_derived"))
        checks.run("formula/" + name, oracle, {"type": kind, "value": expected},
                   lambda expression=expression: formula_value(rpc, expression))

    # Reconstruct the original three-task integration fixture through public RPC mutations.
    todo, doing, done = uid("column/todo"), uid("column/doing"), uid("column/done")
    columns = [{"id": identifier, "name": name, "colorHex": color, "sortOrder": order,
                "wipLimit": None, "isCompletedStage": completed,
                "isDefaultNewItemStage": order == 0}
               for order, (identifier, name, color, completed) in enumerate([
                   (todo, "Todo", "#8E8E93", False), (doing, "In Progress", "#007AFF", False),
                   (done, "Done", "#34C759", True)])]
    points = property_schema("Story Points", "number")
    hours = property_schema("Hours", "number")
    core_option, ui_option = uid("option/core"), uid("option/ui")
    team = property_schema("Team", "select", [
        {"id": core_option, "label": "Core", "colorHex": "#5856D6"},
        {"id": ui_option, "label": "UI", "colorHex": "#FF9500"}])
    points_field, team_field = "prop:" + points["id"], "prop:" + team["id"]
    expressions = [
        ("Efficiency", 'if(prop("Hours") > 0, round(prop("Story Points") / prop("Hours") * 100), 0)'),
        ("Badge", 'concat(upper(prop("Team")), " · ", prop("Efficiency"))'),
        ("CycleA", 'prop("CycleB") + 1'), ("CycleB", 'prop("CycleA") + 1')]
    formulas = [{"id": uid("formula/" + name), "name": name, "expression": expression,
                 "format": {"number": {"decimals": 0}} if name == "Efficiency" else {"automatic": {}},
                 "isVisibleInTable": True, "isVisibleInCard": False}
                for name, expression in expressions]
    compound = group("integration", [rule("points-gte", points_field, "gte", "5")], [
        group("priority-or-team", [rule("high", "builtin:priority", "is", "High"),
                                   rule("team-core", team_field, "is", "Core")], conjunction="or")])
    title1, title2, title3 = "PDF Coordinate Mapper", "Multi-Column Block Handle", "Legacy Cleanup"
    # Each tab has a distinct configuration or identity. The table tab retains the exact
    # XCTest query; the others vary its documented sorting/completion/filter branches.
    view_specs = [
        ("table", compound, False, True, [title1, title2]),
        ("board", compound, False, False, [title2]),
        ("timeline", group("timeline-all"), False, True, [title1, title2, title3]),
        ("list", compound, True, True, [title2, title1]),
        ("calendar", group("calendar-core", [rule("calendar-core", team_field, "is", "Core")]),
         False, True, [title1, title3]),
        ("gallery", compound, True, False, [title2]),
    ]
    tabs = [{"id": uid("view/" + kind), "name": kind.title(), "viewType": kind,
             "filterGroup": copy.deepcopy(filters), "sortRules": [sort(kind, points_field, asc)],
             "groupBy": {"field": "none", "ascending": True, "hideEmptyGroups": False,
                         "collapsedGroupKeys": []},
             "columnSummaries": {}, "timelineScale": "month", "showCompleted": show,
             "hiddenPropertyKeys": [], "columnWidths": {}}
            for kind, filters, asc, show, expected in view_specs]
    config = bare_config("integration", formulas=formulas, viewTabs=tabs,
                         activeViewTabId=tabs[0]["id"], activeViewType="table")
    tasks = create_database(rpc, "Sprint Backlog", [points, hours, team],
                            columns=columns, advancedConfig=config)
    task_items = []
    for index, (title, column, completed, due, priority, flagged, tags, p, h, option) in enumerate([
        (title1, done, True, 1764200000.0, 3, True, ["study", "pdf"], 8, 16, core_option),
        (title2, doing, False, 1764372800.0, 3, False, ["workspace", "ui"], 5, 10, ui_option),
        (title3, todo, False, None, 1, False, ["chore"], 2, 3, core_option),
    ]):
        task_items.append(create_item(
            rpc, tasks, title, {points["id"]: typed("number", p), hours["id"]: typed("number", h),
                               team["id"]: typed("select", option)},
            columnId=column, sortOrder=index, isCompleted=completed, dueDate=due,
            priority=priority, isFlagged=flagged, tags=tags))
    context = {"databaseId": tasks["id"], "itemId": task_items[0]["id"]}
    checks.run("formula/original-efficiency", source(INTEGRATION, "264-290", "Efficiency = 50"),
               {"type": "number", "value": 50.0},
               lambda: formula_value(rpc, expressions[0][1], **context))
    checks.run("formula/original-badge", source(INTEGRATION, "270-299", "Badge = CORE · 50"),
               {"type": "text", "value": "CORE · 50"},
               lambda: formula_value(rpc, expressions[1][1], **context))
    checks.run("formula/original-cycle", source(INTEGRATION, "274-312", "Circular formula gives an error"),
               "error", lambda: formula_value(rpc, expressions[2][1], **context)["type"])

    for tab, (kind, filters, asc, show, expected_titles) in zip(tabs, view_specs):
        expected = {"viewType": kind, "activeViewTabId": tab["id"], "titles": expected_titles}
        if args.reference_cli:
            expected["referenceTitles"] = expected_titles

        def observe_view(tab: dict[str, Any] = tab) -> dict[str, Any]:
            reply = rpc.call("workspace.query", {"databaseId": tasks["id"], "viewId": tab["id"]})
            value = {"viewType": reply["viewType"], "activeViewTabId": reply["activeViewTabId"],
                     "titles": titles(reply)}
            if args.reference_cli:
                value["referenceTitles"] = reference_view_titles(rpc, args, tasks["id"], tab["id"])
            return value

        checks.run("saved-view/" + kind, [
            source(INTEGRATION, "315-355", "Original compound filter and descending points"),
            source(CONFIG, "147-204", "Independent saved-view filter/sort/showCompleted contract",
                   "source_contract_derived"),
            source(QUERY, "290-311", "Shared query pipeline including showCompleted",
                   "source_contract_derived")], expected, observe_view)

    grouping = bare_config("team-groups", groupBy={
        "field": team_field, "ascending": True, "hideEmptyGroups": True, "collapsedGroupKeys": []})
    checks.run("query/original-select-grouping", source(INTEGRATION, "357-366", "Core=2, UI=1"),
               [{"title": "Core", "count": 2}, {"title": "UI", "count": 1}],
               lambda: [{"title": g["title"], "count": len(g["items"])}
                        for g in query(rpc, tasks, grouping)["groups"]])
    summary_config = bare_config("summaries", columnSummaries={
        points_field: "sum", "builtin:isCompleted": "checked_percent"})
    checks.run("query/original-sum", source(INTEGRATION, "368-375", "Sum = 15, formatted 15"),
               {"numericValue": 15.0, "formattedValue": "15"},
               lambda: {key: value for key, value in
                        query(rpc, tasks, summary_config)["summaries"][points_field].items()
                        if key in {"numericValue", "formattedValue"}})
    checks.run("query/original-checked-percent", source(INTEGRATION, "377-383", "Checked = 33.3%"),
               "33.3%", lambda: query(rpc, tasks, summary_config)["summaries"]
               ["builtin:isCompleted"]["formattedValue"])

    epics = create_database(rpc, "Q4 Epics", [], columns=[columns[0], columns[2]], defaultView="board")
    epic = create_item(rpc, epics, "Super Suite Integration", columnId=todo)
    relation_id, rollup_id = uid("relation/sprint-tasks"), uid("rollup/total-points")
    epic_config = bare_config("epics", relations=[{
        "id": relation_id, "name": "Sprint Tasks", "targetDatabaseId": tasks["id"],
        "allowMultiple": True, "isBidirectional": False, "reversePropertyName": None,
        "isVisibleInTable": True, "isVisibleInCard": False}], rollups=[{
        "id": rollup_id, "name": "Total Points", "relationPropertyId": relation_id,
        "targetField": points_field, "aggregation": "sum",
        "isVisibleInTable": True, "isVisibleInCard": False}],
        itemRelationsByKey={epic["id"]: {relation_id: [item["id"] for item in task_items]}})
    rpc.call("workspace.database.update", {"id": epics["id"], "advancedConfig": epic_config})

    def computed(field: str) -> dict[str, Any]:
        result = rpc.call("workspace.query", {"databaseId": epics["id"]})
        value = result["computedByItem"][epic["id"]][field]
        return {"type": value["type"], "value": value["value"]}

    checks.run("query/relation-titles-preserve-order", [
        source(INTEGRATION, "385-394", "Original relation target fixture"),
        source(QUERY, "53-58", "Relation value maps target IDs to titles in order",
               "source_contract_derived")],
        {"type": "list", "value": [title1, title2, title3]},
        lambda: computed("relation:" + relation_id))
    checks.run("query/original-rollup-sum", source(INTEGRATION, "385-405", "Cross-database rollup = 15"),
               {"type": "number", "value": 15.0}, lambda: computed("rollup:" + rollup_id))

    # Exact prepared-query XCTest edge cases. A property's actual enum case can legally
    # differ from its column's declared type; coercing those cases during storage is a bug.
    prepared_property = property_schema("Points", "number", key="prepared-points")
    prepared_db = create_database(rpc, "Prepared Numeric Values", [prepared_property])
    prepared_field = "prop:" + prepared_property["id"]
    for index, (title, value) in enumerate([
        ("Numeric", typed("number", 2.346)), ("Numeric text", typed("text", " 02 ")),
        ("Words", typed("text", "two")), ("Missing", None), ("Boolean false", typed("checkbox", False)),
    ]):
        create_item(rpc, prepared_db, title, {prepared_property["id"]: value} if value is not None else {},
                    sortOrder=index)
    prepared_cases = [
        ("numeric-text-equals-number", "Numeric text", "is", "2", True, "15"),
        ("numeric-text-keeps-leading-space", "Numeric text", "starts_with", "02", False, "16"),
        ("numeric-exact-equality", "Numeric", "is", "2.346", True, "17"),
        ("numeric-contains-formatted", "Numeric", "contains", "2.35", True, "18"),
        ("numeric-not-contains-unformatted", "Numeric", "contains", "2.346", False, "19"),
        ("missing-is-empty", "Missing", "empty", "", True, "20"),
        ("false-equals-unrecognized-bool-text", "Boolean false", "is", "bogus", True, "21"),
        ("false-not-equals-two", "Boolean false", "is", "2", False, "22"),
    ]
    for name, title, op, operand, matches, line in prepared_cases:
        config = bare_config(name, filterGroup=group(name, [
            rule(name + "-title", "builtin:title", "is", title),
            rule(name, prepared_field, op, operand)]))
        checks.run("prepared/" + name, source(PREPARED, "6-34; exact tuple " + line,
                                              "testNumericTextAndFormattedTextKeepDistinctFilterSemantics"),
                   [title] if matches else [],
                   lambda config=config: titles(query(rpc, prepared_db, config)))

    date_property = property_schema("When", "date", key="prepared-date")
    date_db = create_database(rpc, "Prepared Date Types", [date_property])
    date_field = "prop:" + date_property["id"]
    date_epoch = datetime(2026, 1, 2, tzinfo=timezone.utc).timestamp()
    create_item(rpc, date_db, "Actual date", {date_property["id"]: typed("date", date_epoch)}, sortOrder=0)
    create_item(rpc, date_db, "Date-looking text",
                {date_property["id"]: typed("text", "2026-01-02")}, sortOrder=1)
    date_before = bare_config("date-before", filterGroup=group("date-before", [
        rule("date-before", date_field, "before", "2026-01-03")]))
    date_text = bare_config("date-text", filterGroup=group("date-text", [
        rule("date-text-title", "builtin:title", "is", "Date-looking text"),
        rule("date-text-equality", date_field, "is", "2026-01-02")]))
    checks.run("prepared/date-enum-versus-date-looking-text",
               source(PREPARED, "70-88", "Date-looking text is not coerced into a date"),
               {"before": ["Actual date"], "textEquals": ["Date-looking text"]},
               lambda: {"before": titles(query(rpc, date_db, date_before)),
                        "textEquals": titles(query(rpc, date_db, date_text))})

    empty_db = create_database(rpc, "Prepared Empty OR", [])
    create_item(rpc, empty_db, "Other", sortOrder=0)
    create_item(rpc, empty_db, "Match", sortOrder=1)
    inactive = group("inactive-or", [
        rule("inactive-whitespace", "builtin:title", "contains", " \n "),
        rule("inactive-disabled", "builtin:title", "is", "Other", False)],
        [group("inactive-empty-and")], "or")
    mixed_or = bare_config("mixed-or", filterGroup=group("mixed-or", [
        rule("match-title", "builtin:title", "is", "Match")], [inactive], "or"))
    empty_or = bare_config("empty-or", filterGroup=group("empty-or", children=[inactive], conjunction="or"))
    checks.run("prepared/inactive-or-and-entirely-empty-or",
               source(PREPARED, "169-198", "Inactive subgroups are ignored; entirely empty matches all"),
               {"mixed": ["Match"], "entirelyEmpty": ["Other", "Match"]},
               lambda: {"mixed": titles(query(rpc, empty_db, mixed_or)),
                        "entirelyEmpty": titles(query(rpc, empty_db, empty_or))})

    nil_property = property_schema("Points", "number", key="nil-points")
    nil_db = create_database(rpc, "Prepared Nil Sort", [nil_property])
    create_item(rpc, nil_db, "One", {nil_property["id"]: typed("number", 1)},
                dueDate=978307300.0, sortOrder=0)
    create_item(rpc, nil_db, "Three", {nil_property["id"]: typed("number", 3)},
                dueDate=978307500.0, sortOrder=2)
    create_item(rpc, nil_db, "Missing", sortOrder=1)

    def nil_matrix() -> dict[str, list[str]]:
        result = {}
        for key, field in (("property", "prop:" + nil_property["id"]), ("dueDate", "builtin:dueDate")):
            for ascending in (True, False):
                label = key + (".ascending" if ascending else ".descending")
                result[label] = titles(query(rpc, nil_db, bare_config(
                    label, sortRules=[sort(label, field, ascending)])))
        return result

    checks.run("prepared/nil-order-reverses-with-direction",
               source(PREPARED, "137-167", "Ascending nil last; descending nil first"),
               {key + direction: expected for key in ("property", "dueDate")
                for direction, expected in ((".ascending", ["One", "Three", "Missing"]),
                                            (".descending", ["Missing", "Three", "One"]))},
               nil_matrix)

    # Modest real query observation, not a renderer benchmark or a hardware-independent gate.
    perf_property = property_schema("Points", "number", key="performance-points")
    perf_db = create_database(rpc, "Query Timing Fixture", [perf_property])
    for index in range(64):
        create_item(rpc, perf_db, f"Timing row {index:02d}",
                    {perf_property["id"]: typed("number", index % 8)}, sortOrder=index)
    perf_field = "prop:" + perf_property["id"]
    perf_config = bare_config("timing", filterGroup=group("timing", [
        rule("timing-gte-five", perf_field, "gte", "5")]),
        sortRules=[sort("timing-desc", perf_field, False)])
    samples = []
    for _ in range(10):
        started = time.perf_counter()
        result = query(rpc, perf_db, perf_config)
        samples.append((time.perf_counter() - started) * 1000)
        same(len(result["items"]), 24, "Timing fixture must execute the actual gte filter")
    warm = samples[1:]
    checks.report["performance"].update({
        "databaseRows": 64, "matchingRows": 24, "queries": len(samples),
        "samplesMilliseconds": samples, "firstMilliseconds": samples[0],
        "warmMedianMilliseconds": statistics.median(warm),
        "warmP95Milliseconds": sorted(warm)[math.ceil(len(warm) * .95) - 1],
        "warmMinMilliseconds": min(warm), "warmMaxMilliseconds": max(warm),
        "threshold": None,
        "source_fixture": source(INTEGRATION, "315-333", "gte(5), descending numeric sorting",
                                 "source_contract_derived"),
        "limitation": "Small synthetic store, CLI serialization and IPC included; no GUI/FPS inference."})
    if len(checks.report["cases"]) != 40:
        raise Failed("Authoring invariant: expected 40 source-backed cases")



def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cross-cli", type=Path, required=True)
    parser.add_argument("--work-dir", type=Path, required=True)
    parser.add_argument("--reference-cli", type=Path)
    parser.add_argument("--timeout", type=float, default=30)
    args = parser.parse_args()
    args.cross_cli = args.cross_cli.expanduser().resolve()
    if args.reference_cli:
        args.reference_cli = args.reference_cli.expanduser().resolve()
    args.work_dir = args.work_dir.expanduser().resolve()
    protected = [Path(REFERENCE_ROOT), Path("/Applications/Aexus-Note.app"),
                 Path.home() / "Library/Application Support/AexusNotes",
                 Path.home() / "Library/Application Support/Aexus-Note-cross"]
    if any(args.work_dir == p or p in args.work_dir.parents for p in protected):
        parser.error("--work-dir must be a synthetic location outside reference/live data paths")
    if args.timeout <= 0 or not math.isfinite(args.timeout):
        parser.error("--timeout must be positive and finite")
    args.work_dir.mkdir(parents=True, exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="formula-query-", dir=args.work_dir)).resolve()
    report: dict[str, Any] = {
        "startedAt": datetime.now(timezone.utc).isoformat(), "workDirectory": str(root),
        "crossCli": str(args.cross_cli), "referenceCli": str(args.reference_cli) if args.reference_cli else None,
        "sourceRevision": REFERENCE_REVISION, "timezone": "UTC", "expectedCaseCount": 40,
        "cases": [], "calls": [],
        "performance": {"scope": "CLI round-trip/query observations only; no GUI/FPS inference"},
        "complete": False}
    (root / "SYNTHETIC_FIXTURE_ONLY").write_text("Manager formula/query parity fixtures.\n", encoding="utf-8")
    rpc: RPC | None = None
    try:
        for label, binary in (("cross", args.cross_cli), ("reference", args.reference_cli)):
            if binary and (not binary.is_file() or not os.access(binary, os.X_OK)):
                raise Blocked(f"{label} CLI is missing or not executable: {binary}")
        rpc = RPC(args.cross_cli, root, args.timeout, report["calls"])
        rpc.call("status")
        run_source_fixtures(rpc, Checks(report), args)
        report["complete"] = bool(report["cases"])
    except Blocked as exc:
        report["setupStatus"], report["setupError"] = "BLOCKED", str(exc)
    except (Failed, OSError, ValueError, TypeError, KeyError) as exc:
        report["setupStatus"], report["setupError"] = "FAIL", str(exc)
    finally:
        if rpc:
            rpc.close()
        report["finishedAt"] = datetime.now(timezone.utc).isoformat()
        counts = {status: sum(item["status"] == status for item in report["cases"])
                  for status in ("PASS", "FAIL", "BLOCKED")}
        report["counts"] = counts
        destination = root / "formula-query-report.json"
        destination.write_text(json.dumps(report, ensure_ascii=False, indent=2, allow_nan=False) + "\n",
                               encoding="utf-8")
        status = "FAIL" if counts["FAIL"] or report.get("setupStatus") == "FAIL" else (
            "BLOCKED" if counts["BLOCKED"] or not report["complete"] else "PASS")
        print(f"{status}: {counts['PASS']} passed, {counts['FAIL']} failed, {counts['BLOCKED']} blocked")
        if report.get("setupError"):
            print(report["setupError"])
        print(destination)
    return 1 if status == "FAIL" else 2 if status == "BLOCKED" else 0


if __name__ == "__main__":
    raise SystemExit(main())
