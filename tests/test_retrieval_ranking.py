import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from contexts_core import collector, store


class RetrievalRankingTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.home = store.resolve_home(str(self.root / "home"))
        self.scope = store.create_task(self.home, title="Ranking")["id"]

    def session(self, *turns):
        path = self.root / "rollout.jsonl"
        with path.open("w") as file:
            for role, text in turns:
                message = {"type": "message", "role": role, "content": [{"type": "input_text", "text": text}]}
                print(json.dumps({"type": "response_item", "payload": message}), file=file)
        return store.add_path_items(self.home, self.scope, [str(path)])[0]

    def test_batch_prefers_user_turn_after_47_numeric_or_unattributed_matches(self):
        docs = []
        for i in range(47):
            path = self.root / f"history-{i}.md"
            path.write_text("数量达到15份后重试" if i % 2 else "数量达到5份后重试")
            docs.append(str(path))
        store.add_path_items(self.home, self.scope, docs)
        source = self.session(("assistant", "数量达到5份后重试。"), ("user", "数量达到5份后不要重试。"))
        with patch.object(store, "_refresh_session_index", wraps=store._refresh_session_index) as refresh:
            grouped = store.search_contexts_batch(self.home, ["5份 重试", "重试", "重试 "], self.scope)
        refresh.assert_called_once()
        self.assertEqual(list(grouped), ["5份 重试", "重试"])
        hit = grouped["5份 重试"][0]
        self.assertEqual(hit["item_id"], source["id"])
        self.assertEqual(hit["locator"], "Turn 2")
        self.assertEqual(hit["source_role"], "user")
        self.assertIn("不要重试", hit["snippet"])
        self.assertNotIn("后重试", hit["snippet"])
        self.assertFalse(hit.get("partial_match"))
        self.assertTrue(grouped["5份 重试"][-1]["partial_number"])

    def test_a_cited_proposal_cannot_bury_a_user_correction(self):
        item = self.session(("assistant", "可以发布公告。"), ("user", "不要发布公告，等我确认。"))
        collector.add_memory_with_supersede(self.home, self.scope, "今天发布公告",
                                            item_id=item["id"], locator="Turn 1", quote="可以发布公告。")
        hit = store.search_contexts(self.home, "发布公告", self.scope)[0]
        self.assertEqual((hit["source_role"], hit["locator"]), ("user", "Turn 2"))
        self.assertIn("不要发布", hit["snippet"])

    def test_current_citation_changes_ranking_only_for_matching_excerpt(self):
        a = store.add_paste_item(self.home, self.scope, text="封面配色改成红色。")
        b = store.add_paste_item(self.home, self.scope, text="序言\n封面配色改成蓝色。")
        collector.add_memory_with_supersede(self.home, self.scope, "Use blue", item_id=b["id"], quote="封面配色改成蓝色。")
        hit = store.search_contexts(self.home, "封面配色", scope=self.scope)[0]
        self.assertEqual((hit["item_id"], hit["locator"]), (b["id"], "L2"))
        store.update_item(self.home, self.scope, b["id"], {"status": "superseded"})
        self.assertEqual(store.search_contexts(self.home, "封面配色")[0]["item_id"], a["id"])

    def test_disjoint_turns_are_marked_as_partial_and_active_source_is_located(self):
        self.session(("assistant", "阈值讨论。"), ("user", "直接关闭。"))
        hit, = store.search_contexts(self.home, "阈值 关闭")
        self.assertTrue(hit["partial_match"])
        item = store.add_paste_item(self.home, self.scope, text="阈值变化。\n" + "参考。" * 150 + "\n达到阈值后不要关闭。")
        hit = store.search_contexts(self.home, "阈值 关闭")[0]
        self.assertEqual(hit["item_id"], item["id"])
        self.assertEqual(hit["locator"], "L3")
        self.assertFalse(hit.get("partial_match"))
        self.assertIn("不要关闭", hit["snippet"])

    def test_repeated_export_does_not_displace_unique_sources(self):
        for text in ("请复核这份清单。", "请复核这份清单。", "请复核这份附件。"):
            store.add_paste_item(self.home, self.scope, text=text, title="复核")
        hits = store.search_contexts(self.home, "复核")
        self.assertEqual(len({hit["item_id"] for hit in hits}), 3)
        self.assertNotEqual(hits[0]["snippet"], hits[1]["snippet"])
