import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from contexts_core import demo, store
from scripts import seed_beta_demo


ROOT = Path(__file__).resolve().parents[1]


class BetaDemoStorageTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = store.resolve_home(str(Path(self.tmp.name) / ".contexts-beta"))

    def _cli(self, *args: str, home: Path | None = None) -> dict:
        result = subprocess.run(
            [sys.executable, "-B", str(ROOT / "bin" / "ctxs"), "--home", str(home or self.home), "--json", *args],
            check=True, capture_output=True, text=True,
        )
        return json.loads(result.stdout)

    def test_repeated_demo_runs_keep_personal_and_demo_data(self) -> None:
        paste = self._cli("paste", "global", "--text", "original-personal-marker")
        transcript = self.home / "transcripts" / "original.txt"
        transcript.write_text("transcript", encoding="utf-8")
        backup = self.home / seed_beta_demo.BACKUP_NAME
        backup.write_bytes(b"untouched old backup\n")
        artifacts = [self.home / name for name in ("state.json", "activity.jsonl", "index.sqlite")]
        artifacts.extend((Path(paste["path"]), transcript, backup))
        original_bytes = {path: path.read_bytes() for path in artifacts}

        first_run = seed_beta_demo.seed_home(self.home, mode="start-fresh", lang="zh")
        self.assertEqual(store.resolve_home(str(self.home)), first_run)
        initial = self._cli("ls")
        self.assertFalse(initial["onboarding_completed"])
        self.assertEqual(initial["global_stream"], [])
        sample_sessions = self._cli("sessions", "--provider", "codex", "--limit", "1")["sessions"]
        self.assertEqual(len(sample_sessions), 1)
        self.assertTrue(Path(sample_sessions[0]["path"]).is_relative_to(first_run))
        added = self._cli("paste", "global", "--text", "demo-cli-marker")
        self.assertTrue(Path(added["path"]).is_relative_to(first_run))
        self.assertEqual(self._cli("search", "original-personal-marker")["hits"], [])

        second_run = seed_beta_demo.seed_home(self.home, mode="start-fresh", lang="en")
        self.assertNotEqual(first_run, second_run)
        self.assertEqual(self._cli("search", "demo-cli-marker")["hits"], [])
        seed_beta_demo.restore_home(self.home)
        seed_beta_demo.restore_home(self.home)
        self.assertEqual(store.resolve_home(str(self.home)), self.home)
        self.assertEqual({path: path.read_bytes() for path in artifacts}, original_bytes)
        self.assertEqual(self._cli("search", "demo-cli-marker")["hits"], [])
        self.assertEqual(len(self._cli("search", "original-personal-marker")["hits"]), 1)
        self.assertEqual(len(self._cli("search", "demo-cli-marker", home=first_run)["hits"]), 1)

    def test_legacy_restore_rebuilds_search_and_keeps_backup(self) -> None:
        original = store.add_paste_item(self.home, "global", text="pre-demo-content")
        backup = self.home / seed_beta_demo.BACKUP_NAME
        old_bytes = (self.home / "state.json").read_bytes()
        backup.write_bytes(old_bytes)
        store.save_state(self.home, store.default_state())
        store.rebuild_search_index(self.home, store.default_state())
        demo_item = store.add_paste_item(self.home, "global", text="legacy-demo-content")
        demo.write_manifest(self.home, {"scenarios": []})
        seed_beta_demo.restore_home(self.home)
        seed_beta_demo.restore_home(self.home)

        self.assertEqual(backup.read_bytes(), old_bytes)
        self.assertFalse((self.home / demo.MANIFEST_NAME).exists())
        self.assertTrue(Path(demo_item["path"]).is_file())
        self.assertTrue(list(self.home.glob("state.json.legacy-demo.*.bak")))
        self.assertEqual(store.search_contexts(self.home, "pre-demo-content")[0]["item_id"], original["id"])
        self.assertEqual(store.search_contexts(self.home, "legacy-demo-content"), [])
