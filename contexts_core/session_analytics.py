"""Cached read-only session parsing & token-attribution analytics for Contexts."""
from __future__ import annotations

from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re

from contexts_core import denoiser

PROVIDER_LABELS = {
    "codex": "Codex",
    "antigravity": "Antigravity",
    "pi": "Pi",
    "claude": "Claude Code",
}

_RAW_TITLE_RE = re.compile(r"^(?:rollout-|\d{4}-\d{2}-\d{2}T|transcript(?:\.jsonl)?$)", re.IGNORECASE)
_CACHE_VERSION = 3


def _cache_path(home: Path) -> Path:
    return home / "session_cache.json"


def load_session_cache(home: Path) -> dict:
    p = _cache_path(home)
    if not p.is_file():
        return {"version": _CACHE_VERSION, "entries": {}}
    try:
        raw = json.loads(p.read_text(encoding="utf-8"))
        if isinstance(raw, dict) and raw.get("version") == _CACHE_VERSION and isinstance(raw.get("entries"), dict):
            return raw
    except (OSError, ValueError):
        pass
    return {"version": _CACHE_VERSION, "entries": {}}


def save_session_cache(home: Path, cache: dict) -> None:
    p = _cache_path(home)
    tmp = home / f"session_cache.json.tmp.{os.getpid()}"
    try:
        tmp.write_text(json.dumps(cache, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
        os.replace(tmp, p)
    except OSError:
        try:
            if tmp.exists():
                tmp.unlink()
        except OSError:
            pass


def _is_raw_session_title(title: str) -> bool:
    t = title.strip()
    if not t:
        return True
    if t.lower().endswith(".jsonl"):
        return True
    return bool(_RAW_TITLE_RE.match(t))


def _derive_short_title(goal: str, fallback: str) -> str:
    for raw_line in goal.splitlines():
        line = re.sub(r"^[#>\-*\s`]+", "", raw_line).strip()
        if not line:
            continue
        line = re.sub(r"https?://\S+", "", line).strip()
        line = re.sub(r"\*\*([^*]+)\*\*", r"\1", line)
        line = re.sub(r"`([^`]+)`", r"\1", line)
        line = re.sub(r"\s+", " ", line).strip(" ：:，,。")
        if not line:
            continue
        if len(line) > 34:
            # Prefer breaking at clause boundary when reasonably long
            for sep in ("。", "？", "?", "！", "，", ","):
                idx = line.find(sep, 8)
                if 8 <= idx <= 34:
                    return line[:idx]
            return line[:33].rstrip() + "…"
        return line
    return fallback


def _resolve_actual_session_path(path: Path, provider: str) -> Path:
    return denoiser.session_source(path) if provider == "antigravity" else path


def _iso_from_stat(path: Path) -> str:
    try:
        return datetime.fromtimestamp(path.stat().st_mtime, tz=timezone.utc).isoformat()
    except OSError:
        return ""


def _compact_segment(text: str, *, max_snippet: int = 1200) -> dict:
    """Keep enough text to match paths/filenames while bounding cache size."""
    cleaned = text.strip()
    return {
        "text": cleaned[:max_snippet],
        "chars": len(cleaned),
    }


def _extract_codex_analytics(path: Path) -> dict:
    goal = ""
    fallback_goal = ""
    session_title = ""
    timestamp = ""
    turn_count = 0
    dialog_chars = 0
    tool_segments: list[dict] = []
    explicit_usage: dict[str, int] = {}
    call_targets: dict[str, str] = {}

    with path.open("r", encoding="utf-8", errors="ignore") as fh:
        for line in fh:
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
                timestamp = ts
            otype = obj.get("type")
            if otype == "contexts_usage" and isinstance(obj.get("usage"), dict):
                for k, v in obj["usage"].items():
                    if isinstance(v, (int, float)) and v > 0:
                        explicit_usage[str(k)] = int(v)
                if isinstance(obj.get("title"), str) and obj["title"].strip():
                    session_title = obj["title"].strip()
                continue

            payload = obj.get("payload") if isinstance(obj.get("payload"), dict) else {}
            if otype == "session_meta":
                timestamp = str(payload.get("timestamp") or timestamp)
            elif otype == "response_item":
                ptype = payload.get("type")
                if ptype == "message":
                    role = payload.get("role")
                    if role not in ("user", "assistant"):
                        continue
                    raw = denoiser._extract_text_blocks(payload.get("content"))
                    cleaned = denoiser._clean_codex_text(raw) if role == "user" else raw.strip()
                    if not cleaned:
                        continue
                    turn_count += 1
                    if role == "user":
                        dialog_chars += len(cleaned)
                        if not goal:
                            goal = cleaned
                elif ptype in ("function_call", "custom_tool_call"):
                    cid = str(payload.get("call_id") or "")
                    name = str(payload.get("name") or "")
                    args = str(payload.get("arguments") or payload.get("input") or "")
                    combined = f"{name} {args}".strip()
                    if cid:
                        call_targets[cid] = combined[:400]
                    if combined:
                        tool_segments.append(_compact_segment(combined) | {"request": True})
                elif ptype in ("function_call_output", "custom_tool_call_output"):
                    cid = str(payload.get("call_id") or "")
                    out = str(payload.get("output") or "")
                    hint = call_targets.get(cid, "")
                    combined = f"{hint}\n{out}" if hint else out
                    if out:
                        tool_segments.append(_compact_segment(combined, max_snippet=1600) | {"chars": len(out)})
            elif otype == "event_msg" and payload.get("type") == "user_message":
                msg = denoiser._clean_codex_text(str(payload.get("message") or ""))
                if msg and not fallback_goal:
                    fallback_goal = msg

    if not goal:
        goal = fallback_goal
    return {
        "provider": "codex",
        "goal": goal,
        "session_title": session_title,
        "timestamp": timestamp or _iso_from_stat(path),
        "turn_count": turn_count,
        "dialog_chars": dialog_chars or len(goal),
        "tool_segments": tool_segments,
        "explicit_usage": explicit_usage,
    }


def _extract_antigravity_analytics(path: Path) -> dict:
    goal = ""
    session_title = ""
    timestamp = ""
    turn_count = 0
    dialog_chars = 0
    tool_segments: list[dict] = []
    explicit_usage: dict[str, int] = {}

    with path.open("r", encoding="utf-8", errors="ignore") as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
            except ValueError:
                continue
            if not isinstance(obj, dict):
                continue
            ts = str(obj.get("created_at") or obj.get("timestamp") or "")
            if ts:
                timestamp = ts
            otype = obj.get("type")
            if otype == "contexts_usage" and isinstance(obj.get("usage"), dict):
                for k, v in obj["usage"].items():
                    if isinstance(v, (int, float)) and v > 0:
                        explicit_usage[str(k)] = int(v)
                if isinstance(obj.get("title"), str) and obj["title"].strip():
                    session_title = obj["title"].strip()
                continue
            if otype == "USER_INPUT":
                cleaned = denoiser._clean_agy_user_text(str(obj.get("content") or ""))
                if cleaned:
                    turn_count += 1
                    dialog_chars += len(cleaned)
                    if not goal:
                        goal = cleaned
            elif otype in ("PLANNER_RESPONSE", "EXECUTOR_RESPONSE"):
                content = str(obj.get("content") or "").strip()
                if content:
                    turn_count += 1
            elif otype == "GENERIC":
                content = str(obj.get("content") or "").strip()
                if content:
                    tool_segments.append(_compact_segment(content))

    return {
        "provider": "antigravity",
        "goal": goal,
        "session_title": session_title,
        "timestamp": timestamp or _iso_from_stat(path),
        "turn_count": turn_count,
        "dialog_chars": dialog_chars or len(goal),
        "tool_segments": tool_segments,
        "explicit_usage": explicit_usage,
    }


def _extract_pi_analytics(path: Path) -> dict:
    goal = ""
    session_title = ""
    timestamp = ""
    turn_count = 0
    dialog_chars = 0
    tool_segments: list[dict] = []
    explicit_usage: dict[str, int] = {}
    call_targets: dict[str, str] = {}

    with path.open("r", encoding="utf-8", errors="ignore") as fh:
        for line in fh:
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
                timestamp = ts
            otype = obj.get("type")
            if otype == "contexts_usage" and isinstance(obj.get("usage"), dict):
                for k, v in obj["usage"].items():
                    if isinstance(v, (int, float)) and v > 0:
                        explicit_usage[str(k)] = int(v)
                if isinstance(obj.get("title"), str) and obj["title"].strip():
                    session_title = obj["title"].strip()
                continue
            if otype == "session_info" and isinstance(obj.get("name"), str) and obj["name"].strip():
                session_title = obj["name"].strip()
            elif otype == "message":
                msg = obj.get("message")
                if not isinstance(msg, dict):
                    continue
                role = msg.get("role")
                content = msg.get("content")
                if role in ("user", "assistant"):
                    txt = denoiser._extract_text_blocks(content)
                    if txt:
                        turn_count += 1
                        if role == "user":
                            dialog_chars += len(txt)
                            if not goal:
                                goal = txt
                    if role == "assistant" and isinstance(content, list):
                        for blk in content:
                            if isinstance(blk, dict) and blk.get("type") == "toolCall":
                                cid = str(blk.get("id") or "")
                                name = str(blk.get("name") or "")
                                args_s = json.dumps(blk.get("arguments") or {}, ensure_ascii=False)
                                combined = f"{name} {args_s}".strip()
                                if cid:
                                    call_targets[cid] = combined[:400]
                                if combined:
                                    tool_segments.append(_compact_segment(combined) | {"request": True})
                elif role == "toolResult":
                    cid = str(msg.get("toolCallId") or "")
                    txt = denoiser._extract_text_blocks(content)
                    hint = call_targets.get(cid, "")
                    combined = f"{hint}\n{txt}" if hint else txt
                    if txt or hint:
                        tool_segments.append(_compact_segment(combined, max_snippet=1600) | {"chars": len(txt)})

    return {
        "provider": "pi",
        "goal": goal,
        "session_title": session_title,
        "timestamp": timestamp or _iso_from_stat(path),
        "turn_count": turn_count,
        "dialog_chars": dialog_chars or len(goal),
        "tool_segments": tool_segments,
        "explicit_usage": explicit_usage,
    }


def _extract_claude_analytics(path: Path) -> dict:
    goal = ""
    session_title = ""
    timestamp = ""
    turn_count = 0
    dialog_chars = 0
    tool_segments: list[dict] = []
    explicit_usage: dict[str, int] = {}
    call_targets: dict[str, str] = {}

    with path.open("r", encoding="utf-8", errors="ignore") as fh:
        for line in fh:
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
                timestamp = ts
            if obj.get("type") == "contexts_usage" and isinstance(obj.get("usage"), dict):
                for k, v in obj["usage"].items():
                    if isinstance(v, (int, float)) and v > 0:
                        explicit_usage[str(k)] = int(v)
                if isinstance(obj.get("title"), str) and obj["title"].strip():
                    session_title = obj["title"].strip()
                continue
            msg = obj.get("message") if isinstance(obj.get("message"), dict) else None
            if msg and msg.get("role") in ("user", "assistant"):
                role = msg["role"]
                content = msg.get("content")
                raw = denoiser._extract_text_blocks(content)
                cleaned = denoiser._clean_claude_text(raw) if role == "user" else raw
                if cleaned:
                    turn_count += 1
                    if role == "user":
                        dialog_chars += len(cleaned)
                        if not goal:
                            goal = cleaned
                if isinstance(content, list):
                    for blk in content:
                        if not isinstance(blk, dict):
                            continue
                        btype = blk.get("type")
                        if btype == "tool_use":
                            cid = str(blk.get("id") or "")
                            name = str(blk.get("name") or "")
                            inp = json.dumps(blk.get("input") or {}, ensure_ascii=False)
                            combined = f"{name} {inp}".strip()
                            if cid:
                                call_targets[cid] = combined[:400]
                            tool_segments.append(_compact_segment(combined) | {"request": True})
                        elif btype == "tool_result":
                            cid = str(blk.get("tool_use_id") or "")
                            txt = denoiser._extract_text_blocks(blk.get("content"))
                            hint = call_targets.get(cid, "")
                            combined = f"{hint}\n{txt}" if hint else txt
                            if txt or hint:
                                tool_segments.append(_compact_segment(combined, max_snippet=1600) | {"chars": len(txt)})
            elif "display" in obj and isinstance(obj.get("display"), str):
                cleaned = denoiser._clean_claude_text(obj["display"])
                if cleaned:
                    turn_count += 1
                    dialog_chars += len(cleaned)
                    if not goal:
                        goal = cleaned

    return {
        "provider": "claude",
        "goal": goal,
        "session_title": session_title,
        "timestamp": timestamp or _iso_from_stat(path),
        "turn_count": turn_count,
        "dialog_chars": dialog_chars or len(goal),
        "tool_segments": tool_segments,
        "explicit_usage": explicit_usage,
    }


def get_parsed_session(home: Path, path: Path, provider: str, cache: dict | None = None) -> tuple[dict, bool]:
    """Return (parsed_analytics_dict, cache_dirty)."""
    actual = _resolve_actual_session_path(path, provider)
    if not actual.is_file():
        return {
            "provider": provider,
            "goal": "",
            "session_title": "",
            "timestamp": "",
            "turn_count": 0,
            "dialog_chars": 0,
            "tool_segments": [],
            "explicit_usage": {},
        }, False

    st = actual.stat()
    cache_key = str(actual)
    entries = cache["entries"] if cache is not None else {}
    cached = entries.get(cache_key)
    if (
        isinstance(cached, dict)
        and cached.get("mtime_ns") == st.st_mtime_ns
        and cached.get("size") == st.st_size
    ):
        return cached["data"], False

    if provider == "codex":
        data = _extract_codex_analytics(actual)
    elif provider == "antigravity":
        data = _extract_antigravity_analytics(actual)
    elif provider == "pi":
        data = _extract_pi_analytics(actual)
    else:
        data = _extract_claude_analytics(actual)

    if cache is not None:
        entries[cache_key] = {
            "mtime_ns": st.st_mtime_ns,
            "size": st.st_size,
            "data": data,
        }
    return data, cache is not None


def _needles_for_item(item: dict) -> list[str]:
    needles: list[str] = []
    path_str = str(item.get("path") or "").strip()
    if path_str:
        p = Path(path_str)
        needles.append(path_str.casefold())
        if len(p.name) >= 4:
            needles.append(p.name.casefold())
        if len(p.stem) >= 5:
            needles.append(p.stem.casefold())
    title = str(item.get("title") or "").strip()
    if len(title) >= 4:
        needles.append(title.casefold())
    # Deduplicate preserving order
    seen: set[str] = set()
    out: list[str] = []
    for n in needles:
        if n not in seen:
            seen.add(n)
            out.append(n)
    return out


def compute_session_runs(
    home: Path,
    task: dict,
    *,
    canonical_fn,
    workspace_map: dict | None = None,
) -> list[dict]:
    """Build analyzed session runs for a task using cached JSONL parsing."""
    items = task.get("items", [])
    session_items = [it for it in items if it.get("kind") == "session"]
    if not session_items:
        return []

    non_session_items = [it for it in items if it.get("kind") != "session"]
    project_map_path = str((workspace_map or {}).get("project_map_path") or "")
    code_map_path = str((workspace_map or {}).get("code_map_path") or "")

    # Build lookup targets for attribution
    item_targets: list[tuple[str, list[str], str]] = []
    by_basename: dict[str, str] = {}
    by_title: dict[str, str] = {}
    for it in non_session_items:
        ck = canonical_fn(it)
        p_str = str(it.get("path") or "")
        basename = Path(p_str).name if p_str else ""
        if basename == "PROJECT_MAP.md" and project_map_path and p_str == project_map_path:
            target_key = "project"
        elif basename == "CODEBASE.md" and code_map_path and p_str == code_map_path:
            target_key = "code"
        else:
            target_key = ck
        needles = _needles_for_item(it)
        if needles:
            item_targets.append((target_key, needles, p_str))
        if basename:
            by_basename[basename.casefold()] = target_key
        if it.get("title"):
            by_title[str(it["title"]).casefold()] = target_key

    cache = load_session_cache(home)
    cache_dirty = False
    runs: list[dict] = []

    for it in session_items:
        p_str = str(it.get("path") or "")
        p = Path(p_str).expanduser() if p_str else None
        provider = str(it.get("format") or "codex")
        if p and p.exists():
            parsed, dirty = get_parsed_session(home, p, provider, cache=cache)
            cache_dirty = cache_dirty or dirty
            # Reuse the cached goal for the snapshot's copy of older labels.
            if provider == "codex":
                it.update(denoiser.codex_display_item(it, goal=parsed.get("goal", "")))
        else:
            parsed = {
                "provider": provider,
                "goal": str(it.get("preview") or ""),
                "session_title": "",
                "timestamp": str(it.get("added_at") or ""),
                "turn_count": int(it.get("turn_count") or 0),
                "dialog_chars": len(str(it.get("preview") or "")),
                "tool_segments": [],
                "explicit_usage": {},
            }

        usage: dict[str, int] = {}
        explicit = parsed.get("explicit_usage") or {}
        if explicit:
            for k, v in explicit.items():
                kl = str(k).casefold()
                if k in ("dialog", "tools", "project", "code"):
                    usage[k] = usage.get(k, 0) + int(v)
                elif kl in by_basename:
                    usage[by_basename[kl]] = usage.get(by_basename[kl], 0) + int(v)
                elif kl in by_title:
                    usage[by_title[kl]] = usage.get(by_title[kl], 0) + int(v)
                else:
                    # Match canonical key or substring
                    matched_key = next((ck for ck, _, raw_p in item_targets if raw_p == k or ck == k), "")
                    if matched_key:
                        usage[matched_key] = usage.get(matched_key, 0) + int(v)
        else:
            # Attribute a response only once. A mention in the prompt or in an
            # assistant reply is not evidence that a file was read.
            chars_by_key: dict[str, int] = {"dialog": parsed.get("dialog_chars", 0)}
            for seg in parsed.get("tool_segments", []):
                chars = int(seg.get("chars") or 0)
                if chars <= 0:
                    continue
                targets: list[str] = []
                if not seg.get("request"):
                    text = str(seg.get("text") or "").casefold()
                    if "project_map.md" in text:
                        targets.append("project")
                    if "codebase.md" in text:
                        targets.append("code")
                    for target_key, needles, _ in item_targets:
                        if target_key not in targets and any(n in text for n in needles):
                            targets.append(target_key)
                if not targets:
                    targets = ["tools"]
                share, extra = divmod(chars, len(targets))
                for i, key in enumerate(targets):
                    chars_by_key[key] = chars_by_key.get(key, 0) + share + (i < extra)

            # Keep proportional, uncapped estimates. Visibility of tiny values
            # belongs to the renderer, never to fabricated token counts.
            usage = {key: max(1, round(chars / 3.2)) for key, chars in chars_by_key.items() if chars > 0}

        raw_item_title = str(it.get("title") or "").strip()
        if not _is_raw_session_title(raw_item_title):
            title = raw_item_title
        elif parsed.get("session_title"):
            title = str(parsed["session_title"])
        else:
            title = _derive_short_title(parsed.get("goal") or str(it.get("preview") or ""), raw_item_title or "Session")

        goal_text = str(parsed.get("goal") or it.get("preview") or title).strip()
        ts = str(parsed.get("timestamp") or it.get("added_at") or "")
        runs.append({
            "id": it["id"],
            "item_id": it["id"],
            "task_id": task["id"],
            "title": title,
            "client": PROVIDER_LABELS.get(provider, provider.title()),
            "at": ts,
            "path": p_str,
            "goal": goal_text,
            "turn_count": int(parsed.get("turn_count") or it.get("turn_count") or 0),
            "usage": usage,
        })

    if cache_dirty:
        save_session_cache(home, cache)

    runs.sort(key=lambda r: r.get("at", ""), reverse=True)
    return runs
