import json
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from contexts_core import store


class OnboardingProgressTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.home = store.resolve_home(str(self.root / "data"))
        self.entries = []
        for n in range(1, 10):
            ws = self.root / f"Sample {n}"
            ws.mkdir()
            (ws / "notes.md").write_text(f"topic{n} confidential")
            self.entries.append({"title": ws.name, "workspace_path": str(ws)})
        session = self.root / "session.jsonl"
        session.write_text('{"type":"session_meta","text":"private words"}\n')
        self.entries[6]["session_paths"] = [str(session)]

    def test_partial_fts_failure_retries_in_place_after_state_was_written(self):
        events = []
        index = store.index_item_text

        def fail_seventh(home, scope, item, extracted):
            if Path(item["path"]) == self.root / "Sample 7/notes.md":
                self.assertFalse(store.load_state(home)["onboarding_completed"])
                self.assertEqual(events[-1], {"index": 6, "stage": "index", "completed": 6})
                raise sqlite3.OperationalError("test failure")
            index(home, scope, item, extracted)

        with patch.object(store, "index_item_text", fail_seventh):
            result = store.complete_onboarding(self.home, {"workspaces": self.entries}, progress=events.append)
        self.assertEqual(len(result["created_tasks"]), 8)
        self.assertEqual(result["failures"], [{"index": 6, "stage": "index", "error": "OperationalError"}])
        self.assertEqual([e["stage"] for e in events if e["index"] == 6], ["create", "sessions", "scan", "index"])
        self.assertEqual(events[-1]["completed"], 7)
        state = store.load_state(self.home)
        self.assertFalse(state["onboarding_completed"])
        interrupted = next(t for t in state["tasks"] if t["title"] == "Sample 7")
        self.assertFalse(store.search_contexts(self.home, "topic7"))
        retry = store.complete_onboarding(self.home, {"workspaces": [self.entries[6]]})
        self.assertEqual(retry["failures"], [])
        self.assertEqual(retry["created_tasks"][0]["id"], interrupted["id"])
        self.assertEqual(len(retry["created_tasks"][0]["items"]), 2)
        self.assertTrue(store.search_contexts(self.home, "topic7"))
        state = store.load_state(self.home)
        self.assertEqual(len(state["tasks"]), 9)
        self.assertTrue(state["onboarding_completed"])

    def test_bridge_stream_separate_from_response_and_anonymous_timings(self):
        bridge = Path(__file__).resolve().parents[1] / "scripts/contexts_bridge.py"
        self.entries[6]["session_paths"].append(str(self.root / "rotated.jsonl"))
        run = subprocess.run(
            [sys.executable, "-IB", str(bridge), "--home", str(self.home), "complete-onboarding",
             "--payload-json", json.dumps({"workspaces": self.entries}), "--progress"],
            capture_output=True, text=True, check=True,
        )
        result = json.loads(run.stdout)
        self.assertEqual(len(result["created_tasks"]), 9)
        self.assertEqual(len(result["created_tasks"][6]["items"]), 2)
        self.assertEqual(result["failures"], [])
        self.assertEqual(result["warnings"], [{"index": 6, "stage": "sessions", "error": "FileNotFoundError", "count": 1}])
        events = [json.loads(line) for line in run.stderr.splitlines()]
        self.assertIn({"index": 6, "stage": "sessions", "completed": 6}, events)
        self.assertEqual(events[-1], {"index": -1, "stage": "snapshot", "completed": 9})
        report = (self.home / "onboarding-timings.json").read_text()
        self.assertEqual(json.loads(report)["warnings"], result["warnings"])
        stages = json.loads(report)["stages"]
        self.assertEqual(len(stages), len(events))
        self.assertTrue(all(stage.pop("duration_ms") >= 0 for stage in stages))
        self.assertEqual(stages, events)
        for text in ("Sample", "confidential", "private words", str(self.root)):
            self.assertNotIn(text, report + run.stderr)
