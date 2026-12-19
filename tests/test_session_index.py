import json
import sqlite3
import tempfile
import unittest
from contextlib import closing
from pathlib import Path
from unittest.mock import patch

from contexts_core import collector, denoiser, session_scanner, store


class SessionIndexTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name).resolve()
        self.home = store.resolve_home(str(root / "home"))
        self.scope = store.create_task(self.home, title="Test")["id"]
        self.path = root / "rollout.jsonl"

    def append(self, text):
        with self.path.open("a", encoding="utf-8") as output:
            output.write(json.dumps({
                "type": "response_item",
                "payload": {"type": "message", "role": "user",
                            "content": [{"type": "input_text", "text": text}]},
            }, ensure_ascii=False) + "\n")

    def test_new_turn_search_is_scoped_and_only_reads_changed_sessions(self):
        self.append("先试行限额35条")
        item, = store.add_sessions(self.home, self.scope, [session_scanner._scan_codex_file(self.path)])
        store.add_path_items(self.home, "global", [str(self.path)])
        parse = denoiser.parse_session_file
        with patch.object(denoiser, "parse_session_file", wraps=parse) as reads:
            self.assertTrue(store.search_contexts(self.home, "限额35条", self.scope))
            reads.assert_not_called()
            self.append("改为阈值83份，保留蓝色标识")
            for term in ("阈值83份", "蓝色标识"):
                hits = store.search_contexts(self.home, term, self.scope)
                self.assertEqual([h["item_id"] for h in hits], [item["id"]])
                self.assertIn(term, hits[0]["snippet"])
            self.assertEqual(reads.call_count, 1)
            self.assertEqual(len(store.search_contexts(self.home, "阈值83份")), 2)
            self.assertEqual(reads.call_count, 2)
        self.path.unlink()
        self.assertFalse(store.search_contexts(self.home, "阈值83份"))
        self.append("调整为限额43条")
        self.assertTrue(store.search_contexts(self.home, "限额43条", self.scope))
        self.assertFalse(store.search_contexts(self.home, "限额35条", self.scope))

    def test_legacy_index_and_long_session_keep_recent_turns_after_collect(self):
        self.append("第一版规则")
        store.add_path_items(self.home, self.scope, [str(self.path)])
        with closing(sqlite3.connect(self.home / "index.sqlite")) as conn, conn:
            conn.execute("DROP TABLE session_stamps")
        self.append("x " * (store.INDEX_BODY_LIMIT // 2))
        self.append("第97次确认")
        self.assertTrue(store.search_contexts(self.home, "第97次", self.scope))
        self.append("第98次确认")
        collector.apply_collect_payload(self.home, self.scope, {})
        with patch.object(denoiser, "parse_session_file", wraps=denoiser.parse_session_file) as reads:
            self.assertTrue(store.search_contexts(self.home, "第一版", self.scope))
            self.assertTrue(store.search_contexts(self.home, "第98次", self.scope))
            reads.assert_not_called()
