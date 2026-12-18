import json
import subprocess
import tempfile
import unittest
from pathlib import Path

from contexts_core import collector
from contexts_core import store
from scripts import contexts_bridge

CLI_PATH = Path(__file__).resolve().parent.parent / "skills" / "contexts" / "scripts" / "contexts"


class CollectAndBridgeTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.home = store.resolve_home(str(self.root / "home"))
        self.ws = self.root / "my_project"
        self.ws.mkdir()

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def _run_cli(self, *args: str, stdin_text: str | None = None) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [str(CLI_PATH), "--home", str(self.home), *args],
            input=stdin_text,
            text=True,
            capture_output=True,
            check=False,
        )

    def test_collector_verifies_quotes_and_supersedes_non_pinned_memories(self) -> None:
        task = store.create_task(self.home, title="Launch Plan", workspace_path=str(self.ws))
        old_item = store.add_paste_item(self.home, task["id"], text="Week 1: We will target EU market first.", title="Week 1")
        new_item = store.add_paste_item(self.home, task["id"], text="Week 3: Pivot to US market first; drop EU.", title="Week 3")

        pinned_mem = store.add_memory(self.home, task["id"], content="Never exceed $5k test budget.", pinned=True)
        old_mem = store.add_memory(self.home, task["id"], content="Launch in EU market first.", pinned=False)

        # Fabricated quote must be rejected when strict_quotes=True
        with self.assertRaises(collector.CollectValidationError):
            collector.apply_collect_payload(
                self.home,
                task["id"],
                {
                    "map_summary": "Summary",
                    "map_anchors": [{"label": "Bad", "item_id": new_item["id"], "locator": "L1", "quote": "Hallucinated text"}],
                },
                strict_quotes=True,
            )

        payload = {
            "map_summary": "Pivoted launch from EU to US market while keeping $5k cap.",
            "map_anchors": [
                {"label": "US pivot", "item_id": new_item["id"], "locator": "L99", "quote": "Pivot to US market first"},
            ],
            "add_memories": [
                {
                    "content": "Launch in US market first (replaces EU plan).",
                    "supersedes_ids": [old_mem["id"], pinned_mem["id"]],
                    "item_id": new_item["id"],
                    "locator": "L1",
                    "quote": "Pivot to US market first; drop EU.",
                }
            ],
            "item_annotations": [
                {"item_id": old_item["id"], "locator_tag": "Superseded Week 1 plan", "superseded": True},
                {"item_id": new_item["id"], "locator_tag": "Current US launch decision", "superseded": False},
            ],
        }

        res = collector.apply_collect_payload(self.home, task["id"], payload, strict_quotes=True)
        self.assertTrue(res["ok"])
        self.assertEqual(res["anchors"], 1)
        self.assertEqual(res["superseded_memories"], 1)  # Pinned memory protected!

        snap = store.build_snapshot(self.home)["tasks"][0]
        self.assertFalse(snap["dirty_since_collect"])
        self.assertEqual(snap["map"]["anchors"][0]["locator"], "L1")

        mems = {m["id"]: m for m in snap["memories"]}
        self.assertEqual(mems[pinned_mem["id"]]["status"], "active")
        self.assertEqual(mems[old_mem["id"]]["status"], "superseded")

        items = {it["id"]: it for it in snap["items"]}
        self.assertEqual(items[old_item["id"]]["status"], "superseded")
        self.assertEqual(items[new_item["id"]]["status"], "active")

    def test_decision_titles_preserve_legacy_bodies_and_clear_after_rewrite(self) -> None:
        tid = store.create_task(self.home, title="Rollout")["id"]
        legacy = store.add_memory(self.home, tid, content="Original decision.")
        payload = {"add_memories": [{"title": "Keep the pilot local", "content": "Run on one machine before rollout."}]}
        collector.apply_collect_payload(self.home, tid, payload)
        entry, previous = store.build_snapshot(self.home)["tasks"][0]["memories"]
        self.assertEqual(previous, legacy)
        self.assertNotIn("title", previous)
        self.assertEqual(entry["content"], payload["add_memories"][0]["content"])
        self.assertEqual(store.search_contexts(self.home, "pilot")[0]["memory_id"], entry["id"])
        edit = self._run_cli("--json", "memory-update", tid, legacy["id"], "--title", "Retain raw text")
        self.assertEqual(edit.returncode, 0, edit.stderr)
        self.assertEqual(json.loads(edit.stdout), {**legacy, "title": "Retain raw text"})
        pinned = store.update_memory(self.home, tid, entry["id"], {"pinned": True})
        self.assertEqual(pinned["title"], entry["title"])
        rewritten = store.update_memory(self.home, tid, entry["id"], {"content": "Roll out to all machines."})
        self.assertNotIn("title", rewritten)
        self.assertFalse(store.search_contexts(self.home, "pilot"))

    def test_contexts_cli_end_to_end_and_bridge_onboarding(self) -> None:
        help_res = self._run_cli("--help")
        self.assertEqual(help_res.returncode, 0)
        self.assertIn("Collect JSON schema", help_res.stdout)

        rc = contexts_bridge.main(["--home", str(self.home), "complete-onboarding", "--payload-json", '{"default_collect_mode":"auto"}'])
        self.assertEqual(rc, 0)

        tc = self._run_cli("--json", "task-create", "CLI Project", "--workspace", str(self.ws), "--policy", "inherit")
        self.assertEqual(tc.returncode, 0, tc.stderr)
        tid = json.loads(tc.stdout)["id"]

        ls_res = self._run_cli("ls", "--cwd", str(self.ws))
        self.assertEqual(ls_res.returncode, 0)
        self.assertIn("policy=auto", ls_res.stdout)

        paste_res = self._run_cli("--json", "paste", tid, "--title", "Brainstorm", stdin_text="Line 1\nDecision: keep CLI thin.")
        self.assertEqual(paste_res.returncode, 0, paste_res.stderr)
        item_id = json.loads(paste_res.stdout)["id"]

        read_res = self._run_cli("read", item_id)
        self.assertEqual(read_res.returncode, 0)
        self.assertIn("[L2] Decision: keep CLI thin.", read_res.stdout)

        collect_json = json.dumps({
            "map_summary": "CLI thin design locked.",
            "map_anchors": [{"label": "Decision", "item_id": item_id, "locator": "L2", "quote": "Decision: keep CLI thin."}],
            "add_memories": [{"content": "Keep CLI thin.", "supersedes_ids": [], "item_id": item_id, "locator": "L2", "quote": "Decision: keep CLI thin."}],
            "item_annotations": [{"item_id": item_id, "locator_tag": "Core architecture", "superseded": False}],
        })
        col_res = self._run_cli("--json", "collect", "CLI Project", stdin_text=collect_json)
        self.assertEqual(col_res.returncode, 0, col_res.stderr)
        self.assertEqual(json.loads(col_res.stdout)["anchors"], 1)

        show_res = self._run_cli("show", "--cwd", str(self.ws))
        self.assertEqual(show_res.returncode, 0)
        self.assertIn("CLI thin design locked.", show_res.stdout)
        self.assertIn("Keep CLI thin.", show_res.stdout)


if __name__ == "__main__":
    unittest.main()
