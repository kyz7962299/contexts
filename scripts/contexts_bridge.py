#!/usr/bin/env python3
"""Single-line JSON CLI bridge between Contexts.app (SwiftUI) and contexts_core."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import sys
import time

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from contexts_core import asr_engine
from contexts_core import collector
from contexts_core import demo
from contexts_core.demo import discover_sessions as _discover_demo_sessions
from contexts_core.demo import load_manifest as _load_demo_manifest
from contexts_core.demo import normalize_path as _norm_path
from contexts_core import session_scanner
from contexts_core import store


def _find_matching_item(task: dict, match_key: str) -> dict | None:
    target_norm = _norm_path(match_key)
    for it in task.get("items", []):
        p = str(it.get("path") or "")
        if _norm_path(p) == target_norm or it.get("title") == match_key or Path(p).name == match_key:
            return it
    return None


def _hydrate_demo_tasks(home: Path, created_task_ids: list[str], manifest: dict) -> None:
    scenarios_by_ws: dict[str, dict] = {}
    for sc in manifest.get("scenarios", []):
        if isinstance(sc, dict) and sc.get("workspace_path"):
            scenarios_by_ws[_norm_path(str(sc["workspace_path"]))] = sc
    if not scenarios_by_ws:
        return

    for tid in created_task_ids:
        state = store.load_state(home)
        _, task = store.find_scope(state, tid)
        if not task:
            continue
        ws_norm = _norm_path(str(task.get("workspace_path") or ""))
        sc = scenarios_by_ws.get(ws_norm)
        if not sc:
            continue
        if task.get("hydrated_demo"):
            continue

        desired_title = str(sc.get("title") or "").strip()
        if desired_title and task.get("title") != desired_title:
            store.update_task(home, tid, {"title": desired_title})

        # Ensure workspace directory files are indexed first before applying overrides & anchors.
        store.sync_workspace_index(home, tid)

        # Link any shared canonical files across sibling workspaces (highlights Linked Projects).
        existing_norms = {_norm_path(str(it.get("path") or "")) for it in task.get("items", [])}
        shared_paths = [
            str(p)
            for p in sc.get("shared_paths", [])
            if str(p).strip() and Path(str(p)).is_file() and _norm_path(str(p)) not in existing_norms
        ]
        if shared_paths:
            store.add_path_items(
                home,
                tid,
                shared_paths,
                respect_erased_blocklist=False,
                added_via="manual_drop",
            )

        # Apply status/star/note overrides to existing items.
        overrides = sc.get("item_overrides", []) if isinstance(sc.get("item_overrides"), list) else []
        for ov in overrides:
            if not isinstance(ov, dict):
                continue
            match_key = str(ov.get("match") or "").strip()
            if not match_key:
                continue
            cur_state = store.load_state(home)
            _, cur_task = store.find_scope(cur_state, tid)
            matched = _find_matching_item(cur_task or {}, match_key)
            if not matched:
                continue
            status = ov.get("status")
            note = ov.get("note")
            if status is not None or note is not None:
                default_action = "Loaded demo state" if str(manifest.get("lang") or "zh").startswith("en") else "载入演示状态"
                store.update_material(
                    home,
                    canonical_key=str(matched.get("canonical_key") or ""),
                    scope=tid,
                    item_id=matched["id"],
                    status=str(status) if status is not None else None,
                    note=str(note) if note is not None else None,
                    action=str(ov.get("action") or default_action),
                )
            if ov.get("starred") is True:
                store.toggle_material_star(
                    home,
                    canonical_key=str(matched.get("canonical_key") or ""),
                    item_id=matched["id"],
                    starred=True,
                )

        # Apply deterministic memories & optional goal shifts verified verbatim against real disk files.
        cur_state = store.load_state(home)
        _, cur_task = store.find_scope(cur_state, tid)
        map_summary = str(sc.get("map_summary") or "").strip()
        raw_memories = sc.get("memories", []) if isinstance(sc.get("memories"), list) else []

        # Pass 1: seed any superseded predecessor thoughts so Goal Shifts render Before -> After.
        superseded_ids_by_idx: dict[int, str] = {}
        for idx, mem_spec in enumerate(raw_memories):
            if not isinstance(mem_spec, dict):
                continue
            old_text = str(mem_spec.get("supersedes_content") or "").strip()
            if not old_text:
                continue
            res_old = collector.apply_collect_payload(
                home,
                tid,
                {"add_memories": [{"content": old_text, "pinned": False}]},
                strict_quotes=False,
            )
            if res_old.get("added_memories", 0) > 0:
                latest_state = store.load_state(home)
                _, latest_task = store.find_scope(latest_state, tid)
                if latest_task and latest_task.get("memories"):
                    superseded_ids_by_idx[idx] = latest_task["memories"][0]["id"]

        # Pass 2: collect final anchored memories & map summary.
        final_memories: list[dict] = []
        final_anchors: list[dict] = []
        cur_state = store.load_state(home)
        _, cur_task = store.find_scope(cur_state, tid)
        for idx, mem_spec in enumerate(raw_memories):
            if not isinstance(mem_spec, dict):
                continue
            content = str(mem_spec.get("content") or "").strip()
            if not content:
                continue
            entry: dict = {
                "content": content,
                "title": mem_spec.get("title"),
                "pinned": bool(mem_spec.get("pinned", idx == 0)),
            }
            if idx in superseded_ids_by_idx:
                entry["supersedes_ids"] = [superseded_ids_by_idx[idx]]
            anchor_match = str(mem_spec.get("match") or "").strip()
            quote = str(mem_spec.get("quote") or "").strip()
            matched_item = _find_matching_item(cur_task or {}, anchor_match) if anchor_match else None
            if matched_item and quote:
                entry["item_id"] = matched_item["id"]
                entry["quote"] = quote
                if mem_spec.get("locator"):
                    entry["locator"] = str(mem_spec["locator"])
                final_anchors.append({
                    "label": matched_item["title"],
                    "item_id": matched_item["id"],
                    "locator": str(mem_spec.get("locator") or "L1"),
                    "quote": quote,
                })
            final_memories.append(entry)

        if map_summary or final_memories:
            collect_payload: dict = {}
            if map_summary:
                collect_payload["map_summary"] = map_summary
            if final_anchors:
                collect_payload["map_anchors"] = final_anchors
            if final_memories:
                collect_payload["add_memories"] = final_memories
            collector.apply_collect_payload(home, tid, collect_payload, strict_quotes=True)

        # Record multi-agent handoff / collaboration activities.
        activities = sc.get("activities", []) if isinstance(sc.get("activities"), list) else []
        for act in activities:
            if not isinstance(act, dict):
                continue
            store.record_activity(
                home,
                command=str(act.get("command") or "context"),
                scope=tid,
                summary=str(act.get("summary") or ""),
                client=str(act.get("client") or "Codex"),
            )

        with store.state_lock(home):
            st = store.load_state(home)
            _, target_task = store.find_scope(st, tid)
            if target_task:
                target_task["hydrated_demo"] = True
                target_task["demo_key"] = str(sc.get("key") or "")
                store.save_state(home, st)

        store.sync_workspace_index(home, tid)


def _switch_demo_language(home: Path, target_lang: str, selected_task_id: str = "") -> dict:
    lang = "en" if str(target_lang or "").strip().lower().startswith("en") else "zh"
    manifest = _load_demo_manifest(home)
    if manifest is None:
        raise ValueError("Demo mode is not active")

    if manifest.get("version") == 3 and manifest.get("lang") == lang:
        return {"ok": True, "lang": lang, "selected_task_id": selected_task_id,
                "snapshot": store.build_snapshot(home)}

    previous_scenarios = manifest.get("scenarios_by_lang")
    if not isinstance(previous_scenarios, dict):
        previous_scenarios = {manifest.get("lang", "zh"): manifest["scenarios"]}
    if manifest.get("version") != 3 or lang not in previous_scenarios:
        from scripts import seed_beta_demo

        manifest = seed_beta_demo.materialize_demo_workspaces(home / "demo-workspaces", lang=lang)

    target_scenarios = manifest["scenarios_by_lang"][lang]
    manifest = {**manifest, "lang": lang}
    manifest["scenarios"] = target_scenarios
    manifest["generated_at"] = store.now_iso()

    state = store.load_state(home)
    target_by_key = {str(sc.get("key") or ""): sc for sc in target_scenarios if isinstance(sc, dict)}
    ws_to_key: dict[str, str] = {}
    for sc_list in previous_scenarios.values():
        if not isinstance(sc_list, list):
            continue
        for sc in sc_list:
            if isinstance(sc, dict) and sc.get("workspace_path") and sc.get("key"):
                ws_to_key[_norm_path(str(sc["workspace_path"]))] = str(sc["key"])

    imported_keys: list[str] = []
    pinned_keys: set[str] = set()
    replaced_ids: set[str] = set()
    selected_key = ""
    for t in state.get("tasks", []):
        if t.get("archived"):
            continue
        key = str(t.get("demo_key") or "").strip()
        if not key:
            key = ws_to_key.get(_norm_path(str(t.get("workspace_path") or "")), "")
        if key not in target_by_key:
            continue
        if key not in imported_keys:
            imported_keys.append(key)
        replaced_ids.add(t["id"])
        if t.get("pinned"):
            pinned_keys.add(key)
        if selected_task_id and t.get("id") == selected_task_id:
            selected_key = key

    if not selected_key and imported_keys:
        selected_key = imported_keys[0]

    chosen_scenarios = [target_by_key[k] for k in imported_keys]
    if not chosen_scenarios:
        demo.write_manifest(home, manifest)
        return {
            "ok": True,
            "lang": lang,
            "selected_task_id": selected_task_id,
            "snapshot": store.build_snapshot(home),
        }

    ws_entries = [
        {
            "title": sc["title"],
            "workspace_path": sc["workspace_path"],
            "session_paths": [s["path"] for s in sc.get("sessions", []) if isinstance(s, dict) and s.get("path")],
        }
        for sc in chosen_scenarios
    ]
    res = store.complete_onboarding(
        home,
        {"default_collect_mode": state["settings"].get("default_collect_mode", "manual"), "workspaces": ws_entries},
        reuse_existing=False,
    )
    created_ids = [t["id"] for t in res.get("created_tasks", []) if t.get("id")]
    try:
        if res["failures"]:
            raise RuntimeError("Could not index all demo workspaces")
        _hydrate_demo_tasks(home, created_ids, manifest)
    except Exception:
        for task_id in res["new_task_ids"]:
            store.delete_task(home, task_id)
        raise

    mapped_selected_id = selected_task_id if selected_task_id not in replaced_ids else ""
    with store.state_lock(home):
        st_after = store.load_state(home)
        # Keep the source-language state recoverable with its original item paths.
        archive = home / f"state.json.{store.new_id('demo-language')}.bak"
        archive_state = {**st_after, "tasks": [t for t in st_after["tasks"] if t["id"] not in created_ids]}
        archive.write_text(json.dumps(archive_state, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        st_after["tasks"] = [t for t in st_after["tasks"] if t["id"] not in replaced_ids]
        for t in st_after["tasks"]:
            if t["id"] not in created_ids:
                continue
            key = str(t.get("demo_key") or "")
            if key in pinned_keys:
                t["pinned"] = True
            if key and key == selected_key and not mapped_selected_id:
                mapped_selected_id = t["id"]
        store.save_state(home, st_after)

    for task_id in replaced_ids:
        store.delete_indexed_scope(home, task_id)
    demo.write_manifest(home, manifest)

    if not mapped_selected_id and created_ids:
        mapped_selected_id = created_ids[0]

    return {
        "ok": True,
        "lang": lang,
        "selected_task_id": mapped_selected_id,
        "snapshot": store.build_snapshot(home),
    }


def _find_enriched_task(snap: dict, task_id: str) -> dict | None:
    return next((t for t in snap.get("tasks", []) if t.get("id") == task_id), None)


_DEMO_SCENARIOS: dict[str, dict] = {
    "paidads": {
        "title": "示例 · Paid Ads 投放诊断",
        "map_summary": "BR Android 拉新大包放 10% AROP 灰度跑 Pangle vBidding，需先排查 PH 拉活匹配率跌破 25% 链路问题。\n后续复核 BR 实验组 CPnDAU 与 nROI 后再决定是否扩量。",
        "notes": [
            {
                "title": "12-11_Pangle灰度评审纪要.md",
                "text": "本周仅在 BR Android 拉新大包放 10% AROP 灰度跑 Pangle vBidding；PH 拉活人群匹配率从 27% 跌到 21%（低于 25% 基准），先查事件回传再调出价。",
                "note": "BR 10% 灰度控风险，PH 先查回传链路。",
                "status": "active",
                "starred": True,
                "quote": "BR Android 拉新大包放 10% AROP 灰度跑 Pangle vBidding",
                "memory": "BR Android 拉新仅放 10% AROP 灰度跑 Pangle vBidding；PH 匹配率跌至 21% 时先查事件回传，不盲目动出价。",
            },
            {
                "title": "旧版_拉美全托管扩量方案.md",
                "text": "原计划拉美五国全量切换黑盒并按 CPI 考核；12-11 评审已否决全量扩量，改为 BR 10% 灰度限流观察。",
                "note": "原拉美全量方案已在 12-11 评审后收窄为 BR 10% 灰度。",
                "status": "superseded",
                "starred": False,
                "quote": "",
                "memory": "",
            },
        ],
        "activity_summary": "整理示例 Paid Ads 诊断目标与 1 条关键判断",
    },
    "essay": {
        "title": "示例 · 本科毕业论文开题",
        "map_summary": "聚焦职业困境叙事剧情长片中的观众自我理解研究，采用定量内容分析与主题分析双路径。\n下一步按 8 部样本片完成抽样编码与信度检验。",
        "notes": [
            {
                "title": "开题答辩定稿纪要.md",
                "text": "最终确定研究问题为职业困境叙事剧情长片中的观众自我理解机制，样本覆盖 8 部影片与 160 个长评编码单元。",
                "note": "定稿采用定量内容分析 + 主题分析，8 部影片为最终样本。",
                "status": "active",
                "starred": True,
                "quote": "最终确定研究问题为职业困境叙事剧情长片中的观众自我理解机制",
                "memory": "论文最终选题锁定「职业困境叙事剧情长片中的观众自我理解」，采用 8 部影片双方法混合设计。",
            },
            {
                "title": "早期_单片讨论初稿.md",
                "text": "早期讨论仅聚焦单部影片个案分析，导师反馈样本覆盖面偏窄，建议改为多片类型研究。",
                "note": "单片方向已由 8 部影片多片设计替代。",
                "status": "superseded",
                "starred": False,
                "quote": "",
                "memory": "",
            },
        ],
        "activity_summary": "整理示例论文开题目标与 1 条关键判断",
    },
}


def _seed_demo_scenario(home: Path, scenario: str) -> tuple[dict | None, dict]:
    spec = _DEMO_SCENARIOS.get(scenario.strip().lower()) or _DEMO_SCENARIOS["paidads"]
    store.complete_onboarding(home, {"default_collect_mode": "manual"})
    task = store.create_task(home, title=spec["title"], workspace_path="")
    tid = task["id"]

    anchor_item_id = ""
    anchor_quote = ""
    anchor_title = ""
    memory_text = ""

    for note_spec in spec["notes"]:
        item = store.add_paste_item(
            home,
            tid,
            text=note_spec["text"],
            title=note_spec["title"],
        )
        store.update_material(
            home,
            canonical_key=str(item.get("canonical_key") or ""),
            scope=tid,
            item_id=item["id"],
            task_ids=[tid],
            status=note_spec["status"],
            note=note_spec["note"],
            action="载入示例预设",
        )
        if note_spec["starred"]:
            store.toggle_material_star(
                home,
                canonical_key=str(item.get("canonical_key") or ""),
                item_id=item["id"],
                starred=True,
            )
        if note_spec["quote"] and not anchor_item_id:
            anchor_item_id = item["id"]
            anchor_quote = note_spec["quote"]
            anchor_title = note_spec["title"]
            memory_text = note_spec["memory"]

    memories_payload = []
    anchors_payload = []
    if anchor_item_id and anchor_quote:
        anchors_payload.append({
            "label": anchor_title,
            "item_id": anchor_item_id,
            "locator": "L1",
            "quote": anchor_quote,
        })
        memories_payload.append({
            "content": memory_text,
            "item_id": anchor_item_id,
            "locator": "L1",
            "quote": anchor_quote,
            "pinned": True,
        })

    collector.apply_collect_payload(home, tid, {
        "map_summary": spec["map_summary"],
        "map_anchors": anchors_payload,
        "add_memories": memories_payload,
    })
    store.record_activity(
        home,
        command="collect",
        scope=tid,
        summary=spec["activity_summary"],
        client="Codex",
    )
    snap = store.build_snapshot(home)
    return _find_enriched_task(snap, tid), snap


def _complete_onboarding(home: Path, payload: dict, stream: bool) -> dict:
    # Keep stdout a single JSON response. Only indices, phases and counts cross the progress pipe.
    timings: list[dict] = []
    started = time.monotonic()

    def advance(event: dict) -> None:
        nonlocal started
        # In-stage counts must not split the diagnostic timer for that stage.
        if "done" not in event:
            now = time.monotonic()
            if timings:
                timings[-1]["duration_ms"] = round((now - started) * 1000)
            started = now
            timings.append(event.copy())
        if stream:
            print(json.dumps(event), file=sys.stderr, flush=True)

    res = store.complete_onboarding(home, payload, progress=advance if stream else None)
    created_ids = [t["id"] for t in res["created_tasks"]]
    advance({"index": -1, "stage": "snapshot", "completed": len(created_ids)})
    try:
        manifest = _load_demo_manifest(home)
        if manifest is not None and created_ids:
            _hydrate_demo_tasks(home, created_ids, manifest)
        snap = store.build_snapshot(home)
    except Exception as exc:
        timings[-1]["error"] = type(exc).__name__
        raise
    finally:
        timings[-1]["duration_ms"] = round((time.monotonic() - started) * 1000)
        if stream:
            report = {"stages": timings, "failures": res["failures"], "warnings": res["warnings"]}
            try:
                (home / "onboarding-timings.json").write_text(json.dumps(report), encoding="utf-8")
            except OSError:
                pass  # Diagnostics must not fail a completed import.
    enriched = [t for tid in created_ids if (t := _find_enriched_task(snap, tid)) is not None]
    return {"ok": True, "created_tasks": enriched, "failures": res["failures"],
            "warnings": res["warnings"], "snapshot": snap}


def _emit(payload: dict) -> int:
    sys.stdout.write(json.dumps(payload, ensure_ascii=False, separators=(",", ":")) + "\n")
    sys.stdout.flush()
    return 0


def _collect_linked_paths(home: Path) -> set[str]:
    state = store.load_state(home)
    linked: set[str] = set()
    for it in state.get("global_stream", []):
        if it.get("path"):
            linked.add(str(it["path"]))
    for task in state.get("tasks", []):
        for it in task.get("items", []):
            if it.get("path"):
                linked.add(str(it["path"]))
    return linked


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="contexts_bridge.py")
    parser.add_argument("--home", default=None, help="Contexts data directory (defaults to CONTEXTS_HOME or ~/.contexts)")
    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("snapshot")

    p_disc = sub.add_parser("discover-sessions")
    p_disc.add_argument("--query", default="")
    p_disc.add_argument("--provider", default="")
    p_disc.add_argument("--providers", default="")
    p_disc.add_argument("--limit", type=int, default=120)

    p_onb = sub.add_parser("complete-onboarding")
    p_onb.add_argument("--payload-json", required=True)
    p_onb.add_argument("--progress", action="store_true")

    p_tcreate = sub.add_parser("task-create")
    p_tcreate.add_argument("--title", required=True)
    p_tcreate.add_argument("--workspace-path", default="")
    p_tcreate.add_argument("--collect-mode", default="inherit")

    p_wref = sub.add_parser("workspace-refresh")
    p_wref.add_argument("--task-id", default="")

    p_tupd = sub.add_parser("task-update")
    p_tupd.add_argument("--task-id", required=True)
    p_tupd.add_argument("--payload-json", required=True)
    p_tupd.add_argument("--pin-only", action="store_true")

    p_tdel = sub.add_parser("task-delete")
    p_tdel.add_argument("--task-id", required=True)

    p_iadd = sub.add_parser("items-add")
    p_iadd.add_argument("--scope", required=True)
    p_iadd.add_argument("--paths-json", required=True)

    p_slink = sub.add_parser("sessions-link")
    p_slink.add_argument("--scope", required=True)
    p_slink.add_argument("--sessions-json", required=True)

    p_paste = sub.add_parser("paste-add")
    p_paste.add_argument("--scope", required=True)
    p_paste.add_argument("--text", default="")
    p_paste.add_argument("--text-stdin", action="store_true")
    p_paste.add_argument("--image-path", default="")
    p_paste.add_argument("--title", default="")

    p_iupd = sub.add_parser("item-update")
    p_iupd.add_argument("--scope", required=True)
    p_iupd.add_argument("--item-id", required=True)
    p_iupd.add_argument("--payload-json", required=True)

    p_idel = sub.add_parser("item-remove")
    p_idel.add_argument("--scope", required=True)
    p_idel.add_argument("--item-id", required=True)

    p_matedit = sub.add_parser("material-update")
    p_matedit.add_argument("--canonical-key", default="")
    p_matedit.add_argument("--scope", default="")
    p_matedit.add_argument("--item-id", default="")
    p_matedit.add_argument("--payload-json", required=True)

    p_matstar = sub.add_parser("material-star")
    p_matstar.add_argument("--canonical-key", default="")
    p_matstar.add_argument("--item-id", default="")
    p_matstar.add_argument("--starred", required=True)

    p_materase_prev = sub.add_parser("material-erase-preview")
    p_materase_prev.add_argument("--canonical-key", default="")
    p_materase_prev.add_argument("--item-id", default="")
    p_materase_prev.add_argument("--extra-terms-json", default="[]")

    p_materase = sub.add_parser("material-erase")
    p_materase.add_argument("--canonical-key", default="")
    p_materase.add_argument("--item-id", default="")
    p_materase.add_argument("--remove-map-matches", action="store_true")
    p_materase.add_argument("--extra-terms-json", default="[]")

    p_prune = sub.add_parser("prune-missing")
    p_prune.add_argument("--scope", required=True)

    p_read = sub.add_parser("read-item")
    p_read.add_argument("--scope", required=True)
    p_read.add_argument("--item-id", required=True)
    p_read.add_argument("--subpath", default="")

    p_madd = sub.add_parser("memory-add")
    p_madd.add_argument("--scope", required=True)
    p_madd.add_argument("--content", required=True)
    p_madd.add_argument("--title", default="")
    p_madd.add_argument("--pinned", action="store_true")

    p_mupd = sub.add_parser("memory-update")
    p_mupd.add_argument("--scope", required=True)
    p_mupd.add_argument("--memory-id", required=True)
    p_mupd.add_argument("--payload-json", required=True)

    p_mdel = sub.add_parser("memory-delete")
    p_mdel.add_argument("--scope", required=True)
    p_mdel.add_argument("--memory-id", required=True)

    p_search = sub.add_parser("search")
    p_search.add_argument("--query", required=True)
    p_search.add_argument("--scope", default="")

    p_supd = sub.add_parser("settings-update")
    p_supd.add_argument("--payload-json", required=True)

    sub.add_parser("asr-status")

    p_asr_tr = sub.add_parser("asr-transcribe")
    p_asr_tr.add_argument("--scope", required=True)
    p_asr_tr.add_argument("--item-id", required=True)

    p_asr_exp = sub.add_parser("asr-export-txt")
    p_asr_exp.add_argument("--scope", required=True)
    p_asr_exp.add_argument("--item-id", required=True)
    p_asr_exp.add_argument("--dest", required=True)

    p_demo = sub.add_parser("seed-demo-scenario")
    p_demo.add_argument("--scenario", default="paidads")

    p_demo_lang = sub.add_parser("demo-switch-lang")
    p_demo_lang.add_argument("--lang", required=True, choices=["zh", "en"])
    p_demo_lang.add_argument("--selected-task-id", default="")

    sub.add_parser("reset-onboarding")
    sub.add_parser("factory-reset")

    args = parser.parse_args(argv)
    try:
        home = store.resolve_home(args.home)
        cmd = args.command
        if cmd == "snapshot":
            return _emit(store.build_snapshot(home, refresh_map_indexes=True))

        if cmd == "discover-sessions":
            linked = _collect_linked_paths(home)
            manifest = _load_demo_manifest(home)
            prov_list = [p.strip().lower() for p in args.providers.split(",") if p.strip()]
            if manifest is not None:
                res = _discover_demo_sessions(
                    manifest, linked, query=args.query, provider=args.provider,
                    providers=prov_list, limit=args.limit,
                )
                return _emit({"ok": True, **res})
            res = session_scanner.discover_sessions(
                query=args.query,
                provider=args.provider,
                providers=prov_list or None,
                limit=args.limit,
                linked_paths=linked,
            )
            return _emit({"ok": True, **res})

        if cmd == "complete-onboarding":
            return _emit(_complete_onboarding(home, json.loads(args.payload_json), args.progress))

        if cmd == "seed-demo-scenario":
            task, snap = _seed_demo_scenario(home, args.scenario)
            return _emit({"ok": True, "task": task, "snapshot": snap})

        if cmd == "demo-switch-lang":
            return _emit(_switch_demo_language(home, args.lang, args.selected_task_id))

        if cmd == "task-create":
            task = store.create_task(
                home,
                title=args.title,
                workspace_path=args.workspace_path,
                collect_mode=args.collect_mode,
                auto_index=True,
            )
            manifest = _load_demo_manifest(home)
            if manifest is not None and task.get("id"):
                _hydrate_demo_tasks(home, [task["id"]], manifest)
            snap = store.build_snapshot(home)
            return _emit({"ok": True, "task": _find_enriched_task(snap, task["id"]), "snapshot": snap})

        if cmd == "workspace-refresh":
            target_id = str(args.task_id or "").strip()
            added_total = 0
            if target_id:
                res = store.sync_workspace_index(home, target_id, refresh_existing=True)
                added_total += int(res.get("added_count", 0))
            else:
                state = store.load_state(home)
                for t in state.get("tasks", []):
                    if not t.get("archived") and str(t.get("workspace_path") or "").strip():
                        res = store.sync_workspace_index(home, t["id"], refresh_existing=True)
                        added_total += int(res.get("added_count", 0))
            if added_total > 0:
                store.record_activity(
                    home,
                    command="collect",
                    scope=target_id or "global",
                    summary=f"扫描并同步 {added_total} 份工作区资料",
                    client="Desktop",
                )
            return _emit({"ok": True, "added_count": added_total, "snapshot": store.build_snapshot(home)})

        if cmd == "task-update":
            payload = json.loads(args.payload_json)
            if args.pin_only and (set(payload) != {"pinned"} or not isinstance(payload["pinned"], bool)):
                raise ValueError("--pin-only requires a single boolean pinned field")
            task = store.update_task(home, args.task_id, payload)
            if args.pin_only:
                return _emit({"ok": True, "pinned": task["pinned"], "revision": task["pin_revision"]})
            snap = store.build_snapshot(home)
            return _emit({"ok": True, "task": _find_enriched_task(snap, task["id"]), "snapshot": snap})

        if cmd == "task-delete":
            store.delete_task(home, args.task_id)
            return _emit({"ok": True, "snapshot": store.build_snapshot(home)})

        if cmd == "items-add":
            paths = json.loads(args.paths_json)
            added = store.add_path_items(home, args.scope, paths, respect_erased_blocklist=False, added_via="manual_drop")
            if added:
                store.record_activity(home, command="add", scope=args.scope, summary=f"加入 {len(added)} 份资料", client="Desktop")
            return _emit({"ok": True, "added_count": len(added), "items": added, "snapshot": store.build_snapshot(home)})

        if cmd == "sessions-link":
            sessions = json.loads(args.sessions_json)
            added = store.add_sessions(home, args.scope, sessions)
            if added:
                store.record_activity(home, command="link-session", scope=args.scope, summary=f"关联 {len(added)} 场会话", client="Desktop")
            return _emit({"ok": True, "added_count": len(added), "items": added, "snapshot": store.build_snapshot(home)})

        if cmd == "paste-add":
            text = sys.stdin.read() if args.text_stdin else args.text
            item = store.add_paste_item(
                home,
                args.scope,
                text=text,
                image_path=args.image_path,
                title=args.title,
            )
            store.record_activity(home, command="paste", scope=args.scope, summary=f"存入粘贴「{item.get('title', '')}」", item_id=item["id"], item_title=str(item.get("title") or ""), client="Desktop")
            return _emit({"ok": True, "item": item, "snapshot": store.build_snapshot(home)})

        if cmd == "item-update":
            payload = json.loads(args.payload_json)
            item = store.update_item(home, args.scope, args.item_id, payload)
            return _emit({"ok": True, "item": item, "snapshot": store.build_snapshot(home)})

        if cmd == "item-remove":
            store.remove_item(home, args.scope, args.item_id)
            return _emit({"ok": True, "snapshot": store.build_snapshot(home)})

        if cmd == "material-update":
            payload = json.loads(args.payload_json)
            store.update_material(
                home,
                canonical_key=args.canonical_key,
                scope=args.scope,
                item_id=args.item_id,
                task_ids=payload.get("task_ids"),
                status=payload.get("status"),
                note=payload.get("note"),
                action=str(payload.get("action") or ""),
            )
            return _emit({"ok": True, "snapshot": store.build_snapshot(home)})

        if cmd == "material-star":
            starred = str(args.starred).strip().lower() in ("1", "true", "yes")
            store.toggle_material_star(
                home,
                canonical_key=args.canonical_key,
                item_id=args.item_id,
                starred=starred,
            )
            return _emit({"ok": True, "snapshot": store.build_snapshot(home)})

        if cmd == "material-erase-preview":
            extra = json.loads(args.extra_terms_json)
            res = store.preview_private_erase(
                home,
                canonical_key=args.canonical_key,
                item_id=args.item_id,
                extra_terms=extra if isinstance(extra, list) else [],
            )
            return _emit(res)

        if cmd == "material-erase":
            extra = json.loads(args.extra_terms_json)
            res = store.erase_material(
                home,
                canonical_key=args.canonical_key,
                item_id=args.item_id,
                remove_map_matches=bool(args.remove_map_matches),
                extra_terms=extra if isinstance(extra, list) else [],
            )
            return _emit({"ok": True, **res, "snapshot": store.build_snapshot(home)})

        if cmd == "prune-missing":
            removed = store.prune_missing_items(home, args.scope)
            return _emit({"ok": True, "removed_count": removed, "snapshot": store.build_snapshot(home)})

        if cmd == "read-item":
            return _emit(store.read_item_payload(home, args.scope, args.item_id, subpath=args.subpath))

        if cmd == "memory-add":
            mem = store.add_memory(home, args.scope, content=args.content, title=args.title, pinned=args.pinned)
            return _emit({"ok": True, "memory": mem, "snapshot": store.build_snapshot(home)})

        if cmd == "memory-update":
            payload = json.loads(args.payload_json)
            mem = store.update_memory(home, args.scope, args.memory_id, payload)
            return _emit({"ok": True, "memory": mem, "snapshot": store.build_snapshot(home)})

        if cmd == "memory-delete":
            store.delete_memory(home, args.scope, args.memory_id)
            return _emit({"ok": True, "snapshot": store.build_snapshot(home)})

        if cmd == "search":
            hits = store.search_contexts(home, args.query, scope=args.scope)
            return _emit({"ok": True, "hits": hits})

        if cmd == "settings-update":
            payload = json.loads(args.payload_json)
            settings = store.update_settings(home, payload)
            return _emit({"ok": True, "settings": settings, "snapshot": store.build_snapshot(home)})

        if cmd == "asr-status":
            state = store.load_state(home)
            return _emit({"ok": True, "asr_status": asr_engine.asr_status(state["settings"])})

        if cmd == "asr-transcribe":
            res = store.transcribe_audio_item(home, args.scope, args.item_id)
            return _emit({**res, "snapshot": store.build_snapshot(home)})

        if cmd == "asr-export-txt":
            dest = store.export_audio_transcript(home, args.scope, args.item_id, args.dest)
            return _emit({"ok": True, "exported_path": dest})

        if cmd == "reset-onboarding":
            store.reset_onboarding(home)
            return _emit({"ok": True, "snapshot": store.build_snapshot(home)})

        if cmd == "factory-reset":
            store.factory_reset(home)
            return _emit({"ok": True})

    except Exception as exc:
        return _emit({"ok": False, "error": str(exc)})

    return _emit({"ok": False, "error": "Unknown command"})


if __name__ == "__main__":
    raise SystemExit(main())
