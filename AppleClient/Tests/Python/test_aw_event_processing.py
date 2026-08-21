import importlib
import unittest
from datetime import datetime, timedelta, timezone
from unittest.mock import patch


class FakeResponse:
    def __init__(self, payload):
        self.payload = payload

    def raise_for_status(self):
        return None

    def json(self):
        return self.payload


class FakeActivityWatchSession:
    def __init__(self, window_events, afk_events=None):
        self.window_events = window_events
        self.afk_events = afk_events or []

    def get(self, url, timeout):
        if url.endswith("/buckets/"):
            return FakeResponse([
                "aw-watcher-window_test",
                "aw-watcher-afk_test",
            ])
        if "/aw-watcher-window_test/events" in url:
            return FakeResponse(self.window_events)
        if "/aw-watcher-afk_test/events" in url:
            return FakeResponse(self.afk_events)
        raise AssertionError(f"Unexpected ActivityWatch URL: {url}")


class ActivityWatchCuttingTests(unittest.TestCase):
    def setUp(self):
        with patch("config.get_notion_api_key", return_value="test-key"), \
             patch("config.get_notion_database_id", return_value="test-db"), \
             patch("config.get_notion_inbox_database_id", return_value=None):
            self.sync = importlib.reload(importlib.import_module("aw_sync"))

    def _fetch(self, start, end, windows, afk=None, idle_seconds=0):
        self.sync.AW_SESSION = FakeActivityWatchSession(windows, afk)
        with patch.object(self.sync, "_utc_now", return_value=end), \
             patch.object(self.sync, "_mac_idle_seconds", return_value=idle_seconds):
            return self.sync.fetch_and_cut_events(start.isoformat(), end.isoformat())[0]

    def test_long_heartbeat_is_clipped_to_the_new_scan_window(self):
        start = datetime(2026, 8, 20, 6, 55, tzinfo=timezone.utc)
        end = start + timedelta(minutes=5)
        windows = [{
            "timestamp": "2026-08-20T05:20:00+00:00",
            "duration": 6_082,
            "data": {"app": "QQ", "title": "QQ"},
        }]

        events = self._fetch(start, end, windows)

        self.assertEqual(len(events), 1)
        self.assertEqual(events[0]["timestamp"], start.isoformat())
        self.assertEqual(events[0]["duration"], 300)

    def test_overlapping_afk_heartbeats_are_unioned_and_split_the_event(self):
        start = datetime(2026, 8, 20, 10, 0, tzinfo=timezone.utc)
        end = start + timedelta(minutes=10)
        windows = [{
            "timestamp": start.isoformat(),
            "duration": 600,
            "data": {"app": "QQ", "title": "QQ"},
        }]
        afk = [
            {"timestamp": (start + timedelta(minutes=3)).isoformat(), "duration": 60, "data": {"status": "afk"}},
            {"timestamp": (start + timedelta(minutes=3, seconds=30)).isoformat(), "duration": 120, "data": {"status": "afk"}},
        ]

        events = self._fetch(start, end, windows, afk)

        self.assertEqual([(event["timestamp"], event["duration"]) for event in events], [
            (start.isoformat(), 180),
            ((start + timedelta(minutes=5, seconds=30)).isoformat(), 270),
        ])

    def test_kernel_idle_fallback_removes_only_the_current_idle_tail(self):
        start = datetime(2026, 8, 20, 10, 0, tzinfo=timezone.utc)
        end = start + timedelta(minutes=5)
        windows = [{
            "timestamp": start.isoformat(),
            "duration": 300,
            "data": {"app": "QQ", "title": "QQ"},
        }]

        events = self._fetch(start, end, windows, idle_seconds=120)
        self.assertEqual(events[0]["duration"], 300)

        events = self._fetch(start, end, windows, idle_seconds=180)
        self.assertEqual(events[0]["duration"], 120)
        self.assertEqual(events[0]["timestamp"], start.isoformat())

    def test_restart_trims_an_unsent_idle_tail_from_the_buffer(self):
        start = datetime(2026, 8, 20, 10, 0, tzinfo=timezone.utc)
        session = {
            "name": "VSCode: TimeCollectionLogger",
            "start": start,
            "end": start + timedelta(minutes=10),
            "last_active": start + timedelta(minutes=10),
            "duration": 600,
        }

        with patch.object(self.sync, "_utc_now", return_value=start + timedelta(minutes=15)), \
             patch.object(self.sync, "_mac_idle_seconds", return_value=600):
            sessions, changed = self.sync._trim_buffered_idle_tail([session])

        self.assertTrue(changed)
        self.assertEqual(sessions[0]["end"], start + timedelta(minutes=5))
        self.assertEqual(sessions[0]["last_active"], start + timedelta(minutes=5))
        self.assertEqual(sessions[0]["duration"], 300)


if __name__ == "__main__":
    unittest.main()
