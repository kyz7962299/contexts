import json
from pathlib import Path
import tempfile
import unittest

from contexts_core import denoiser, session_scanner, store


def message(text, role="user"):
    return {"type": "response_item", "payload": {
        "type": "message", "role": role, "content": [{"type": "input_text", "text": text}],
    }}


class CodexSessionLabelsTests(unittest.TestCase):
    header = "# AGENTS.md instructions for /sample/工作 区"
    block = header + "\n<INSTRUCTIONS>\nGeneral rules.\n</INSTRUCTIONS>"
    task = "请检查 AGENTS.md，保留第 3 条。"

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = store.resolve_home(str(Path(tmp.name) / "db"))
        self.path = Path(tmp.name) / "rollout-1.jsonl"

    def write(self, *rows):
        meta = {"type": "session_meta", "payload": {"id": "probe", "cwd": str(self.path.parent)}}
        self.path.write_text("".join(json.dumps(row, ensure_ascii=False) + "\n" for row in (meta, *rows)))

    def test_path_qualified_instructions_do_not_displace_task_or_change_existing_locators(self):
        self.write(message(self.block), message("<environment_context>cwd</environment_context>"),
                   message(self.task), message("收到。", "assistant"))
        raw = self.path.read_bytes()
        scanned = session_scanner._scan_codex_file(self.path)
        self.assertEqual(scanned["title"], self.task)
        scope = store.create_task(self.home, title="Test")["id"]
        item, = store.add_sessions(self.home, scope, [scanned])
        self.assertEqual(item["preview"], self.task)
        payload = store.read_item_payload(self.home, scope, item["id"])
        self.assertEqual([(t["locator"], t["text"]) for t in payload["turns"]],
                         [("Turn 2", self.task), ("Turn 3", "收到。")])
        self.assertIn(self.header, payload["raw_text"])
        self.assertEqual(self.path.read_bytes(), raw)

    def test_legacy_snapshot_recovers_task_without_overwriting_manual_title(self):
        self.write(message(self.block), message("请提供任务", "assistant"), message(self.task))
        scope = store.create_task(self.home, title="Test")["id"]
        store.add_path_items(self.home, scope, [str(self.path)])
        state = store.load_state(self.home)
        item = state["tasks"][0]["items"][0]
        item.update(title=self.header, preview=self.header)
        store.save_state(self.home, state)
        self.assertEqual(denoiser.codex_display_item(item)["title"], self.task)
        self.assertEqual(denoiser.codex_display_item(dict(item, title="交接检查"))["title"], "交接检查")
        snapshot = store.build_snapshot(self.home)["tasks"][0]
        self.assertEqual(snapshot["items"][0]["preview"], self.task)
        self.assertEqual(snapshot["items"][0]["title"], self.task)
        self.assertEqual(snapshot["session_runs"][0]["goal"], self.task)
        self.assertEqual(store.load_state(self.home)["tasks"][0]["items"][0]["title"], self.header)

    def test_mixed_and_event_only_messages_preserve_user_text(self):
        for record in [message, lambda text: {"type": "event_msg", "payload": {
                "type": "user_message", "message": text}}]:
            self.write(record(self.block + "\n\n" + self.task))
            with self.subTest(record=record):
                self.assertEqual(session_scanner._scan_codex_file(self.path)["title"], self.task)
                turns = denoiser.parse_session_file(self.path, "codex")["turns"]
                self.assertEqual([t["text"] for t in turns], [self.task])
        normal = self.header + "\n这个标题怎么写？"
        self.assertEqual(denoiser._clean_codex_text(normal), normal)
        quoted = "帮我解释以下配置。\n```md\n" + self.block + "\n```"
        self.assertEqual(denoiser._clean_codex_text(quoted), quoted)
