from __future__ import annotations

import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from contexts_core import collector, denoiser, store


class HandoffTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name).resolve()
        self.home = store.resolve_home(str(root / "db"))
        self.ws = root / "work"
        self.ws.mkdir()
        self.tid = store.create_task(self.home, title="Museum", workspace_path=str(self.ws))["id"]

    def cli(self, *args):
        return subprocess.check_output([Path(__file__).resolve().parents[1] / "bin/ctxs",
                                        "--home", self.home, *args], text=True)

    def test_only_the_current_correction_survives_repeated_handoffs(self):
        first = "借展说明填在首页"
        original = store.add_paste_item(self.home, self.tid, text=first)
        old = collector.add_memory_with_supersede(self.home, self.tid, first,
                                                  item_id=original["id"], quote=first)["memory"]
        current = "更正，借展说明仅填写在归还单背面。"
        corrected = store.add_paste_item(self.home, self.tid, text=current)
        new = collector.add_memory_with_supersede(
            self.home, self.tid, "使用最后确认的位置", item_id=corrected["id"], quote=current,
            supersedes_ids=[old["id"]])["memory"]
        with self.assertRaisesRegex(collector.CollectValidationError, "lose its source"):
            collector.add_memory_with_supersede(self.home, self.tid, "新一轮交接", supersedes_ids=[new["id"]])
        with self.assertRaisesRegex(collector.CollectValidationError, "lose its source"):
            collector.apply_collect_payload(self.home, self.tid, {
                "map_summary": "uncommitted", "add_memories": [
                    {"content": "No supporting evidence", "supersedes_ids": [new["id"]]}]})
        for _ in range(2):
            collector.apply_collect_payload(self.home, self.tid, {})
        for args in [("handoff", "--cwd", self.ws), ("handoff", self.tid, "--need", "首页"),
                     ("show", self.tid)]:
            result = self.cli(*args)
            self.assertNotIn(first, result)
            self.assertNotIn("uncommitted", result)
            self.assertIn(current, result)
            self.assertIn(corrected["id"], result)
            self.assertIn(old["id"], result)
        self.assertIn(current, self.cli("search", "首页", "--scope", self.tid))

    def test_identical_words_in_proposal_and_confirmation_keep_speaker_and_negation(self):
        path = self.ws / "rollout.jsonl"
        def message(role, body):
            return json.dumps({"type": "response_item", "payload": {"role": role, "type": "message",
                              "content": [{"type": "input_text", "text": body}]}})
        path.write_text(message("assistant", "允许外借") + "\n" + message("user", "说明。" * 120 + "暂不允许外借。"))
        source, = store.add_path_items(self.home, self.tid, [str(path)])
        collector.add_memory_with_supersede(self.home, self.tid, "馆藏权限",
                                            item_id=source["id"], locator="Turn 2", quote="允许外借")
        data = json.loads(self.cli("handoff", self.tid, "--json"))
        anchor = data["decisions"][0]["source"]
        self.assertEqual((anchor["locator"], anchor["source_role"], anchor["quote"]),
                         ("Turn 2", "user", "暂不允许外借。"))
        self.assertIn("暂不允许外借。", self.cli("show", self.tid))

    def test_targeted_lookup_keeps_independent_user_correction(self):
        path = self.ws / "rollout.jsonl"
        path.write_text(json.dumps({"type": "response_item", "payload": {"role": "user", "type": "message",
                        "content": [{"type": "input_text", "text": "暂不允许外借。"}]}}))
        store.add_path_items(self.home, self.tid, [str(path)])
        item = store.add_paste_item(self.home, self.tid, text="允许外借。")
        collector.add_memory_with_supersede(self.home, self.tid, "允许外借", item_id=item["id"], quote="允许外借。")
        packet = json.loads(self.cli("handoff", self.tid, "--need", "邮寄", "--need", "到付", "--need", "保险",
                                     "--need", "日期", "--need", "外借", "--json"))
        self.assertEqual(packet["decisions"][0]["content"], "允许外借")
        self.assertEqual(packet["leads"][0]["source_role"], "user")
        self.assertIn("暂不允许外借。", packet["leads"][0]["snippet"])

    def test_summary_constraints_are_not_next_steps(self):
        collector.apply_collect_payload(self.home, self.tid, {"map_summary": "整理馆藏\n只允许草稿"})
        packet = json.loads(self.cli("handoff", self.tid, "--json"))
        self.assertIn("只允许草稿", packet["goal"])
        self.assertFalse(packet["next_steps"])

    def test_targeted_lookup_deduplicates_and_reports_missing_facts(self):
        item = store.add_paste_item(self.home, self.tid, text="差异填在归还单背面。")
        store.add_paste_item(self.home, self.tid, text="达到15份才汇总")
        store.add_paste_item(self.home, self.tid, text="无关资料")
        with patch.object(denoiser, "extract_for_index_and_collect",
                          wraps=denoiser.extract_for_index_and_collect) as read:
            collector.add_memory_with_supersede(self.home, self.tid, "登记差异",
                                                item_id=item["id"], quote="差异填在归还单背面。")
            read.assert_called_once()
        result = self.cli("handoff", self.tid, "--need", "登记差异", "--need", "归还单",
                          "--need", "5份", "--need", "其他权限", "--json")
        packet = json.loads(result)
        self.assertNotIn("无关资料", result)
        self.assertEqual(packet["unmatched"], ["5份", "其他权限"])
        self.assertEqual(packet["decisions"][0]["matches"], ["登记差异", "归还单"])
        self.assertEqual(packet["leads"], [])

    def test_removed_quote_cannot_leak_from_cached_map_or_decision(self):
        path = self.ws / "notice.md"
        path.write_text("Approved for this month.")
        item, = store.add_path_items(self.home, self.tid, [str(path)])
        anchor = {"item_id": item["id"], "quote": path.read_text()}
        collector.apply_collect_payload(self.home, self.tid, {
            "map_summary": "Approved", "map_anchors": [anchor],
            "add_memories": [{"content": "Approved", **anchor}]})
        path.write_text("Withdrawn.")
        result = self.cli("handoff", self.tid)
        self.assertNotIn("Approved", result)
        self.assertIn("quote_missing", result)
        targeted = json.loads(self.cli("handoff", self.tid, "--need", "Approved", "--json"))
        self.assertEqual(targeted["unmatched"], ["Approved"])
        self.assertFalse(targeted["leads"])
        (self.ws / "PROJECT_MAP.md").write_text("# Project\n## 现阶段目标\n手写目标\n## 下一步\n- 核对清单\n")
        for command in ["show", "handoff"]:
            result = self.cli(command, self.tid)
            self.assertIn("手写目标", result)
            self.assertIn("核对清单", result)
            self.assertNotIn("Approved", result)
