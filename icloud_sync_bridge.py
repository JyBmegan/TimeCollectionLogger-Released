#!/usr/bin/env python3
"""Move user-authorised iCloud Drive mobile logs into the existing Mac bridge.

The iOS app writes one UUID-named record per completed activity under
iCloud Drive/TimeLogger/MobileSync/outbox. This process never contacts Notion;
aw_sync.py remains the sole Notion writer and acknowledgement owner.
"""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from mobile_sync_server import MobileSyncService, SyncInputError, atomic_write_json, read_json


PROTOCOL_VERSION = 1


class ICloudSyncBridge:
    def __init__(self, project_directory: Path | None = None, runtime_directory: Path | None = None,
                 shared_directory: Path | None = None):
        self.project_directory = project_directory or Path(__file__).resolve().parent
        self.runtime_directory = runtime_directory or Path.home() / ".timecollectionlogger"
        self.shared_directory = shared_directory or (
            Path.home() / "Library/Mobile Documents/com~apple~CloudDocs/TimeLogger/MobileSync"
        )
        self.inbox_path = self.runtime_directory / "mobile_inbox.json"
        self.acknowledgement_path = self.runtime_directory / "mobile_sync_ack.json"
        self.validator = MobileSyncService(self.project_directory, self.runtime_directory)

    @property
    def outbox_directory(self) -> Path:
        return self.shared_directory / "outbox"

    @property
    def requests_directory(self) -> Path:
        return self.shared_directory / "requests"

    @property
    def snapshots_directory(self) -> Path:
        return self.shared_directory / "snapshots"

    def sync_once(self) -> None:
        for directory in (self.outbox_directory, self.requests_directory, self.snapshots_directory):
            directory.mkdir(parents=True, exist_ok=True)
        self._import_outbox()
        self._publish_acknowledgements()
        self._publish_current_snapshot()
        self._fulfill_snapshot_requests()

    def _import_outbox(self) -> None:
        accepted: list[dict[str, Any]] = []
        for path in sorted(self.outbox_directory.glob("*.json")):
            raw = read_json(path, None)
            entry = raw.get("entry") if isinstance(raw, dict) else None
            try:
                accepted.append(self.validator._validated_entry(entry))
            except SyncInputError:
                # A partially uploaded or malformed file remains in place. The
                # mobile app keeps its local log and can safely overwrite its
                # own UUID file on a later foreground sync.
                continue
        if not accepted:
            return

        existing_raw = read_json(self.inbox_path, {"version": PROTOCOL_VERSION, "entries": []})
        existing = existing_raw.get("entries", []) if isinstance(existing_raw, dict) else []
        if not isinstance(existing, list):
            existing = []
        existing_ids = {str(item.get("id", "")) for item in existing if isinstance(item, dict)}
        additions = [entry for entry in accepted if entry["id"] not in existing_ids]
        if additions:
            atomic_write_json(self.inbox_path, {
                "version": PROTOCOL_VERSION,
                "updated": datetime.now(timezone.utc).isoformat(),
                "entries": existing + additions,
            })

    def _publish_acknowledgements(self) -> None:
        raw = read_json(self.acknowledgement_path, {"version": PROTOCOL_VERSION, "acknowledgements": []})
        if not isinstance(raw, dict):
            raw = {"version": PROTOCOL_VERSION, "acknowledgements": []}
        atomic_write_json(self.shared_directory / "acknowledgements.json", raw)

    def _publish_current_snapshot(self) -> None:
        raw = read_json(self.runtime_directory / "widget_data.json", None)
        if not isinstance(raw, dict) or not isinstance(raw.get("weekStart"), str):
            return
        atomic_write_json(self.snapshots_directory / f"{raw['weekStart']}.json", raw)

    def _fulfill_snapshot_requests(self) -> None:
        for path in sorted(self.requests_directory.glob("*.json")):
            raw = read_json(path, None)
            week_start = raw.get("weekStart") if isinstance(raw, dict) else None
            if not self._is_monday(week_start):
                continue
            destination = self.snapshots_directory / f"{week_start}.json"
            current = read_json(destination, None)
            if not isinstance(current, dict) or current.get("weekStart") != week_start:
                self._export_snapshot(week_start, destination)
            exported = read_json(destination, None)
            if not isinstance(exported, dict) or exported.get("weekStart") != week_start:
                continue
            try:
                path.unlink()
            except OSError:
                pass

    def _export_snapshot(self, week_start: str, destination: Path) -> None:
        python = self.project_directory / ".venv" / "bin" / "python3"
        executable = python if python.is_file() else Path(sys.executable)
        with tempfile.TemporaryDirectory(prefix="timecollection-icloud-snapshot-") as directory:
            temporary = Path(directory) / f"{week_start}.json"
            try:
                result = subprocess.run(
                    [str(executable), str(self.project_directory / "widget_export.py"),
                     "--monday", week_start, "--output", str(temporary)],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=40,
                    check=False,
                )
            except (OSError, subprocess.SubprocessError):
                return
            if result.returncode == 0 and temporary.is_file():
                snapshot = read_json(temporary, None)
                if isinstance(snapshot, dict):
                    atomic_write_json(destination, snapshot)

    @staticmethod
    def _is_monday(value: Any) -> bool:
        if not isinstance(value, str):
            return False
        try:
            return datetime.fromisoformat(value).weekday() == 0
        except ValueError:
            return False


def main() -> None:
    parser = argparse.ArgumentParser(description="Time Collection iCloud Drive bridge")
    parser.add_argument("--once", action="store_true")
    parser.add_argument("--interval", type=int, default=30)
    parser.add_argument("--project-dir", type=Path, default=Path(__file__).resolve().parent)
    parser.add_argument("--runtime-dir", type=Path, default=Path.home() / ".timecollectionlogger")
    parser.add_argument("--shared-dir", type=Path,
                        default=Path.home() / "Library/Mobile Documents/com~apple~CloudDocs/TimeLogger/MobileSync")
    arguments = parser.parse_args()

    bridge = ICloudSyncBridge(arguments.project_dir, arguments.runtime_dir, arguments.shared_dir)
    if arguments.once:
        bridge.sync_once()
        return

    print(f"Time Collection iCloud bridge watching {bridge.shared_directory}", flush=True)
    while True:
        try:
            bridge.sync_once()
        except Exception as error:
            print(f"iCloud bridge retrying after error: {error}", file=sys.stderr, flush=True)
        finally:
            import time
            time.sleep(max(10, arguments.interval))


if __name__ == "__main__":
    main()
