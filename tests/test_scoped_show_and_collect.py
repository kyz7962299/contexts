from contextlib import redirect_stdout
import io
import json
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import patch

from contexts_core import collector, store, workspace_index
from scripts import contexts_bridge


class ScopedShowAndCollectTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.home = store.resolve_home(str(self.root / "home"))
        self.cli = runpy.run_path(str(Path(__file__).resolve().parents[1] / "bin/ctxs"))["main"]

    def run_cli(self, *args):
        output = io.StringIO()
        with redirect_stdout(output):
            self.assertEqual(self.cli(["--home", str(self.home), *args]), 0)
        return output.getvalue()

    def test_full_project_rejects_writes_atomically_but_allows_merges(self):
        tid = store.create_task(self.home, title="Full")["id"]
        pin = store.add_memory(self.home, tid, content="Keep this.", pinned=True)
        collector.apply_collect_payload(self.home, tid, {"add_memories": [{"content": f"Rule {i}"} for i in range(9)]})
        before = store.load_state(self.home)
        first, second = before["tasks"][0]["memories"][:2]
        with self.assertRaisesRegex(ValueError, "10 active"):
            store.add_memory(self.home, tid, content="No space")
        with self.assertRaisesRegex(ValueError, "10 active"):
            collector.add_memory_with_supersede(self.home, tid, "No space", supersedes_ids=[pin["id"]])
        with self.assertRaisesRegex(ValueError, "archive_memory_ids"):
            collector.apply_collect_payload(self.home, tid, {
                "map_summary": "Do not save this",
                "archive_memory_ids": [first["id"], first["id"]],
                "add_memories": [{"content": "A"}, {"content": "B"}],
            })
        output = io.StringIO()
        with redirect_stdout(output):
            contexts_bridge.main(["--home", str(self.home), "memory-add", "--scope", tid, "--content", "No space"])
        self.assertIn("10 active", json.loads(output.getvalue())["error"])
        self.assertEqual(store.load_state(self.home), before)
        self.run_cli("memory-add", tid, "New policy", "--supersedes", f"{first['id']},{second['id']}")
        self.assertEqual(store.build_snapshot(self.home)["tasks"][0]["active_memory_count"], 9)
        result = collector.apply_collect_payload(self.home, tid, {
            "archive_memory_ids": [m["id"] for m in before["tasks"][0]["memories"][2:4]],
            "add_memories": [{"content": "Rules combined without changing the decision"}],
        })
        self.assertEqual((result["archived_memories"], result["superseded_memories"]), (2, 0))
        collector.apply_collect_payload(self.home, "global", {"add_memories": [{"content": str(i)} for i in range(12)]})
        self.assertEqual(len(store.load_state(self.home)["global_memories"]), 12)

    def test_archiving_retains_evidence_and_separates_history_from_active_context(self):
        ws = self.root / "project"
        ws.mkdir()
        tid = store.create_task(self.home, title="Archive", workspace_path=str(ws), auto_index=True)["id"]
        index = ws / ".contexts/INDEX.md"
        source = store.add_paste_item(self.home, tid, text="Pilot stays local.")
        old = collector.add_memory_with_supersede(self.home, tid, "Oriole pilot", title="Trial",
                                                  item_id=source["id"], quote="Pilot stays local.")["memory"]
        self.assertIn("Oriole pilot", index.read_text())
        pin = store.add_memory(self.home, tid, content="Pinned", pinned=True)
        previous = store.add_memory(self.home, tid, content="Old direction")
        for invalid in ([pin["id"]], ["missing"], "not-a-list"):
            with self.assertRaises(collector.CollectValidationError):
                collector.apply_collect_payload(self.home, tid, {"archive_memory_ids": invalid})
        with self.assertRaises(collector.CollectValidationError):
            collector.apply_collect_payload(self.home, tid, {
                "archive_memory_ids": [old["id"]],
                "add_memories": [{"content": "Conflict", "supersedes_ids": [old["id"]]}],
            })
        payload = {"archive_memory_ids": [old["id"]], "add_memories": [
            {"content": "New direction", "supersedes_ids": [previous["id"]]},
        ]}
        result = json.loads(self.run_cli("--json", "collect", tid, "--payload", json.dumps(payload)))
        self.assertEqual((result["archived_memories"], result["superseded_memories"]), (1, 1))
        task = json.loads(self.run_cli("--json", "show", tid))
        self.assertEqual(task["active_memory_count"], 2)
        self.assertIn({**old, "status": "archived"}, task["memories"])
        for text in (index.read_text(), task["workspace_map"]["conventions"], self.run_cli("show", tid)):
            self.assertNotIn("Oriole pilot", text)
            self.assertNotIn("Old direction", text)
            self.assertIn("New direction", text)
        history = self.run_cli("show", tid, "--superseded")
        self.assertIn("Old direction", history.split("[Archived Memories]")[0])
        self.assertIn("Oriole pilot", history.split("[Archived Memories]")[1])
        self.assertIn("archived", self.run_cli("search", "Oriole"))
        self.assertEqual(json.loads(self.run_cli("--json", "search", "Oriole"))["hits"][0]["status"], "archived")
        collector.apply_collect_payload(self.home, tid, {"add_memories": [{"content": str(i)} for i in range(8)]})
        with self.assertRaisesRegex(ValueError, "10 active"):
            store.update_memory(self.home, tid, old["id"], {"status": "active", "content": "Do not save"})
        collector.apply_collect_payload(self.home, tid, {"archive_memory_ids": [task["memories"][0]["id"]]})
        restored = json.loads(self.run_cli("--json", "memory-update", tid, old["id"], "--status", "active"))
        self.assertEqual(restored, old)
        self.assertIn("Oriole pilot", index.read_text())

    def test_legacy_projects_above_ten_can_only_shrink_or_edit_in_place(self):
        tid = store.create_task(self.home, title="Legacy")["id"]
        state = store.load_state(self.home)
        state["tasks"][0]["memories"] = [{"id": f"mem_{i}", "content": f"Legacy rule {i}"} for i in range(13)]
        store.save_state(self.home, state)
        self.assertIn("13 active", self.run_cli("show", tid))
        collector.set_map(self.home, tid, "Preserve existing decisions", [])
        store.update_memory(self.home, tid, "mem_2", {"title": "Correction"})
        with self.assertRaisesRegex(ValueError, "13 proposed"):
            collector.apply_collect_payload(self.home, tid, {"add_memories": [
                {"content": "One for one", "supersedes_ids": ["mem_0"]},
            ]})
        collector.add_memory_with_supersede(self.home, tid, "New conditions", supersedes_ids=["mem_0", "mem_1"])
        self.assertEqual(store.build_snapshot(self.home)["tasks"][0]["active_memory_count"], 12)
        collector.apply_collect_payload(self.home, tid, {"archive_memory_ids": ["mem_2", "mem_3"]})
        self.assertEqual(store.build_snapshot(self.home)["tasks"][0]["active_memory_count"], 10)

    def test_text_show_selects_deepest_workspace_without_opening_other_sessions(self):
        ws = self.root / "parent/child"
        ws.mkdir(parents=True)
        (ws / "PROJECT_MAP.md").write_text("# Map\n## 当前目标\nChild goal\n" + "- note\n" * 150)
        child = store.create_task(self.home, title="Child", workspace_path=str(ws), auto_index=True)
        parent = store.create_task(self.home, title="Parent", workspace_path=str(ws.parent))
        session = ws.parent / "s.jsonl"
        session.write_text(json.dumps({"type": "session_meta", "text": "write_file " + "A"*20000 + " ok.md"}))
        store.add_path_items(self.home, parent["id"], [str(session)])
        original_open = Path.open

        def track_open(path, *args, **kwargs):
            self.assertNotEqual(path, session)
            return original_open(path, *args, **kwargs)

        with patch.object(Path, "open", track_open):
            text = self.run_cli("show", "--cwd", str(ws / "src"))
            self.assertIn(f'# Child ({child["id"]})', text)
            self.assertIn("Child goal", text)
            self.assertIn("exceeds 150 lines", text)
            self.assertIn("# Global Memory", self.run_cli("show", "global"))
        details = json.loads(self.run_cli("--json", "show", "Child"))
        self.assertTrue(details["workspace_health"]["project_map_oversized"])
        self.assertEqual(details["items"][0]["author_origin"], "coedited")
        self.assertIn("session_runs", details)

    def test_filename_signals_after_long_tokens_and_path_boundaries(self):
        session = self.root / "s.jsonl"
        text = 'write_file ' + "A" * 40000 + ' ok.md /notes/报告.v2.PDF "C:\\docs\\draft.DOCX" (a.tsv)'
        session.write_text(json.dumps({"text": text}, ensure_ascii=False))
        result = workspace_index.extract_session_signals([str(session)])
        self.assertEqual(result["written_names"], {"ok.md", "报告.v2.pdf", "draft.docx", "a.tsv"})

    def test_collect_reindexes_edited_and_missing_sources_only_in_validated_scope(self):
        ws = self.root / "project"
        ws.mkdir()
        doc = ws / "PROJECT_MAP.md"
        doc.write_text("# oldtoken345")
        task = store.create_task(self.home, title="T", workspace_path=str(ws), auto_index=True)
        iid = task["items"][0]["id"]
        store.add_path_items(self.home, "global", [str(doc)])
        doc.write_text("newtoken456")
        with self.assertRaises(collector.CollectValidationError):
            collector.apply_collect_payload(self.home, task["id"], {
                "map_anchors": [{"item_id": iid, "quote": "oldtoken345"}],
            })
        self.assertTrue(store.search_contexts(self.home, "oldtoken345", scope=task["id"]))
        self.run_cli("collect", "T", "--payload", '{"map_summary":"test"}')
        self.assertIn("newtoken456", self.run_cli("read", iid))
        self.assertIn("newtoken456", self.run_cli("show", "T"))
        self.assertIn(iid, self.run_cli("search", "newtoken456", "--scope", "T"))
        self.assertFalse(store.search_contexts(self.home, "oldtoken345", scope=task["id"]))
        self.assertTrue(store.search_contexts(self.home, "oldtoken345", scope="global"))
        doc.unlink()
        collector.apply_collect_payload(self.home, task["id"], {})
        self.assertFalse(store.search_contexts(self.home, "newtoken456", scope=task["id"]))
        self.assertIn("[MISSING]", self.run_cli("show", "T"))
        collector.apply_collect_payload(self.home, "global", {})
        self.assertFalse(store.search_contexts(self.home, "oldtoken345"))
