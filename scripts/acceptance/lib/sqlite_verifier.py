"""Isolated SQLite WAL workspace manager and Schema v6 / FTS5 / privacy verifier."""

from __future__ import annotations

import os
import sqlite3
from dataclasses import dataclass
from pathlib import Path
from typing import Any


REAL_APP_SUPPORT_DIR = Path.home() / "Library" / "Application Support" / "AexusNotes"
REAL_APP_DB_PATH = REAL_APP_SUPPORT_DIR / "aexus_notes.sqlite"

SCHEMA_V6_REQUIRED_TABLES: tuple[str, ...] = (
    "folders",
    "notes",
    "smart_folders",
    "attachments",
    "note_links",
    "note_versions",
    "templates",
    "metadata",
    "notes_fts",
    "study_documents",
    "study_excerpts",
    "study_ink_strokes",
    "study_flashcards",
    "block_pages",
    "mindmap_documents",
    "entity_cross_links",
    "drawio_diagrams",
    "drawio_node_bindings",
    "workspace_databases",
    "workspace_items",
)


class SQLiteVerificationError(AssertionError):
    """Raised when SQLite schema, WAL, FTS5, privacy, or real-DB isolation checks fail."""


@dataclass(frozen=True)
class FileStatSnapshot:
    exists: bool
    mtime_ns: int | None
    size: int | None


def _stat_file(path: Path) -> FileStatSnapshot:
    try:
        st = path.stat()
        return FileStatSnapshot(exists=True, mtime_ns=st.st_mtime_ns, size=st.st_size)
    except OSError:
        return FileStatSnapshot(exists=False, mtime_ns=None, size=None)


class IsolatedSQLiteWorkspace:
    """Manages an isolated temp SQLite WAL database (`db.sqlite` + `attachments/`) and real-DB sentinel."""

    def __init__(self, temp_dir: Path, db_filename: str = "db.sqlite") -> None:
        self.root_dir = Path(temp_dir)
        self.root_dir.mkdir(parents=True, exist_ok=True)
        self.db_path = self.root_dir / db_filename
        self.attachments_dir = self.root_dir / "attachments"
        self.attachments_dir.mkdir(parents=True, exist_ok=True)
        self._real_snapshots: dict[Path, FileStatSnapshot] = {}
        self.capture_real_db_baseline()

    def capture_real_db_baseline(self) -> dict[Path, FileStatSnapshot]:
        """Record mtime/size of the user's real SQLite files so we can prove they are untouched."""
        targets = (
            REAL_APP_DB_PATH,
            Path(f"{REAL_APP_DB_PATH}-wal"),
            Path(f"{REAL_APP_DB_PATH}-shm"),
        )
        self._real_snapshots = {p: _stat_file(p) for p in targets}
        return dict(self._real_snapshots)

    def assert_real_db_untouched(self) -> None:
        """Fail if the user's real AexusNotes SQLite store changed in mtime or size."""
        if not self._real_snapshots:
            self.capture_real_db_baseline()
        for path, before in self._real_snapshots.items():
            after = _stat_file(path)
            if before != after:
                raise SQLiteVerificationError(
                    f"Real user SQLite file was modified during isolated run: {path} "
                    f"(before={before}, after={after})"
                )

    @property
    def wal_path(self) -> Path:
        return Path(f"{self.db_path}-wal")

    @property
    def shm_path(self) -> Path:
        return Path(f"{self.db_path}-shm")


class SQLiteVerifier:
    """Read-only SQLite Schema v6, WAL, FTS5, cross-link, and privacy inspection helpers."""

    def __init__(self, real_db_path: Path = REAL_APP_DB_PATH) -> None:
        self.real_db_path = Path(real_db_path)

    def create_workspace(self, temp_dir: Path, db_filename: str = "db.sqlite") -> IsolatedSQLiteWorkspace:
        return IsolatedSQLiteWorkspace(temp_dir=temp_dir, db_filename=db_filename)

    @staticmethod
    def snapshot_real_db(real_db_path: Path = REAL_APP_DB_PATH) -> dict[Path, FileStatSnapshot]:
        return {
            p: _stat_file(p)
            for p in (
                real_db_path,
                Path(f"{real_db_path}-wal"),
                Path(f"{real_db_path}-shm"),
            )
        }

    @staticmethod
    def assert_real_db_unchanged(
        baseline: dict[Path, FileStatSnapshot],
    ) -> None:
        for path, before in baseline.items():
            after = _stat_file(path)
            if before != after:
                raise SQLiteVerificationError(
                    f"User SQLite artifact {path} changed (before={before}, after={after})"
                )

    @staticmethod
    def _connect_readonly(db_path: Path) -> sqlite3.Connection:
        resolved = Path(db_path).resolve()
        if not resolved.is_file():
            raise SQLiteVerificationError(f"SQLite file does not exist: {resolved}")
        uri = f"{resolved.as_uri()}?mode=ro"
        return sqlite3.connect(uri, uri=True, timeout=5.0)

    def query(self, db_path: Path, sql: str, params: tuple[Any, ...] = ()) -> list[tuple[Any, ...]]:
        conn = self._connect_readonly(db_path)
        try:
            cur = conn.execute(sql, params)
            return cur.fetchall()
        finally:
            conn.close()

    def query_dicts(self, db_path: Path, sql: str, params: tuple[Any, ...] = ()) -> list[dict[str, Any]]:
        conn = self._connect_readonly(db_path)
        try:
            conn.row_factory = sqlite3.Row
            cur = conn.execute(sql, params)
            return [dict(row) for row in cur.fetchall()]
        finally:
            conn.close()

    def pragma_user_version(self, db_path: Path) -> int:
        rows = self.query(db_path, "PRAGMA user_version;")
        return int(rows[0][0]) if rows else 0

    def pragma_journal_mode(self, db_path: Path) -> str:
        rows = self.query(db_path, "PRAGMA journal_mode;")
        return str(rows[0][0]).lower() if rows else ""

    def pragma_data_version(self, db_path: Path) -> int:
        rows = self.query(db_path, "PRAGMA data_version;")
        return int(rows[0][0]) if rows else 0

    def integrity_check(self, db_path: Path) -> list[str]:
        rows = self.query(db_path, "PRAGMA integrity_check;")
        return [str(r[0]) for r in rows]

    def list_tables(self, db_path: Path) -> set[str]:
        rows = self.query(
            db_path,
            "SELECT name FROM sqlite_master WHERE type IN ('table', 'view');",
        )
        return {str(r[0]) for r in rows}

    def table_columns(self, db_path: Path, table: str) -> list[str]:
        if not table.replace("_", "").isalnum():
            raise ValueError(f"Invalid SQL identifier: {table!r}")
        rows = self.query(db_path, f"PRAGMA table_info({table});")
        return [str(r[1]) for r in rows]

    def row_count(
        self,
        db_path: Path,
        table: str,
        where: str = "",
        params: tuple[Any, ...] = (),
    ) -> int:
        if not table.replace("_", "").isalnum():
            raise ValueError(f"Invalid SQL identifier: {table!r}")
        sql = f"SELECT COUNT(*) FROM {table}"
        if where:
            sql += f" WHERE {where}"
        rows = self.query(db_path, sql, params)
        return int(rows[0][0]) if rows else 0

    def verify_schema_v6(self, db_path: Path) -> dict[str, Any]:
        """Verify current Schema v7, inherited v6 tables, WAL mode and integrity."""
        if Path(db_path).resolve() == self.real_db_path.resolve():
            raise SQLiteVerificationError(f"Refusing to run test verification against real DB: {db_path}")

        version = self.pragma_user_version(db_path)
        if version != 7:
            raise SQLiteVerificationError(f"Expected SQLite PRAGMA user_version=7, got {version}")
        # Schema v7 preserves v6 tables and adds unified page placement metadata.
        required_v7_columns = {
            "notes": {"parent_note_id", "parent_page_id", "page_trash_root_id"},
            "block_pages": {"parent_note_id", "page_trash_root_id"},
        }
        for table, required in required_v7_columns.items():
            missing_columns = required - set(self.table_columns(db_path, table))
            if missing_columns:
                raise SQLiteVerificationError(f"Schema v7 {table} missing {sorted(missing_columns)}")

        journal = self.pragma_journal_mode(db_path)
        if journal != "wal":
            raise SQLiteVerificationError(f"Expected WAL journal_mode='wal', got {journal!r}")

        integrity = self.integrity_check(db_path)
        if integrity != ["ok"]:
            raise SQLiteVerificationError(f"SQLite integrity_check failed: {integrity!r}")

        tables = self.list_tables(db_path)
        missing = [t for t in SCHEMA_V6_REQUIRED_TABLES if t not in tables]
        if missing:
            raise SQLiteVerificationError(f"Missing Schema v6 tables: {missing}")

        cross_cols = self.table_columns(db_path, "entity_cross_links")
        for req_col in ("id", "source_kind", "source_id", "target_kind", "target_id", "relation_type"):
            if req_col not in cross_cols:
                raise SQLiteVerificationError(
                    f"entity_cross_links missing expected column {req_col!r}; got {cross_cols}"
                )

        return {
            "user_version": version,
            "journal_mode": journal,
            "integrity": integrity[0],
            "table_count": len(tables),
            "tables": sorted(tables),
            "entity_cross_links_columns": cross_cols,
        }

    def inspect_fts5(self, db_path: Path, query_term: str) -> list[dict[str, Any]]:
        """Query `notes_fts` directly using MATCH and return matching rows."""
        tables = self.list_tables(db_path)
        if "notes_fts" not in tables:
            raise SQLiteVerificationError("notes_fts virtual table missing")
        safe = query_term.replace('"', '""')
        return self.query_dicts(
            db_path,
            'SELECT note_id, title, plain_text, tags FROM notes_fts WHERE notes_fts MATCH ?;',
            (f'"{safe}"',),
        )

    def inspect_cross_links(self, db_path: Path, entity_uri: str | None = None) -> list[dict[str, Any]]:
        if entity_uri is None:
            return self.query_dicts(db_path, "SELECT * FROM entity_cross_links;")
        raw = entity_uri.removeprefix("aexus://")
        parts = [p for p in raw.split("/") if p]
        if len(parts) >= 2:
            kind, eid = parts[0], parts[1]
            return self.query_dicts(
                db_path,
                "SELECT * FROM entity_cross_links WHERE (LOWER(source_kind) = LOWER(?) AND source_id = ?) "
                "OR (LOWER(target_kind) = LOWER(?) AND target_id = ?);",
                (kind, eid, kind, eid),
            )
        return self.query_dicts(
            db_path,
            "SELECT * FROM entity_cross_links WHERE source_id = ? OR target_id = ?;",
            (entity_uri, entity_uri),
        )

    def assert_no_locked_plaintext(self, db_path: Path, secret_token: str) -> None:
        """Verify secret_token is absent from plaintext `notes` and `notes_fts` rows."""
        like_pat = f"%{secret_token}%"
        note_hits = self.query_dicts(
            db_path,
            "SELECT id, title, is_locked FROM notes "
            "WHERE CAST(document_json AS TEXT) LIKE ? OR plain_text LIKE ? OR title LIKE ? OR snippet LIKE ?;",
            (like_pat, like_pat, like_pat, like_pat),
        )
        # Filter to locked notes or any unexpected plaintext leakage in notes
        for row in note_hits:
            raise SQLiteVerificationError(
                f"Plaintext secret {secret_token!r} found in `notes` table row: {row!r}"
            )

        tables = self.list_tables(db_path)
        if "notes_fts" in tables:
            fts_hits = self.query_dicts(
                db_path,
                "SELECT note_id, title FROM notes_fts WHERE plain_text LIKE ? OR title LIKE ?;",
                (like_pat, like_pat),
            )
            if fts_hits:
                raise SQLiteVerificationError(
                    f"Plaintext secret {secret_token!r} leaked into `notes_fts`: {fts_hits!r}"
                )
