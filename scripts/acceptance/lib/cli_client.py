from __future__ import annotations

import json
import os
import shutil
import subprocess
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any


class CLIAssertionError(AssertionError):
    """Raised when an `aexus` CLI invocation violates contract assertions."""


@dataclass
class CLIResult:
    returncode: int
    stdout: str
    stderr: str
    json_data: Any | None = None
    args: list[str] = field(default_factory=list)
    duration_s: float = 0.0
    envelope_valid: bool = False
    envelope_error: str | None = None

    @property
    def ok(self) -> bool:
        return (
            self.returncode == 0
            and isinstance(self.json_data, dict)
            and self.json_data.get("ok") is True
        )

    @property
    def data(self) -> Any:
        if isinstance(self.json_data, dict):
            return self.json_data.get("data")
        return None

    @property
    def error(self) -> dict[str, Any] | None:
        if isinstance(self.json_data, dict):
            err = self.json_data.get("error")
            if isinstance(err, dict):
                return err
        return None


class AexusCLI:
    """Subprocess wrapper around the compiled headless `aexus` CLI binary."""

    DEFAULT_APP_CLI = Path("/Applications") / "Aexus-Note.app" / "Contents" / "MacOS" / "aexus"
    DEFAULT_LOCAL_CLI = Path.home() / ".local" / "bin" / "aexus"

    def __init__(
        self,
        db_path: Path,
        attachments_dir: Path,
        binary: str | None = None,
    ) -> None:
        self.db_path = Path(db_path)
        self.attachments_dir = Path(attachments_dir)
        self._explicit_binary = binary
        self._resolved_binary: Path | None = self.resolve_binary(binary)

    @classmethod
    def resolve_binary(cls, explicit: str | None = None) -> Path | None:
        if explicit is not None:
            if not explicit.strip():
                return None
            cand = Path(explicit).expanduser()
            try:
                return cand if (cand.is_file() and os.access(cand, os.X_OK)) else None
            except OSError:
                return None

        candidates: list[Path] = []
        env_bin = os.environ.get("AEXUS_CLI_BIN")
        if env_bin:
            candidates.append(Path(env_bin).expanduser())
        which_bin = shutil.which("aexus")
        if which_bin:
            candidates.append(Path(which_bin))
        candidates.append(cls.DEFAULT_LOCAL_CLI)
        candidates.append(cls.DEFAULT_APP_CLI)

        for candidate in candidates:
            try:
                if candidate.is_file() and os.access(candidate, os.X_OK):
                    return candidate
            except OSError:
                continue
        return None

    @property
    def binary_path(self) -> Path | None:
        if self._resolved_binary is None:
            self._resolved_binary = self.resolve_binary(self._explicit_binary)
        return self._resolved_binary

    def is_available(self) -> bool:
        return self.binary_path is not None

    @staticmethod
    def _is_meta_invocation(args: list[str]) -> bool:
        return any(tok in ("--help", "-h", "--version", "help") for tok in args)

    @staticmethod
    def _extract_command_tokens(args: list[str]) -> list[str]:
        tokens: list[str] = []
        value_flags = {"--db", "--attachments", "--format", "-f"}
        i = 0
        while i < len(args):
            arg = args[i]
            if arg == "--":
                tokens.extend(args[i + 1 :])
                break
            if arg in value_flags:
                i += 2
                continue
            if arg.startswith(("--db=", "--attachments=", "--format=")):
                i += 1
                continue
            if arg.startswith("-") and arg != "-":
                i += 1
                continue
            tokens.append(arg)
            i += 1
        return tokens

    @classmethod
    def _assert_headless_safe(cls, args: list[str]) -> None:
        """Hard ban on invoking `aexus gui open|focus|relaunch|launch` even after global flags."""
        if not args:
            return
        cmd_tokens = cls._extract_command_tokens(args)
        if not cmd_tokens:
            return
        if cmd_tokens[0].lower() == "gui":
            sub = cmd_tokens[1].lower() if len(cmd_tokens) > 1 else ""
            is_root_gui_help = len(cmd_tokens) == 1 and ("--help" in args or "-h" in args)
            if not is_root_gui_help and sub in ("open", "focus", "relaunch", "launch"):
                raise CLIAssertionError(
                    f"Blocked live-GUI CLI invocation `aexus gui {sub}` under headless acceptance ban"
                )

    @staticmethod
    def _validate_envelope(stdout: str) -> tuple[Any | None, bool, str | None]:
        stripped = stdout.strip()
        if not stripped:
            return None, False, "stdout is empty; expected JSON envelope"
        try:
            parsed = json.loads(stripped)
        except json.JSONDecodeError as exc:
            return None, False, f"stdout is not pure JSON ({exc}): {stripped[:240]}"
        if not isinstance(parsed, dict):
            return parsed, False, f"JSON root is {type(parsed).__name__}, expected object"
        if "ok" not in parsed:
            return parsed, False, "JSON envelope missing required key 'ok'"
        if not isinstance(parsed["ok"], bool):
            return parsed, False, f"JSON envelope 'ok' is not bool: {parsed['ok']!r}"
        if parsed["ok"] is True:
            if "data" not in parsed:
                return parsed, False, "JSON envelope ok=true missing 'data' key"
            if parsed.get("error") is not None:
                return parsed, False, "JSON envelope has ok=true with non-null error"
        if parsed["ok"] is False:
            if parsed.get("data") is not None:
                return parsed, False, "JSON envelope has ok=false with non-null data"
            err = parsed.get("error")
            if not isinstance(err, dict) or "code" not in err or "message" not in err:
                return parsed, False, f"JSON envelope ok=false requires error{{code,message}}, got {err!r}"
        return parsed, True, None

    def run(
        self,
        args: list[str],
        stdin_text: str | None = None,
        parse_json: bool = True,
        timeout: float = 30.0,
        include_db_flags: bool = True,
        include_json_flag: bool = True,
        env_overrides: dict[str, str | None] | None = None,
    ) -> CLIResult:
        self._assert_headless_safe(args)

        binary = self.binary_path
        if binary is None:
            if self._explicit_binary is not None:
                raise FileNotFoundError(
                    f"Explicit --cli-bin binary not found or not executable: {self._explicit_binary!r}"
                )
            raise FileNotFoundError(
                "aexus CLI binary not found (checked --cli-bin, AEXUS_CLI_BIN, PATH, "
                f"{self.DEFAULT_LOCAL_CLI}, bundled app CLI)"
            )

        cmd_args = list(args)
        is_meta = self._is_meta_invocation(cmd_args)

        prefix_flags: list[str] = []
        if include_db_flags and not is_meta:
            if "--db" not in cmd_args:
                prefix_flags.extend(["--db", str(self.db_path)])
            if "--attachments" not in cmd_args:
                prefix_flags.extend(["--attachments", str(self.attachments_dir)])

        suffix_flags: list[str] = []
        if (
            parse_json
            and include_json_flag
            and not is_meta
            and "--json" not in cmd_args
            and "--quiet" not in cmd_args
            and "-q" not in cmd_args
            and "--format" not in cmd_args
        ):
            suffix_flags.append("--json")

        full_cmd = [str(binary), *prefix_flags, *cmd_args, *suffix_flags]

        env = os.environ.copy()
        env["AEXUS_DB_PATH"] = str(self.db_path)
        env["AEXUS_ATTACHMENTS_DIR"] = str(self.attachments_dir)
        if env_overrides:
            for k, v in env_overrides.items():
                if v is None:
                    env.pop(k, None)
                else:
                    env[k] = v

        start = time.monotonic()
        proc = subprocess.run(
            full_cmd,
            input=stdin_text,
            text=True,
            capture_output=True,
            timeout=timeout,
            env=env,
        )
        duration = time.monotonic() - start

        json_data: Any | None = None
        envelope_valid = False
        envelope_error: str | None = None
        if parse_json and not is_meta and "--quiet" not in cmd_args and "-q" not in cmd_args:
            json_data, envelope_valid, envelope_error = self._validate_envelope(proc.stdout)

        return CLIResult(
            returncode=proc.returncode,
            stdout=proc.stdout,
            stderr=proc.stderr,
            json_data=json_data,
            args=full_cmd,
            duration_s=duration,
            envelope_valid=envelope_valid,
            envelope_error=envelope_error,
        )

    def assert_json_purity(self, result: CLIResult, context: str = "") -> None:
        if not result.envelope_valid:
            prefix = f"[{context}] " if context else ""
            raise CLIAssertionError(
                f"{prefix}Invalid JSON envelope: {result.envelope_error}; "
                f"rc={result.returncode}; stderr={result.stderr[:300]}"
            )

    def assert_ok(self, result: CLIResult, context: str = "") -> Any:
        prefix = f"[{context}] " if context else ""
        if result.returncode != 0:
            raise CLIAssertionError(
                f"{prefix}Expected exit 0, got {result.returncode}; "
                f"stdout={result.stdout[:300]}; stderr={result.stderr[:300]}"
            )
        self.assert_json_purity(result, context=context)
        if not result.ok:
            raise CLIAssertionError(
                f"{prefix}Expected ok=true, got {result.json_data!r}"
            )
        return result.data

    def assert_error(
        self,
        result: CLIResult,
        expected_code: int | tuple[int, ...],
        expected_error_code: str | None = None,
        context: str = "",
    ) -> dict[str, Any]:
        prefix = f"[{context}] " if context else ""
        allowed = (expected_code,) if isinstance(expected_code, int) else expected_code
        if result.returncode not in allowed:
            raise CLIAssertionError(
                f"{prefix}Expected exit in {allowed}, got {result.returncode}; "
                f"stdout={result.stdout[:300]}; stderr={result.stderr[:300]}"
            )
        self.assert_json_purity(result, context=context)
        assert isinstance(result.json_data, dict)
        if result.json_data.get("ok") is not False:
            raise CLIAssertionError(
                f"{prefix}Expected ok=false, got {result.json_data!r}"
            )
        err = result.error
        if not isinstance(err, dict):
            raise CLIAssertionError(f"{prefix}Expected non-null error object, got {err!r}")
        if expected_error_code is not None and err.get("code") != expected_error_code:
            raise CLIAssertionError(
                f"{prefix}Expected error.code={expected_error_code!r}, got {err.get('code')!r}"
            )
        return err
