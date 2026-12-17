import json
import tempfile
import unittest
from pathlib import Path

from contexts_core import denoiser
from contexts_core import session_scanner


class SessionsAndDenoiserTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def test_codex_antigravity_pi_claude_denoising_preserves_verbatim(self) -> None:
        codex_dir = self.root / "codex" / "2026" / "12" / "07"
        codex_dir.mkdir(parents=True)
        codex_file = codex_dir / "rollout-1.jsonl"
        codex_file.write_text(
            "\n".join([
                json.dumps({"type": "session_meta", "timestamp": "2026-12-07T08:00:00Z", "payload": {"id": "c1", "cwd": "/tmp/ws1"}}),
                json.dumps({"type": "response_item", "payload": {"type": "message", "role": "user", "content": [{"type": "input_text", "text": "<permissions instructions>NO</permissions instructions>\nKeep my exact words here."}]}}),
                json.dumps({"type": "response_item", "payload": {"type": "function_call", "name": "shell"}}),
                json.dumps({"type": "response_item", "payload": {"type": "message", "role": "assistant", "content": [{"type": "output_text", "text": "Understood verbatim."}]}}),
            ]),
            encoding="utf-8",
        )

        parsed_codex = denoiser.parse_session_file(codex_file, "codex")
        self.assertEqual(len(parsed_codex["turns"]), 2)
        self.assertEqual(parsed_codex["turns"][0]["text"], "Keep my exact words here.")
        self.assertEqual(parsed_codex["turns"][1]["text"], "Understood verbatim.")

        # Antigravity prefers transcript_full.jsonl over transcript.jsonl
        agy_logs = self.root / "agy" / "conv-1" / ".system_generated" / "logs"
        agy_logs.mkdir(parents=True)
        (agy_logs / "transcript.jsonl").write_text(
            json.dumps({"type": "USER_INPUT", "content": "<USER_REQUEST>Short</USER_REQUEST>"}) + "\n",
            encoding="utf-8",
        )
        (agy_logs / "transcript_full.jsonl").write_text(
            "\n".join([
                json.dumps({"type": "USER_INPUT", "created_at": "2026-12-07T09:00:00Z", "content": "<USER_REQUEST>\nFull verbatim user prompt\n</USER_REQUEST>\n<ADDITIONAL_METADATA>noise</ADDITIONAL_METADATA>"}),
                json.dumps({"type": "PLANNER_RESPONSE", "created_at": "2026-12-07T09:00:05Z", "thinking": "secret", "content": "Full planner response"}),
            ]),
            encoding="utf-8",
        )
        parsed_agy = denoiser.parse_session_file(agy_logs / "transcript.jsonl", "antigravity")
        self.assertEqual(parsed_agy["turns"][0]["text"], "Full verbatim user prompt")
        self.assertEqual(parsed_agy["turns"][1]["text"], "Full planner response")

        # Pi session
        pi_dir = self.root / "pi" / "ws"
        pi_dir.mkdir(parents=True)
        pi_file = pi_dir / "s1.jsonl"
        pi_file.write_text(
            "\n".join([
                json.dumps({"type": "session", "id": "p1", "cwd": "/tmp/ws1", "timestamp": "2026-12-07T07:00:00Z"}),
                json.dumps({"type": "message", "message": {"role": "user", "content": [{"type": "text", "text": "Pi user line"}]}}),
                json.dumps({"type": "message", "message": {"role": "toolResult", "content": [{"type": "text", "text": "tool noise"}]}}),
            ]),
            encoding="utf-8",
        )
        parsed_pi = denoiser.parse_session_file(pi_file, "pi")
        self.assertEqual(len(parsed_pi["turns"]), 1)
        self.assertEqual(parsed_pi["turns"][0]["text"], "Pi user line")

        # Claude session
        cl_dir = self.root / "claude" / "proj"
        cl_dir.mkdir(parents=True)
        cl_file = cl_dir / "cl1.jsonl"
        cl_file.write_text(
            json.dumps({"sessionId": "cl1", "cwd": "/tmp/ws2", "message": {"role": "user", "content": [{"type": "text", "text": "<system-reminder>x</system-reminder>Claude raw line"}]}}) + "\n",
            encoding="utf-8",
        )
        parsed_cl = denoiser.parse_session_file(cl_file, "claude")
        self.assertEqual(parsed_cl["turns"][0]["text"], "Claude raw line")

        # Scanner groups by workspace
        scan = session_scanner.discover_sessions(roots={
            "codex": [self.root / "codex"],
            "antigravity": [self.root / "agy"],
            "pi": [self.root / "pi"],
            "claude": [self.root / "claude"],
        })
        self.assertEqual(len(scan["sessions"]), 4)
        ws_paths = {w["workspace_path"] for w in scan["workspaces"]}
        self.assertIn("/tmp/ws1", ws_paths)
        self.assertIn("/tmp/ws2", ws_paths)


if __name__ == "__main__":
    unittest.main()
