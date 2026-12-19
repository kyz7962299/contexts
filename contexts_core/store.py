"""Atomic JSON state, pure read-only reference tracking, pastes/transcripts, and SQLite FTS5 search."""
from __future__ import annotations

from collections.abc import Callable
from contextlib import closing, contextmanager
from datetime import datetime, timezone
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import uuid

from contexts_core import asr_engine
from contexts_core import demo
from contexts_core import denoiser
from contexts_core import evidence
from contexts_core import map_parser
from contexts_core import session_analytics
from contexts_core import workspace_index


def now_iso() -> str:
    return datetime.now(tz=timezone.utc).isoformat()


def new_id(prefix: str) -> str:
    return f"{prefix}_{uuid.uuid4().hex[:10]}"


def resolve_home(explicit: str | None = None) -> Path:
    raw = explicit or os.environ.get("CONTEXTS_HOME") or "~/.contexts"
    home = demo.active_home(Path(raw).expanduser().resolve())
    home.mkdir(parents=True, exist_ok=True)
    (home / "pastes").mkdir(exist_ok=True)
    (home / "transcripts").mkdir(exist_ok=True)
    return home


def default_state() -> dict:
    return {
        "schema_version": 1,
        "onboarding_completed": False,
        "settings": {
            "default_collect_mode": "manual",
            "auto_organize_mode": "on_session",
            "auto_organize_interval_hours": 24,
            "asr": {
                "mode": "builtin_local",
                "local_model": "sense-voice-int8",
                "custom_command": "",
            },
        },
        "global_map": {"summary": "", "updated_at": "", "anchors": []},
        "global_memories": [],
        "global_stream": [],
        "global_dirty_since_collect": False,
        "erased_path_hashes": [],
        "tasks": [],
    }


def path_hash(path_str: str) -> str:
    clean = str(path_str or "").strip()
    if not clean:
        return ""
    return hashlib.sha256(clean.encode("utf-8")).hexdigest()


def detect_client_name() -> str:
    env = os.environ
    if env.get("CODEX_THREAD_ID") or env.get("CODEX_SANDBOX") or env.get("CODEX_CI") or env.get("CODEX_HOME"):
        return "Codex"
    if env.get("CLAUDECODE") or env.get("CLAUDE_CODE") or env.get("CLAUDE_CODE_ENTRYPOINT"):
        return "Claude Code"
    if env.get("ANTIGRAVITY_CLI") or env.get("ANTIGRAVITY_CONVERSATION_ID") or env.get("AGY_CLI"):
        return "Antigravity"
    if env.get("PI_SESSION") or env.get("PI_CODING_AGENT"):
        return "Pi"

    try:
        pid = os.getppid()
        for _ in range(8):
            if pid <= 1:
                break
            proc = subprocess.run(
                ["/bin/ps", "-o", "ppid=,args=", "-p", str(pid)],
                capture_output=True,
                text=True,
                timeout=0.3,
            )
            if proc.returncode != 0:
                break
            line = proc.stdout.strip()
            if not line:
                break
            parts = line.split(None, 1)
            try:
                next_pid = int(parts[0])
            except ValueError:
                break
            cmd = (parts[1] if len(parts) > 1 else "").lower()
            tokens = cmd.split()
            exe_name = Path(tokens[0]).name if tokens else ""
            if exe_name == "codex" or "codex-cli" in cmd or "/codex/" in cmd or "openai-codex" in cmd:
                return "Codex"
            if exe_name == "claude" or "claude-code" in cmd or "/.local/share/claude/" in cmd:
                return "Claude Code"
            if exe_name in ("agy", "antigravity") or "antigravity" in cmd:
                return "Antigravity"
            if exe_name == "pi" or "pi-coding-agent" in cmd or "/.pi/" in cmd:
                return "Pi"
            if next_pid == pid:
                break
            pid = next_pid
    except Exception:
        pass
    return "终端"


def record_activity(
    home: Path,
    *,
    command: str,
    scope: str = "",
    task_title: str = "",
    summary: str = "",
    query: str = "",
    item_id: str = "",
    item_title: str = "",
    hit_count: int = 0,
    client: str = "",
) -> dict:
    resolved_title = task_title
    if not resolved_title and scope and scope != "global":
        try:
            st = load_state(home)
            resolved_title = next((t.get("title", "") for t in st.get("tasks", []) if t.get("id") == scope), "")
        except Exception:
            resolved_title = ""
    elif scope == "global" and not resolved_title:
        resolved_title = "未关联"

    run_id = os.environ.get("CONTEXTS_ORGANIZE_RUN_ID", "")
    resolved_client = client or os.environ.get("CONTEXTS_ORGANIZE_CLIENT") or detect_client_name()
    entry = {
        "id": new_id("act"),
        "at": now_iso(),
        "command": command,
        "scope": scope,
        "task_title": resolved_title,
        "summary": summary or command,
        "query": query,
        "item_id": item_id,
        "item_title": item_title,
        "hit_count": int(hit_count),
        "client": resolved_client,
        **({"run_id": run_id} if run_id else {}),
    }
    act_path = home / "activity.jsonl"
    lock_path = home / "activity.lock"
    with lock_path.open("a+", encoding="utf-8") as fh:
        fcntl.flock(fh.fileno(), fcntl.LOCK_EX)
        try:
            lines: list[str] = []
            if act_path.is_file():
                lines = [ln for ln in act_path.read_text(encoding="utf-8", errors="ignore").splitlines() if ln.strip()]
            lines.append(json.dumps(entry, ensure_ascii=False, separators=(",", ":")))
            if len(lines) > 220:
                lines = lines[-150:]
            tmp = home / f"activity.jsonl.tmp.{os.getpid()}"
            tmp.write_text("\n".join(lines) + "\n", encoding="utf-8")
            os.replace(tmp, act_path)
        finally:
            fcntl.flock(fh.fileno(), fcntl.LOCK_UN)

    # Permanently increment task ctx_call_count when an external Agent calls ctx (never while holding activity.lock)
    if resolved_client != "Desktop" and scope and scope != "global":
        try:
            with state_lock(home):
                latest = load_state(home)
                target = next((t for t in latest.get("tasks", []) if t.get("id") == scope), None)
                if target is not None:
                    target["ctx_call_count"] = int(target.get("ctx_call_count", 0)) + 1
                    save_state(home, latest)
        except Exception:
            pass
    return entry


def _count_activity_ctx_calls(home: Path) -> dict[str, int]:
    act_path = home / "activity.jsonl"
    if not act_path.is_file():
        return {}
    counts: dict[str, int] = {}
    try:
        for ln in act_path.read_text(encoding="utf-8", errors="ignore").splitlines():
            ln = ln.strip()
            if not ln:
                continue
            try:
                obj = json.loads(ln)
            except ValueError:
                continue
            if not isinstance(obj, dict):
                continue
            scope = str(obj.get("scope") or "").strip()
            client = str(obj.get("client") or "").strip()
            if scope and scope != "global" and client != "Desktop":
                counts[scope] = counts.get(scope, 0) + 1
    except OSError:
        return {}
    return counts


def load_recent_activities(home: Path, limit: int = 20) -> list[dict]:
    act_path = home / "activity.jsonl"
    if not act_path.is_file():
        return []
    try:
        raw_lines = [ln for ln in act_path.read_text(encoding="utf-8", errors="ignore").splitlines() if ln.strip()]
    except OSError:
        return []
    entries: list[dict] = []
    for ln in reversed(raw_lines):
        try:
            obj = json.loads(ln)
            if isinstance(obj, dict) and obj.get("at"):
                entries.append(obj)
        except ValueError:
            continue
        if len(entries) >= limit:
            break
    return entries


@contextmanager
def state_lock(home: Path):
    lock_path = home / "state.lock"
    with lock_path.open("a+", encoding="utf-8") as fh:
        fcntl.flock(fh.fileno(), fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(fh.fileno(), fcntl.LOCK_UN)


def _deep_merge_defaults(loaded: dict, template: dict) -> dict:
    result = dict(template)
    for k, v in loaded.items():
        if isinstance(v, dict) and isinstance(result.get(k), dict):
            result[k] = _deep_merge_defaults(v, result[k])
        else:
            result[k] = v
    return result


def load_state(home: Path) -> dict:
    path = home / "state.json"
    if not path.is_file():
        return default_state()
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
        if not isinstance(raw, dict):
            return default_state()
        return _deep_merge_defaults(raw, default_state())
    except (OSError, ValueError):
        return default_state()


def save_state(home: Path, state: dict) -> None:
    path = home / "state.json"
    tmp = home / f"state.json.tmp.{os.getpid()}"
    payload = json.dumps(state, ensure_ascii=False, indent=2) + "\n"
    tmp.write_text(payload, encoding="utf-8")
    os.replace(tmp, path)


def _fts_connect(home: Path) -> sqlite3.Connection:
    db_path = home / "index.sqlite"
    conn = sqlite3.connect(str(db_path))
    conn.execute(
        "CREATE VIRTUAL TABLE IF NOT EXISTS fts_docs USING fts5("
        "scope_id UNINDEXED, item_id UNINDEXED, title, body, tokenize='unicode61')"
    )
    conn.execute(
        "CREATE TABLE IF NOT EXISTS session_stamps ("
        "scope_id TEXT, item_id TEXT, stamp TEXT, PRIMARY KEY(scope_id, item_id))"
    )
    return conn


def index_item_text(home: Path, scope_id: str, item: dict, extracted: dict | None = None) -> None:
    info = extracted if extracted is not None else denoiser.extract_for_index_and_collect(item)
    _index_text_batch(home, scope_id, [(item, info)])


def _index_text_batch(home: Path, scope_id: str, entries: list[tuple[dict, dict]]) -> None:
    with closing(_fts_connect(home)) as conn, conn:
        for item, info in entries:
            conn.execute("DELETE FROM fts_docs WHERE scope_id = ? AND item_id = ?", (scope_id, item["id"]))
            _insert_indexed_item(conn, scope_id, item, info)


INDEX_BODY_LIMIT = 500_000


def _update_index_labels(item: dict, info: dict) -> None:
    if info.get("session_title") and denoiser.needs_codex_title(item):
        item["title"] = info["session_title"]
        item["session_auto_title"] = info["session_title"]
    item["preview"] = info.get("preview", "")


def _insert_indexed_item(conn: sqlite3.Connection, scope_id: str, item: dict, info: dict) -> None:
    body = str(info.get("verbatim_text") or "")
    if item.get("kind") == "session":
        # The stamp must describe what was read, not a later append at commit time.
        conn.execute(
            "INSERT OR REPLACE INTO session_stamps VALUES (?, ?, ?)",
            (scope_id, item["id"], info.get("session_index_stamp", "")),
        )
    else:
        body = body[:INDEX_BODY_LIMIT]
    title = str(item.get("title") or "")
    if info.get("exists", True) and (title or body):
        conn.execute(
            "INSERT INTO fts_docs (scope_id, item_id, title, body) VALUES (?, ?, ?, ?)",
            (scope_id, item["id"], title, body),
        )


def refresh_collected_items(home: Path, scope: str, items: list[dict], extracted: dict[str, dict]) -> None:
    """Reuse quote verification's source reads. Only replace changed FTS rows in this scope."""
    pending = {it["id"]: it for it in items if it["id"] in extracted}
    if not pending:
        return
    for iid, item in pending.items():
        _update_index_labels(item, extracted[iid])
    with closing(_fts_connect(home)) as conn, conn:
        stale = []
        for rowid, iid, title, body in conn.execute(
            "SELECT rowid, item_id, title, body FROM fts_docs WHERE scope_id = ?", (scope,)
        ):
            if iid not in pending:
                continue
            info = extracted[iid]
            if info["exists"] and str(pending[iid].get("title") or "") == title and info["verbatim_text"] == body:
                del pending[iid]
            else:
                stale.append((rowid,))
        if stale:
            conn.executemany("DELETE FROM fts_docs WHERE rowid = ?", stale)
        for iid, item in pending.items():
            _insert_indexed_item(conn, scope, item, extracted[iid])


def rebuild_search_index(home: Path, state: dict) -> None:
    """Recreate derived search rows from the given state, including global materials."""
    with closing(_fts_connect(home)) as conn, conn:
        conn.execute("DELETE FROM fts_docs")
        conn.execute("DELETE FROM session_stamps")
        scopes = [("global", state.get("global_stream", []))]
        scopes.extend((t["id"], t.get("items", [])) for t in state.get("tasks", []))
        for scope_id, items in scopes:
            for item in items:
                info = denoiser.extract_for_index_and_collect(item)
                _insert_indexed_item(conn, scope_id, item, info)


def delete_indexed_item(home: Path, scope_id: str, item_id: str) -> None:
    conn = _fts_connect(home)
    try:
        conn.execute("DELETE FROM fts_docs WHERE scope_id = ? AND item_id = ?", (scope_id, item_id))
        conn.execute("DELETE FROM session_stamps WHERE scope_id = ? AND item_id = ?", (scope_id, item_id))
        conn.commit()
    finally:
        conn.close()


def delete_indexed_scope(home: Path, scope_id: str) -> None:
    conn = _fts_connect(home)
    try:
        conn.execute("DELETE FROM fts_docs WHERE scope_id = ?", (scope_id,))
        conn.execute("DELETE FROM session_stamps WHERE scope_id = ?", (scope_id,))
        conn.commit()
    finally:
        conn.close()


def _is_within(child: Path, parent: Path) -> bool:
    try:
        child.resolve().relative_to(parent.resolve())
        return True
    except ValueError:
        return False


def find_scope(state: dict, scope: str) -> tuple[str, dict | None]:
    if scope == "global":
        return "global", None
    for task in state.get("tasks", []):
        if task.get("id") == scope:
            return "task", task
    raise ValueError(f"Unknown scope/task: {scope}")


def _scope_items_list(state: dict, scope: str) -> list[dict]:
    kind, task = find_scope(state, scope)
    return state["global_stream"] if kind == "global" else task["items"]


def _scope_memories_list(state: dict, scope: str) -> list[dict]:
    kind, task = find_scope(state, scope)
    return state["global_memories"] if kind == "global" else task["memories"]


def canonical_key_for_item(item: dict) -> str:
    raw_ck = str(item.get("canonical_key") or "").strip()
    if raw_ck:
        return raw_ck
    raw_path = str(item.get("path") or "").strip()
    if raw_path:
        try:
            return str(Path(raw_path).expanduser().resolve())
        except OSError:
            return raw_path
    return str(item.get("id") or "")


def _source_label_for_item(item: dict) -> str:
    explicit = str(item.get("source_label") or "").strip()
    if explicit:
        return explicit
    kind = item.get("kind", "document")
    fmt = item.get("format", "txt")
    if kind == "paste":
        return "手动粘贴"
    if kind == "session":
        return session_analytics.PROVIDER_LABELS.get(fmt, fmt.title())
    path_str = str(item.get("path") or "")
    if "/obsidian/" in path_str.lower() or "iCloud~md~obsidian" in path_str:
        return "Obsidian"
    return "本地文件"


def _folder_label_for_item(item: dict) -> str:
    explicit = str(item.get("folder_label") or "").strip()
    if explicit:
        return explicit
    path_str = str(item.get("path") or "").strip()
    if not path_str:
        return "手动粘贴" if item.get("kind") == "paste" else _source_label_for_item(item)
    parent = str(Path(path_str).expanduser().parent)
    obs_prefix = str(Path.home() / "Library" / "Mobile Documents" / "iCloud~md~obsidian" / "Documents")
    if parent.startswith(obs_prefix):
        rel = parent[len(obs_prefix):].lstrip("/")
        return "Obsidian / " + rel.replace("/", " / ") if rel else "Obsidian"
    home_str = str(Path.home())
    if parent.startswith(home_str):
        rel = parent[len(home_str):].lstrip("/")
        return "~ / " + rel.replace("/", " / ") if rel else "~"
    return parent


def _default_revisions(item: dict, task_ids: list[str]) -> list[dict]:
    existing = item.get("revisions")
    if isinstance(existing, list) and existing:
        out: list[dict] = []
        for rev in existing:
            if not isinstance(rev, dict):
                continue
            out.append({
                "at": str(rev.get("at") or item.get("added_at") or now_iso()),
                "task_ids": list(rev.get("task_ids") if isinstance(rev.get("task_ids"), list) else task_ids),
                "note": str(rev.get("note") or ""),
                "status": str(rev.get("status") or "active"),
                "action": str(rev.get("action") or "接入原件"),
            })
        if out:
            return out
    added_at = str(item.get("added_at") or now_iso())
    note = str(item.get("note") or "")
    status = str(item.get("status") or "active")
    revs = [{
        "at": added_at,
        "task_ids": [],
        "note": "",
        "status": "active",
        "action": "接入原件",
    }]
    if task_ids or note or status != "active":
        revs.insert(0, {
            "at": added_at,
            "task_ids": list(task_ids),
            "note": note,
            "status": status,
            "action": "关联项目与记录依据",
        })
    return revs


def item_with_availability(item: dict) -> dict:
    hydrated = dict(item)
    kind = hydrated.get("kind", "document")
    path_str = str(hydrated.get("path") or "")
    path = Path(path_str).expanduser() if path_str else None
    try:
        if kind == "paste":
            hydrated["exists"] = bool(path.is_file()) if path else bool(hydrated.get("inline_text") is not None)
        else:
            hydrated["exists"] = bool(path and path.exists())
    except OSError:
        hydrated["exists"] = False

    if kind == "audio" and hydrated["exists"] and path:
        t_path = denoiser.resolve_audio_transcript_path(path, str(hydrated.get("transcript_path") or ""))
        hydrated["has_transcript"] = t_path is not None
        if t_path:
            hydrated["transcript_path"] = str(t_path)
    else:
        hydrated["has_transcript"] = bool(hydrated.get("has_transcript", False))
    return hydrated


def _hydrate_item(item: dict, *, task_ids_by_key: dict[str, list[str]] | None = None) -> dict:
    hydrated = item_with_availability(item)
    path = Path(hydrated["path"]).expanduser() if hydrated.get("path") else None
    ck = canonical_key_for_item(hydrated)
    linked_ids = list((task_ids_by_key or {}).get(ck, []))
    hydrated["canonical_key"] = ck
    hydrated["starred"] = bool(hydrated.get("starred", False))
    hydrated["note"] = str(hydrated.get("note") or "")
    hydrated["source_label"] = _source_label_for_item(hydrated)
    hydrated["folder_label"] = _folder_label_for_item(hydrated)
    hydrated["revisions"] = _default_revisions(hydrated, linked_ids)
    added_fallback = str(hydrated.get("added_at") or "")
    if hydrated["exists"] and path is not None:
        try:
            st = path.stat()
            mtime_ts = float(st.st_mtime)
            birth_ts = float(getattr(st, "st_birthtime", 0.0) or mtime_ts)
            created_ts = min(birth_ts, mtime_ts) if birth_ts > 0 else mtime_ts
            hydrated["file_mtime"] = datetime.fromtimestamp(mtime_ts, tz=timezone.utc).isoformat()
            hydrated["file_created_at"] = datetime.fromtimestamp(created_ts, tz=timezone.utc).isoformat()
        except OSError:
            hydrated["file_mtime"] = added_fallback
            hydrated["file_created_at"] = added_fallback
    else:
        hydrated["file_mtime"] = added_fallback
        hydrated["file_created_at"] = added_fallback
    return hydrated


def task_collect_modes(settings: dict, task: dict) -> tuple[str, str]:
    default_mode = settings.get("default_collect_mode", "manual")
    if default_mode not in ("auto", "manual"):
        default_mode = "manual"
    mode = task.get("collect_mode", "inherit")
    if mode not in ("inherit", "auto", "manual"):
        mode = "inherit"
    return mode, default_mode if mode == "inherit" else mode


def build_snapshot(home: Path, *, refresh_map_indexes: bool = False) -> dict:
    state = load_state(home)
    settings = state["settings"]
    if settings.get("auto_organize_mode") not in ("on_session", "scheduled"):
        settings["auto_organize_mode"] = "on_session"
    if settings.get("auto_organize_interval_hours") not in (6, 24, 168):
        settings["auto_organize_interval_hours"] = 24

    task_ids_by_key: dict[str, list[str]] = {}
    for task in state.get("tasks", []):
        tid = task["id"]
        for it in task.get("items", []):
            ck = canonical_key_for_item(it)
            bucket = task_ids_by_key.setdefault(ck, [])
            if tid not in bucket:
                bucket.append(tid)

    hydrated_global_stream = [_hydrate_item(it, task_ids_by_key=task_ids_by_key) for it in state.get("global_stream", [])]
    for it in hydrated_global_stream:
        it["author_origin"] = workspace_index.classify_material_origin(it)
    erased_hashes = set(state.get("erased_path_hashes") or [])
    activity_ctx_counts = _count_activity_ctx_calls(home)
    tasks_out: list[dict] = []
    for task in state.get("tasks", []):
        t_copy = dict(task)
        items_out = [_hydrate_item(it, task_ids_by_key=task_ids_by_key) for it in task.get("items", [])]
        session_paths = [str(it.get("path") or "") for it in items_out if it.get("kind") == "session" and it.get("path")]
        sess_signals = workspace_index.extract_session_signals(session_paths)
        for it in items_out:
            it["author_origin"] = workspace_index.classify_material_origin(it, session_signals=sess_signals)
        t_copy["items"] = items_out
        t_copy["map"] = evidence.reviewed_map(task["map"], items_out)
        t_copy["memories"] = evidence.with_review_status(task.get("memories", []), items_out)
        t_copy["pinned"] = bool(t_copy.get("pinned", False))
        t_copy["collect_mode"], t_copy["effective_collect_mode"] = task_collect_modes(settings, task)
        t_copy["missing_count"] = sum(1 for it in items_out if not it.get("exists", True))
        t_copy["active_memory_count"] = sum(1 for m in t_copy.get("memories", []) if m.get("status", "active") == "active")
        ws_map = map_parser.build_workspace_map(home, t_copy)
        t_copy["workspace_map"] = ws_map
        if refresh_map_indexes and not task.get("archived") and task.get("workspace_path"):
            ws_path = Path(task["workspace_path"]).expanduser()
            index = ws_path / ".contexts" / "INDEX.md"
            try:
                if workspace_index.handoff_needs_refresh(index, t_copy, ws_map):
                    workspace_index.rebuild_agent_vault(ws_path, task, ws_map, demo_root=demo.workspace_root(home))
            except OSError:
                pass
        t_copy["session_runs"] = session_analytics.compute_session_runs(
            home,
            t_copy,
            canonical_fn=canonical_key_for_item,
            workspace_map=ws_map,
        )
        ctx_calls = max(int(t_copy.get("ctx_call_count", 0)), activity_ctx_counts.get(t_copy["id"], 0))
        t_copy["ctx_call_count"] = ctx_calls
        t_copy["workspace_health"] = workspace_index.compute_workspace_health(
            t_copy,
            ws_map,
            erased_hashes=erased_hashes,
            ctx_call_count=ctx_calls,
            demo_root=demo.workspace_root(home),
        )
        tasks_out.append(t_copy)

    return {
        "ok": True,
        "home": str(home),
        "onboarding_completed": bool(state.get("onboarding_completed", False)),
        "settings": settings,
        "asr_status": asr_engine.asr_status(settings),
        "global_map": evidence.reviewed_map(state["global_map"], hydrated_global_stream),
        "global_memories": evidence.with_review_status(state.get("global_memories", []), hydrated_global_stream),
        "global_stream": hydrated_global_stream,
        "global_missing_count": sum(1 for it in hydrated_global_stream if not it.get("exists", True)),
        "global_dirty_since_collect": bool(state.get("global_dirty_since_collect", False)),
        "recent_activities": load_recent_activities(home, limit=150),
        "tasks": tasks_out,
    }


def _mark_dirty(state: dict, scope: str) -> None:
    kind, task = find_scope(state, scope)
    ts = now_iso()
    if kind == "global":
        state["global_dirty_since_collect"] = True
    else:
        task["dirty_since_collect"] = True
        task["updated_at"] = ts


def _refresh_existing_vaults(home: Path, task_ids: set[str] | None = None) -> None:
    state = load_state(home)
    demo_root = demo.workspace_root(home)
    for task in state.get("tasks", []):
        if task_ids is not None and task.get("id") not in task_ids:
            continue
        ws_str = str(task.get("workspace_path") or "").strip()
        ws_path = Path(ws_str).expanduser() if ws_str else None
        if not workspace_index.is_safe_project_workspace(ws_path, demo_root=demo_root):
            continue
        if (ws_path / ".contexts").is_dir():
            ws_map = map_parser.build_workspace_map(home, task)
            workspace_index.rebuild_agent_vault(ws_path, task, ws_map, demo_root=demo_root)


def _scanned_bundle_items(task: dict, root: Path) -> set[str]:
    """Only prune proven automatic links. Legacy CLI imports have no source marker."""
    linked = {a.get("item_id") for a in task.get("map", {}).get("anchors", [])}
    linked.update((m.get("source_anchor") or {}).get("item_id") for m in task.get("memories", []))
    removed = set()
    for item in task.get("items", []):
        if item.get("added_via") != "workspace_scan" or item["id"] in linked:
            continue
        if item.get("status") != "active" or any(item.get(k) for k in ("starred", "note", "locator_tag", "transcript_path", "revisions")):
            continue
        path = Path(item.get("path") or "")
        if item.get("kind") not in ("document", "audio") or not path.is_relative_to(root) or item.get("title") != path.name:
            continue
        if any(workspace_index.is_bundle_directory(p) for p in path.relative_to(root).parents):
            removed.add(item["id"])
    return removed


def sync_workspace_index(
    home: Path, task_id: str, *, refresh_existing: bool = False,
    on_index: Callable[[], None] | None = None, report_errors: bool = False,
) -> dict:
    """Scan a project workspace for readable context docs and rebuild `<ws>/.contexts/`."""
    state = load_state(home)
    kind, task = find_scope(state, task_id)
    empty = {"added_count": 0, "vault": {"vault_path": "", "vault_ready": False, "symlink_count": 0, "broken_symlink_count": 0}}
    if kind != "task" or task is None:
        return empty
    ws_str = str(task.get("workspace_path") or "").strip()
    ws_path = Path(ws_str).expanduser() if ws_str else None
    demo_root = demo.workspace_root(home)
    if not workspace_index.is_safe_project_workspace(ws_path, demo_root=demo_root):
        return empty

    docs = workspace_index.discover_workspace_documents(ws_path, max_depth=4, limit=80, demo_root=demo_root)
    if on_index:
        on_index()
    added = add_path_items(home, task_id, [str(p) for p in docs], added_via="workspace_scan",
                           report_errors=report_errors)

    updated_previews: dict[str, dict] = {}
    root = ws_path.resolve()
    stale = _scanned_bundle_items(task, root)
    if refresh_existing:
        for item in task.get("items", []):
            if item.get("kind") == "paste" or item["id"] in stale:
                continue
            info = denoiser.extract_for_index_and_collect(item)
            _update_index_labels(item, info)
            index_item_text(home, task_id, item, info)
            updated_previews[item["id"]] = {
                "preview": info.get("preview", ""), "session_title": info.get("session_title"),
            }

    with state_lock(home):
        latest = load_state(home)
        _, latest_task = find_scope(latest, task_id)
        if latest_task is None:
            return {"added_count": len(added), "vault": empty["vault"]}
        if stale:
            stale &= _scanned_bundle_items(latest_task, root)
            latest_task["items"] = [it for it in latest_task["items"] if it["id"] not in stale]
            with closing(_fts_connect(home)) as conn, conn:
                conn.executemany(
                    "DELETE FROM fts_docs WHERE scope_id = ? AND item_id = ?",
                    ((task_id, item_id) for item_id in stale),
                )
        for item in latest_task.get("items", []):
            if item["id"] in updated_previews:
                _update_index_labels(item, updated_previews[item["id"]])
        latest_task["workspace_synced_at"] = now_iso()
        save_state(home, latest)
        task_snapshot = dict(latest_task)

    ws_map = map_parser.build_workspace_map(home, task_snapshot)
    vault_info = workspace_index.rebuild_agent_vault(ws_path, task_snapshot, ws_map, demo_root=demo_root)
    return {"added_count": len(added), "vault": vault_info}


def create_task(
    home: Path,
    *,
    title: str,
    workspace_path: str = "",
    collect_mode: str = "inherit",
    auto_index: bool = False,
) -> dict:
    clean_title = title.strip() or "Untitled Task"
    if collect_mode not in ("inherit", "auto", "manual"):
        collect_mode = "inherit"
    with state_lock(home):
        state = load_state(home)
        ts = now_iso()
        task = {
            "id": new_id("task"),
            "title": clean_title,
            "workspace_path": workspace_path.strip(),
            "collect_mode": collect_mode,
            "archived": False,
            "pinned": False,
            "ctx_call_count": 0,
            "created_at": ts,
            "updated_at": ts,
            "last_collected_at": "",
            "dirty_since_collect": False,
            "map": {"summary": "", "updated_at": "", "anchors": []},
            "memories": [],
            "items": [],
        }
        state["tasks"].insert(0, task)
        save_state(home, state)
    if auto_index and workspace_path.strip():
        sync_workspace_index(home, task["id"])
        latest = load_state(home)
        _, refreshed = find_scope(latest, task["id"])
        if refreshed is not None:
            return refreshed
    return task


def update_task(home: Path, task_id: str, payload: dict) -> dict:
    with state_lock(home):
        state = load_state(home)
        _, task = find_scope(state, task_id)
        touched = False
        if "title" in payload and isinstance(payload["title"], str) and payload["title"].strip():
            task["title"] = payload["title"].strip()
            touched = True
        if "workspace_path" in payload and isinstance(payload["workspace_path"], str):
            task["workspace_path"] = payload["workspace_path"].strip()
            touched = True
        if "collect_mode" in payload and payload["collect_mode"] in ("inherit", "auto", "manual"):
            task["collect_mode"] = payload["collect_mode"]
            touched = True
        if "archived" in payload and isinstance(payload["archived"], bool):
            task["archived"] = payload["archived"]
            touched = True
        if "pinned" in payload and isinstance(payload["pinned"], bool):
            task["pinned"] = payload["pinned"]
            task["pin_revision"] = task.get("pin_revision", 0) + 1
        if touched:
            task["updated_at"] = now_iso()
        save_state(home, state)
    return task


def delete_task(home: Path, task_id: str) -> None:
    with state_lock(home):
        state = load_state(home)
        _, task = find_scope(state, task_id)
        for item in task.get("items", []):
            _cleanup_owned_artifacts(home, item)
        state["tasks"] = [t for t in state["tasks"] if t.get("id") != task_id]
        save_state(home, state)
    delete_indexed_scope(home, task_id)


def _cleanup_owned_artifacts(home: Path, item: dict) -> None:
    pastes_dir = home / "pastes"
    transcripts_dir = home / "transcripts"
    if item.get("kind") == "paste" and item.get("path"):
        p = Path(item["path"])
        if p.is_file() and _is_within(p, pastes_dir):
            try:
                p.unlink()
            except OSError:
                pass
    if item.get("transcript_path"):
        tp = Path(item["transcript_path"])
        if tp.is_file() and _is_within(tp, transcripts_dir):
            try:
                tp.unlink()
            except OSError:
                pass


def add_path_items(
    home: Path,
    scope: str,
    paths: list[str],
    *,
    title_overrides: dict[str, str] | None = None,
    respect_erased_blocklist: bool = True,
    added_via: str = "",
    report_errors: bool = False,
) -> list[dict]:
    first_error = None
    added: list[dict] = []
    overrides = title_overrides or {}
    to_index: list[tuple[dict, dict]] = []

    with state_lock(home):
        state = load_state(home)
        items = _scope_items_list(state, scope)
        existing_paths = {str(Path(it["path"]).expanduser().resolve()) for it in items if it.get("path")}
        erased_hashes = set(state.get("erased_path_hashes") or [])
        state_touched = False

        for raw in paths:
            if not raw or not str(raw).strip():
                continue
            try:
                p = Path(raw).expanduser().resolve()
                if not p.exists():
                    continue
                p_str = str(p)
                h = path_hash(p_str)
                if h in erased_hashes:
                    if respect_erased_blocklist:
                        continue
                    erased_hashes.discard(h)
                    state["erased_path_hashes"] = sorted(erased_hashes)
                    state_touched = True
                if p_str in existing_paths:
                    continue
                existing_paths.add(p_str)
                kind, fmt = denoiser.classify_path(p)
                item = {
                    "id": new_id("item"),
                    "kind": kind,
                    "format": fmt,
                    "title": overrides.get(raw) or overrides.get(p_str) or p.name,
                    "path": p_str,
                    "added_at": now_iso(),
                    "status": "active",
                    "locator_tag": "",
                    "preview": "",
                    "transcript_path": "",
                }
                if kind == "audio":
                    audio_info = denoiser.probe_audio_metadata(p)
                    item["audio_duration_seconds"] = audio_info.get("duration_seconds", 0.0)
                    sidecar = denoiser.resolve_audio_transcript_path(p, "")
                    if sidecar:
                        item["transcript_path"] = str(sidecar)
                if added_via:
                    item["added_via"] = added_via
                extracted = denoiser.extract_for_index_and_collect(item)
                _update_index_labels(item, extracted)
                if kind == "session" and fmt == "codex" and overrides:
                    # sessions-link may already carry the scanner-generated title.
                    if item["title"] == denoiser.session_title(item["preview"], p.name):
                        item["session_auto_title"] = item["title"]
                if "turn_count" in extracted:
                    item["turn_count"] = extracted["turn_count"]
                if "page_count" in extracted:
                    item["page_count"] = extracted["page_count"]
                items.insert(0, item)
                added.append(item)
                to_index.append((item, extracted))
            except Exception as exc:
                first_error = first_error or exc
                continue

        if added:
            _mark_dirty(state, scope)
        if added or state_touched:
            save_state(home, state)

    if len(to_index) > 1:
        try:
            _index_text_batch(home, scope, to_index)
        except Exception:
            # The transaction rolled back. Retry separately so good files remain searchable.
            pass
        else:
            to_index.clear()
    for item, extracted in to_index:
        try:
            index_item_text(home, scope, item, extracted)
        except Exception as exc:
            first_error = first_error or exc
            continue
    if report_errors and first_error is not None:
        raise first_error
    if added and scope != "global":
        try:
            _refresh_existing_vaults(home, {scope})
        except Exception:
            pass
    return added


def add_sessions(home: Path, scope: str, sessions: list[dict]) -> list[dict]:
    paths: list[str] = []
    titles: dict[str, str] = {}
    for s in sessions:
        p = str(s.get("path") or "").strip()
        if not p:
            continue
        paths.append(p)
        if s.get("title"):
            titles[p] = str(s["title"])
            try:
                titles[str(Path(p).expanduser().resolve())] = str(s["title"])
            except OSError:
                pass
    return add_path_items(home, scope, paths, title_overrides=titles)


def add_paste_item(home: Path, scope: str, *, text: str = "", image_path: str = "", title: str = "") -> dict:
    item_id = new_id("item")
    ts = now_iso()
    pastes_dir = home / "pastes"

    if image_path:
        src = Path(image_path).expanduser()
        if not src.is_file():
            raise ValueError(f"Image paste source not found: {image_path}")
        ext = src.suffix.lower() or ".png"
        dst = pastes_dir / f"{item_id}{ext}"
        shutil.copy2(src, dst)
        item_title = title.strip() or f"Image {datetime.now().strftime('%m-%d %H:%M')}"
        item = {
            "id": item_id,
            "kind": "paste",
            "format": "image",
            "paste_kind": "image",
            "title": item_title,
            "path": str(dst),
            "added_at": ts,
            "status": "active",
            "locator_tag": "",
            "preview": "[Image]",
        }
    else:
        clean_text = text.replace("\r\n", "\n").replace("\r", "\n")
        if not clean_text.strip():
            raise ValueError("Cannot paste empty text")
        dst = pastes_dir / f"{item_id}.md"
        dst.write_text(clean_text, encoding="utf-8")
        first_line = next((ln.strip() for ln in clean_text.splitlines() if ln.strip()), "")
        auto_title = first_line[:60] + ("…" if len(first_line) > 60 else "")
        item = {
            "id": item_id,
            "kind": "paste",
            "format": "txt",
            "paste_kind": "text",
            "title": title.strip() or auto_title or "Pasted Context",
            "path": str(dst),
            "added_at": ts,
            "status": "active",
            "locator_tag": "",
            "preview": first_line[:120],
        }

    with state_lock(home):
        state = load_state(home)
        items = _scope_items_list(state, scope)
        items.insert(0, item)
        _mark_dirty(state, scope)
        save_state(home, state)

    index_item_text(home, scope, item)
    if scope != "global":
        _refresh_existing_vaults(home, {scope})
    return item


def update_item(home: Path, scope: str, item_id: str, payload: dict) -> dict:
    with state_lock(home):
        state = load_state(home)
        items = _scope_items_list(state, scope)
        target = next((it for it in items if it.get("id") == item_id), None)
        if target is None:
            raise ValueError(f"Item not found: {item_id}")
        if "status" in payload and payload["status"] in ("active", "superseded", "incorrect"):
            target["status"] = payload["status"]
        if "note" in payload and isinstance(payload["note"], str):
            target["note"] = payload["note"]
        if "starred" in payload and isinstance(payload["starred"], bool):
            target["starred"] = payload["starred"]
        if "title" in payload and isinstance(payload["title"], str) and payload["title"].strip():
            target["title"] = payload["title"].strip()
            target.pop("session_auto_title", None)
        save_state(home, state)
    if scope != "global":
        _refresh_existing_vaults(home, {scope})
    return target


def _matches_material(item: dict, *, canonical_key: str, item_id: str) -> bool:
    if canonical_key and canonical_key_for_item(item) == canonical_key:
        return True
    if item_id and item.get("id") == item_id:
        return True
    return False


def update_material(
    home: Path,
    *,
    canonical_key: str = "",
    scope: str = "",
    item_id: str = "",
    task_ids: list[str] | None = None,
    status: str | None = None,
    note: str | None = None,
    action: str = "",
) -> dict:
    """Update material status/note, record an append-only revision, and sync linked tasks."""
    to_index: list[tuple[str, dict]] = []
    to_delete_index: list[tuple[str, str]] = []
    status_labels = {"active": "有效", "superseded": "过时", "incorrect": "有误"}

    with state_lock(home):
        state = load_state(home)
        template: dict | None = None
        current_task_ids: list[str] = []

        for t in state.get("tasks", []):
            for it in t.get("items", []):
                if _matches_material(it, canonical_key=canonical_key, item_id=item_id):
                    if template is None:
                        template = dict(it)
                    if t["id"] not in current_task_ids:
                        current_task_ids.append(t["id"])
        for it in state.get("global_stream", []):
            if _matches_material(it, canonical_key=canonical_key, item_id=item_id):
                if template is None:
                    template = dict(it)

        if template is None:
            raise ValueError(f"Material not found: canonical_key={canonical_key!r} item_id={item_id!r}")

        ck = canonical_key or canonical_key_for_item(template)
        valid_task_ids = {t["id"] for t in state.get("tasks", [])}
        next_task_ids = (
            list(dict.fromkeys(tid for tid in task_ids if tid in valid_task_ids))
            if task_ids is not None
            else current_task_ids
        )

        old_status = str(template.get("status") or "active")
        new_status = status if status in ("active", "superseded", "incorrect") else old_status
        old_note = str(template.get("note") or "")
        new_note = note if note is not None else old_note

        if action.strip():
            rev_action = action.strip()
        elif new_status != old_status:
            rev_action = f"状态改为「{status_labels.get(new_status, new_status)}」"
        elif new_note != old_note:
            rev_action = "修正整合记录"
        else:
            rev_action = "调整项目关联"

        base_revs = _default_revisions(template, current_task_ids)
        new_rev = {
            "at": now_iso(),
            "task_ids": next_task_ids,
            "note": new_note,
            "status": new_status,
            "action": rev_action,
        }
        updated_revs = [new_rev, *base_revs]

        shared_fields = {
            "status": new_status,
            "note": new_note,
            "starred": bool(template.get("starred", False)),
            "source_label": _source_label_for_item(template),
            "folder_label": _folder_label_for_item(template),
            "revisions": updated_revs,
        }

        # Synchronize tasks
        for t in state.get("tasks", []):
            tid = t["id"]
            existing = next((it for it in t.get("items", []) if _matches_material(it, canonical_key=ck, item_id=item_id)), None)
            if tid in next_task_ids:
                if existing is not None:
                    existing.update(shared_fields)
                else:
                    new_copy = dict(template)
                    new_copy["id"] = new_id("item")
                    new_copy.update(shared_fields)
                    t["items"].insert(0, new_copy)
                    to_index.append((tid, new_copy))
                t["updated_at"] = now_iso()
            else:
                if existing is not None:
                    t["items"] = [it for it in t["items"] if not _matches_material(it, canonical_key=ck, item_id=item_id)]
                    to_delete_index.append((tid, existing["id"]))
                    t["updated_at"] = now_iso()

        # Synchronize global_stream (unlinked materials live here when next_task_ids is empty)
        existing_global = next((it for it in state.get("global_stream", []) if _matches_material(it, canonical_key=ck, item_id=item_id)), None)
        if not next_task_ids:
            if existing_global is not None:
                existing_global.update(shared_fields)
            else:
                g_copy = dict(template)
                g_copy.update(shared_fields)
                state["global_stream"].insert(0, g_copy)
                to_index.append(("global", g_copy))
        elif existing_global is not None:
            state["global_stream"] = [it for it in state["global_stream"] if not _matches_material(it, canonical_key=ck, item_id=item_id)]
            to_delete_index.append(("global", existing_global["id"]))

        save_state(home, state)

    for sc, rid in to_delete_index:
        delete_indexed_item(home, sc, rid)
    for sc, it in to_index:
        index_item_text(home, sc, it)
    affected_tasks = set(current_task_ids) | set(next_task_ids)
    if affected_tasks:
        _refresh_existing_vaults(home, affected_tasks)
    return {"canonical_key": ck, "task_ids": next_task_ids, "status": new_status, "note": new_note}


def toggle_material_star(
    home: Path,
    *,
    canonical_key: str = "",
    item_id: str = "",
    starred: bool,
) -> None:
    with state_lock(home):
        state = load_state(home)
        changed = False
        for t in state.get("tasks", []):
            for it in t.get("items", []):
                if _matches_material(it, canonical_key=canonical_key, item_id=item_id):
                    it["starred"] = bool(starred)
                    changed = True
        for it in state.get("global_stream", []):
            if _matches_material(it, canonical_key=canonical_key, item_id=item_id):
                it["starred"] = bool(starred)
                changed = True
        if changed:
            save_state(home, state)
            _refresh_existing_vaults(home)


def _erase_terms(items: list[dict], extra_terms: list[str] | None = None) -> list[str]:
    seen: set[str] = set()
    terms: list[str] = []

    def _push(raw: str, min_len: int = 3) -> None:
        s = raw.strip()
        if len(s) < min_len:
            return
        k = s.casefold()
        if k not in seen:
            seen.add(k)
            terms.append(s)

    for it in items:
        p_str = str(it.get("path") or "").strip()
        if p_str:
            p = Path(p_str)
            _push(p.name, 2)
            _push(p.stem, 3)
        _push(str(it.get("title") or ""), 3)
    for t in extra_terms or []:
        _push(str(t), 2)
    return terms


def _task_project_map_path(task: dict) -> Path | None:
    for it in task.get("items", []):
        p_str = str(it.get("path") or "").strip()
        if p_str and Path(p_str).name == "PROJECT_MAP.md":
            p = Path(p_str).expanduser()
            if p.is_file():
                return p
    ws = str(task.get("workspace_path") or "").strip()
    if ws:
        p = Path(ws).expanduser() / "PROJECT_MAP.md"
        if p.is_file():
            return p
    return None


def _scan_project_map_matches(tasks: list[dict], terms: list[str]) -> list[dict]:
    if not terms:
        return []
    terms_cf = [t.casefold() for t in terms]
    matches: list[dict] = []
    seen_paths: set[str] = set()
    for t in tasks:
        map_path = _task_project_map_path(t)
        if not map_path:
            continue
        key_path = str(map_path.resolve())
        if key_path in seen_paths:
            continue
        seen_paths.add(key_path)
        try:
            lines = map_path.read_text(encoding="utf-8", errors="ignore").splitlines()
        except OSError:
            continue
        for idx, line in enumerate(lines, start=1):
            stripped = line.strip()
            if not stripped or stripped.startswith("#"):
                continue
            low = stripped.casefold()
            if any(term in low for term in terms_cf):
                matches.append({
                    "task_id": t["id"],
                    "task_title": t.get("title", ""),
                    "map_path": key_path,
                    "line_number": idx,
                    "text": stripped,
                })
    return matches


def preview_private_erase(
    home: Path,
    *,
    canonical_key: str = "",
    item_id: str = "",
    extra_terms: list[str] | None = None,
) -> dict:
    state = load_state(home)
    matched_items: list[dict] = []
    matched_ids: set[str] = set()
    linked_tasks: list[dict] = []

    for it in state.get("global_stream", []):
        if _matches_material(it, canonical_key=canonical_key, item_id=item_id):
            matched_items.append(it)
            matched_ids.add(it["id"])

    for t in state.get("tasks", []):
        task_hit = False
        for it in t.get("items", []):
            if _matches_material(it, canonical_key=canonical_key, item_id=item_id):
                matched_items.append(it)
                matched_ids.add(it["id"])
                task_hit = True
        if task_hit:
            linked_tasks.append(t)

    if not matched_items:
        raise ValueError("Material not found")

    primary = _hydrate_item(matched_items[0])
    terms = _erase_terms(matched_items, extra_terms)
    terms_cf = [t.casefold() for t in terms]

    def _mem_matches(mem: dict) -> bool:
        anchor_id = str((mem.get("source_anchor") or {}).get("item_id") or "")
        if anchor_id and anchor_id in matched_ids:
            return True
        content_cf = _memory_text(mem).casefold()
        return any(term in content_cf for term in terms_cf)

    affected_memories = sum(1 for m in state.get("global_memories", []) if _mem_matches(m))
    for t in linked_tasks:
        affected_memories += sum(1 for m in t.get("memories", []) if _mem_matches(m))

    map_matches = _scan_project_map_matches(linked_tasks, terms)
    orig_path = str(primary.get("path") or "")
    return {
        "ok": True,
        "title": primary.get("title", ""),
        "original_path": orig_path,
        "exists_on_disk": bool(primary.get("exists", False)),
        "is_paste": primary.get("kind") == "paste",
        "linked_task_count": len(linked_tasks),
        "revision_count": len(primary.get("revisions") or []),
        "affected_memory_count": affected_memories,
        "map_matches": map_matches,
    }


def erase_material(
    home: Path,
    *,
    canonical_key: str = "",
    item_id: str = "",
    remove_map_matches: bool = False,
    extra_terms: list[str] | None = None,
) -> dict:
    """Private local erasure: removes items, memories, anchors, and hashes without placeholder text."""
    removed: list[tuple[str, str]] = []
    matched_items: list[dict] = []
    linked_tasks: list[dict] = []
    removed_memories = 0
    original_path = ""
    exists_on_disk = False

    with state_lock(home):
        state = load_state(home)
        kept_global: list[dict] = []
        matched_ids: set[str] = set()

        for it in state.get("global_stream", []):
            if _matches_material(it, canonical_key=canonical_key, item_id=item_id):
                if not original_path and it.get("path"):
                    original_path = str(it["path"])
                    exists_on_disk = Path(original_path).expanduser().exists()
                matched_items.append(it)
                matched_ids.add(it["id"])
                _cleanup_owned_artifacts(home, it)
                removed.append(("global", it["id"]))
            else:
                kept_global.append(it)
        state["global_stream"] = kept_global

        for t in state.get("tasks", []):
            kept_task: list[dict] = []
            task_hit = False
            for it in t.get("items", []):
                if _matches_material(it, canonical_key=canonical_key, item_id=item_id):
                    if not original_path and it.get("path"):
                        original_path = str(it["path"])
                        exists_on_disk = Path(original_path).expanduser().exists()
                    matched_items.append(it)
                    matched_ids.add(it["id"])
                    _cleanup_owned_artifacts(home, it)
                    removed.append((t["id"], it["id"]))
                    task_hit = True
                else:
                    kept_task.append(it)
            t["items"] = kept_task
            if task_hit:
                linked_tasks.append(t)

        terms = _erase_terms(matched_items, extra_terms)
        terms_cf = [tm.casefold() for tm in terms]

        def _should_drop_mem(mem: dict) -> bool:
            anchor_id = str((mem.get("source_anchor") or {}).get("item_id") or "")
            if anchor_id and anchor_id in matched_ids:
                return True
            content_cf = _memory_text(mem).casefold()
            return bool(terms_cf) and any(term in content_cf for term in terms_cf)

        if matched_ids:
            new_global_mem = [m for m in state.get("global_memories", []) if not _should_drop_mem(m)]
            removed_memories += len(state.get("global_memories", [])) - len(new_global_mem)
            state["global_memories"] = new_global_mem
            state["global_map"]["anchors"] = [
                a for a in state.get("global_map", {}).get("anchors", [])
                if a.get("item_id") not in matched_ids
            ]

            for t in state.get("tasks", []):
                old_mems = t.get("memories", [])
                new_mems = [m for m in old_mems if not _should_drop_mem(m)]
                removed_memories += len(old_mems) - len(new_mems)
                t["memories"] = new_mems
                t_anchors = t.get("map", {}).get("anchors", [])
                t["map"]["anchors"] = [a for a in t_anchors if a.get("item_id") not in matched_ids]

        hashes = set(state.get("erased_path_hashes") or [])
        for raw_p in [canonical_key, original_path]:
            h = path_hash(raw_p)
            if h:
                hashes.add(h)
        state["erased_path_hashes"] = sorted(hashes)

        if removed or removed_memories or hashes:
            save_state(home, state)

    for sc, rid in removed:
        delete_indexed_item(home, sc, rid)
    if linked_tasks:
        _refresh_existing_vaults(home, {t["id"] for t in linked_tasks})

    removed_map_lines = 0
    if remove_map_matches and matched_items:
        matches = _scan_project_map_matches(linked_tasks, _erase_terms(matched_items, extra_terms))
        by_file: dict[str, set[int]] = {}
        for m in matches:
            by_file.setdefault(m["map_path"], set()).add(int(m["line_number"]))
        for map_path_str, line_nums in by_file.items():
            mp = Path(map_path_str)
            if not mp.is_file():
                continue
            try:
                old_lines = mp.read_text(encoding="utf-8", errors="ignore").splitlines()
                kept_lines = [ln for idx, ln in enumerate(old_lines, start=1) if idx not in line_nums]
                tmp = mp.with_name(f"{mp.name}.tmp.{os.getpid()}")
                tmp.write_text("\n".join(kept_lines) + ("\n" if kept_lines else ""), encoding="utf-8")
                os.replace(tmp, mp)
                removed_map_lines += len(line_nums)
            except OSError:
                pass

    return {
        "removed_count": len(removed),
        "removed_memories": removed_memories,
        "removed_map_lines": removed_map_lines,
        "original_path": original_path,
        "exists_on_disk": exists_on_disk,
    }


def remove_item(home: Path, scope: str, item_id: str) -> None:
    with state_lock(home):
        state = load_state(home)
        items = _scope_items_list(state, scope)
        target = next((it for it in items if it.get("id") == item_id), None)
        if target is None:
            return
        _cleanup_owned_artifacts(home, target)
        filtered = [it for it in items if it.get("id") != item_id]
        kind, task = find_scope(state, scope)
        if kind == "global":
            state["global_stream"] = filtered
        else:
            task["items"] = filtered
        save_state(home, state)
    delete_indexed_item(home, scope, item_id)


def prune_missing_items(home: Path, scope: str) -> int:
    removed_ids: list[str] = []
    with state_lock(home):
        state = load_state(home)
        items = _scope_items_list(state, scope)
        kept: list[dict] = []
        for it in items:
            hydrated = _hydrate_item(it)
            if hydrated.get("exists", True):
                kept.append(it)
            else:
                _cleanup_owned_artifacts(home, it)
                removed_ids.append(it["id"])
        if removed_ids:
            kind, task = find_scope(state, scope)
            if kind == "global":
                state["global_stream"] = kept
            else:
                task["items"] = kept
            save_state(home, state)
    for rid in removed_ids:
        delete_indexed_item(home, scope, rid)
    if removed_ids and scope != "global":
        _refresh_existing_vaults(home, {scope})
    return len(removed_ids)


def read_item_payload(home: Path, scope: str, item_id: str, subpath: str = "") -> dict:
    state = load_state(home)
    items = _scope_items_list(state, scope)
    target = next((it for it in items if it.get("id") == item_id), None)
    if target is None:
        return {"ok": False, "error": f"Item not found: {item_id}"}
    return denoiser.build_reader_payload(target, subpath=subpath)


def transcribe_audio_item(home: Path, scope: str, item_id: str) -> dict:
    state = load_state(home)
    items = _scope_items_list(state, scope)
    target = next((it for it in items if it.get("id") == item_id), None)
    if target is None:
        raise ValueError(f"Item not found: {item_id}")
    if target.get("kind") != "audio":
        raise ValueError("Only audio items can be transcribed")
    audio_path = Path(target["path"]).expanduser()
    out_txt = home / "transcripts" / f"{item_id}_{audio_path.stem}.txt"
    result = asr_engine.transcribe_audio_to_txt(audio_path, out_txt, state["settings"])

    with state_lock(home):
        latest = load_state(home)
        latest_items = _scope_items_list(latest, scope)
        latest_target = next((it for it in latest_items if it.get("id") == item_id), None)
        if latest_target is None:
            raise ValueError(f"Item not found: {item_id}")
        latest_target["transcript_path"] = str(out_txt)
        extracted = denoiser.extract_for_index_and_collect(latest_target)
        latest_target["preview"] = extracted.get("preview", "")
        _mark_dirty(latest, scope)
        save_state(home, latest)
        index_item_text(home, scope, latest_target, extracted)
    return result


def export_audio_transcript(home: Path, scope: str, item_id: str, destination: str) -> str:
    state = load_state(home)
    items = _scope_items_list(state, scope)
    target = next((it for it in items if it.get("id") == item_id), None)
    if target is None:
        raise ValueError(f"Item not found: {item_id}")
    audio_path = Path(target.get("path", "")).expanduser()
    src = denoiser.resolve_audio_transcript_path(audio_path, str(target.get("transcript_path") or ""))
    if not src or not src.is_file():
        raise ValueError("No transcript available to export")
    dst = Path(destination).expanduser().resolve()
    dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, dst)
    return str(dst)


PROJECT_DECISION_LIMIT = 10


def check_memory_capacity(scope: str, memories: list[dict], *, additions: int, removals: int = 0) -> None:
    """Validate a pending mutation against the locked state, counting only real retirements."""
    if scope == "global" or not additions:
        return
    current = sum(1 for m in memories if m.get("status", "active") == "active")
    proposed = current + additions - removals
    # An older project above the limit can shrink in steps, never grow or swap one for one.
    if proposed > PROJECT_DECISION_LIMIT and proposed >= current:
        raise ValueError(
            f"Project limit: {PROJECT_DECISION_LIMIT} active decisions ({current} now, {proposed} proposed). "
            f"Review ctxs show {scope}. Skip duplicate or minor decisions. In one ctxs collect, "
            "use archive_memory_ids for consolidation or no-longer-key decisions. Reserve supersedes_ids "
            "for genuine changes to a decision or its conditions. "
            "Keep pinned decisions intact."
        )


def _memory_text(memory: dict) -> str:
    return f"{memory.get('title') or ''}\n{memory.get('content') or ''}"


def memory_title_fields(title: object) -> dict[str, str]:
    # Older entries omit the key. Keep optional display text separate from the original evidence.
    if not isinstance(title, str):
        return {}
    line = " ".join(title.split())
    return {"title": line} if line else {}


def add_memory(home: Path, scope: str, *, content: str, title: str = "", pinned: bool = False, source_anchor: dict | None = None) -> dict:
    clean = content.strip()
    if not clean:
        raise ValueError("Memory content cannot be empty")
    mem = {
        "id": new_id("mem"),
        "scope": "global" if scope == "global" else "task",
        **memory_title_fields(title),
        "content": clean,
        "status": "active",
        "pinned": bool(pinned),
        "created_at": now_iso(),
        "superseded_by_id": "",
        "source_anchor": source_anchor,
    }
    with state_lock(home):
        state = load_state(home)
        memories = _scope_memories_list(state, scope)
        check_memory_capacity(scope, memories, additions=1)
        memories.insert(0, mem)
        save_state(home, state)
    if scope != "global":
        _refresh_existing_vaults(home, {scope})
    return mem


def update_memory(home: Path, scope: str, memory_id: str, payload: dict) -> dict:
    with state_lock(home):
        state = load_state(home)
        memories = _scope_memories_list(state, scope)
        target = next((m for m in memories if m.get("id") == memory_id), None)
        if target is None:
            raise ValueError(f"Memory not found: {memory_id}")
        if payload.get("status") == "active" and target.get("status", "active") != "active":
            check_memory_capacity(scope, memories, additions=1)
        if payload.get("status") == "superseded" and target.get("pinned"):
            raise ValueError("Cannot supersede a pinned decision")
        if "content" in payload and isinstance(payload["content"], str) and payload["content"].strip():
            content = payload["content"].strip()
            if content != target["content"]:
                target.pop("title", None)
                target["content"] = content
                if target.get("source_anchor"):
                    target["edited_since_quote"] = True
        if isinstance(payload.get("title"), str):
            target.pop("title", None)
            target.update(memory_title_fields(payload["title"]))
        if "pinned" in payload and isinstance(payload["pinned"], bool):
            target["pinned"] = payload["pinned"]
        if "status" in payload and payload["status"] in ("active", "superseded"):
            target["status"] = payload["status"]
            if payload["status"] == "active":
                target["superseded_by_id"] = ""
        save_state(home, state)
    if scope != "global":
        _refresh_existing_vaults(home, {scope})
    return target


def delete_memory(home: Path, scope: str, memory_id: str) -> None:
    with state_lock(home):
        state = load_state(home)
        memories = _scope_memories_list(state, scope)
        filtered = [m for m in memories if m.get("id") != memory_id]
        kind, task = find_scope(state, scope)
        if kind == "global":
            state["global_memories"] = filtered
        else:
            task["memories"] = filtered
        save_state(home, state)
    if scope != "global":
        _refresh_existing_vaults(home, {scope})


def update_settings(home: Path, payload: dict) -> dict:
    with state_lock(home):
        state = load_state(home)
        settings = state["settings"]
        if payload.get("default_collect_mode") in ("auto", "manual"):
            settings["default_collect_mode"] = payload["default_collect_mode"]
        if payload.get("auto_organize_mode") in ("on_session", "scheduled"):
            settings["auto_organize_mode"] = payload["auto_organize_mode"]
        if isinstance(payload.get("auto_organize_interval_hours"), int) and not isinstance(payload.get("auto_organize_interval_hours"), bool):
            if payload["auto_organize_interval_hours"] in (6, 24, 168):
                settings["auto_organize_interval_hours"] = payload["auto_organize_interval_hours"]
        if isinstance(payload.get("asr"), dict):
            asr_cfg = settings["asr"]
            in_asr = payload["asr"]
            if in_asr.get("mode") in ("builtin_local", "custom_command", "disabled"):
                asr_cfg["mode"] = in_asr["mode"]
            if isinstance(in_asr.get("local_model"), str) and in_asr["local_model"].strip():
                asr_cfg["local_model"] = in_asr["local_model"].strip()
            if isinstance(in_asr.get("custom_command"), str):
                asr_cfg["custom_command"] = in_asr["custom_command"]
        save_state(home, state)
        return settings


def complete_onboarding(
    home: Path, payload: dict, *, progress: Callable[[dict], None] | None = None,
    reuse_existing: bool = True,
) -> dict:
    default_mode = payload.get("default_collect_mode", "manual")
    if default_mode not in ("auto", "manual"):
        default_mode = "manual"
    workspaces = payload.get("workspaces", [])
    if not isinstance(workspaces, list):
        workspaces = []

    completed: list[dict] = []
    new_task_ids: list[str] = []
    failures: list[dict] = []
    warnings: list[dict] = []
    for index, ws in enumerate(workspaces):
        stage = "create"

        def advance(next_stage: str) -> None:
            nonlocal stage
            stage = next_stage
            if progress:
                progress({"index": index, "completed": len(completed), "stage": stage})

        try:
            advance("create")
            title = str(ws.get("title") or "").strip()
            path = str(ws.get("workspace_path") or "").strip()
            sessions = [p for p in ws.get("session_paths", []) if isinstance(p, str) and p.strip()]
            if not title and not sessions and not path:
                raise ValueError("Empty workspace")
            # A retry may follow a failed FTS write after references were already saved.
            # Reuse that project's ID and rebuild its existing rows as well as new ones.
            existing = None
            if path and reuse_existing:
                root = Path(path).expanduser().resolve()
                existing = next((t for t in load_state(home)["tasks"]
                                 if not t.get("archived") and t.get("workspace_path")
                                 and Path(t["workspace_path"]).expanduser().resolve() == root), None)
            if existing is None:
                task = create_task(home, title=title or Path(path).name or "Workspace", workspace_path=path)
                # Demo language switches must also roll back projects that fail after creation.
                new_task_ids.append(task["id"])
            else:
                task = existing
            if sessions:
                advance("sessions")
                # Session discovery may predate a log rotation. Keep the rest of the project usable.
                missing = sum(not Path(p).expanduser().exists() for p in sessions)
                if missing:
                    warnings.append({"index": index, "stage": stage, "error": "FileNotFoundError", "count": missing})
                add_path_items(home, task["id"], sessions, report_errors=True)
            if path:
                advance("scan")
                sync = sync_workspace_index(home, task["id"], refresh_existing=existing is not None,
                                            on_index=lambda: advance("index"), report_errors=True)
                if not sync["vault"]["vault_ready"]:
                    raise OSError("Workspace index unavailable")
            _, latest = find_scope(load_state(home), task["id"])
            completed.append(latest)
        except Exception as exc:
            failures.append({"index": index, "stage": stage, "error": type(exc).__name__})

    with state_lock(home):
        state = load_state(home)
        if not failures:
            state["onboarding_completed"] = True
        state["settings"]["default_collect_mode"] = default_mode
        save_state(home, state)
    return {"created_tasks": completed, "new_task_ids": new_task_ids, "failures": failures, "warnings": warnings}


def _session_items(state: dict, scope: str) -> dict[tuple[str, str], dict]:
    streams = [("global", state.get("global_stream", []))]
    streams.extend((t["id"], t.get("items", [])) for t in state.get("tasks", []))
    return {
        (sid, it["id"]): it for sid, items in streams if not scope or scope == sid
        for it in items if it.get("kind") == "session" and it.get("path")
    }


def _refresh_session_index(home: Path, state: dict, scope: str) -> dict:
    """Check only linked sessions in the search scope, including pre-stamp indexes."""
    sessions = _session_items(state, scope)
    if not sessions:
        return state
    with closing(_fts_connect(home)) as conn:
        sql = "SELECT scope_id, item_id, stamp FROM session_stamps"
        rows = conn.execute(sql + " WHERE scope_id = ?", (scope,)) if scope else conn.execute(sql)
        known = {(sid, iid): stamp for sid, iid, stamp in rows}

    # Read outside both write locks. Flush batches as we go so upgrading an
    # unstamped index never requires holding all historical transcripts in RAM.
    changes = {}
    chars = 0
    for key, item in sessions.items():
        path = Path(item["path"]).expanduser()
        if known.get(key) == denoiser.session_index_stamp(path):
            continue
        info = denoiser.extract_for_index_and_collect(item)
        changes[key] = item["path"], info
        chars += len(info["verbatim_text"])
        if chars >= INDEX_BODY_LIMIT:
            state = _commit_session_batch(home, scope, changes)
            changes.clear()
            chars = 0
    return _commit_session_batch(home, scope, changes) if changes else state


def _commit_session_batch(home: Path, scope: str, changes: dict[tuple[str, str], tuple[str, dict]]) -> dict:
    with state_lock(home):
        latest = load_state(home)
        live = _session_items(latest, scope)
        labels_changed = False
        with closing(_fts_connect(home)) as conn, conn:
            for key, (path, info) in changes.items():
                item = live.get(key)
                if not item or item["path"] != path:
                    continue  # Removed or unlinked while reading.
                if denoiser.session_index_stamp(Path(path).expanduser()) != info.get("session_index_stamp", ""):
                    continue  # A newer version is already available.
                old = item.get("title"), item.get("preview")
                _update_index_labels(item, info)
                labels_changed |= old != (item.get("title"), item.get("preview"))
                conn.execute("DELETE FROM fts_docs WHERE scope_id = ? AND item_id = ?", key)
                _insert_indexed_item(conn, key[0], item, info)
        if labels_changed:
            save_state(home, latest)
        return latest


def search_contexts(home: Path, query: str, scope: str = "") -> list[dict]:
    q = query.strip()
    if not q:
        return []
    state = _refresh_session_index(home, load_state(home), scope)
    hits: list[dict] = []
    q_cf = q.casefold()

    def _check_memories(mem_scope: str, scope_title: str, memories: list[dict], items: list[dict]) -> None:
        sources = {it["id"]: it for it in items}
        for m in memories:
            if q_cf in _memory_text(m).casefold():
                hits.append({
                    "id": f"mem:{m['id']}",
                    "kind": "memory",
                    "status": m.get("status", "active"),
                    "review_reason": evidence.review_reason(m, sources),
                    "scope_id": mem_scope,
                    "scope_title": scope_title,
                    "item_id": (m.get("source_anchor") or {}).get("item_id", ""),
                    "memory_id": m["id"],
                    "title": m.get("title") or m.get("content", "")[:120],
                    "snippet": m.get("content", ""),
                    "locator": (m.get("source_anchor") or {}).get("locator", ""),
                })

    if not scope or scope == "global":
        _check_memories("global", "Global Memory", state.get("global_memories", []), state["global_stream"])
    for t in state.get("tasks", []):
        if scope and t["id"] != scope:
            continue
        _check_memories(t["id"], t["title"], t.get("memories", []), t["items"])

    task_titles = {t["id"]: t["title"] for t in state.get("tasks", [])}
    task_titles["global"] = "Global Memory"
    indexed_items = {
        (t["id"], i["id"]): i for t in state.get("tasks", []) for i in t.get("items", [])
    }
    indexed_items.update({("global", i["id"]): i for i in state.get("global_stream", [])})

    # FTS5 query (escape double quotes for safe phrase/token matching)
    safe_tokens = [tok.replace('"', "") for tok in q.split() if tok.replace('"', "")]
    if safe_tokens:
        fts_query = " ".join(f'"{tok}"' for tok in safe_tokens)
        seen_item_keys: set[tuple[str, str]] = set()
        conn = _fts_connect(home)
        try:
            sql = (
                "SELECT scope_id, item_id, title, snippet(fts_docs, 3, '«', '»', '…', 18) "
                "FROM fts_docs WHERE fts_docs MATCH ?"
            )
            params: list = [fts_query]
            if scope:
                sql += " AND scope_id = ?"
                params.append(scope)
            for row in conn.execute(sql, params):
                sc_id, it_id, title, snip = row
                if (sc_id, it_id) not in indexed_items or (sc_id, it_id) in seen_item_keys:
                    continue
                if len(seen_item_keys) >= 40:
                    break
                seen_item_keys.add((sc_id, it_id))
                hits.append({
                    "id": f"item:{sc_id}:{it_id}",
                    "kind": "item",
                    "scope_id": sc_id,
                    "scope_title": task_titles.get(sc_id, sc_id),
                    "item_id": it_id,
                    "memory_id": "",
                    "title": title,
                    "snippet": snip or "",
                    "locator": "",
                })

            # Fallback substring search for CJK phrases where unicode61 merges runs without spaces
            if any(ord(ch) > 127 for ch in q) or not seen_item_keys:
                esc_q = q.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")
                like_pat = f"%{esc_q}%"
                like_sql = "SELECT scope_id, item_id, title, body FROM fts_docs WHERE (title LIKE ? ESCAPE '\\' OR body LIKE ? ESCAPE '\\')"
                like_params: list = [like_pat, like_pat]
                if scope:
                    like_sql += " AND scope_id = ?"
                    like_params.append(scope)
                for sc_id, it_id, title, body in conn.execute(like_sql, like_params):
                    if (sc_id, it_id) not in indexed_items or (sc_id, it_id) in seen_item_keys:
                        continue
                    if len(seen_item_keys) >= 40:
                        break
                    seen_item_keys.add((sc_id, it_id))
                    body_str = str(body or "")
                    idx = body_str.casefold().find(q_cf)
                    if idx >= 0:
                        start = max(0, idx - 36)
                        end = min(len(body_str), idx + len(q) + 64)
                        snip = ("…" if start > 0 else "") + body_str[start:end].replace("\n", " ") + ("…" if end < len(body_str) else "")
                    else:
                        snip = body_str[:100].replace("\n", " ")
                    hits.append({
                        "id": f"item:{sc_id}:{it_id}",
                        "kind": "item",
                        "scope_id": sc_id,
                        "scope_title": task_titles.get(sc_id, sc_id),
                        "item_id": it_id,
                        "memory_id": "",
                        "title": title,
                        "snippet": snip,
                        "locator": "",
                    })
        except sqlite3.OperationalError:
            pass
        finally:
            conn.close()

    for hit in hits:
        if hit["kind"] == "item":
            item = indexed_items[(hit["scope_id"], hit["item_id"])]
            hit["status"] = item.get("status", "active")
    # Keep historical matches searchable, but prioritize current evidence.
    hits.sort(key=lambda hit: hit["status"] != "active" or bool(hit.get("review_reason")))
    return hits


def reset_onboarding(home: Path) -> None:
    with state_lock(home):
        state = load_state(home)
        state["onboarding_completed"] = False
        save_state(home, state)


def factory_reset(home: Path) -> None:
    """Wipes owned index, state, pastes, and transcripts inside `home` without touching external referenced files."""
    with state_lock(home):
        for subdir_name in ("pastes", "transcripts"):
            subdir = home / subdir_name
            if subdir.is_dir() and _is_within(subdir, home):
                for child in list(subdir.iterdir()):
                    if _is_within(child, subdir):
                        try:
                            if child.is_dir() and not child.is_symlink():
                                shutil.rmtree(child)
                            else:
                                child.unlink()
                        except OSError:
                            pass
        for fname in ("onboarding-timings.json", "index.sqlite", "index.sqlite-wal", "index.sqlite-shm", "state.json", "session_cache.json", "map_cache.json", "activity.jsonl", "activity.lock"):
            fpath = home / fname
            if fpath.exists() and _is_within(fpath, home):
                try:
                    fpath.unlink()
                except OSError:
                    pass

