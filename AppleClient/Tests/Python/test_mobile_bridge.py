import importlib
import json
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest.mock import patch


class MobileBridgeContractTests(unittest.TestCase):
    def setUp(self):
        with patch("config.get_notion_api_key", return_value="test-key"), \
             patch("config.get_notion_database_id", return_value="test-db"), \
             patch("config.get_notion_inbox_database_id", return_value=None):
            self.sync = importlib.reload(importlib.import_module("aw_sync"))
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        self.sync.MOBILE_INBOX_PATH = str(root / "mobile_inbox.json")
        self.sync.MOBILE_ACK_PATH = str(root / "mobile_sync_ack.json")

    def tearDown(self):
        self.temp.cleanup()

    def test_mobile_entry_is_acknowledged_once(self):
        start = datetime(2026, 8, 19, 8, tzinfo=timezone.utc)
        entry = {
            "id": "4B6286BA-8764-4C89-890E-1F690DDAFD09",
            "name": "Phone: Reading",
            "category": "Study",
            "project": "Phone",
            "start": start.isoformat(),
            "end": (start + timedelta(minutes=15)).isoformat(),
            "durationMin": 15,
        }
        Path(self.sync.MOBILE_INBOX_PATH).write_text(json.dumps({"version": 1, "entries": [entry]}))
        calls = []
        self.sync._push_to_notion_result = lambda *args: calls.append(args) or {"page_id": "page-1"}

        self.sync._process_mobile_inbox()
        self.sync._process_mobile_inbox()

        self.assertEqual(len(calls), 1)
        acknowledgement = json.loads(Path(self.sync.MOBILE_ACK_PATH).read_text())["acknowledgements"][0]
        self.assertEqual(acknowledgement["id"], entry["id"])
        self.assertEqual(acknowledgement["notionPageId"], "page-1")

    def test_invalid_mobile_entry_never_reaches_notion(self):
        Path(self.sync.MOBILE_INBOX_PATH).write_text(json.dumps({"entries": [{"id": "bad"}]}))
        self.sync._push_to_notion_result = lambda *args: self.fail("invalid input must not call Notion")
        self.sync._process_mobile_inbox()
        self.assertFalse(Path(self.sync.MOBILE_ACK_PATH).exists())


if __name__ == "__main__":
    unittest.main()
