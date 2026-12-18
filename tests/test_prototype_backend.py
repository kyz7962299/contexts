import contextlib
import io
import json
import tempfile
import unittest
from pathlib import Path

from contexts_core import denoiser
from contexts_core import map_parser
from contexts_core import session_analytics
from contexts_core import store
from scripts import contexts_bridge


class PrototypeBackendTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.home = store.resolve_home(str(self.root / "home"))
        self.ws = self.root / "workspace"
        self.ws.mkdir()

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def test_csv_extraction_and_reader_payload(self) -> None:
        csv_file = self.ws / "metrics.csv"
        csv_file.write_text("Channel,Q3,Q4\nSearch,4800,5900\nDisplay,3300,3000\n", encoding="utf-8")
        task = store.create_task(self.home, title="Paid Ads", workspace_path=str(self.ws))
        added = store.add_path_items(self.home, task["id"], [str(csv_file)])
        self.assertEqual(added[0]["format"], "csv")

        payload = store.read_item_payload(self.home, task["id"], added[0]["id"])
        self.assertEqual(payload["format"], "csv")
        self.assertEqual(payload["csv_rows"], [
            ["Channel", "Q3", "Q4"],
            ["Search", "4800", "5900"],
            ["Display", "3300", "3000"],
        ])

    def test_session_analytics_attribution_and_caching(self) -> None:
        prd = self.ws / "PRD_v2.md"
        prd.write_text("# PRD\nBrazil 10% rollout.\n", encoding="utf-8")
        proj_map = self.ws / "PROJECT_MAP.md"
        proj_map.write_text("# Map\n## 背景\nPaid Ads diagnosis.\n## 下一步\nVerify BR holdout.\n", encoding="utf-8")

        sess = self.ws / "rollout-2026-12-11.jsonl"
        sess.write_text(
            "\n".join([
                json.dumps({"type": "session_meta", "timestamp": "2026-12-11T10:00:00Z", "payload": {"id": "s1", "cwd": str(self.ws)}}),
                json.dumps({"type": "response_item", "payload": {"type": "message", "role": "user", "content": [{"type": "input_text", "text": "# AGENTS.md instructions\n<INSTRUCTIONS>Ignore</INSTRUCTIONS>"}]}}),
                json.dumps({"type": "response_item", "payload": {"type": "message", "role": "user", "content": [{"type": "input_text", "text": "核对巴西 10% 灰度范围与诊断方案"}]}}),
                json.dumps({"type": "response_item", "payload": {"type": "function_call", "call_id": "c1", "name": "read_file", "arguments": json.dumps({"path": str(prd)})}}),
                json.dumps({"type": "response_item", "payload": {"type": "function_call_output", "call_id": "c1", "output": "Brazil 10% rollout details " * 80}}),
                json.dumps({"type": "response_item", "payload": {"type": "function_call", "call_id": "c2", "name": "read_file", "arguments": json.dumps({"path": str(proj_map)})}}),
                json.dumps({"type": "response_item", "payload": {"type": "function_call_output", "call_id": "c2", "output": "Paid Ads diagnosis map " * 40}}),
            ]),
            encoding="utf-8",
        )

        task = store.create_task(self.home, title="Diagnosis", workspace_path=str(self.ws))
        store.add_path_items(self.home, task["id"], [str(prd), str(proj_map), str(sess)])

        snap = store.build_snapshot(self.home)
        t_out = snap["tasks"][0]
        self.assertEqual(len(t_out["session_runs"]), 1)
        run = t_out["session_runs"][0]
        self.assertEqual(run["goal"], "核对巴西 10% 灰度范围与诊断方案")
        self.assertIn(str(prd.resolve()), run["usage"])
        self.assertIn("project", run["usage"])
        self.assertIn("dialog", run["usage"])
        self.assertIn("tools", run["usage"])
        self.assertTrue((self.home / "session_cache.json").is_file())

    def test_session_goal_mentions_do_not_fabricate_materials_or_tools(self) -> None:
        prd = self.ws / "PRD_v3.md"
        prd.write_text("# PRD\nNo tool reads.\n", encoding="utf-8")
        proj_map = self.ws / "PROJECT_MAP.md"
        proj_map.write_text("# Map\nMention only.\n", encoding="utf-8")
        code_map = self.ws / "CODEBASE.md"
        code_map.write_text("# Code\nMention only.\n", encoding="utf-8")
        goal = "请参考 PRD_v3.md、PROJECT_MAP.md 和 CODEBASE.md，再总结需求。"
        sess = self.ws / "rollout-2026-12-12-mentions.jsonl"
        sess.write_text("\n".join([
            json.dumps({"type": "session_meta", "timestamp": "2026-12-12T10:00:00Z", "payload": {"id": "s2", "cwd": str(self.ws)}}),
            json.dumps({"type": "response_item", "payload": {"type": "message", "role": "user", "content": [{"type": "input_text", "text": goal}]}}),
        ]), encoding="utf-8")

        task = store.create_task(self.home, title="Mentions only", workspace_path=str(self.ws))
        store.add_path_items(self.home, task["id"], [str(prd), str(proj_map), str(code_map), str(sess)])
        run = store.build_snapshot(self.home)["tasks"][0]["session_runs"][0]
        self.assertEqual(run["goal"], goal)
        self.assertGreater(run["usage"].get("dialog", 0), 0)
        self.assertEqual(run["usage"].get("tools", 0), 0)
        self.assertTrue(set(run["usage"]) <= {"dialog", "tools"})

    def test_session_large_unattributed_tool_output_exceeds_old_cap(self) -> None:
        sess = self.ws / "rollout-2026-12-12-large-tool.jsonl"
        sess.write_text("\n".join([
            json.dumps({"type": "session_meta", "timestamp": "2026-12-12T11:00:00Z", "payload": {"id": "s3", "cwd": str(self.ws)}}),
            json.dumps({"type": "response_item", "payload": {"type": "message", "role": "user", "content": [{"type": "input_text", "text": "分析这份日志的大小与耗时"}]}}),
            json.dumps({"type": "response_item", "payload": {"type": "function_call", "call_id": "c1", "name": "exec_command", "arguments": json.dumps({"command": "wc -c app.log"})}}),
            json.dumps({"type": "response_item", "payload": {"type": "function_call_output", "call_id": "c1", "output": "x" * 130000}}),
        ]), encoding="utf-8")

        task = store.create_task(self.home, title="Large tool output", workspace_path=str(self.ws))
        store.add_path_items(self.home, task["id"], [str(sess)])
        run = store.build_snapshot(self.home)["tasks"][0]["session_runs"][0]
        self.assertGreater(run["usage"].get("tools", 0), 32000)

    def test_session_explicit_usage_is_preserved_without_tool_inference(self) -> None:
        sess = self.ws / "rollout-2026-12-12-explicit.jsonl"
        sess.write_text("\n".join([
            json.dumps({"type": "contexts_usage", "usage": {"dialog": 1234, "project": 678, "code": 321}, "title": "显式统计"}),
            json.dumps({"type": "session_meta", "timestamp": "2026-12-12T12:00:00Z", "payload": {"id": "s4", "cwd": str(self.ws)}}),
            json.dumps({"type": "response_item", "payload": {"type": "message", "role": "user", "content": [{"type": "input_text", "text": "只按显式统计展示"}]}}),
        ]), encoding="utf-8")

        task = store.create_task(self.home, title="Explicit usage", workspace_path=str(self.ws))
        store.add_path_items(self.home, task["id"], [str(sess)])
        run = store.build_snapshot(self.home)["tasks"][0]["session_runs"][0]
        self.assertEqual(run["usage"].get("dialog"), 1234)
        self.assertEqual(run["usage"].get("project"), 678)
        self.assertEqual(run["usage"].get("code"), 321)
        self.assertEqual(run["usage"].get("tools", 0), 0)

    def test_map_parser_extracts_codebase_and_project_map(self) -> None:
        (self.ws / "PROJECT_MAP.md").write_text(
            "# Leonida FM\n本地电台播放。\n\n### 关键决策\n- 纯原生重构\n\n### 项目历程\n- 2026-12-01 完成播放核心\n- 2026-12-10 接入菜单栏控件\n\n### 下一步\n1. 确认首步\n2. 验证恢复播放\n",
            encoding="utf-8",
        )
        src_dir = self.ws / "Playback"
        src_dir.mkdir()
        (src_dir / "RadioPlayer.swift").write_text("struct RadioPlayerController {}\n", encoding="utf-8")
        (self.ws / "CODEBASE.md").write_text(
            "# CODEBASE\n```text\nrepo/\n└── Playback/\n    └── RadioPlayer.swift  # 音频播放控制器\n```\n",
            encoding="utf-8",
        )
        task = store.create_task(self.home, title="Leonida FM", workspace_path=str(self.ws))
        ws_map = map_parser.build_workspace_map(self.home, task)
        self.assertTrue(ws_map["is_code_project"])
        self.assertIn("本地电台播放", ws_map["background"])
        self.assertIn("纯原生重构", ws_map["conventions"])
        self.assertIn("验证恢复播放", ws_map["next_steps"])
        self.assertNotIn("1. ", ws_map["next_steps"])
        self.assertNotIn("2. ", ws_map["next_steps"])
        self.assertEqual(len(ws_map["milestones"]), 2)
        self.assertIn("2026-12-01 完成播放核心", ws_map["milestones"][0])
        self.assertEqual(len(ws_map["code_modules"]), 1)
        self.assertEqual(ws_map["code_modules"][0]["symbol"], "RadioPlayerController")

    def test_material_cross_project_sync_star_and_private_erase(self) -> None:
        doc = self.ws / "shared_doc.md"
        doc.write_text("# Shared\nBudget updated.\n", encoding="utf-8")
        t1 = store.create_task(self.home, title="Project A", workspace_path=str(self.ws))
        t2 = store.create_task(self.home, title="Project B", workspace_path=str(self.ws))
        added = store.add_path_items(self.home, t1["id"], [str(doc)])
        ck = str(doc.resolve())

        # Link to both projects, mark incorrect, add note via bridge
        rc = contexts_bridge.main([
            "--home", str(self.home),
            "material-update",
            "--canonical-key", ck,
            "--item-id", added[0]["id"],
            "--payload-json", json.dumps({
                "task_ids": [t1["id"], t2["id"]],
                "status": "incorrect",
                "note": "Old Q3 assumption",
            }),
        ])
        self.assertEqual(rc, 0)

        rc_star = contexts_bridge.main([
            "--home", str(self.home),
            "material-star",
            "--canonical-key", ck,
            "--starred", "true",
        ])
        self.assertEqual(rc_star, 0)

        snap = store.build_snapshot(self.home)
        for task in snap["tasks"]:
            self.assertEqual(len(task["items"]), 1)
            it = task["items"][0]
            self.assertTrue(it["starred"])
            self.assertEqual(it["status"], "incorrect")
            self.assertEqual(it["note"], "Old Q3 assumption")
            self.assertGreaterEqual(len(it["revisions"]), 2)

        # Unlink from all projects -> moves into global_stream ("未关联")
        store.update_material(self.home, canonical_key=ck, task_ids=[], status="active", note="Unlinked")
        snap_unlinked = store.build_snapshot(self.home)
        self.assertEqual(len(snap_unlinked["global_stream"]), 1)
        self.assertTrue(all(len(t["items"]) == 0 for t in snap_unlinked["tasks"]))

        # Private erase removes from store & index without deleting disk file
        rc_erase = contexts_bridge.main([
            "--home", str(self.home),
            "material-erase",
            "--canonical-key", ck,
        ])
        self.assertEqual(rc_erase, 0)
        self.assertTrue(doc.is_file())
        snap_after = store.build_snapshot(self.home)
        self.assertEqual(len(snap_after["global_stream"]), 0)
        self.assertEqual(store.search_contexts(self.home, "Budget updated"), [])

    def test_activity_stream_and_private_erase_v2(self) -> None:
        secret = self.ws / "secret_q4_plan.md"
        secret.write_text("# Secret\nConfidential discount strategy.\n", encoding="utf-8")
        proj_map = self.ws / "PROJECT_MAP.md"
        proj_map.write_text(
            "# Demo\n## 背景\nRegular note.\n- secret_q4_plan.md defines confidential discount.\n## 下一步\nKeep moving.\n",
            encoding="utf-8",
        )
        t = store.create_task(self.home, title="Growth", workspace_path=str(self.ws))
        added = store.add_path_items(self.home, t["id"], [str(secret), str(proj_map)])
        sec_item = next(it for it in added if it["title"] == "secret_q4_plan.md")

        # Add anchored memory referencing secret item
        store.add_memory(
            self.home,
            t["id"],
            content="Discount floor from secret_q4_plan",
            source_anchor={"label": "secret", "item_id": sec_item["id"], "locator": "L2", "quote": "Confidential discount"},
        )

        # Record CLI activity & confirm snapshot exposes it
        store.record_activity(self.home, command="search", scope=t["id"], summary="检索「discount」命中 1 条", query="discount", hit_count=1, client="Codex")
        snap = store.build_snapshot(self.home)
        self.assertEqual(len(snap["recent_activities"]), 1)
        self.assertEqual(snap["recent_activities"][0]["client"], "Codex")

        # Preview private erase detects memory and PROJECT_MAP.md line without mutating files
        preview = store.preview_private_erase(self.home, canonical_key=str(secret.resolve()))
        self.assertEqual(preview["affected_memory_count"], 1)
        self.assertEqual(len(preview["map_matches"]), 1)
        self.assertIn("secret_q4_plan.md", preview["map_matches"][0]["text"])

        # Execute private erase with remove_map_matches=True -> removes item, memory, map line, zero placeholders
        res = store.erase_material(self.home, canonical_key=str(secret.resolve()), remove_map_matches=True)
        self.assertEqual(res["removed_count"], 1)
        self.assertEqual(res["removed_memories"], 1)
        self.assertEqual(res["removed_map_lines"], 1)
        self.assertTrue(secret.is_file())  # Disk file untouched
        map_text = proj_map.read_text(encoding="utf-8")
        self.assertNotIn("secret_q4_plan", map_text)
        self.assertNotIn("已撤回", map_text)
        self.assertIn("Regular note.", map_text)

        # Re-adding passively respects SHA-256 blocklist until explicitly forced
        re_added = store.add_path_items(self.home, t["id"], [str(secret)])
        self.assertEqual(re_added, [])
        forced = store.add_path_items(self.home, t["id"], [str(secret)], respect_erased_blocklist=False)
        self.assertEqual(len(forced), 1)

    def test_bridge_task_mutations_and_client_detection(self) -> None:
        detected = store.detect_client_name()
        self.assertNotEqual(detected, "ctx")
        self.assertTrue(bool(detected))

        import io
        from contextlib import redirect_stdout

        def call_bridge(argv: list[str]) -> dict:
            buf = io.StringIO()
            with redirect_stdout(buf):
                rc = contexts_bridge.main(["--home", str(self.home), *argv])
            self.assertEqual(rc, 0)
            return json.loads(buf.getvalue().strip())

        created = call_bridge(["task-create", "--title", "Noon Task", "--workspace-path", str(self.ws)])
        self.assertTrue(created["ok"])
        task = created["task"]
        for key in ("effective_collect_mode", "missing_count", "active_memory_count", "workspace_map", "session_runs"):
            self.assertIn(key, task)

        updated = call_bridge([
            "task-update",
            "--task-id",
            task["id"],
            "--payload-json",
            json.dumps({"title": "Noon Task Updated"}),
        ])
        self.assertTrue(updated["ok"])
        self.assertEqual(updated["task"]["title"], "Noon Task Updated")
        self.assertIn("effective_collect_mode", updated["task"])

        demo = call_bridge(["seed-demo-scenario", "--scenario", "paidads"])
        self.assertTrue(demo["ok"])
        self.assertIn("effective_collect_mode", demo["task"])
        self.assertGreaterEqual(demo["task"]["active_memory_count"], 1)

    def test_project_map_created_at_prefers_earliest_git_or_file_birth(self) -> None:
        from datetime import datetime
        import os
        import subprocess
        from contexts_core import map_parser

        git_ws = self.root / "git_proj"
        git_ws.mkdir(parents=True, exist_ok=True)
        pm = git_ws / "PROJECT_MAP.md"
        pm.write_text("# 项目定位\n- 早期决策\n", encoding="utf-8")

        subprocess.run(["git", "-C", str(git_ws), "init", "-q"], check=True)
        subprocess.run(["git", "-C", str(git_ws), "config", "user.name", "Test"], check=True)
        subprocess.run(["git", "-C", str(git_ws), "config", "user.email", "test@example.com"], check=True)
        subprocess.run(["git", "-C", str(git_ws), "add", "PROJECT_MAP.md"], check=True)
        earlier_env = {
            **os.environ,
            "GIT_AUTHOR_DATE": "2026-01-15T08:00:00Z",
            "GIT_COMMITTER_DATE": "2026-01-15T08:00:00Z",
        }
        subprocess.run(
            ["git", "-C", str(git_ws), "commit", "-q", "-m", "init map"],
            env=earlier_env,
            check=True,
        )

        # Modify later so mtime > git commit time
        pm.write_text("# 项目定位\n- 早期决策\n- 补充结论\n", encoding="utf-8")

        task = store.create_task(self.home, title="Git Proj", workspace_path=str(git_ws))
        ws_map = map_parser.build_workspace_map(self.home, task)
        created_raw = ws_map.get("project_map_created_at") or ""
        self.assertTrue(bool(created_raw))
        parsed = datetime.fromisoformat(created_raw)
        self.assertEqual(parsed.year, 2026)
        self.assertEqual(parsed.month, 1)
        self.assertEqual(parsed.day, 15)

    def test_workspace_auto_indexing_agent_vault_and_health(self) -> None:
        proj_ws = self.root / "indexed_project"
        proj_ws.mkdir(parents=True, exist_ok=True)
        (proj_ws / "PROJECT_MAP.md").write_text("# 项目目标\n验证工作区自动索引与 .contexts 快捷方式库。\n\n## 下一步\n- 跑通自动索引\n", encoding="utf-8")
        sub = proj_ws / "notes"
        sub.mkdir()
        note_doc = sub / "design.md"
        note_doc.write_text("# Design\nDecision: keep originals read-only.\n", encoding="utf-8")
        # Hidden/noise dirs should be skipped
        hidden = proj_ws / ".git"
        hidden.mkdir()
        (hidden / "ignored.md").write_text("ignore", encoding="utf-8")

        created = contexts_bridge.main([
            "--home", str(self.home),
            "task-create",
            "--title", "Indexed Proj",
            "--workspace-path", str(proj_ws),
        ])
        self.assertEqual(created, 0)

        snap = store.build_snapshot(self.home)
        task = next(t for t in snap["tasks"] if t["title"] == "Indexed Proj")
        titles = {it["title"] for it in task["items"]}
        self.assertIn("PROJECT_MAP.md", titles)
        self.assertIn("design.md", titles)
        self.assertNotIn("ignored.md", titles)

        vault = proj_ws / ".contexts"
        self.assertTrue((vault / "INDEX.md").is_file())
        self.assertTrue((vault / "materials/active/design.md").is_symlink())
        self.assertEqual((vault / "materials/active/design.md").resolve(), note_doc.resolve())
        self.assertTrue((vault / "maps/PROJECT_MAP.md").is_symlink())

        health = task["workspace_health"]
        self.assertTrue(health["vault_ready"])
        self.assertEqual(health["workspace_doc_count"], 2)
        self.assertEqual(health["indexed_doc_count"], 2)
        self.assertEqual(health["unindexed_doc_count"], 0)
        self.assertEqual(health["ctx_call_count"], 0)
        initial_score = health["score"]
        self.assertGreaterEqual(initial_score, 85)
        self.assertEqual(health["grade"], "excellent")

        # Memories & material correctness must not change workspace tidiness score
        design_item = next(it for it in task["items"] if it["title"] == "design.md")
        store.add_memory(self.home, task["id"], content="Critical judgment")
        store.update_material(self.home, canonical_key=design_item["canonical_key"], status="incorrect")
        snap_after_curation = store.build_snapshot(self.home)
        task_after_curation = next(t for t in snap_after_curation["tasks"] if t["id"] == task["id"])
        self.assertEqual(task_after_curation["workspace_health"]["score"], initial_score)

        # Agent ctx collaboration increments permanent ctx_call_count and boosts score
        store.record_activity(self.home, command="search", scope=task["id"], summary="检索设计决策", client="Codex")
        snap_after_ctx = store.build_snapshot(self.home)
        task_after_ctx = next(t for t in snap_after_ctx["tasks"] if t["id"] == task["id"])
        self.assertEqual(task_after_ctx["workspace_health"]["ctx_call_count"], 1)
        self.assertGreater(task_after_ctx["workspace_health"]["score"], initial_score)

        # Supersede design.md and confirm vault moves its symlink to archived/
        store.update_material(self.home, canonical_key=design_item["canonical_key"], status="superseded")
        self.assertFalse((vault / "materials/active/design.md").exists())
        self.assertTrue((vault / "materials/archived/design.md").is_symlink())

    def test_material_origin_classification_human_ai_coedited(self) -> None:
        import os
        from contexts_core import workspace_index

        ws = self.root / "origin_proj"
        ws.mkdir(parents=True, exist_ok=True)
        (ws / "PROJECT_MAP.md").write_text("# 目标\n对齐人机来源标注。\n", encoding="utf-8")
        (ws / "CODEBASE.md").write_text("# CODEBASE\n", encoding="utf-8")
        human_doc = ws / "human_notes.md"
        human_doc.write_text("# Notes\nHuman input before session.\n", encoding="utf-8")
        ai_doc = ws / "agent_draft.md"
        ai_doc.write_text("# Draft\nWritten by agent.\n", encoding="utf-8")
        coedit_doc = ws / "coedited_report.md"
        coedit_doc.write_text("# Extracted PDF: Sample.pdf\nContent.\n", encoding="utf-8")

        sess_file = self.root / "rollout.jsonl"
        sess_file.write_text(
            json.dumps({"timestamp": "2026-12-14T05:00:00Z", "type": "session_meta", "payload": {"cwd": str(ws)}}) + "\n"
            + json.dumps({"timestamp": "2026-12-14T05:05:00Z", "type": "response_item", "payload": {"type": "function_call", "name": "write_file", "arguments": json.dumps({"path": str(ai_doc)})}}) + "\n",
            encoding="utf-8",
        )

        # Force human_notes mtime before session and agent_draft inside session
        pre_ts = 1797220000.0
        os.utime(human_doc, (pre_ts, pre_ts))

        t = store.create_task(self.home, title="Origin Proj", workspace_path=str(ws))
        store.add_path_items(self.home, t["id"], [str(sess_file)])
        store.add_path_items(self.home, t["id"], [str(human_doc)], added_via="manual_drop")
        store.add_path_items(self.home, t["id"], [str(ai_doc), str(coedit_doc), str(ws / "PROJECT_MAP.md"), str(ws / "CODEBASE.md")])
        store.toggle_material_star(self.home, canonical_key=str(coedit_doc.resolve()), starred=True)

        snap = store.build_snapshot(self.home)
        task = next(tk for tk in snap["tasks"] if tk["id"] == t["id"])
        origins = {it["title"]: it["author_origin"] for it in task["items"]}
        self.assertEqual(origins["human_notes.md"], "human")
        self.assertEqual(origins["agent_draft.md"], "ai")
        self.assertEqual(origins["CODEBASE.md"], "ai")
        self.assertEqual(origins["PROJECT_MAP.md"], "coedited")
        self.assertEqual(origins["coedited_report.md"], "coedited")
        self.assertEqual(workspace_index.classify_material_origin({"kind": "paste", "path": ""}), "human")

    def test_session_scanner_excludes_forbidden_and_extracts_antigravity_workspaces(self) -> None:
        from contexts_core import session_scanner

        container = self.ws
        container.mkdir(exist_ok=True)
        repo_a = container / "alpha_proj"
        repo_b = container / "beta_proj"
        (repo_a / ".git").mkdir(parents=True)
        (repo_b / ".git").mkdir(parents=True)
        (repo_a / "PROJECT_MAP.md").write_text("# Alpha\n", encoding="utf-8")

        codex_dir = self.root / "codex_logs"
        codex_dir.mkdir()
        # Home, container, and /tmp should be excluded
        (codex_dir / "home.jsonl").write_text(
            json.dumps({"type": "session_meta", "timestamp": "2026-12-15T08:00:00Z", "payload": {"id": "c_home", "cwd": str(Path.home())}}) + "\n"
            + json.dumps({"type": "response_item", "payload": {"type": "message", "role": "user", "content": [{"type": "input_text", "text": "home session"}]}}) + "\n",
            encoding="utf-8",
        )
        (codex_dir / "container.jsonl").write_text(
            json.dumps({"type": "session_meta", "timestamp": "2026-12-15T09:00:00Z", "payload": {"id": "c_cont", "cwd": str(container)}}) + "\n"
            + json.dumps({"type": "response_item", "payload": {"type": "message", "role": "user", "content": [{"type": "input_text", "text": "container session"}]}}) + "\n",
            encoding="utf-8",
        )
        (codex_dir / "repo_b.jsonl").write_text(
            json.dumps({"type": "session_meta", "timestamp": "2026-12-15T10:00:00Z", "payload": {"id": "c_b", "cwd": str(repo_b)}}) + "\n"
            + json.dumps({"type": "response_item", "payload": {"type": "message", "role": "user", "content": [{"type": "input_text", "text": "beta task"}]}}) + "\n",
            encoding="utf-8",
        )

        # Antigravity transcript referencing repo_a via tool_calls
        agy_root = self.root / "agy_brain"
        agy_logs = agy_root / "conv-alpha" / ".system_generated" / "logs"
        agy_logs.mkdir(parents=True)
        (agy_logs / "transcript.jsonl").write_text(
            "\n".join([
                json.dumps({"type": "USER_INPUT", "created_at": "2026-12-15T11:00:00Z", "content": "<USER_REQUEST>\nInspect Alpha\n</USER_REQUEST>"}),
                json.dumps({"type": "PLANNER_RESPONSE", "created_at": "2026-12-15T11:00:05Z", "content": "", "tool_calls": [{"name": "read_file", "args": {"Path": str(repo_a / "PROJECT_MAP.md")}}]}),
            ]),
            encoding="utf-8",
        )

        roots = {"codex": [codex_dir], "antigravity": [agy_root]}
        res = session_scanner.discover_sessions(roots=roots, limit=20)
        ws_paths = {str(Path(w["workspace_path"]).resolve()) for w in res["workspaces"]}
        self.assertIn(str(repo_a.resolve()), ws_paths)
        self.assertIn(str(repo_b.resolve()), ws_paths)
        self.assertNotIn(str(Path.home().resolve()), ws_paths)
        self.assertNotIn(str(container.resolve()), ws_paths)

        only_codex = session_scanner.discover_sessions(roots=roots, providers={"codex"}, limit=20)
        self.assertEqual(
            {str(Path(w["workspace_path"]).resolve()) for w in only_codex["workspaces"]},
            {str(repo_b.resolve())},
        )

    def test_task_pinning_preserves_updated_at_and_item_file_timestamps(self) -> None:
        doc = self.ws / "brief.md"
        doc.write_text("# Brief\n", encoding="utf-8")
        t = store.create_task(self.home, title="Pin Test", workspace_path=str(self.ws))
        store.add_path_items(self.home, t["id"], [str(doc)])
        before = store.build_snapshot(self.home)["tasks"][0]
        orig_updated = before["updated_at"]

        updated = store.update_task(self.home, t["id"], {"pinned": True})
        self.assertTrue(updated["pinned"])
        self.assertEqual(updated["updated_at"], orig_updated)

        after = store.build_snapshot(self.home)["tasks"][0]
        self.assertTrue(after["pinned"])
        self.assertEqual(after["updated_at"], orig_updated)
        self.assertTrue(bool(after["items"][0]["file_mtime"]))
        self.assertTrue(bool(after["items"][0]["file_created_at"]))

    def test_workspace_connection_survives_corrupted_docx_and_temp_lock_files(self) -> None:
        ws = self.root / "resilient_proj"
        ws.mkdir(parents=True, exist_ok=True)
        (ws / "PROJECT_MAP.md").write_text("# 目标\n验证损坏文档与临时锁文件容错。\n", encoding="utf-8")
        # Corrupted .docx (not a valid zip) and Word ~$ lock file
        (ws / "broken.docx").write_text("not a zip archive", encoding="utf-8")
        (ws / "~$draft.docx").write_text("lock bytes", encoding="utf-8")

        res = store.complete_onboarding(
            self.home,
            {
                "default_collect_mode": "manual",
                "workspaces": [
                    {
                        "title": "Resilient Proj",
                        "workspace_path": str(ws),
                        "session_paths": [],
                    }
                ],
            },
        )
        self.assertEqual(len(res["created_tasks"]), 1)
        snap = store.build_snapshot(self.home)
        task = next(t for t in snap["tasks"] if t["title"] == "Resilient Proj")
        titles = {it["title"] for it in task["items"]}
        self.assertIn("PROJECT_MAP.md", titles)
        self.assertNotIn("~$draft.docx", titles)
        self.assertIn("broken.docx", titles)

    def test_delete_memory_refreshes_vault_and_auto_organize_settings(self) -> None:
        ws = self.root / "dismiss_proj"
        ws.mkdir(parents=True, exist_ok=True)
        (ws / "notes.md").write_text("# Notes\nKeep it concise.\n", encoding="utf-8")
        task = store.create_task(self.home, title="Dismiss Proj", workspace_path=str(ws), auto_index=True)
        mem = store.add_memory(self.home, task["id"], content="勿将内部实验脚本写入正式发布日志")
        index_md = ws / ".contexts" / "INDEX.md"
        self.assertTrue(index_md.is_file())
        self.assertIn("勿将内部实验脚本写入正式发布日志", index_md.read_text(encoding="utf-8"))

        store.delete_memory(self.home, task["id"], mem["id"])
        self.assertNotIn("勿将内部实验脚本写入正式发布日志", index_md.read_text(encoding="utf-8"))
        snap_after = store.build_snapshot(self.home)
        t_after = next(t for t in snap_after["tasks"] if t["id"] == task["id"])
        self.assertEqual(t_after["memories"], [])

        updated_settings = store.update_settings(
            self.home,
            {
                "default_collect_mode": "auto",
                "auto_organize_mode": "scheduled",
                "auto_organize_interval_hours": 6,
            },
        )
        self.assertEqual(updated_settings["default_collect_mode"], "auto")
        self.assertEqual(updated_settings["auto_organize_mode"], "scheduled")
        self.assertEqual(updated_settings["auto_organize_interval_hours"], 6)

    def test_demo_mode_manifest_isolation_hydration_and_shared_projects(self) -> None:
        import re
        from scripts import contexts_bridge, seed_beta_demo

        demo_home = self.root / "demo_home"
        manifest = seed_beta_demo.materialize_demo_workspaces(demo_home / "demo-workspaces", lang="zh")
        demo_home.mkdir(parents=True, exist_ok=True)
        (demo_home / "demo_manifest.json").write_text(
            json.dumps(manifest, ensure_ascii=False, indent=2),
            encoding="utf-8",
        )
        store.save_state(demo_home, store.default_state())

        # Discovery isolates to curated 6 demo workspaces across 4 scenarios when demo_manifest.json exists.
        discovered = contexts_bridge._discover_demo_sessions(manifest, set())
        self.assertEqual(len(discovered["workspaces"]), 6)
        providers = {s["provider"] for s in discovered["sessions"]}
        self.assertTrue({"codex", "antigravity", "gemini", "claude"}.issubset(providers))

        # Switching language during Onboarding (before any workspace is connected) switches discovery immediately.
        sw_onboard_en = contexts_bridge._switch_demo_language(demo_home, "en")
        self.assertEqual(sw_onboard_en["lang"], "en")
        self.assertEqual(sw_onboard_en["selected_task_id"], "")
        manifest_en = contexts_bridge._load_demo_manifest(demo_home)
        assert manifest_en is not None
        discovered_en = contexts_bridge._discover_demo_sessions(manifest_en, set())
        self.assertEqual(len(discovered_en["workspaces"]), 6)
        en_titles = {w["title"] for w in discovered_en["workspaces"]}
        self.assertIn("Contexts · macOS Desktop", en_titles)
        self.assertIn("Life · 7-Day Tokyo & Kyoto Trip", en_titles)

        # Switch back to zh cleanly on Onboarding before hydrating all 6 workspaces.
        contexts_bridge._switch_demo_language(demo_home, "zh")
        manifest_zh = contexts_bridge._load_demo_manifest(demo_home)
        assert manifest_zh is not None

        # Full hydration preserves cross-workspace linked projects, Study formats, and Life constraints.
        snap = seed_beta_demo.hydrate_workspaces(demo_home, manifest_zh)
        tasks_by_title = {t["title"]: t for t in snap["tasks"]}
        self.assertEqual(len(tasks_by_title), 6)

        dev_task = tasks_by_title["Contexts · 桌面端迭代"]
        dev_clients = {a.get("client") for a in snap["recent_activities"] if a.get("scope") == dev_task["id"]}
        self.assertTrue({"Codex", "Antigravity", "Gemini"}.issubset(dev_clients))
        dev_titles = {it["title"] for it in dev_task["items"]}
        self.assertNotIn("Q4_核心渠道增量表.csv", dev_titles)
        self.assertNotIn("Abadie_2021_Synthetic_Control_Methods.pdf", dev_titles)

        # Office shared CSV must link across all 3 office workspaces.
        strat_task = tasks_by_title["Q4 增长策略 · 预算与复盘"]
        latam_task = tasks_by_title["Q4 增长策略 · 拉美灰度实验"]
        creative_task = tasks_by_title["Q4 增长策略 · 创意与渠道归因"]
        shared_csv_item = next(it for it in strat_task["items"] if it["title"] == "Q4_核心渠道增量表.csv")
        csv_ck = shared_csv_item["canonical_key"]
        latam_keys = {it["canonical_key"] for it in latam_task["items"]}
        creative_keys = {it["canonical_key"] for it in creative_task["items"]}
        self.assertIn(csv_ck, latam_keys)
        self.assertIn(csv_ck, creative_keys)

        # Study task must contain rich multi-format materials: pdf, md, docx, csv, txt.
        study_task = tasks_by_title["研究生课程 · 因果推断与大模型评测"]
        formats = {it["format"] for it in study_task["items"] if it["kind"] == "document"}
        self.assertTrue({"pdf", "md", "docx", "csv", "txt"}.issubset(formats))
        pdf_count = sum(1 for it in study_task["items"] if it["format"] == "pdf")
        self.assertEqual(pdf_count, 5)

        # Life task must contain allergy memories (2 active + 1 superseded shift), PDF confirmation, and budget CSV.
        life_task = tasks_by_title["生活 · 东京京都七日行"]
        active_life_memories = [m for m in life_task["memories"] if m.get("status") == "active"]
        superseded_life_memories = [m for m in life_task["memories"] if m.get("status") == "superseded"]
        self.assertEqual(len(active_life_memories), 2)
        self.assertEqual(len(superseded_life_memories), 1)
        self.assertTrue(any(it["title"] == "机票与酒店确认单_ANA_NH962.pdf" for it in life_task["items"]))

        # Pin Life task, remove Study & Creative tasks so only a 4-task subset remains, then switch ZH -> EN -> ZH.
        store.update_task(demo_home, life_task["id"], {"pinned": True})
        store.delete_task(demo_home, study_task["id"])
        store.delete_task(demo_home, creative_task["id"])

        # If a target workspace disappears, rollback includes the partially created task.
        before = store.load_state(demo_home)["tasks"]
        target = Path(manifest_zh["scenarios_by_lang"]["en"][0]["workspace_path"])
        held = target.rename(target.with_name(target.name + ".held"))
        try:
            with self.assertRaisesRegex(RuntimeError, "Could not index"):
                contexts_bridge._switch_demo_language(demo_home, "en")
            self.assertEqual(store.load_state(demo_home)["tasks"], before)
            self.assertEqual(contexts_bridge._load_demo_manifest(demo_home)["lang"], "zh")
        finally:
            held.rename(target)

        sw_en = contexts_bridge._switch_demo_language(demo_home, "en", selected_task_id=life_task["id"])
        self.assertEqual(sw_en["lang"], "en")
        en_snap = sw_en["snapshot"]
        self.assertEqual(len(en_snap["tasks"]), 4)
        en_by_title = {t["title"]: t for t in en_snap["tasks"]}
        self.assertIn("Life · 7-Day Tokyo & Kyoto Trip", en_by_title)
        en_life = en_by_title["Life · 7-Day Tokyo & Kyoto Trip"]
        self.assertEqual(sw_en["selected_task_id"], en_life["id"])
        self.assertTrue(en_life["pinned"])

        # EN Dev workspace must be isolated from Roots/PROJECT_MAP.md and contain zero CJK characters.
        en_dev = en_by_title["Contexts · macOS Desktop"]
        cjk_re = re.compile(r"[\u4e00-\u9fff]")
        self.assertIsNone(cjk_re.search(en_dev["title"]))
        self.assertIsNone(cjk_re.search(en_dev.get("map_summary") or ""))
        for m in en_dev.get("memories", []):
            self.assertIsNone(cjk_re.search(m.get("content") or ""))
        for step in (en_dev.get("workspace_map") or {}).get("next_steps", []):
            self.assertIsNone(cjk_re.search(step))

        # Switch back EN -> ZH keeping the Life project selected and pinned.
        sw_zh = contexts_bridge._switch_demo_language(demo_home, "zh", selected_task_id=en_life["id"])
        self.assertEqual(sw_zh["lang"], "zh")
        zh_snap = sw_zh["snapshot"]
        self.assertEqual(len(zh_snap["tasks"]), 4)
        zh_by_title = {t["title"]: t for t in zh_snap["tasks"]}
        self.assertIn("生活 · 东京京都七日行", zh_by_title)
        zh_life = zh_by_title["生活 · 东京京都七日行"]
        self.assertEqual(sw_zh["selected_task_id"], zh_life["id"])
        self.assertTrue(zh_life["pinned"])

    def test_explicit_workspace_refresh_reindexes_edited_source(self) -> None:
        ws = self.root / "edited_workspace"
        ws.mkdir()
        source = ws / "source.md"
        source.write_text("Old revision marker", encoding="utf-8")
        task = store.create_task(self.home, title="Workspace", workspace_path=str(ws), auto_index=True)
        old_item_id = task["items"][0]["id"]

        source.write_text("New revision marker", encoding="utf-8")
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            code = contexts_bridge.main(["--home", str(self.home), "workspace-refresh", "--task-id", task["id"]])
        self.assertEqual(code, 0)
        self.assertTrue(json.loads(output.getvalue())["ok"])
        self.assertEqual(store.search_contexts(self.home, "Old revision"), [])
        self.assertEqual(store.search_contexts(self.home, "New revision")[0]["item_id"], old_item_id)

    def test_workspace_index_preserves_preexisting_vaults(self) -> None:
        scratch = self.root
        ws = scratch / "protected_workspace"
        ws.mkdir()
        external = scratch / "external"
        external.mkdir()
        original = external / "untouched.md"
        original.write_text("local document", encoding="utf-8")
        linked_file = external / "materials" / "active" / "manual.md"
        linked_file.parent.mkdir(parents=True)
        linked_file.symlink_to(original)
        vault = ws / ".contexts"
        vault.symlink_to(external, target_is_directory=True)
        task = store.create_task(self.home, title="Workspace", workspace_path=str(ws), auto_index=True)
        self.assertTrue(linked_file.is_symlink())
        self.assertFalse((external / "INDEX.md").exists())

        vault.unlink()
        vault.mkdir()
        index = vault / "INDEX.md"
        index.write_text("# User-written index\n", encoding="utf-8")
        store.sync_workspace_index(self.home, task["id"])
        self.assertEqual(index.read_text(encoding="utf-8"), "# User-written index\n")

if __name__ == "__main__":
    unittest.main()
