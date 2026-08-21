import json
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

from icloud_sync_bridge import ICloudSyncBridge


class ICloudSyncBridgeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        self.runtime = root / "runtime"
        self.shared = root / "TimeLogger" / "MobileSync"
        self.bridge = ICloudSyncBridge(project_directory=Path.cwd(), runtime_directory=self.runtime,
                                       shared_directory=self.shared)

    def tearDown(self):
        self.temp.cleanup()

    def entry(self):
        start = datetime(2026, 8, 20, 9, tzinfo=timezone.utc)
        return {
            "id": "4B6286BA-8764-4C89-890E-1F690DDAFD09",
            "name": "Bilibili",
            "category": "Entertainment",
            "project": "Bilibili",
            "start": start.isoformat(),
            "end": (start + timedelta(minutes=15)).isoformat(),
            "durationMin": 15,
            "source": "shortcut",
        }

    def test_outbox_entry_reaches_existing_mobile_inbox_only_once(self):
        (self.shared / "outbox").mkdir(parents=True)
        entry = self.entry()
        (self.shared / "outbox" / f"{entry['id']}.json").write_text(
            json.dumps({"version": 1, "entry": entry}), encoding="utf-8"
        )

        self.bridge.sync_once()
        self.bridge.sync_once()

        inbox = json.loads((self.runtime / "mobile_inbox.json").read_text())
        self.assertEqual(inbox["entries"], [entry])

    def test_acknowledgements_and_current_snapshot_are_published_to_icloud(self):
        self.runtime.mkdir(parents=True)
        (self.runtime / "mobile_sync_ack.json").write_text(
            '{"version":1,"acknowledgements":[{"id":"a","notionPageId":"page-a"}]}', encoding="utf-8"
        )
        (self.runtime / "widget_data.json").write_text(
            '{"weekStart":"2026-08-17","updated":"2026-08-20T09:00:00+00:00","entries":[]}', encoding="utf-8"
        )

        self.bridge.sync_once()

        acknowledgements = json.loads((self.shared / "acknowledgements.json").read_text())
        snapshot = json.loads((self.shared / "snapshots" / "2026-08-17.json").read_text())
        self.assertEqual(acknowledgements["acknowledgements"][0]["notionPageId"], "page-a")
        self.assertEqual(snapshot["weekStart"], "2026-08-17")


if __name__ == "__main__":
    unittest.main()
