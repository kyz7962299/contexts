from contextlib import redirect_stdout
import io
import json
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import patch

from contexts_core import collector, store, workspace_index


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
