"""Fast read-only scanner for local Codex, Antigravity, Pi, and Claude sessions."""
from __future__ import annotations

from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import urllib.parse

from contexts_core import denoiser
from contexts_core import workspace_index

_GENERIC_CONTAINER_NAMES = {
    "workspace",
    "workspaces",
    "projects",
    "developer",
    "code",
    "repos",
    "github",
    "work",
}
_PROJECT_MARKERS = (
    ".git",
    "PROJECT_MAP.md",
    "CODEBASE.md",
    "AGENTS.md",
    "CLAUDE.md",
    "Package.swift",
    "pyproject.toml",
    "package.json",
)
_IGNORED_PATH_PARTS = (
    "/.gemini/",
    "/.agents/",
    "/.local/",
    "/.contexts/",
    "/.codex/",
    "/.claude/",
    "/.pi/",
    "/Library/Application Support/",
    "/Library/Caches/",
    "/.Trash/",
    "/node_modules/",
    "/.npm-global/",
)


def _safe_exists(p: Path) -> bool:
    try:
        return p.exists()
    except OSError:
        return False


def _safe_is_dir(p: Path) -> bool:
    try:
        return p.is_dir()
    except OSError:
        return False


def _safe_is_file(p: Path) -> bool:
    try:
        return p.is_file()
    except OSError:
        return False


def _safe_iterdir(p: Path) -> list[Path]:
    try:
        return list(p.iterdir())
    except OSError:
        return []


def _safe_rglob_jsonl(root_dir: Path) -> list[Path]:
    results: list[Path] = []
    for dirpath, _, filenames in os.walk(root_dir, onerror=lambda _: None):
        for name in filenames:
            if name.endswith(".jsonl"):
                results.append(Path(dirpath) / name)
    return results


def _is_forbidden_or_internal_path(p: Path) -> bool:
    try:
        resolved = p.expanduser().resolve(strict=False)
    except OSError:
        resolved = p.expanduser()
    if ".contexts" in resolved.parts or "node_modules" in resolved.parts:
        return True
    home = Path.home().resolve(strict=False)
    try:
        rel_home = resolved.relative_to(home)
        if any(part.startswith(".") for part in rel_home.parts):
            return True
    except ValueError:
        pass
    forbidden = {
        Path("/").resolve(strict=False),
        Path("/Users").resolve(strict=False),
        Path("/tmp").resolve(strict=False),
        Path("/private/tmp").resolve(strict=False),
        home,
        (home / "Desktop").resolve(strict=False),
        (home / "Documents").resolve(strict=False),
        (home / "Downloads").resolve(strict=False),
        (home / "Library").resolve(strict=False),
        (home / "Pictures").resolve(strict=False),
        (home / "Movies").resolve(strict=False),
        (home / "Music").resolve(strict=False),
        (home / "Public").resolve(strict=False),
        Path("/Applications").resolve(strict=False),
    }
    if resolved in forbidden:
        return True
    for root in (
        home / ".gemini",
        home / ".codex",
        home / ".claude",
        home / ".pi",
        home / ".local",
        home / ".agents",
    ):
        r_root = root.resolve(strict=False)
        if resolved == r_root or r_root in resolved.parents:
            return True
    return False


def _is_generic_container_dir(p: Path, all_valid_paths: set[str] | None = None) -> bool:
    try:
        resolved = p.expanduser().resolve(strict=False)
    except OSError:
        resolved = p.expanduser()
    has_own_marker = _safe_exists(resolved / ".git") or _safe_exists(resolved / "PROJECT_MAP.md")
    if has_own_marker:
        return False
    home = Path.home().resolve(strict=False)
    if resolved.name.lower() in _GENERIC_CONTAINER_NAMES:
        if resolved.parent == home:
            return True
    if all_valid_paths:
        child_count = 0
        for other_raw in all_valid_paths:
            if not other_raw:
                continue
            try:
                other = Path(other_raw).expanduser().resolve(strict=False)
            except OSError:
                continue
            if other != resolved and resolved in other.parents:
                child_count += 1
                threshold = 1 if resolved.name.lower() in _GENERIC_CONTAINER_NAMES else 2
                if child_count >= threshold:
                    return True
    return False


def _is_valid_discovered_workspace(
    raw_cwd: str,
    all_valid_paths: set[str] | None = None,
    *,
    require_exists: bool = False,
) -> bool:
    raw = str(raw_cwd or "").strip()
    if not raw:
        return False
    cand = Path(raw).expanduser()
    if require_exists:
        if not workspace_index.is_safe_project_workspace(cand):
            return False
    elif _is_forbidden_or_internal_path(cand):
        return False
    return not _is_generic_container_dir(cand, all_valid_paths)


def _infer_workspace_root_from_path(raw_path: str) -> str:
    cleaned = raw_path.strip().strip("\"'`<>()[]{}").rstrip(",;:")
    if cleaned.startswith("file:///"):
        cleaned = urllib.parse.unquote(cleaned[len("file://"):])
    if not cleaned.startswith("/"):
        return ""
    if any(part in cleaned for part in _IGNORED_PATH_PARTS):
        return ""
    if cleaned.endswith("/.contexts"):
        cleaned = cleaned[:-len("/.contexts")]
    cand = Path(cleaned).expanduser()
    try:
        resolved = cand.resolve(strict=False)
    except OSError:
        resolved = cand

    parts = resolved.parts
    if ".git" in parts:
        git_idx = parts.index(".git")
        if git_idx > 1:
            resolved = Path(*parts[:git_idx])

    start = resolved if _safe_is_dir(resolved) else resolved.parent
    for cur in (start, *start.parents):
        if _is_forbidden_or_internal_path(cur):
            break
        if _is_generic_container_dir(cur):
            continue
        if any(_safe_exists(cur / marker) for marker in _PROJECT_MARKERS):
            if _safe_is_dir(cur):
                return str(cur)

    guessed = denoiser._guess_workspace_root(resolved)
    if guessed and _safe_is_dir(Path(guessed)) and not _is_forbidden_or_internal_path(Path(guessed)):
        return guessed

    if "Desktop" in parts:
        d_idx = parts.index("Desktop")
        if d_idx + 1 < len(parts):
            desk_child = Path(*parts[: d_idx + 2])
            if _safe_is_dir(desk_child) and not _is_forbidden_or_internal_path(desk_child):
                return str(desk_child)
    return ""


def _extract_paths_from_value(val: object, out: list[str]) -> None:
    if isinstance(val, str):
        s = val.strip()
        if not s:
            return
        for m in re.finditer(r"file:///([^\s\"'<>()\]]+)", s):
            out.append("file:///" + m.group(1))
        for m in re.finditer(r"(/(?:Users|var|private|tmp)/[^\s\"'<>()\[\]{}]+)", s):
            out.append(m.group(1))
        # Also preserve full path string when value itself looks like an absolute path (handles spaces)
        unquoted = s.strip("\"'")
        if unquoted.startswith(("/Users/", "/var/", "/private/", "/tmp/")):
            out.append(unquoted)
    elif isinstance(val, dict):
        for v in val.values():
            _extract_paths_from_value(v, out)
    elif isinstance(val, list):
        for item in val:
            _extract_paths_from_value(item, out)


def _pick_inferred_cwd(candidates: list[str]) -> str:
    counts: dict[str, int] = {}
    order: list[str] = []
    for raw in candidates:
        root = _infer_workspace_root_from_path(raw)
        if not root:
            continue
        if root not in counts:
            counts[root] = 0
            order.append(root)
        counts[root] += 1
    if not counts:
        return ""
    return max(order, key=lambda r: counts[r])


def _iso_from_mtime(path: Path) -> str:
    try:
        ts = path.stat().st_mtime
        return datetime.fromtimestamp(ts, tz=timezone.utc).isoformat()
    except OSError:
        return ""


def _scan_codex_file(path: Path) -> dict | None:
    session_id = path.stem
    cwd = ""
    fallback_paths: list[str] = []
    updated_at = ""
    first_user = fallback_user = ""
    fallback_count = 0
    turn_count = 0
    try:
        size_bytes = path.stat().st_size
        with path.open("r", encoding="utf-8", errors="ignore") as fh:
            for idx, line in enumerate(fh):
                if idx > 1500:
                    break
                line = line.strip()
                if not line:
                    continue
                try:
                    obj = json.loads(line)
                except ValueError:
                    continue
                if not isinstance(obj, dict):
                    continue
                ts = str(obj.get("timestamp") or "")
                if ts:
                    updated_at = ts
                otype = obj.get("type")
                payload = obj.get("payload") if isinstance(obj.get("payload"), dict) else {}
                if otype == "session_meta":
                    session_id = str(payload.get("id") or payload.get("session_id") or session_id)
                    cwd = str(payload.get("cwd") or cwd)
                    updated_at = str(payload.get("timestamp") or updated_at)
                elif otype == "event_msg" and payload.get("type") in ("user_message", "agent_message"):
                    msg = str(payload.get("message") or "").strip()
                    if payload["type"] == "user_message":
                        msg = denoiser._clean_codex_text(msg)
                        if not fallback_user:
                            fallback_user = msg
                    if msg:
                        fallback_count += 1
                elif otype == "response_item":
                    ptype = payload.get("type")
                    if ptype == "message":
                        role = payload.get("role")
                        if role in ("user", "assistant"):
                            txt = denoiser._extract_text_blocks(payload.get("content"))
                            if role == "user":
                                txt = denoiser._clean_codex_text(txt)
                            if txt:
                                turn_count += 1
                                if role == "user" and not first_user:
                                    first_user = txt
                                if len(fallback_paths) < 24:
                                    _extract_paths_from_value(txt, fallback_paths)
                    elif ptype == "function_call" and len(fallback_paths) < 24:
                        _extract_paths_from_value(payload.get("arguments"), fallback_paths)
    except OSError:
        return None
    if not turn_count:
        first_user, turn_count = fallback_user, fallback_count
    if not turn_count:
        return None
    if cwd and not _is_valid_discovered_workspace(cwd, require_exists=False):
        cwd = _pick_inferred_cwd(fallback_paths)
    elif not cwd and fallback_paths:
        cwd = _pick_inferred_cwd(fallback_paths)
    return {
        "id": f"codex:{session_id}",
        "session_id": session_id,
        "provider": "codex",
        "path": str(path),
        "cwd": cwd,
        "title": denoiser.session_title(first_user, path.stem),
        "turn_count": turn_count,
        "updated_at": updated_at or _iso_from_mtime(path),
        "size_bytes": size_bytes,
    }


def _scan_antigravity_file(path: Path) -> dict | None:
    conv_id = path.parent.parent.parent.name if len(path.parts) >= 4 else path.stem
    explicit_cwds: list[str] = []
    candidate_paths: list[str] = []
    updated_at = ""
    first_user = ""
    turn_count = 0
    try:
        size_bytes = path.stat().st_size
        with path.open("r", encoding="utf-8", errors="ignore") as fh:
            for idx, line in enumerate(fh):
                if idx > 1500:
                    break
                line = line.strip()
                if not line:
                    continue
                try:
                    obj = json.loads(line)
                except ValueError:
                    continue
                if not isinstance(obj, dict):
                    continue
                ts = str(obj.get("created_at") or "")
                if ts:
                    updated_at = ts
                otype = obj.get("type")
                raw_c = str(obj.get("content") or "")

                # 1. Explicit workspace blocks in prompts / system messages
                if raw_c and len(explicit_cwds) < 8:
                    for m in re.finditer(r"^(?:-\s+|Command Working Directory:\s*)(/[^\r\n]+)$", raw_c, re.MULTILINE):
                        cand_dir = m.group(1).strip()
                        if cand_dir.startswith(("/Users/", "/var/", "/private/", "/tmp/")):
                            explicit_cwds.append(cand_dir)

                # 2. Structured tool call args on planner turns
                tool_calls = obj.get("tool_calls")
                if tool_calls and len(candidate_paths) < 40:
                    _extract_paths_from_value(tool_calls, candidate_paths)

                # 3. Extract paths & turns across user/planner/executor/generic records
                if otype == "USER_INPUT":
                    txt = denoiser._clean_agy_user_text(raw_c)
                    if txt:
                        turn_count += 1
                        if not first_user:
                            first_user = txt
                    if raw_c and len(candidate_paths) < 40:
                        _extract_paths_from_value(raw_c, candidate_paths)
                elif otype in ("PLANNER_RESPONSE", "EXECUTOR_RESPONSE"):
                    trimmed = raw_c.strip()
                    if trimmed or tool_calls:
                        turn_count += 1
                    if trimmed and len(candidate_paths) < 40:
                        _extract_paths_from_value(trimmed, candidate_paths)
                elif raw_c and len(candidate_paths) < 40:
                    _extract_paths_from_value(raw_c[:4000], candidate_paths)
    except OSError:
        return None
    if turn_count == 0:
        return None
    cwd = ""
    for ec in explicit_cwds:
        if _is_valid_discovered_workspace(ec, require_exists=True):
            try:
                cwd = str(Path(ec).expanduser().resolve())
            except OSError:
                cwd = str(Path(ec).expanduser())
            break
    if not cwd:
        cwd = _pick_inferred_cwd(explicit_cwds + candidate_paths)
    return {
        "id": f"antigravity:{conv_id}",
        "session_id": conv_id,
        "provider": "antigravity",
        "path": str(path),
        "cwd": cwd,
        "title": denoiser.session_title(first_user, conv_id[:12]),
        "turn_count": turn_count,
        "updated_at": updated_at or _iso_from_mtime(path),
        "size_bytes": size_bytes,
    }


def _scan_pi_file(path: Path) -> dict | None:
    session_id = path.stem
    cwd = ""
    fallback_paths: list[str] = []
    updated_at = ""
    first_user = ""
    turn_count = 0
    try:
        size_bytes = path.stat().st_size
        with path.open("r", encoding="utf-8", errors="ignore") as fh:
            for idx, line in enumerate(fh):
                if idx > 1500:
                    break
                line = line.strip()
                if not line:
                    continue
                try:
                    obj = json.loads(line)
                except ValueError:
                    continue
                if not isinstance(obj, dict):
                    continue
                ts = str(obj.get("timestamp") or "")
                if ts:
                    updated_at = ts
                otype = obj.get("type")
                if otype == "session":
                    session_id = str(obj.get("id") or session_id)
                    cwd = str(obj.get("cwd") or cwd)
                elif otype == "message":
                    msg = obj.get("message")
                    if isinstance(msg, dict):
                        role = msg.get("role")
                        if role in ("user", "assistant"):
                            txt = denoiser._extract_text_blocks(msg.get("content"))
                            if txt:
                                turn_count += 1
                                if role == "user" and not first_user:
                                    first_user = txt
                        if len(fallback_paths) < 24:
                            _extract_paths_from_value(msg.get("content"), fallback_paths)
    except OSError:
        return None
    if turn_count == 0:
        return None
    if cwd and not _is_valid_discovered_workspace(cwd, require_exists=False):
        cwd = _pick_inferred_cwd(fallback_paths)
    elif not cwd and fallback_paths:
        cwd = _pick_inferred_cwd(fallback_paths)
    return {
        "id": f"pi:{session_id}",
        "session_id": session_id,
        "provider": "pi",
        "path": str(path),
        "cwd": cwd,
        "title": denoiser.session_title(first_user, path.stem),
        "turn_count": turn_count,
        "updated_at": updated_at or _iso_from_mtime(path),
        "size_bytes": size_bytes,
    }


def _scan_claude_file(path: Path) -> dict | None:
    session_id = path.stem
    cwd = ""
    fallback_paths: list[str] = []
    updated_at = ""
    first_user = ""
    turn_count = 0
    try:
        size_bytes = path.stat().st_size
        with path.open("r", encoding="utf-8", errors="ignore") as fh:
            for idx, line in enumerate(fh):
                if idx > 1500:
                    break
                line = line.strip()
                if not line:
                    continue
                try:
                    obj = json.loads(line)
                except ValueError:
                    continue
                if not isinstance(obj, dict):
                    continue
                if obj.get("sessionId") and session_id == path.stem:
                    session_id = str(obj["sessionId"])
                if obj.get("cwd") and not cwd:
                    cwd = str(obj["cwd"])
                if obj.get("project") and not cwd:
                    cwd = str(obj["project"])
                ts = str(obj.get("timestamp") or "")
                if ts:
                    updated_at = ts
                msg = obj.get("message") if isinstance(obj.get("message"), dict) else None
                if msg and msg.get("role") in ("user", "assistant"):
                    txt = denoiser._extract_text_blocks(msg.get("content"))
                    if msg.get("role") == "user":
                        txt = denoiser._clean_claude_text(txt)
                    if txt:
                        turn_count += 1
                        if msg.get("role") == "user" and not first_user:
                            first_user = txt
                    if len(fallback_paths) < 24:
                        _extract_paths_from_value(msg.get("content"), fallback_paths)
    except OSError:
        return None
    if turn_count == 0:
        return None
    if cwd and not _is_valid_discovered_workspace(cwd, require_exists=False):
        cwd = _pick_inferred_cwd(fallback_paths)
    elif not cwd and fallback_paths:
        cwd = _pick_inferred_cwd(fallback_paths)
    return {
        "id": f"claude:{session_id}",
        "session_id": session_id,
        "provider": "claude",
        "path": str(path),
        "cwd": cwd,
        "title": denoiser.session_title(first_user, path.stem),
        "turn_count": turn_count,
        "updated_at": updated_at or _iso_from_mtime(path),
        "size_bytes": size_bytes,
    }


def default_roots() -> dict[str, list[Path]]:
    home = Path.home()
    return {
        "codex": [home / ".codex" / "sessions", home / ".codex" / "archived_sessions"],
        "antigravity": [
            home / ".gemini" / "antigravity" / "brain",
            home / ".gemini" / "antigravity-cli" / "brain",
        ],
        "pi": [home / ".pi" / "agent" / "sessions"],
        "claude": [home / ".claude" / "projects", home / ".claude" / "sessions"],
    }


def discover_sessions(
    *,
    roots: dict[str, list[Path]] | None = None,
    query: str = "",
    provider: str = "",
    providers: set[str] | list[str] | None = None,
    limit: int = 120,
    linked_paths: set[str] | None = None,
) -> dict:
    """Scan local AI sessions read-only and group them by valid project workspace."""
    is_live_scan = roots is None
    scan_roots = roots or default_roots()
    linked = linked_paths or set()
    allowed_providers: set[str] | None = None
    if providers:
        allowed_providers = {str(p).strip().lower() for p in providers if str(p).strip()}
    candidates: list[tuple[float, str, Path]] = []

    for prov, dirs in scan_roots.items():
        if provider and prov != provider:
            continue
        if allowed_providers is not None and prov not in allowed_providers:
            continue
        for root_dir in dirs:
            if not _safe_is_dir(root_dir):
                continue
            if prov == "antigravity":
                for brain_dir in _safe_iterdir(root_dir):
                    if not _safe_is_dir(brain_dir):
                        continue
                    logs_dir = brain_dir / ".system_generated" / "logs"
                    full_p = logs_dir / "transcript_full.jsonl"
                    compact_p = logs_dir / "transcript.jsonl"
                    target = full_p if _safe_is_file(full_p) else (compact_p if _safe_is_file(compact_p) else None)
                    if target:
                        try:
                            candidates.append((target.stat().st_mtime, prov, target))
                        except OSError:
                            pass
            else:
                for p in _safe_rglob_jsonl(root_dir):
                    try:
                        if _safe_is_file(p):
                            candidates.append((p.stat().st_mtime, prov, p))
                    except OSError:
                        pass

    candidates.sort(key=lambda x: x[0], reverse=True)
    max_parse = max(limit * 4, 300)
    sessions: list[dict] = []
    q = query.strip().casefold()

    for _, prov, path in candidates[:max_parse]:
        if prov == "codex":
            item = _scan_codex_file(path)
        elif prov == "antigravity":
            item = _scan_antigravity_file(path)
        elif prov == "pi":
            item = _scan_pi_file(path)
        else:
            item = _scan_claude_file(path)
        if not item:
            continue
        item["already_linked"] = str(path.resolve()) in linked or str(path) in linked
        if q:
            haystack = " ".join([item["title"], item["cwd"], item["provider"], item["path"]]).casefold()
            if q not in haystack:
                continue
        sessions.append(item)
        if len(sessions) >= limit:
            break

    raw_cwds = {str(s.get("cwd") or "").strip() for s in sessions if str(s.get("cwd") or "").strip()}
    ws_buckets: dict[str, dict] = {}
    for sess in sessions:
        raw_cwd = str(sess.get("cwd") or "").strip()
        if not _is_valid_discovered_workspace(raw_cwd, raw_cwds, require_exists=is_live_scan):
            continue
        bucket = ws_buckets.get(raw_cwd)
        if not bucket:
            title = Path(raw_cwd).name or raw_cwd
            bucket = {
                "workspace_path": raw_cwd,
                "title": title,
                "session_count": 0,
                "providers": [],
                "session_ids": [],
                "latest_updated_at": sess["updated_at"],
            }
            ws_buckets[raw_cwd] = bucket
        bucket["session_count"] += 1
        bucket["session_ids"].append(sess["id"])
        if sess["provider"] not in bucket["providers"]:
            bucket["providers"].append(sess["provider"])
        if sess["updated_at"] > bucket["latest_updated_at"]:
            bucket["latest_updated_at"] = sess["updated_at"]

    workspaces = sorted(
        ws_buckets.values(),
        key=lambda w: (w["latest_updated_at"], w["session_count"]),
        reverse=True,
    )

    return {
        "sessions": sessions,
        "workspaces": workspaces,
        "total_candidates": len(candidates),
    }
