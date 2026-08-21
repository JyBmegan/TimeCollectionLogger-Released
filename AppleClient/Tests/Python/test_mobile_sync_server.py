import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

from mobile_sync_server import MobileSyncService


class MobileSyncServerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.runtime = Path(self.temp.name)
        self.service = MobileSyncService(project_directory=Path.cwd(), runtime_directory=self.runtime)
        (self.runtime / "widget_data.json").write_text(
            '{"weekStart":"2026-08-17","updated":"2026-08-20T09:00:00+00:00","entries":[]}',
            encoding="utf-8",
        )

    def tearDown(self):
        self.temp.cleanup()

    def payload(self, entries):
        return {"version": 1, "deviceID": "phone-1", "requestedWeek": "2026-08-17", "entries": entries}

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

    def test_new_entry_is_appended_once_and_acknowledged_on_retry(self):
        entry = self.entry()
        first = self.service.sync(self.payload([entry]))
        second = self.service.sync(self.payload([entry]))

        inbox = __import__("json").loads((self.runtime / "mobile_inbox.json").read_text())
        self.assertEqual(len(inbox["entries"]), 1)
        self.assertEqual(first["snapshot"]["weekStart"], "2026-08-17")
        self.assertEqual(second["acknowledgements"], [])

        (self.runtime / "mobile_sync_ack.json").write_text(
            '{"acknowledgements":[{"id":"4B6286BA-8764-4C89-890E-1F690DDAFD09","notionPageId":"page-1"}]}',
            encoding="utf-8",
        )
        acknowledged = self.service.sync(self.payload([entry]))
        self.assertEqual(acknowledged["acknowledgements"][0]["notionPageId"], "page-1")

    def test_invalid_entries_are_rejected_without_being_added_to_the_inbox(self):
        invalid = self.entry()
        invalid["durationMin"] = 2
        response = self.service.sync(self.payload([invalid]))

        self.assertEqual(response["rejected"][0]["id"], invalid["id"])
        inbox = __import__("json").loads((self.runtime / "mobile_inbox.json").read_text())
        self.assertEqual(inbox["entries"], [])

    def test_pairing_token_is_stable_and_compared_without_plaintext_prefixes(self):
        token = self.service.pairing_token()
        self.assertTrue(self.service.is_authorized(f"Bearer {token}"))
        self.assertFalse(self.service.is_authorized("Bearer incorrect"))
        self.assertEqual(token, MobileSyncService(runtime_directory=self.runtime).pairing_token())


if __name__ == "__main__":
    unittest.main()
