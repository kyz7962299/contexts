"""Cached parser for PROJECT_MAP.md and CODEBASE.md into structured workspace maps."""
from __future__ import annotations

from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import subprocess

from contexts_core import evidence

_CACHE_VERSION = 5
PROJECT_MAP_LINE_LIMIT = 150
_CODE_EXTENSIONS = {".swift", ".py", ".ts", ".tsx", ".js", ".jsx"}
_TREE_ENTRY_RE = re.compile(r"^[\s│├└─]+([^\s#]+?)(?:/\s*(?:#\s*(.*))?|\s*(?:#\s*(.*))?)$")
_SWIFT_SYMBOL_RE = re.compile(r"\b(?:struct|class|enum|actor|func)\s+([A-Za-z_][A-Za-z0-9_]*)")
_PY_SYMBOL_RE = re.compile(r"^(?:def|class)\s+([A-Za-z_][A-Za-z0-9_]*)", re.MULTILINE)


def _cache_path(home: Path) -> Path:
    return home / "map_cache.json"


def _load_cache(home: Path) -> dict:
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


def _save_cache(home: Path, cache: dict) -> None:
    p = _cache_path(home)
    tmp = home / f"map_cache.json.tmp.{os.getpid()}"
    try:
        tmp.write_text(json.dumps(cache, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
        os.replace(tmp, p)
    except OSError:
        try:
            if tmp.exists():
                tmp.unlink()
        except OSError:
            pass


def _strip_md(text: str) -> str:
    text = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", text)
    text = re.sub(r"\*\*([^*]+)\*\*", r"\1", text)
    text = re.sub(r"`([^`]+)`", r"\1", text)
    return re.sub(r"\s+", " ", text).strip()


def _earliest_project_map_created_at(path: Path) -> str:
    """Return the earliest known creation timestamp (ISO-8601 UTC) for a PROJECT_MAP.md."""
    candidates: list[float] = []
    try:
        st = path.stat()
        bt = getattr(st, "st_birthtime", None)
        if bt is not None and float(bt) > 0:
            candidates.append(float(bt))
        if float(st.st_mtime) > 0:
            candidates.append(float(st.st_mtime))
    except OSError:
        pass

    try:
        res = subprocess.run(
            [
                "git",
                "-C",
                str(path.parent),
                "log",
                "--diff-filter=A",
                "--follow",
                "--format=%at",
                "--",
                path.name,
            ],
            capture_output=True,
            text=True,
            timeout=1.2,
            check=False,
        )
        if res.returncode == 0 and res.stdout:
            lines = [ln.strip() for ln in res.stdout.splitlines() if ln.strip()]
            if lines:
                ts = float(lines[-1])
                if ts > 0:
                    candidates.append(ts)
    except (OSError, ValueError, subprocess.SubprocessError):
        pass

    if not candidates:
        return ""
    return datetime.fromtimestamp(min(candidates), tz=timezone.utc).isoformat()


def _parse_project_map(path: Path) -> dict:
    try:
        text = path.read_text(encoding="utf-8", errors="ignore")
    except (PermissionError, OSError):
        return {
            "created_at": _earliest_project_map_created_at(path),
            "background": "",
            "conventions": "",
            "next_steps": "",
            "milestones": [],
        }
    lines = text.splitlines()
    sections: list[tuple[str, int, int, list[str]]] = []
    cur_title = "__intro__"
    cur_start = 1
    cur_lines: list[str] = []

    for idx, line in enumerate(lines, start=1):
        m = re.match(r"^(#{1,3})\s+(.+?)\s*$", line)
        if m:
            if cur_lines:
                sections.append((cur_title, cur_start, idx - 1, cur_lines))
            cur_title = m.group(2).strip()
            cur_start = idx
            cur_lines = []
        else:
            cur_lines.append(line)
    if cur_lines:
        sections.append((cur_title, cur_start, len(lines), cur_lines))

    def _clean_block(raw_lines: list[str], limit: int = 4) -> str:
        picked: list[str] = []
        for ln in raw_lines:
            s = ln.strip()
            if not s or s == "---" or s.startswith("| ---"):
                continue
            if s.startswith("|"):
                cells = [_strip_md(c) for c in s.strip("|").split("|")]
                cells = [c for c in cells if c]
                if cells:
                    picked.append(" · ".join(cells))
            elif s.startswith(("- ", "* ", "• ")):
                picked.append(_strip_md(s[2:]))
            else:
                cleaned = re.sub(r"^\d+\s*[.)、]\s+", "", s)
                picked.append(_strip_md(cleaned))
            if len(picked) >= limit:
                break
        return "\n".join(picked).strip()

    background = ""
    goal = ""
    goal_priority = 0
    conventions = ""
    next_steps = ""
    milestones: list[str] = []

    for title, s_ln, e_ln, body in sections:
        tl = title.casefold()
        is_milestone_heading = any(
            k in tl for k in ("历程", "路线", "演进", "里程碑", "阶段", "时间线", "timeline", "roadmap", "milestone", "history")
        )
        content = _clean_block(body, limit=6 if is_milestone_heading else 5)
        if not content:
            continue
        # A preamble, project name or old build note can precede the live goal.
        heading = re.sub(r"^[\d.、)\s]+", "", _strip_md(tl))
        priority = 0
        if heading.startswith(("当前目标", "现阶段目标", "current goal", "current objective")):
            priority = 2
        elif heading.startswith(("项目目标", "目标与", "project goal", "project objective")) or heading in ("目标", "goal", "goals"):
            priority = 1
        if priority and priority >= goal_priority and not is_milestone_heading:
            goal, goal_priority = content, priority
        if not background and (title == "__intro__" or any(k in tl for k in ("项目", "阅读入口", "背景", "目标", "map", "存档", "概况"))):
            if not is_milestone_heading:
                background = content
        if not conventions and any(k in tl for k in ("关键决策", "约定", "分工", "where each", "决策", "原则", "迁移记录")):
            conventions = content
        if not next_steps and any(k in tl for k in ("下一步", "resume", "next", "待办", "todo", "计划")):
            next_steps = content
        if not milestones and is_milestone_heading:
            milestones = [ln for ln in content.splitlines() if ln]

    if not background:
        for _, _, _, body in sections:
            c = _clean_block(body, limit=4)
            if c:
                background = c
                break

    if not milestones:
        inferred_milestones = [
            _strip_md(title)
            for title, _, _, _ in sections
            if re.search(r"(?:Build\s*\d+|\b\d{4}[-/.]\d{1,2}\b|阶段|Phase\s*\d+)", title, re.IGNORECASE)
        ]
        if inferred_milestones:
            milestones = inferred_milestones[-6:]

    return {
        "created_at": _earliest_project_map_created_at(path),
        "background": goal or background,
        "explicit_goal": bool(goal),
        "line_count": len(lines),
        "conventions": conventions,
        "next_steps": next_steps,
        "milestones": milestones,
    }


def _infer_symbol(file_path: Path) -> str:
    if not file_path.is_file():
        return file_path.stem
    try:
        snippet = file_path.read_text(encoding="utf-8", errors="ignore")[:12000]
    except OSError:
        return file_path.stem
    if file_path.suffix.lower() == ".swift":
        m = _SWIFT_SYMBOL_RE.search(snippet)
        if m:
            return m.group(1)
    elif file_path.suffix.lower() == ".py":
        m = _PY_SYMBOL_RE.search(snippet)
        if m:
            return m.group(1)
    return file_path.stem


def _parse_codebase(path: Path, workspace_root: Path | None) -> list[dict]:
    try:
        text = path.read_text(encoding="utf-8", errors="ignore")
    except (PermissionError, OSError):
        return []
    lines = text.splitlines()
    modules: list[dict] = []
    seen: set[str] = set()

    # Parse ASCII directory tree blocks if present
    dir_stack: list[tuple[int, str]] = []
    in_fence = False
    for line_no, raw in enumerate(lines, start=1):
        stripped = raw.strip()
        if stripped.startswith("```"):
            in_fence = not in_fence
            dir_stack = []
            continue
        if not in_fence:
            continue
        if not any(ch in raw for ch in ("├", "└", "│")):
            continue
        # Estimate indentation depth from leading tree characters
        prefix_len = len(raw) - len(raw.lstrip(" │├└─"))
        depth = prefix_len // 4
        m = _TREE_ENTRY_RE.match(raw)
        if not m:
            continue
        name = m.group(1).strip()
        comment = (m.group(2) or m.group(3) or "").strip()
        is_dir = "/" in raw.split("#")[0].rstrip() and Path(name).suffix == ""
        while dir_stack and dir_stack[-1][0] >= depth:
            dir_stack.pop()
        if is_dir or not Path(name).suffix:
            clean_dir = name.strip("/")
            dir_stack.append((depth, clean_dir))
            continue

        rel_dir = "/".join(part for _, part in dir_stack) or "."
        rel_full = f"{rel_dir}/{name}" if rel_dir != "." else name
        if rel_full in seen:
            continue
        seen.add(rel_full)

        resolved_file = (workspace_root / rel_full) if workspace_root else None
        if resolved_file and not resolved_file.is_file():
            resolved_file = None
        ext = Path(name).suffix.lower()
        if ext not in _CODE_EXTENSIONS and not comment:
            continue
        label = _strip_md(comment.split("（")[0].split("：")[0])[:28] if comment else Path(name).stem
        symbol = _infer_symbol(resolved_file) if resolved_file else Path(name).stem
        modules.append({
            "directory": rel_dir,
            "filename": name,
            "label": label or Path(name).stem,
            "symbol": symbol,
            "excerpt": comment or f"位于 {rel_full}",
            "path": str(resolved_file) if resolved_file else "",
            "ref": f"CODEBASE.md · L{line_no}",
        })
        if len(modules) >= 24:
            break

    # Also check Markdown table rows for module/lab entries if no tree modules found
    if not modules:
        for line_no, raw in enumerate(lines, start=1):
            s = raw.strip()
            if not s.startswith("|") or s.startswith("| ---") or "目录" in s:
                continue
            cells = [_strip_md(c) for c in s.strip("|").split("|")]
            if len(cells) >= 2 and cells[0]:
                dir_part = cells[0].strip("/")
                label = cells[1]
                excerpt = cells[2] if len(cells) > 2 else cells[1]
                filename = "README.md"
                resolved = (workspace_root / dir_part / filename) if workspace_root else None
                modules.append({
                    "directory": dir_part,
                    "filename": filename,
                    "label": label[:32],
                    "symbol": dir_part.split("/")[-1],
                    "excerpt": excerpt,
                    "path": str(resolved) if resolved and resolved.is_file() else "",
                    "ref": f"CODEBASE.md · L{line_no}",
                })

    return modules


def build_workspace_map(home: Path, task: dict) -> dict:
    """Build structured project & code map metadata for a task."""
    items = task.get("items", [])
    ws_str = str(task.get("workspace_path") or "").strip()
    ws_path = Path(ws_str).expanduser() if ws_str else None
    if ws_path:
        try:
            if not ws_path.is_dir():
                ws_path = None
        except OSError:
            ws_path = None

    project_map_path: Path | None = None
    code_map_path: Path | None = None

    for it in items:
        p_str = str(it.get("path") or "").strip()
        if not p_str:
            continue
        p = Path(p_str).expanduser()
        try:
            if p.name == "PROJECT_MAP.md" and p.is_file() and project_map_path is None:
                project_map_path = p
            elif p.name == "CODEBASE.md" and p.is_file() and code_map_path is None:
                code_map_path = p
        except OSError:
            continue

    if ws_path:
        try:
            if (ws_path / "PROJECT_MAP.md").is_file():
                project_map_path = ws_path / "PROJECT_MAP.md"
        except OSError:
            pass
    if code_map_path is None and ws_path:
        try:
            if (ws_path / "CODEBASE.md").is_file():
                code_map_path = ws_path / "CODEBASE.md"
        except OSError:
            pass

    withdrawn = evidence.withdrawn_paths(items)
    if project_map_path and project_map_path.resolve() in withdrawn:
        project_map_path = None
    if code_map_path and code_map_path.resolve() in withdrawn:
        code_map_path = None

    cache = _load_cache(home)
    cache_dirty = False

    def _cached_parse(path: Path | None, kind: str) -> object:
        nonlocal cache_dirty
        if not path:
            return None
        try:
            if not path.is_file():
                return None
            st = path.stat()
        except OSError:
            return None
        key = f"{kind}:{path}"
        hit = cache["entries"].get(key)
        if isinstance(hit, dict) and hit.get("mtime_ns") == st.st_mtime_ns:
            return hit["data"]
        if kind == "project":
            data = _parse_project_map(path)
            data["modified_at"] = datetime.fromtimestamp(st.st_mtime, timezone.utc).isoformat()
        else:
            root = ws_path or path.parent
            data = _parse_codebase(path, root)
        cache["entries"][key] = {"mtime_ns": st.st_mtime_ns, "data": data}
        cache_dirty = True
        return data

    parsed_proj = _cached_parse(project_map_path, "project") or {}
    parsed_code = _cached_parse(code_map_path, "code") or []

    # Merge linked code items from the task so every referenced source file appears cleanly
    known_paths = {m.get("path") for m in parsed_code if m.get("path")}
    code_items = []
    for it in items:
        p_str = str(it.get("path") or "").strip()
        if not p_str:
            continue
        p = Path(p_str).expanduser()
        if it.get("status", "active") == "active" and p.suffix.lower() in _CODE_EXTENSIONS:
            code_items.append((it, p))

    for it, p in code_items:
        if str(p) in known_paths:
            continue
        try:
            rel_dir = str(p.parent.relative_to(ws_path)) if ws_path and p.is_relative_to(ws_path) else p.parent.name
        except ValueError:
            rel_dir = p.parent.name
        parsed_code.append({
            "directory": rel_dir or ".",
            "filename": p.name,
            "label": str(it.get("note") or p.stem)[:32],
            "symbol": _infer_symbol(p),
            "excerpt": str(it.get("preview") or f"位于 {p}"),
            "path": str(p),
            "ref": "已关联源码",
        })

    if cache_dirty:
        _save_cache(home, cache)

    sources = {it["id"]: it for it in items}
    saved_map = task.get("map", {})
    summary = str(saved_map.get("summary") or "").strip()
    if any(evidence.review_reason(a, sources) for a in saved_map.get("anchors", [])):
        summary = ""
    summary_lines = [ln.strip() for ln in summary.splitlines() if ln.strip()]
    fallback_bg = summary_lines[0] if summary_lines else ""
    fallback_next = "\n".join(summary_lines[1:]) if len(summary_lines) > 1 else ""

    background = parsed_proj.get("background") or fallback_bg
    # Keep a newer explicit collect, but do not let an old summary hide a hand-edited goal.
    if parsed_proj.get("explicit_goal"):
        try:
            collected = datetime.fromisoformat(task.get("map", {}).get("updated_at") or "")
            use_file = datetime.fromisoformat(parsed_proj["modified_at"]) >= collected
        except (TypeError, ValueError):
            use_file = True
        if use_file:
            summary = ""
    conventions = parsed_proj.get("conventions") or ""
    next_steps = parsed_proj.get("next_steps") or fallback_next
    if not conventions:
        mems = [m.get("content", "") for m in task.get("memories", [])
                if m.get("status", "active") == "active" and not evidence.review_reason(m, sources)]
        conventions = "\n".join(mems[:3])

    is_code_project = bool(code_map_path is not None or code_items)
    return {
        "is_code_project": is_code_project,
        "project_map_path": str(project_map_path) if project_map_path else "",
        "project_map_created_at": str(parsed_proj.get("created_at") or ""),
        "project_map_oversized": parsed_proj.get("line_count", 0) > PROJECT_MAP_LINE_LIMIT,
        "current_summary": summary or background,
        "code_map_path": str(code_map_path) if code_map_path else "",
        "background": background,
        "conventions": conventions,
        "next_steps": next_steps,
        "milestones": list(parsed_proj.get("milestones") or []),
        "code_modules": parsed_code,
    }
