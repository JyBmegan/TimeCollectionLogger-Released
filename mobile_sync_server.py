#!/usr/bin/env python3
"""Private receiver for Time Collection iPhone and iPad records.

The service is deliberately bound to 127.0.0.1. Tailscale Serve is the only
supported way to expose it to the owner's devices. It writes only the narrow
mobile_inbox.json contract already consumed by aw_sync.py; the Notion key never
leaves this Mac.
"""

from __future__ import annotations

import argparse
import hmac
import json
import os
import secrets
import subprocess
import sys
import tempfile
import threading
import uuid
from datetime import date, datetime, timezone
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any


PROTOCOL_VERSION = 1
MAX_BODY_BYTES = 512 * 1024
MAX_ENTRIES_PER_REQUEST = 1_000
SNAPSHOT_CACHE_SECONDS = 180


class SyncInputError(ValueError):
    """An input error that is safe to show to the client."""


def atomic_write_json(path: Path, value: Any, mode: int = 0o600) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile("w", encoding="utf-8", delete=False,
                                     dir=path.parent, prefix=f"{path.name}.", suffix=".tmp") as handle:
        json.dump(value, handle, ensure_ascii=False, indent=2)
        handle.flush()
        os.fsync(handle.fileno())
        temporary_path = Path(handle.name)
    os.chmod(temporary_path, mode)
    os.replace(temporary_path, path)


def read_json(path: Path, fallback: Any) -> Any:
    try:
        with path.open(encoding="utf-8") as handle:
            return json.load(handle)
    except (OSError, json.JSONDecodeError):
        return fallback


def parse_iso8601(value: Any) -> datetime:
    if not isinstance(value, str):
        raise SyncInputError("start and end must be ISO-8601 strings")
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError as error:
        raise SyncInputError("start and end must be valid ISO-8601 timestamps") from error
    if parsed.tzinfo is None:
        raise SyncInputError("start and end must include a time zone")
    return parsed


class MobileSyncService:
    def __init__(self, project_directory: Path | None = None, runtime_directory: Path | None = None):
        self.project_directory = project_directory or Path(__file__).resolve().parent
        self.runtime_directory = runtime_directory or Path.home() / ".timecollectionlogger"
        self.inbox_path = self.runtime_directory / "mobile_inbox.json"
        self.acknowledgement_path = self.runtime_directory / "mobile_sync_ack.json"
        self.token_path = self.runtime_directory / "mobile_sync_token"
        self.snapshot_cache_directory = self.runtime_directory / "mobile_snapshots"
        self._lock = threading.Lock()

    def pairing_token(self) -> str:
        """Return a stable, private pairing token, generating it on first use."""
        try:
            token = self.token_path.read_text(encoding="utf-8").strip()
            if token:
                return token
        except OSError:
            pass

        self.runtime_directory.mkdir(parents=True, exist_ok=True)
        token = secrets.token_urlsafe(32)
        flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL
        try:
            descriptor = os.open(self.token_path, flags, 0o600)
            with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
                handle.write(f"{token}\n")
            return token
        except FileExistsError:
            return self.token_path.read_text(encoding="utf-8").strip()

    def is_authorized(self, authorization: str | None) -> bool:
        expected = f"Bearer {self.pairing_token()}"
        return authorization is not None and hmac.compare_digest(authorization, expected)

    def health(self) -> dict[str, Any]:
        return {
            "version": PROTOCOL_VERSION,
            "status": "ok",
            "serverTime": datetime.now(timezone.utc).isoformat(),
        }

    def sync(self, payload: Any) -> dict[str, Any]:
        if not isinstance(payload, dict):
            raise SyncInputError("request body must be a JSON object")
        if payload.get("version") != PROTOCOL_VERSION:
            raise SyncInputError("unsupported protocol version")
        device_id = payload.get("deviceID")
        if not isinstance(device_id, str) or not device_id.strip():
            raise SyncInputError("deviceID is required")

        requested_week = self._requested_week(payload.get("requestedWeek"))
        raw_entries = payload.get("entries", [])
        if not isinstance(raw_entries, list) or len(raw_entries) > MAX_ENTRIES_PER_REQUEST:
            raise SyncInputError("entries must be a bounded array")

        accepted: list[dict[str, Any]] = []
        rejected: list[dict[str, str]] = []
        for item in raw_entries:
            entry_id = str(item.get("id", "")) if isinstance(item, dict) else ""
            try:
                accepted.append(self._validated_entry(item))
            except SyncInputError as error:
                rejected.append({"id": entry_id, "reason": str(error)})

        with self._lock:
            self._append_new_entries(accepted)
            acknowledgement_by_id = self._acknowledgements()

        acknowledged = [
            acknowledgement_by_id[entry["id"]]
            for entry in accepted
            if entry["id"] in acknowledgement_by_id
        ]
        snapshot = self.snapshot_for_week(requested_week)
        return {
            "version": PROTOCOL_VERSION,
            "acknowledgements": acknowledged,
            "rejected": rejected,
            "snapshot": snapshot,
            "serverTime": datetime.now(timezone.utc).isoformat(),
        }

    def _requested_week(self, value: Any) -> str:
        if not isinstance(value, str):
            raise SyncInputError("requestedWeek is required")
        try:
            parsed = date.fromisoformat(value)
        except ValueError as error:
            raise SyncInputError("requestedWeek must be YYYY-MM-DD") from error
        if parsed.weekday() != 0:
            raise SyncInputError("requestedWeek must be a Monday")
        return value

    def _validated_entry(self, item: Any) -> dict[str, Any]:
        if not isinstance(item, dict):
            raise SyncInputError("entry must be an object")
        entry_id = str(item.get("id", "")).strip()
        try:
            uuid.UUID(entry_id)
        except ValueError as error:
            raise SyncInputError("entry id must be a UUID") from error

        fields = {key: str(item.get(key, "")).strip() for key in ("name", "category", "project")}
        if not all(fields.values()):
            raise SyncInputError("name, category, and project are required")
        if any(len(value) > 200 for value in fields.values()):
            raise SyncInputError("text fields must be 200 characters or fewer")

        start = parse_iso8601(item.get("start"))
        end = parse_iso8601(item.get("end"))
        if end <= start:
            raise SyncInputError("end must be after start")
        try:
            duration = int(item.get("durationMin", 0))
        except (TypeError, ValueError) as error:
            raise SyncInputError("durationMin must be an integer") from error
        # Keep the same minimum as aw_sync.py's narrow bridge contract.
        if duration < 3:
            raise SyncInputError("durationMin must be at least 3")

        entry: dict[str, Any] = {
            "id": entry_id,
            "name": fields["name"],
            "category": fields["category"],
            "project": fields["project"],
            "start": str(item["start"]),
            "end": str(item["end"]),
            "durationMin": duration,
        }
        source = item.get("source")
        if isinstance(source, str) and source:
            entry["source"] = source[:40]
        return entry

    def _append_new_entries(self, incoming: list[dict[str, Any]]) -> None:
        raw = read_json(self.inbox_path, {"version": PROTOCOL_VERSION, "entries": []})
        existing = raw.get("entries", []) if isinstance(raw, dict) else []
        if not isinstance(existing, list):
            existing = []
        existing_ids = {
            str(entry.get("id", "")) for entry in existing if isinstance(entry, dict)
        }
        additions = [entry for entry in incoming if entry["id"] not in existing_ids]
        if additions or not self.inbox_path.exists():
            atomic_write_json(self.inbox_path, {
                "version": PROTOCOL_VERSION,
                "updated": datetime.now(timezone.utc).isoformat(),
                "entries": existing + additions,
            })

    def _acknowledgements(self) -> dict[str, dict[str, Any]]:
        raw = read_json(self.acknowledgement_path, {"acknowledgements": []})
        entries = raw.get("acknowledgements", []) if isinstance(raw, dict) else []
        if not isinstance(entries, list):
            return {}
        return {
            str(item["id"]): item for item in entries
            if isinstance(item, dict) and item.get("id") and item.get("notionPageId")
        }

    def snapshot_for_week(self, week_start: str) -> dict[str, Any] | None:
        current = read_json(self.runtime_directory / "widget_data.json", None)
        if isinstance(current, dict) and current.get("weekStart") == week_start:
            return current

        cache_path = self.snapshot_cache_directory / f"{week_start}.json"
        cached = read_json(cache_path, None)
        if self._is_fresh(cache_path) and isinstance(cached, dict):
            return cached

        self._export_snapshot(week_start, cache_path)
        exported = read_json(cache_path, None)
        return exported if isinstance(exported, dict) else cached if isinstance(cached, dict) else None

    @staticmethod
    def _is_fresh(path: Path) -> bool:
        try:
            age = datetime.now(timezone.utc).timestamp() - path.stat().st_mtime
            return age < SNAPSHOT_CACHE_SECONDS
        except OSError:
            return False

    def _export_snapshot(self, week_start: str, output_path: Path) -> None:
        python = self.project_directory / ".venv" / "bin" / "python3"
        executable = python if python.is_file() else Path(sys.executable)
        try:
            subprocess.run(
                [str(executable), str(self.project_directory / "widget_export.py"),
                 "--monday", week_start, "--output", str(output_path)],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=40,
                check=False,
            )
        except (OSError, subprocess.SubprocessError):
            # The phone still keeps every pending record. A later refresh retries.
            return


class MobileSyncRequestHandler(BaseHTTPRequestHandler):
    service: MobileSyncService
    server_version = "TimeCollectionMobileSync/1"

    def do_GET(self) -> None:  # noqa: N802 - required by BaseHTTPRequestHandler
        if self.path.rstrip("/") == "/health":
            self._send_json(HTTPStatus.OK, self.service.health())
        else:
            self._send_json(HTTPStatus.NOT_FOUND, {"error": "not found"})

    def do_POST(self) -> None:  # noqa: N802 - required by BaseHTTPRequestHandler
        if self.path.rstrip("/") != "/v1/sync":
            self._send_json(HTTPStatus.NOT_FOUND, {"error": "not found"})
            return
        if not self.service.is_authorized(self.headers.get("Authorization")):
            self._send_json(HTTPStatus.UNAUTHORIZED, {"error": "unauthorized"})
            return
        try:
            content_length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            content_length = 0
        if content_length <= 0 or content_length > MAX_BODY_BYTES:
            self._send_json(HTTPStatus.REQUEST_ENTITY_TOO_LARGE, {"error": "invalid request size"})
            return
        try:
            payload = json.loads(self.rfile.read(content_length))
            response = self.service.sync(payload)
        except json.JSONDecodeError:
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": "invalid JSON"})
        except SyncInputError as error:
            self._send_json(HTTPStatus.BAD_REQUEST, {"error": str(error)})
        except Exception:
            self._send_json(HTTPStatus.INTERNAL_SERVER_ERROR, {"error": "sync failed"})
        else:
            self._send_json(HTTPStatus.OK, response)

    def log_message(self, _format: str, *_args: Any) -> None:
        # Do not log request paths, pairing tokens, or payload contents.
        return

    def _send_json(self, status: HTTPStatus, value: dict[str, Any]) -> None:
        payload = json.dumps(value, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(payload)


def main() -> None:
    parser = argparse.ArgumentParser(description="Time Collection private mobile sync receiver")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", default=8787, type=int)
    parser.add_argument("--project-dir", type=Path, default=Path(__file__).resolve().parent)
    parser.add_argument("--runtime-dir", type=Path, default=Path.home() / ".timecollectionlogger")
    parser.add_argument("--print-token", action="store_true", help="create and print the pairing token")
    arguments = parser.parse_args()

    service = MobileSyncService(arguments.project_dir, arguments.runtime_dir)
    if arguments.print_token:
        print(service.pairing_token())
        return

    MobileSyncRequestHandler.service = service
    server = ThreadingHTTPServer((arguments.host, arguments.port), MobileSyncRequestHandler)
    print(f"Time Collection mobile sync listening on http://{arguments.host}:{arguments.port}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
