"""Workspace document discovery, non-destructive `.contexts/` agent vault, and health scoring."""
from __future__ import annotations

from collections.abc import Callable
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import time
import xml.etree.ElementTree as ET
import zipfile

from contexts_core import evidence

_SKIP_DIR_NAMES = {
    ".contexts",
    "demo_workspaces",
    "node_modules",
    "dist",
    "build",
    ".next",
    ".venv",
    "venv",
    "__pycache__",
    "Pods",
    "DerivedData",
    ".swiftpm",
    "target",
    ".turbo",
    ".idea",
    ".vscode",
}

_DOC_EXTENSIONS = {
    ".md",
    ".markdown",
    ".docx",
    ".pdf",
    ".txt",
    ".csv",
    ".tsv",
    ".mp3",
    ".m4a",
    ".wav",
    ".aac",
    ".ogg",
    ".flac",
}

_ROOT_PRIORITY_MAPS = ("PROJECT_MAP.md", "CODEBASE.md", "README.md")
_VAULT_SUBDIRS = ("maps", "materials/active", "materials/starred", "materials/archived", "sessions")


def _path_hash(path_str: str) -> str:
    return hashlib.sha256(path_str.encode("utf-8")).hexdigest()


def is_safe_project_workspace(ws_path: Path | None, *, demo_root: Path | None = None) -> bool:
    """Reject empty, non-existent, root, home, top-level user dirs, and agent config roots."""
    if ws_path is None:
        return False
    try:
        resolved = ws_path.expanduser().resolve()
        if not resolved.is_dir():
            return False
    except OSError:
        return False
    if demo_root is not None:
        root = demo_root.resolve()
        return not demo_root.is_symlink() and root in resolved.parents and ".contexts" not in resolved.relative_to(root).parts
    if ".contexts" in resolved.parts or "node_modules" in resolved.parts:
        return False
    home = Path.home().resolve()
    try:
        rel_home = resolved.relative_to(home)
        if any(part.startswith(".") for part in rel_home.parts):
            return False
    except ValueError:
        pass
    forbidden = {
        Path("/").resolve(),
        Path("/Users").resolve(),
        Path("/tmp").resolve(),
        Path("/private/tmp").resolve(),
        home,
        (home / "Desktop").resolve(),
        (home / "Documents").resolve(),
        (home / "Downloads").resolve(),
        (home / "Library").resolve(),
        (home / "Pictures").resolve(),
        (home / "Movies").resolve(),
        (home / "Music").resolve(),
        (home / "Public").resolve(),
        Path("/Applications").resolve(),
    }
    if resolved in forbidden:
        return False
    internal_roots = (
        home / ".gemini",
        home / ".codex",
        home / ".claude",
        home / ".pi",
        home / ".local",
        home / ".agents",
    )
    for root in internal_roots:
        try:
            r_root = root.resolve()
        except OSError:
            r_root = root
        if resolved == r_root or r_root in resolved.parents:
            return False
    return True


def is_bundle_directory(relative_path: Path) -> bool:
    """Skip app assets without hiding ordinary project folders named Resources."""
    return relative_path.suffix.casefold() in {".xcassets", ".app", ".bundle"} or (
        relative_path.name.casefold() == "resources" and relative_path.parent.name.casefold() == "app"
    )


def discover_workspace_documents(
    ws_path: Path,
    *,
    max_depth: int = 4,
    limit: int = 80,
    demo_root: Path | None = None,
    on_scan: Callable[[int], None] | None = None,
) -> list[Path]:
    """Read-only scan for context-bearing documents and media in a project workspace."""
    if not is_safe_project_workspace(ws_path, demo_root=demo_root):
        return []
    try:
        root = ws_path.expanduser().resolve()
    except OSError:
        return []

    priority_files: list[Path] = []
    priority_seen: set[str] = set()
    for map_name in _ROOT_PRIORITY_MAPS:
        candidate = root / map_name
        try:
            if candidate.is_file():
                res = candidate.resolve()
                priority_files.append(res)
                priority_seen.add(str(res))
        except (PermissionError, OSError):
            continue

    dated_candidates: list[tuple[float, Path]] = []
    checked = 0
    next_report = time.monotonic() + 0.25 if on_scan else 0
    stack: list[tuple[Path, int]] = [(root, 0)]
    while stack:
        current, depth = stack.pop()
        try:
            with os.scandir(current) as entries:
                for entry in entries:
                    if on_scan:
                        # Report only entries already examined, including skipped names and directories.
                        if checked and time.monotonic() >= next_report:
                            on_scan(checked)
                            next_report = time.monotonic() + 0.25
                        checked += 1
                    name = entry.name
                    if not name or name.startswith(".") or name.startswith("~$") or name.startswith("._"):
                        continue
                    try:
                        if entry.is_dir(follow_symlinks=False):
                            if name in _SKIP_DIR_NAMES or is_bundle_directory(Path(entry.path).relative_to(root)):
                                continue
                            if depth + 1 <= max_depth:
                                stack.append((Path(entry.path), depth + 1))
                        elif entry.is_file(follow_symlinks=True):
                            p = Path(entry.path)
                            if p.suffix.lower() not in _DOC_EXTENSIONS:
                                continue
                            res = p.resolve()
                            res_str = str(res)
                            if res_str in priority_seen:
                                continue
                            st = res.stat()
                            dated_candidates.append((float(st.st_mtime), res))
                    except (PermissionError, OSError):
                        continue
        except (PermissionError, OSError):
            continue

    if on_scan and checked:
        on_scan(checked)
    dated_candidates.sort(key=lambda pair: pair[0], reverse=True)
    combined = priority_files + [p for _, p in dated_candidates]
    return combined[: max(0, limit)]


def _sanitize_link_name(name: str) -> str:
    cleaned = name.replace("/", "_").replace("\0", "").strip()
    return cleaned or "item"


def _create_unique_symlink(target_dir: Path, src_path: Path, used_names: set[str]) -> Path | None:
    if not src_path.exists():
        return None
    base = _sanitize_link_name(src_path.name)
    candidate = base
    if candidate.lower() in used_names or (target_dir / candidate).exists() or (target_dir / candidate).is_symlink():
        parent_prefix = _sanitize_link_name(src_path.parent.name)
        candidate = f"{parent_prefix}__{base}" if parent_prefix else base
    idx = 2
    stem = Path(candidate).stem
    suffix = Path(candidate).suffix
    final_name = candidate
    while final_name.lower() in used_names or (target_dir / final_name).exists() or (target_dir / final_name).is_symlink():
        final_name = f"{stem}_{idx}{suffix}"
        idx += 1

    dst = target_dir / final_name
    try:
        os.symlink(str(src_path), str(dst))
        used_names.add(final_name.lower())
        return dst
    except OSError:
        return None


def _clear_managed_symlinks(directory: Path) -> None:
    if not directory.is_dir():
        return
    try:
        for child in directory.iterdir():
            if child.is_symlink():
                try:
                    child.unlink()
                except OSError:
                    pass
    except OSError:
        pass


_MAP_REVIEW = "地图有依据失效，涉及的结论需回到原文核对。"


def handoff_needs_refresh(index: Path, task: dict, ws_map: dict) -> bool:
    """Upgrade only an existing managed index, including projects without a map."""
    if index.parent.is_symlink() or index.is_symlink() or not index.is_file():
        return False
    with index.open(encoding="utf-8", errors="replace") as stream:
        if not stream.readline().rstrip().endswith(" · Contexts Agent 索引库"):
            return False
        stream.readline()
        if "Read-only handoff." not in stream.readline():
            return True
        # A source may disappear or return outside the app.
        body = stream.read()
        if bool(task["map"].get("review_reason")) != (_MAP_REVIEW in body):
            return True
        for decision in task.get("memories", []):
            if decision.get("status", "active") == "active":
                reason = decision.get("review_reason")
                marker = f"- {decision['id']} · "
                if (marker in body) != bool(reason) or (reason and marker + reason not in body):
                    return True
    path = ws_map.get("project_map_path")
    return bool(path and Path(path).stat().st_mtime_ns > index.stat().st_mtime_ns)


def _write_vault_index(vault_dir: Path, task: dict, ws_map: dict, counts: dict[str, int],
                       links: dict[str, str], sessions: list[tuple[float, str]]) -> None:
    title = str(task.get("title") or vault_dir.parent.name).strip()
    items = {it["id"]: it for it in task.get("items", [])}
    saved_map = task.get("map", {})
    anchors = saved_map.get("anchors", [])
    stale_map = any(evidence.review_reason(a, items) for a in anchors)
    summary = ws_map.get("current_summary") or ("" if stale_map else saved_map.get("summary"))
    lines = [
        f"# {title} · Contexts Agent 索引库",
        "",
        f"> Generated by Contexts at {datetime.now(timezone.utc).strftime('%Y-%m-%d %H:%M UTC')}. Read-only handoff.",
        "",
        "## 当前目标",
        "",
        str(summary or "暂无可用目标。").strip(),
        "",
    ]
    if stale_map:
        lines.append(_MAP_REVIEW)
    if task.get("dirty_since_collect"):
        lines.append("上次整理后资料有变化。")
    lines.extend([
        "只核对会改变下一步的事实。涉及授权或停止条件，须核对原文，不能凭摘要或置顶推定授权。",
        "记录时间不代表生效时间。原文与判断冲突时，以适用的明确更正为准，无法确认则保留待定。",
        "",
        "## 关键判断 (MEMORY)",
        "",
    ])
    # Keep transcripts outside the index. Native file tools can follow a
    # relative reference when available without invoking a shell.
    pending = []
    cited = set()
    active = [m for m in task.get("memories", []) if m.get("status", "active") == "active"]
    for m in sorted(active, key=lambda m: not m.get("pinned")):
        if reason := evidence.review_reason(m, items):
            pending.append(f"- {m['id']} · {reason}")
            continue
        anchor = m.get("source_anchor") or {}
        iid = anchor.get("item_id")
        if iid:
            cited.add(iid)
            ref = links.get(iid, iid)
            source = f"`{ref}` {anchor.get('locator', '')}".rstrip()
            if not anchor.get("quote"):
                source += "（未附引文）"
        else:
            source = "未附原文"
        stamp = str(m.get("created_at") or "")[:10]
        when = f" · 记录于 {stamp}" if stamp else ""
        lines.append(f"- {m['content'].strip()}\n  {source}{when}")
    if len(active) == len(pending):
        lines.append("- 暂无可直接沿用的关键判断。")
    if pending:
        lines.extend(["", "## 待复核（不可直接沿用）", "", *pending])
    # A read-only agent may be able to read a path but not list directories.
    # Give it a bounded set of other sources without duplicating the excerpts.
    other = [iid for iid, ref in links.items() if iid not in cited and ref.startswith("materials/active/")]
    if other:
        other.sort(key=lambda iid: items[iid].get("added_at") or "", reverse=True)
        lines.extend(["", f"## 其他现行资料（按收录时间列出 {min(5, len(other))}/{len(other)}，按需查证）", ""])
        for iid in other[:5]:
            lines.append(f"- `{links[iid]}`")
    if sessions:
        lines.extend(["", "## 最近会话（按文件修改时间，按需查证）", ""])
        for _, link in sorted(sessions, reverse=True)[:3]:
            lines.append(f"- `{link}`")
    lines.extend([
        "",
        "## 目录导览",
        "",
        f"- `maps/` — 项目地图与代码结构（`PROJECT_MAP.md` / `CODEBASE.md`，共 {counts['maps']} 份）",
        f"- `materials/active/` — 现行有效资料索引（{counts['active']} 份）",
        f"- `materials/starred/` — 已收藏核心资料索引（{counts['starred']} 份）",
        f"- `materials/archived/` — 已过时或有误隔离资料，避免误用（{counts['archived']} 份）",
        f"- `sessions/` — 已关联 Agent 历史会话日志（{counts['sessions']} 份）",
        "",
    ])

    index_path = vault_dir / "INDEX.md"
    tmp_path = vault_dir / f".INDEX.md.tmp.{os.getpid()}"
    try:
        tmp_path.write_text("\n".join(lines), encoding="utf-8")
        os.replace(tmp_path, index_path)
    except OSError:
        try:
            if tmp_path.exists():
                tmp_path.unlink()
        except OSError:
            pass


def rebuild_agent_vault(
    ws_path: Path, task: dict, ws_map: dict | None = None, *, demo_root: Path | None = None
) -> dict:
    """Create or refresh `<ws_path>/.contexts/` with categorized symlinks & INDEX.md."""
    if not is_safe_project_workspace(ws_path, demo_root=demo_root):
        return {"vault_path": "", "vault_ready": False, "symlink_count": 0, "broken_symlink_count": 0}

    resolved_ws = ws_path.expanduser().resolve()
    vault_dir = resolved_ws / ".contexts"
    ws_map = ws_map or {}

    unavailable = {"vault_path": str(vault_dir), "vault_ready": False, "symlink_count": 0, "broken_symlink_count": 0}
    index_path = vault_dir / "INDEX.md"
    try:
        if any((vault_dir / rel).is_symlink() for rel in ("", "materials", "INDEX.md", *_VAULT_SUBDIRS)):
            return unavailable
        if vault_dir.is_dir() and any(vault_dir.iterdir()):
            if not index_path.is_file():
                return unavailable
            with index_path.open(encoding="utf-8", errors="replace") as current_index:
                if not current_index.readline().rstrip().endswith(" · Contexts Agent 索引库"):
                    return unavailable
        for rel in _VAULT_SUBDIRS:
            (vault_dir / rel).mkdir(parents=True, exist_ok=True)
    except OSError:
        return unavailable

    for rel in _VAULT_SUBDIRS:
        _clear_managed_symlinks(vault_dir / rel)

    used_by_dir: dict[str, set[str]] = {rel: set() for rel in _VAULT_SUBDIRS}
    counts = {"maps": 0, "active": 0, "starred": 0, "archived": 0, "sessions": 0}

    # 1. Maps
    withdrawn = evidence.withdrawn_paths(task.get("items", []))
    map_seen: set[str] = set()
    map_candidates: list[Path] = []
    for raw in (ws_map.get("project_map_path"), ws_map.get("code_map_path")):
        if raw:
            map_candidates.append(Path(str(raw)).expanduser())
    for name in ("PROJECT_MAP.md", "CODEBASE.md"):
        map_candidates.append(resolved_ws / name)
    for mp in map_candidates:
        try:
            if mp.is_file():
                rmp = mp.resolve()
                if rmp not in withdrawn and str(rmp) not in map_seen:
                    map_seen.add(str(rmp))
                    if _create_unique_symlink(vault_dir / "maps", rmp, used_by_dir["maps"]):
                        counts["maps"] += 1
        except OSError:
            continue

    links: dict[str, str] = {}
    sessions: list[tuple[float, str]] = []
    # 2. Task items categorized into active / starred / archived / sessions
    seen_targets: dict[str, set[str]] = {rel: set() for rel in _VAULT_SUBDIRS}
    for it in task.get("items", []):
        p_str = str(it.get("path") or "").strip()
        if not p_str:
            continue
        try:
            p = Path(p_str).expanduser().resolve()
        except OSError:
            continue
        if not p.exists():
            continue
        p_key = str(p)
        kind = str(it.get("kind") or "")
        status = str(it.get("status") or "active")

        if kind == "session" and status == "active":
            if p_key not in seen_targets["sessions"]:
                seen_targets["sessions"].add(p_key)
                link = _create_unique_symlink(vault_dir / "sessions", p, used_by_dir["sessions"])
                if link:
                    counts["sessions"] += 1
                    links[it["id"]] = str(link.relative_to(vault_dir))
                    try:
                        sessions.append((p.stat().st_mtime, links[it["id"]]))
                    except OSError:
                        pass
            continue

        if status in ("superseded", "incorrect"):
            bucket = "materials/archived"
            if p_key not in seen_targets[bucket]:
                seen_targets[bucket].add(p_key)
                if _create_unique_symlink(vault_dir / bucket, p, used_by_dir[bucket]):
                    counts["archived"] += 1
        else:
            bucket = "materials/active"
            if p_key not in seen_targets[bucket]:
                seen_targets[bucket].add(p_key)
                link = _create_unique_symlink(vault_dir / bucket, p, used_by_dir[bucket])
                if link:
                    counts["active"] += 1
                    links[it["id"]] = str(link.relative_to(vault_dir))

        if status == "active" and bool(it.get("starred", False)):
            star_bucket = "materials/starred"
            if p_key not in seen_targets[star_bucket]:
                seen_targets[star_bucket].add(p_key)
                if _create_unique_symlink(vault_dir / star_bucket, p, used_by_dir[star_bucket]):
                    counts["starred"] += 1

    _write_vault_index(vault_dir, task, ws_map, counts, links, sessions)

    total_symlinks = sum(counts.values())
    return {
        "vault_path": str(vault_dir),
        "vault_ready": (vault_dir / "INDEX.md").is_file(),
        "symlink_count": total_symlinks,
        "broken_symlink_count": 0,
    }


def _inspect_vault_state(
    ws_path: Path | None, *, demo_root: Path | None = None
) -> tuple[str, bool, int, int]:
    if not is_safe_project_workspace(ws_path, demo_root=demo_root):
        return "", False, 0, 0
    vault_dir = ws_path.expanduser().resolve() / ".contexts"
    if not vault_dir.is_dir():
        return str(vault_dir), False, 0, 0

    symlink_count = 0
    broken_count = 0
    for rel in _VAULT_SUBDIRS:
        sub = vault_dir / rel
        if not sub.is_dir():
            continue
        try:
            for child in sub.iterdir():
                if child.is_symlink():
                    if child.exists():
                        symlink_count += 1
                    else:
                        broken_count += 1
        except OSError:
            continue

    vault_ready = (vault_dir / "INDEX.md").is_file() and (
        symlink_count > 0 or (vault_dir / "materials/active").is_dir()
    )
    return str(vault_dir), vault_ready, symlink_count, broken_count


def compute_workspace_health(
    task: dict,
    ws_map: dict | None = None,
    *,
    erased_hashes: set[str] | None = None,
    ctx_call_count: int = 0,
    demo_root: Path | None = None,
) -> dict:
    """Compute a 0-100 workspace tidiness score and structured diagnostics."""
    ws_map = ws_map or {}
    erased = erased_hashes or set()
    ws_str = str(task.get("workspace_path") or "").strip()
    ws_path = Path(ws_str).expanduser() if ws_str else None
    safe_ws = is_safe_project_workspace(ws_path, demo_root=demo_root)

    items = task.get("items", [])
    non_session_items = [it for it in items if it.get("kind") != "session"]
    missing_count = sum(1 for it in non_session_items if not it.get("exists", True))
    outdated_count = sum(1 for it in non_session_items if it.get("status") == "superseded")
    incorrect_count = sum(1 for it in non_session_items if it.get("status") == "incorrect")
    active_memory_count = sum(1 for m in task.get("memories", []) if m.get("status", "active") == "active")

    indexed_paths: set[str] = set()
    for it in non_session_items:
        raw_p = str(it.get("path") or "").strip()
        if not raw_p:
            continue
        try:
            indexed_paths.add(str(Path(raw_p).expanduser().resolve()))
        except OSError:
            indexed_paths.add(raw_p)

    workspace_doc_count = 0
    indexed_doc_count = 0
    unindexed_doc_count = 0
    if safe_ws and ws_path is not None:
        docs = discover_workspace_documents(ws_path, max_depth=4, limit=80, demo_root=demo_root)
        visible_docs = [d for d in docs if _path_hash(str(d)) not in erased]
        workspace_doc_count = len(visible_docs)
        indexed_doc_count = sum(1 for d in visible_docs if str(d) in indexed_paths)
        unindexed_doc_count = max(0, workspace_doc_count - indexed_doc_count)
    else:
        indexed_doc_count = len(non_session_items)

    vault_path, vault_ready, symlink_count, broken_symlink_count = _inspect_vault_state(
        ws_path if safe_ws else None, demo_root=demo_root
    )

    pm_path = str(ws_map.get("project_map_path") or "").strip()
    has_project_map = bool(pm_path and Path(pm_path).expanduser().is_file())
    summary_text = str(task.get("map", {}).get("summary") or ws_map.get("background") or "").strip()
    has_goal = bool(summary_text)

    # 1. Agent index vault score (35 pts)
    if vault_ready and broken_symlink_count == 0 and unindexed_doc_count == 0:
        vault_pts = 35
    elif vault_ready and broken_symlink_count == 0:
        vault_pts = 25
    elif safe_ws and vault_path and Path(vault_path).is_dir():
        vault_pts = 12
    elif not safe_ws and indexed_doc_count > 0:
        vault_pts = 15
    else:
        vault_pts = 0

    # 2. Workspace doc coverage & file existence (30 pts)
    if workspace_doc_count > 0:
        cov_pts = round(24.0 * min(1.0, indexed_doc_count / workspace_doc_count))
    elif indexed_doc_count > 0:
        cov_pts = 24
    else:
        cov_pts = 0

    existence_pts = 6 if missing_count == 0 else 0

    # 3. Project map & goal (20 pts)
    oversized = bool(ws_map.get("project_map_oversized"))
    map_pts = (12 if has_project_map else 0) + (8 if has_goal else 0)
    if has_project_map and oversized:
        map_pts -= 6

    # 4. Agent ctx collaboration count (15 pts; memories/status excluded from tidiness scoring)
    calls = max(0, int(ctx_call_count))
    if calls >= 5:
        ctx_pts = 15
    elif calls >= 2:
        ctx_pts = 12
    elif calls >= 1:
        ctx_pts = 8
    else:
        ctx_pts = 0

    score = max(0, min(100, vault_pts + cov_pts + existence_pts + map_pts + ctx_pts))
    if score >= 85:
        grade = "excellent"
    elif score >= 65:
        grade = "good"
    elif score >= 40:
        grade = "fair"
    else:
        grade = "poor"

    return {
        "score": score,
        "grade": grade,
        "vault_path": vault_path,
        "vault_ready": vault_ready,
        "symlink_count": symlink_count,
        "broken_symlink_count": broken_symlink_count,
        "workspace_doc_count": workspace_doc_count,
        "indexed_doc_count": indexed_doc_count,
        "unindexed_doc_count": unindexed_doc_count,
        "missing_count": missing_count,
        "outdated_count": outdated_count,
        "incorrect_count": incorrect_count,
        "has_project_map": has_project_map,
        "project_map_oversized": oversized,
        "has_goal": has_goal,
        "active_memory_count": active_memory_count,
        "ctx_call_count": calls,
    }


_WRITE_HINT_RE = re.compile(
    r"(?:write_file|edit_file|apply_patch|create_file|\"Write\"|\"Edit\"|\"MultiEdit\"|\.save\(|write_text|write_bytes|open\([^)]*[\"']w)",
    re.IGNORECASE,
)
# Try only at the start of a filename, never at every suffix of a long JSON token.
_DOC_NAME_CHAR = r"[^\s\"'<>()\[\]{}/\\]"
_DOC_NAME_IN_TEXT_RE = re.compile(
    rf"(?<!{_DOC_NAME_CHAR})({_DOC_NAME_CHAR}+\.(?:md|markdown|docx|pdf|txt|csv|tsv))",
    re.IGNORECASE,
)
_TOOL_DOCX_AUTHORS = {"", "python-docx", "pandoc", "libreoffice"}
_AI_DOC_HEAD_PREFIXES = (
    "# Extracted PDF:",
    "Generated by ",
    "<!-- auto-generated",
    "# Primary Source Dossier:",
)


def _parse_iso_epoch(raw: str) -> float | None:
    s = raw.strip()
    if not s:
        return None
    if s.endswith("Z"):
        s = s[:-1] + "+00:00"
    try:
        return datetime.fromisoformat(s).timestamp()
    except ValueError:
        return None


def _docx_core_authors(path: Path) -> tuple[str | None, str | None]:
    if path.suffix.lower() != ".docx":
        return None, None
    try:
        if not path.is_file():
            return None, None
        with zipfile.ZipFile(path) as zf:
            if "docProps/core.xml" not in zf.namelist():
                return "", ""
            root = ET.fromstring(zf.read("docProps/core.xml"))
            c = root.find(".//{http://purl.org/dc/elements/1.1/}creator")
            lm = root.find(".//{http://schemas.openxmlformats.org/package/2006/metadata/core-properties}lastModifiedBy")
            return (
                (c.text or "").strip() if c is not None else "",
                (lm.text or "").strip() if lm is not None else "",
            )
    except (OSError, ET.ParseError, zipfile.BadZipFile):
        return None, None


def extract_session_signals(session_paths: list[str]) -> dict:
    """Extract active time bursts and written doc filenames from linked Agent sessions."""
    timestamps: list[float] = []
    written_names: set[str] = set()

    for raw in session_paths:
        if not raw or not str(raw).strip():
            continue
        p = Path(str(raw)).expanduser()
        try:
            if not p.is_file():
                continue
        except OSError:
            continue
        try:
            with p.open("r", encoding="utf-8", errors="ignore") as fh:
                bytes_read = 0
                for idx, line in enumerate(fh):
                    if idx >= 2500 or bytes_read >= 3_500_000:
                        break
                    bytes_read += len(line)
                    s = line.strip()
                    if not s:
                        continue
                    # Extract timestamps cheaply without failing on partial JSON
                    try:
                        obj = json.loads(s)
                        if isinstance(obj, dict):
                            ts_raw = obj.get("timestamp") or obj.get("created_at")
                            if isinstance(ts_raw, str):
                                epoch = _parse_iso_epoch(ts_raw)
                                if epoch and epoch > 0:
                                    timestamps.append(epoch)
                            payload = obj.get("payload")
                            if isinstance(payload, dict) and isinstance(payload.get("timestamp"), str):
                                epoch = _parse_iso_epoch(payload["timestamp"])
                                if epoch and epoch > 0:
                                    timestamps.append(epoch)
                    except ValueError:
                        pass

                    if _WRITE_HINT_RE.search(s):
                        for m in _DOC_NAME_IN_TEXT_RE.finditer(s):
                            written_names.add(m.group(1).lower())
        except OSError:
            continue

    timestamps.sort()
    windows: list[tuple[float, float]] = []
    for ts in timestamps:
        if not windows or (ts - windows[-1][1]) > 1800.0:
            windows.append((ts, ts))
        else:
            windows[-1] = (windows[-1][0], ts)

    return {
        "windows": windows,
        "written_names": written_names,
    }


def classify_material_origin(item: dict, *, session_signals: dict | None = None) -> str:
    """Classify material provenance as 'human', 'ai', or 'coedited' without LLM calls."""
    explicit = str(item.get("author_origin") or "").strip().lower()
    if explicit in ("human", "ai", "coedited"):
        return explicit

    kind = str(item.get("kind") or "document")
    if kind == "session":
        return "ai"
    if kind in ("paste", "audio"):
        return "human"
    if str(item.get("added_via") or "") == "manual_drop":
        return "human"

    source_label = str(item.get("source_label") or "")
    path_str = str(item.get("path") or "").strip()
    if source_label == "Obsidian" or "/obsidian/" in path_str.lower() or "iCloud~md~obsidian" in path_str:
        return "human"

    p = Path(path_str).expanduser() if path_str else None
    fname = (p.name if p else str(item.get("title") or "")).strip()
    fname_lower = fname.lower()
    is_starred = bool(item.get("starred", False))
    has_note = bool(str(item.get("note") or "").strip())

    if fname == "PROJECT_MAP.md":
        return "coedited"
    if fname == "CODEBASE.md":
        return "coedited" if (is_starred or has_note) else "ai"

    signals = session_signals or {}
    windows: list[tuple[float, float]] = signals.get("windows") or []
    written_names: set[str] = signals.get("written_names") or set()

    birth_ts: float | None = None
    mtime_ts: float | None = None
    if p is not None:
        try:
            st = p.stat()
            bt = getattr(st, "st_birthtime", None)
            birth_ts = float(bt) if bt is not None and float(bt) > 0 else float(st.st_mtime)
            mtime_ts = float(st.st_mtime)
        except OSError:
            pass

    ai_created = False
    if fname_lower and fname_lower in written_names:
        ai_created = True
    elif birth_ts is not None and any((start - 5.0) <= birth_ts <= (end + 30.0) for start, end in windows):
        ai_created = True

    creator: str | None = None
    last_mod: str | None = None
    if p is not None and p.suffix.lower() == ".docx":
        creator, last_mod = _docx_core_authors(p)
        if not ai_created and creator is not None and last_mod is not None:
            if creator.lower() in _TOOL_DOCX_AUTHORS and last_mod.lower() in _TOOL_DOCX_AUTHORS:
                ai_created = True

    if not ai_created and p is not None and p.suffix.lower() in (".md", ".markdown", ".txt"):
        try:
            if p.is_file():
                head = p.read_text(encoding="utf-8", errors="ignore")[:420].lstrip()
                if head.startswith(_AI_DOC_HEAD_PREFIXES):
                    ai_created = True
        except OSError:
            pass

    if ai_created:
        human_modified_docx = bool(last_mod and last_mod.lower() not in _TOOL_DOCX_AUTHORS)
        post_session_edit = bool(
            windows
            and mtime_ts is not None
            and birth_ts is not None
            and mtime_ts > (birth_ts + 60.0)
            and mtime_ts > (max(end for _, end in windows) + 60.0)
        )
        if is_starred or has_note or human_modified_docx or post_session_edit:
            return "coedited"
        return "ai"

    return "human"

