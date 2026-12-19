"""Deterministic mechanical denoising and specialized read-only extractors.

Core rule: strip only machine/format noise (tool JSON, stdout spam, harness XML wrappers,
DOCX XML tags). Never rewrite, paraphrase, or summarize human or assistant prose.
"""
from __future__ import annotations

import csv
import json
import os
from pathlib import Path
import re
import subprocess
import urllib.parse
import xml.etree.ElementTree as ET
import zipfile

ROOT = Path(__file__).resolve().parent.parent

AUDIO_EXTENSIONS = {".mp3", ".m4a", ".wav", ".aac"}
TEXT_CODE_EXTENSIONS = {
    ".txt", ".md", ".markdown", ".py", ".swift", ".ts", ".tsx", ".js", ".jsx",
    ".json", ".yaml", ".yml", ".toml", ".sh", ".zsh", ".sql", ".csv", ".rst",
    ".log", ".html", ".css", ".xml", ".ini", ".conf", ".env",
}
SKIP_DIR_NAMES = {
    ".git", ".hg", ".svn", "node_modules", "__pycache__", ".DS_Store",
    "build", "dist", ".build", ".pytest_cache", ".Trash", ".venv", "venv",
}

_CODEX_INSTRUCTION_PREFIX_RE = re.compile(
    r"(?:#[ \t]*AGENTS\.md instructions(?: for [^\r\n<>]+)?\s*)?<INSTRUCTIONS>.*?</INSTRUCTIONS>",
    re.IGNORECASE | re.DOTALL,
)
_CODEX_INJECTED_TITLE_RE = re.compile(
    r"^(?:#[ \t]*AGENTS\.md instructions(?: for (?:/|[a-z]:[\\/]).*)?$|<environment_context>)",
    re.IGNORECASE,
)
_CODEX_HARNESS_BLOCK_RE = re.compile(
    r"<(permissions instructions|environment_context|collaboration_mode|app-context|turn_aborted|user_instructions)>.*?</\1>",
    re.DOTALL | re.IGNORECASE,
)
_AGY_USER_REQ_RE = re.compile(r"<USER_REQUEST>\s*(.*?)\s*</USER_REQUEST>", re.DOTALL)
_AGY_NOISE_BLOCK_RE = re.compile(
    r"<(ADDITIONAL_METADATA|USER_SETTINGS_CHANGE|SYSTEM_MESSAGE)>.*?</\1>",
    re.DOTALL,
)
_CLAUDE_NOISE_BLOCK_RE = re.compile(
    r"<(system-reminder|command-name|command-message|command-args|local-command-stdout)>.*?</\1>",
    re.DOTALL,
)
_TIMESTAMP_LINE_RE = re.compile(r"^\s*\[(\d{1,2}):(\d{2})(?::(\d{2}))?\]\s*(.+?)\s*$")
_MD_HEADING_RE = re.compile(r"^(#{1,6})\s+(.+?)\s*$")


def find_pdf_helper() -> str | None:
    candidates = [
        os.environ.get("CONTEXTS_PDF_BIN", ""),
        str(ROOT / "build" / "contexts-pdf"),
        str(ROOT / "dist" / "Contexts.app" / "Contents" / "Helpers" / "contexts-pdf"),
    ]
    for raw in candidates:
        if raw:
            p = Path(raw)
            if p.is_file() and os.access(p, os.X_OK):
                return str(p)
    return None


def decode_text_bytes(data: bytes) -> str:
    for enc in ("utf-8", "utf-8-sig", "utf-16", "gb18030"):
        try:
            return data.decode(enc).replace("\r\n", "\n").replace("\r", "\n")
        except UnicodeDecodeError:
            continue
    return data.decode("utf-8", errors="replace").replace("\r\n", "\n").replace("\r", "\n")


def detect_session_provider(path: Path) -> str | None:
    if path.suffix.lower() != ".jsonl":
        return None
    normalized = str(path.expanduser())
    if "/.codex/" in normalized:
        return "codex"
    if "/.gemini/antigravity/" in normalized or "/.gemini/antigravity-cli/" in normalized:
        return "antigravity"
    if "/.pi/" in normalized:
        return "pi"
    if "/.claude/" in normalized:
        return "claude"
    try:
        with path.open("r", encoding="utf-8", errors="ignore") as fh:
            for _ in range(8):
                line = fh.readline()
                if not line:
                    break
                line = line.strip()
                if not line:
                    continue
                obj = json.loads(line)
                if not isinstance(obj, dict):
                    continue
                t = obj.get("type")
                if t in ("session_meta", "response_item", "world_state"):
                    return "codex"
                if t in ("USER_INPUT", "PLANNER_RESPONSE", "EXECUTOR_RESPONSE"):
                    return "antigravity"
                if t == "session" and "version" in obj:
                    return "pi"
                if "sessionId" in obj and ("message" in obj or "display" in obj):
                    return "claude"
    except (OSError, ValueError):
        return None
    return None


def classify_path(path: Path) -> tuple[str, str]:
    """Return (kind, format) for a filesystem path."""
    if path.is_dir():
        return "folder", "folder"
    ext = path.suffix.lower()
    if ext == ".jsonl":
        provider = detect_session_provider(path)
        if provider:
            return "session", provider
        return "document", "txt"
    if ext in AUDIO_EXTENSIONS:
        return "audio", ext[1:]
    if ext in (".md", ".markdown"):
        return "document", "md"
    if ext == ".docx":
        return "document", "docx"
    if ext == ".pdf":
        return "document", "pdf"
    if ext == ".csv":
        return "document", "csv"
    if ext == ".txt":
        return "document", "txt"
    if ext in TEXT_CODE_EXTENSIONS:
        return "document", "text"
    return "document", ext[1:] if ext else "text"


def _clean_codex_text(text: str) -> str:
    cleaned = _CODEX_HARNESS_BLOCK_RE.sub("", text).strip()
    # Only consume complete leading wrappers. A user can quote exactly the
    # same Markdown and XML inside a question about their AGENTS.md file.
    while match := _CODEX_INSTRUCTION_PREFIX_RE.match(cleaned):
        cleaned = cleaned[match.end():].lstrip()
    return cleaned


def _clean_agy_user_text(text: str) -> str:
    m = _AGY_USER_REQ_RE.search(text)
    inner = m.group(1) if m else _AGY_NOISE_BLOCK_RE.sub("", text)
    return inner.strip()


def _clean_claude_text(text: str) -> str:
    return _CLAUDE_NOISE_BLOCK_RE.sub("", text).strip()


def _extract_text_blocks(content: object) -> str:
    if isinstance(content, str):
        return content.strip()
    if not isinstance(content, list):
        return ""
    parts: list[str] = []
    for block in content:
        if isinstance(block, str):
            if block.strip():
                parts.append(block.strip())
        elif isinstance(block, dict):
            btype = block.get("type")
            if btype in ("text", "input_text", "output_text", None):
                val = block.get("text")
                if isinstance(val, str) and val.strip():
                    parts.append(val.strip())
    return "\n\n".join(parts).strip()


def _parse_codex_session(path: Path, *, first_task_only: bool = False) -> dict:
    turns: list[dict] = []
    fallback_turns: list[dict] = []
    turn_number = fallback_number = 0
    meta = {"session_id": path.stem, "cwd": "", "timestamp": ""}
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
            otype = obj.get("type")
            payload = obj.get("payload") if isinstance(obj.get("payload"), dict) else {}
            if otype == "session_meta":
                meta["session_id"] = str(payload.get("id") or payload.get("session_id") or meta["session_id"])
                meta["cwd"] = str(payload.get("cwd") or meta["cwd"])
                meta["timestamp"] = str(payload.get("timestamp") or obj.get("timestamp") or meta["timestamp"])
            elif otype == "response_item" and payload.get("type") == "message":
                role = payload.get("role")
                if role not in ("user", "assistant"):
                    continue
                raw_text = _extract_text_blocks(payload.get("content"))
                cleaned = _clean_codex_text(raw_text) if role == "user" else raw_text.strip()
                # Keep references to previously indexed Turn N stable. Older
                # versions counted a standalone path-qualified heading as a turn.
                if cleaned or (role == "user" and "agents.md instructions for " in raw_text.lower()):
                    turn_number += 1
                if cleaned:
                    turns.append({
                        "index": turn_number,
                        "locator": f"Turn {turn_number}",
                        "role": role,
                        "timestamp": str(obj.get("timestamp") or ""),
                        "text": cleaned,
                    })
                    if first_task_only and role == "user":
                        break
            elif otype == "event_msg" and payload.get("type") in ("user_message", "agent_message"):
                role = "user" if payload.get("type") == "user_message" else "assistant"
                msg = str(payload.get("message") or "").strip()
                if not msg:
                    continue
                fallback_number += 1
                if role == "user":
                    msg = _clean_codex_text(msg)
                if msg:
                    fallback_turns.append({
                        "index": fallback_number,
                        "locator": f"Turn {fallback_number}",
                        "role": role,
                        "timestamp": str(obj.get("timestamp") or ""),
                        "text": msg,
                    })
    final_turns = turns if turns else fallback_turns
    return {"provider": "codex", "meta": meta, "turns": final_turns}


def session_source(path: Path) -> Path:
    if path.name == "transcript.jsonl":
        full_candidate = path.with_name("transcript_full.jsonl")
        if full_candidate.is_file():
            return full_candidate
    return path


def session_index_stamp(path: Path) -> str:
    try:
        if path.name == "transcript.jsonl" and not path.is_file():
            return ""
        st = session_source(path).stat()
    except OSError:
        return ""
    return f"{st.st_ino}:{st.st_mtime_ns}:{st.st_size}"


def _parse_antigravity_session(path: Path) -> dict:
    source = session_source(path)
    turns: list[dict] = []
    conv_id = path.parent.parent.parent.name if len(path.parts) >= 4 else path.stem
    meta = {"session_id": conv_id, "cwd": "", "timestamp": ""}
    with source.open("r", encoding="utf-8", errors="ignore") as fh:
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
            otype = obj.get("type")
            ts = str(obj.get("created_at") or "")
            if ts and not meta["timestamp"]:
                meta["timestamp"] = ts
            if otype == "USER_INPUT":
                text = _clean_agy_user_text(str(obj.get("content") or ""))
                if text:
                    # Try inferring workspace path from user input metadata or file links if available
                    if not meta["cwd"]:
                        m = re.search(r"file:///([^\s\)\]#]+)", str(obj.get("content") or ""))
                        if m:
                            decoded = urllib.parse.unquote("/" + m.group(1))
                            ws = _guess_workspace_root(Path(decoded))
                            if ws:
                                meta["cwd"] = ws
                    turns.append({
                        "index": len(turns) + 1,
                        "locator": f"Turn {len(turns) + 1}",
                        "role": "user",
                        "timestamp": ts,
                        "text": text,
                    })
            elif otype in ("PLANNER_RESPONSE", "EXECUTOR_RESPONSE"):
                text = str(obj.get("content") or "").strip()
                if text:
                    if not meta["cwd"]:
                        m = re.search(r"file:///([^\s\)\]#]+)", text)
                        if m:
                            decoded = urllib.parse.unquote("/" + m.group(1))
                            ws = _guess_workspace_root(Path(decoded))
                            if ws:
                                meta["cwd"] = ws
                    turns.append({
                        "index": len(turns) + 1,
                        "locator": f"Turn {len(turns) + 1}",
                        "role": "assistant",
                        "timestamp": ts,
                        "text": text,
                    })
    return {"provider": "antigravity", "meta": meta, "turns": turns}


def _guess_workspace_root(p: Path) -> str:
    parts = p.parts
    if "workspace" in parts:
        idx = parts.index("workspace")
        if idx + 1 < len(parts):
            return str(Path(*parts[: idx + 2]))
    return ""


def _parse_pi_session(path: Path) -> dict:
    turns: list[dict] = []
    meta = {"session_id": path.stem, "cwd": "", "timestamp": ""}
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
            otype = obj.get("type")
            if otype == "session":
                meta["session_id"] = str(obj.get("id") or meta["session_id"])
                meta["cwd"] = str(obj.get("cwd") or meta["cwd"])
                meta["timestamp"] = str(obj.get("timestamp") or meta["timestamp"])
            elif otype == "message":
                msg = obj.get("message")
                if not isinstance(msg, dict):
                    continue
                role = msg.get("role")
                if role not in ("user", "assistant"):
                    continue
                text = _extract_text_blocks(msg.get("content"))
                if text:
                    turns.append({
                        "index": len(turns) + 1,
                        "locator": f"Turn {len(turns) + 1}",
                        "role": role,
                        "timestamp": str(obj.get("timestamp") or ""),
                        "text": text,
                    })
    return {"provider": "pi", "meta": meta, "turns": turns}


def _parse_claude_session(path: Path) -> dict:
    turns: list[dict] = []
    meta = {"session_id": path.stem, "cwd": "", "timestamp": ""}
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
            if obj.get("sessionId") and meta["session_id"] == path.stem:
                meta["session_id"] = str(obj["sessionId"])
            if obj.get("cwd") and not meta["cwd"]:
                meta["cwd"] = str(obj["cwd"])
            if obj.get("project") and not meta["cwd"]:
                meta["cwd"] = str(obj["project"])
            ts = str(obj.get("timestamp") or "")
            if ts and not meta["timestamp"]:
                meta["timestamp"] = ts

            msg = obj.get("message") if isinstance(obj.get("message"), dict) else None
            if msg and msg.get("role") in ("user", "assistant"):
                role = msg["role"]
                raw_text = _extract_text_blocks(msg.get("content"))
                cleaned = _clean_claude_text(raw_text) if role == "user" else raw_text
                if cleaned:
                    turns.append({
                        "index": len(turns) + 1,
                        "locator": f"Turn {len(turns) + 1}",
                        "role": role,
                        "timestamp": ts,
                        "text": cleaned,
                    })
            elif "display" in obj and isinstance(obj.get("display"), str):
                cleaned = _clean_claude_text(obj["display"])
                if cleaned:
                    turns.append({
                        "index": len(turns) + 1,
                        "locator": f"Turn {len(turns) + 1}",
                        "role": "user",
                        "timestamp": ts,
                        "text": cleaned,
                    })
    return {"provider": "claude", "meta": meta, "turns": turns}


def parse_session_file(path: Path, provider: str | None = None) -> dict:
    prov = provider or detect_session_provider(path) or "codex"
    if prov == "codex":
        return _parse_codex_session(path)
    if prov == "antigravity":
        return _parse_antigravity_session(path)
    if prov == "pi":
        return _parse_pi_session(path)
    return _parse_claude_session(path)


def parse_markdown_text(text: str) -> dict:
    lines_raw = text.split("\n")
    frontmatter: dict[str, str] = {}
    body_start = 0
    if lines_raw and lines_raw[0].strip() == "---":
        for idx in range(1, min(len(lines_raw), 60)):
            if lines_raw[idx].strip() == "---":
                for fm_line in lines_raw[1:idx]:
                    if ":" in fm_line:
                        k, v = fm_line.split(":", 1)
                        frontmatter[k.strip()] = v.strip().strip('"').strip("'")
                body_start = idx + 1
                break

    headings: list[dict] = []
    numbered_lines: list[dict] = []
    in_code = False
    for idx, line in enumerate(lines_raw, start=1):
        numbered_lines.append({"line": idx, "text": line})
        stripped = line.strip()
        if stripped.startswith("```"):
            in_code = not in_code
            continue
        if not in_code and idx > body_start:
            m = _MD_HEADING_RE.match(line)
            if m:
                headings.append({"level": len(m.group(1)), "title": m.group(2), "line": idx})

    return {
        "frontmatter": frontmatter,
        "headings": headings,
        "lines": numbered_lines,
        "verbatim_text": text,
    }


def parse_docx_file(path: Path) -> dict:
    ns = "{http://schemas.openxmlformats.org/wordprocessingml/2006/main}"
    blocks: list[dict] = []
    text_lines: list[str] = []

    with zipfile.ZipFile(path, "r") as zf:
        xml_bytes = zf.read("word/document.xml")
    root = ET.fromstring(xml_bytes)
    body = root.find(f"{ns}body")
    if body is None:
        return {"blocks": [], "verbatim_text": ""}

    def _p_text(p_elem: ET.Element) -> str:
        chunks: list[str] = []
        for elem in p_elem.iter():
            if elem.tag == f"{ns}t" and elem.text:
                chunks.append(elem.text)
            elif elem.tag == f"{ns}tab":
                chunks.append("\t")
            elif elem.tag == f"{ns}br":
                chunks.append("\n")
        return "".join(chunks).strip()

    def _p_heading_level(p_elem: ET.Element) -> int:
        ppr = p_elem.find(f"{ns}pPr")
        if ppr is None:
            return 0
        pstyle = ppr.find(f"{ns}pStyle")
        if pstyle is None:
            return 0
        val = pstyle.attrib.get(f"{ns}val", "") or pstyle.attrib.get("val", "")
        m = re.match(r"Heading(\d+)", val, re.IGNORECASE)
        if m:
            return max(1, min(6, int(m.group(1))))
        if "title" in val.lower():
            return 1
        return 0

    for child in list(body):
        if child.tag == f"{ns}p":
            txt = _p_text(child)
            if not txt:
                continue
            level = _p_heading_level(child)
            idx = len(blocks) + 1
            loc = f"§{idx}"
            blocks.append({
                "index": idx,
                "locator": loc,
                "kind": "heading" if level > 0 else "paragraph",
                "level": level,
                "text": txt,
                "rows": [],
            })
            text_lines.append(f"[{loc}] {txt}")
        elif child.tag == f"{ns}tbl":
            rows: list[list[str]] = []
            for tr in child.findall(f"{ns}tr"):
                row_cells: list[str] = []
                for tc in tr.findall(f"{ns}tc"):
                    cell_paras = [_p_text(p) for p in tc.findall(f"{ns}p")]
                    row_cells.append(" / ".join(c for c in cell_paras if c))
                if any(row_cells):
                    rows.append(row_cells)
            if rows:
                idx = len(blocks) + 1
                loc = f"§{idx}"
                flat = "\n".join(" | ".join(r) for r in rows)
                blocks.append({
                    "index": idx,
                    "locator": loc,
                    "kind": "table",
                    "level": 0,
                    "text": flat,
                    "rows": rows,
                })
                text_lines.append(f"[{loc}]\n{flat}")

    return {"blocks": blocks, "verbatim_text": "\n\n".join(text_lines)}


def parse_csv_file(path: Path, max_rows: int = 300) -> list[list[str]]:
    raw_bytes = path.read_bytes()[:2_000_000]
    text = decode_text_bytes(raw_bytes)
    rows: list[list[str]] = []
    reader = csv.reader(text.splitlines())
    for row in reader:
        if any(cell.strip() for cell in row):
            rows.append([cell.strip() for cell in row])
        if len(rows) >= max_rows:
            break
    return rows


def parse_pdf_file(path: Path, max_pages: int = 400) -> dict:
    helper = find_pdf_helper()
    if not helper:
        return {"page_count": 0, "pages": [], "verbatim_text": "", "error": "contexts-pdf helper not built"}
    try:
        proc = subprocess.run(
            [helper, str(path), str(max_pages)],
            capture_output=True,
            text=True,
            timeout=20,
            check=False,
        )
        if proc.returncode != 0:
            return {"page_count": 0, "pages": [], "verbatim_text": "", "error": proc.stdout or proc.stderr}
        data = json.loads(proc.stdout)
        pages = data.get("pages", [])
        combined = "\n\n".join(f"[p.{p['page']}]\n{p['text']}" for p in pages if p.get("text"))
        return {
            "page_count": int(data.get("page_count", len(pages))),
            "pages": pages,
            "verbatim_text": combined,
            "error": data.get("error"),
        }
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        return {"page_count": 0, "pages": [], "verbatim_text": "", "error": str(exc)}


def parse_timestamp_segments(text: str) -> list[dict]:
    segments: list[dict] = []
    for line in text.split("\n"):
        m = _TIMESTAMP_LINE_RE.match(line)
        if m:
            a, b, c, body = m.group(1), m.group(2), m.group(3), m.group(4)
            if c is not None:
                secs = int(a) * 3600 + int(b) * 60 + int(c)
                ts_label = f"{int(a):02d}:{int(b):02d}:{int(c):02d}"
            else:
                secs = int(a) * 60 + int(b)
                ts_label = f"{int(a):02d}:{int(b):02d}"
            segments.append({
                "index": len(segments) + 1,
                "start_seconds": float(secs),
                "timestamp": ts_label,
                "locator": ts_label,
                "text": body,
            })
    return segments


def probe_audio_metadata(path: Path) -> dict:
    info = {
        "duration_seconds": 0.0,
        "format": path.suffix.lower().lstrip("."),
        "sample_rate": 0,
        "channels": 0,
        "bit_rate": 0,
    }
    try:
        proc = subprocess.run(
            ["/usr/bin/afinfo", str(path)],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
        out = proc.stdout or ""
        m_dur = re.search(r"estimated duration:\s*([0-9]+(?:\.[0-9]+)?)\s*sec", out)
        if m_dur:
            info["duration_seconds"] = float(m_dur.group(1))
        m_fmt = re.search(r"Data format:\s*(\d+)\s*ch,\s*(\d+)\s*Hz,\s*([^\n]+)", out)
        if m_fmt:
            info["channels"] = int(m_fmt.group(1))
            info["sample_rate"] = int(m_fmt.group(2))
            info["format"] = m_fmt.group(3).strip()
        m_br = re.search(r"bit rate:\s*(\d+)\s*bits per second", out)
        if m_br:
            info["bit_rate"] = int(m_br.group(1))
    except (OSError, subprocess.SubprocessError):
        pass
    return info


def resolve_audio_transcript_path(audio_path: Path, recorded_transcript_path: str = "") -> Path | None:
    if recorded_transcript_path:
        p = Path(recorded_transcript_path).expanduser()
        if p.is_file():
            return p
    sidecar = audio_path.with_suffix(".txt")
    if sidecar.is_file():
        return sidecar
    return None


def list_folder_entries(folder_path: Path, max_entries: int = 300) -> list[dict]:
    entries: list[dict] = []
    if not folder_path.is_dir():
        return entries

    def _walk(current: Path, depth: int) -> None:
        if len(entries) >= max_entries or depth > 2:
            return
        try:
            children = sorted(current.iterdir(), key=lambda c: (not c.is_dir(), c.name.casefold()))
        except OSError:
            return
        for child in children:
            if child.name.startswith(".") or child.name in SKIP_DIR_NAMES:
                continue
            rel = str(child.relative_to(folder_path).as_posix())
            is_dir = child.is_dir()
            kind, fmt = classify_path(child)
            size = 0
            if not is_dir:
                try:
                    size = child.stat().st_size
                except OSError:
                    size = 0
            entries.append({
                "relative_path": rel,
                "name": child.name,
                "is_dir": is_dir,
                "kind": kind,
                "format": fmt,
                "size_bytes": size,
            })
            if len(entries) >= max_entries:
                return
            if is_dir and depth < 2:
                _walk(child, depth + 1)

    _walk(folder_path, 0)
    return entries


def session_title(text: str, fallback: str) -> str:
    for line in text.splitlines():
        stripped = re.sub(r"\s+", " ", line.strip())
        if stripped:
            return stripped[:88] + ("…" if len(stripped) > 88 else "")
    return fallback


def needs_codex_title(item: dict) -> bool:
    if item.get("kind") != "session" or item.get("format") != "codex":
        return False
    title = str(item.get("title") or "").strip()
    path = Path(item.get("path") or "")
    return title in ("", path.name, path.stem, item.get("session_auto_title")) or bool(_CODEX_INJECTED_TITLE_RE.match(title))


def _first_user_text(turns: list[dict]) -> str:
    return next((t["text"] for t in turns if t["role"] == "user"), "")


def codex_display_item(item: dict, *, goal: str | None = None) -> dict:
    """Repair old derived labels without changing the item or its source."""
    if item.get("kind") != "session" or item.get("format") != "codex" or not item.get("path"):
        return item
    preview = str(item.get("preview") or "")
    if goal is None:
        if not any(_CODEX_INJECTED_TITLE_RE.match(s) for s in (str(item.get("title") or ""), preview)):
            return item
        try:
            parsed = _parse_codex_session(Path(item["path"]).expanduser(), first_task_only=True)
        except OSError:
            return item
        goal = _first_user_text(parsed["turns"])
    updated = dict(item)
    if needs_codex_title(item):
        updated["title"] = session_title(goal, Path(item["path"]).name)
    updated["preview"] = goal.splitlines()[0][:120] if goal else ""
    return updated


def extract_for_index_and_collect(item: dict) -> dict:
    """Return denoised verbatim text + locator preview for search indexing & Collect."""
    kind = item.get("kind", "document")
    fmt = item.get("format", "txt")
    path_str = item.get("path", "")
    path = Path(path_str).expanduser() if path_str else None
    empty_exists = {"exists": True, "verbatim_text": "", "collect_text": "", "preview": ""}

    if kind == "paste":
        try:
            if item.get("paste_kind") == "image":
                return {"exists": bool(path and path.is_file()), "verbatim_text": item.get("title", "Image paste"), "preview": "[Image]"}
            if path and path.is_file():
                txt = decode_text_bytes(path.read_bytes())
            else:
                txt = str(item.get("inline_text") or "")
        except Exception:
            txt = str(item.get("inline_text") or "")
        lines = txt.split("\n")
        numbered = "\n".join(f"[L{i}] {l}" for i, l in enumerate(lines, start=1))
        preview = next((l.strip() for l in lines if l.strip()), "")[:120]
        return {"exists": True, "verbatim_text": txt, "collect_text": numbered, "preview": preview}

    try:
        path_exists = bool(path and path.exists())
    except OSError:
        path_exists = False
    if not path or not path_exists:
        return {"exists": False, "verbatim_text": "", "collect_text": "", "preview": ""}

    if kind == "session":
        try:
            stamp = session_index_stamp(path)
            parsed = parse_session_file(path, fmt)
            turns = parsed.get("turns", [])
            blocks = [f"[{t['locator']}] ({t['role']}): {t['text']}" for t in turns]
            verbatim = "\n\n".join(blocks)
            first = _first_user_text(turns) if fmt == "codex" else (turns[0]["text"] if turns else "")
            preview = first.splitlines()[0][:120] if first else ""
            metadata = {}
            if needs_codex_title(item):
                metadata["session_title"] = session_title(first, path.name)
            return {
                **metadata,
                "session_index_stamp": stamp,
                "exists": True,
                "verbatim_text": verbatim,
                "collect_text": verbatim,
                "preview": preview,
                "turn_count": len(turns),
            }
        except Exception:
            return {**empty_exists, "turn_count": 0, "session_index_stamp": ""}

    if kind == "audio":
        try:
            t_path = resolve_audio_transcript_path(path, str(item.get("transcript_path") or ""))
            if t_path:
                txt = decode_text_bytes(t_path.read_bytes())
                preview = next((l.strip() for l in txt.splitlines() if l.strip()), "")[:120]
                return {
                    "exists": True,
                    "verbatim_text": txt,
                    "collect_text": txt,
                    "preview": preview,
                    "has_transcript": True,
                    "transcript_path": str(t_path),
                }
        except Exception:
            pass
        return {
            "exists": True,
            "verbatim_text": path.name,
            "collect_text": "",
            "preview": "",
            "has_transcript": False,
            "transcript_path": "",
        }

    if kind == "folder":
        try:
            entries = list_folder_entries(path, max_entries=160)
            summary_lines = [f"[dir] {e['relative_path']}" if e["is_dir"] else e["relative_path"] for e in entries]
            verbatim = "\n".join(summary_lines)
            return {
                "exists": True,
                "verbatim_text": verbatim,
                "collect_text": f"Folder: {path}\n" + verbatim,
                "preview": f"{len(entries)} items",
            }
        except Exception:
            return empty_exists

    if fmt == "docx":
        try:
            parsed = parse_docx_file(path)
            verbatim = parsed.get("verbatim_text", "")
            preview = next((b["text"] for b in parsed.get("blocks", []) if b.get("text")), "")[:120]
            return {"exists": True, "verbatim_text": verbatim, "collect_text": verbatim, "preview": preview}
        except Exception:
            return empty_exists

    if fmt == "pdf":
        try:
            parsed = parse_pdf_file(path)
            verbatim = parsed.get("verbatim_text", "")
            preview = next((l.strip() for l in verbatim.splitlines() if l.strip() and not l.startswith("[p.")), "")[:120]
            return {
                "exists": True,
                "verbatim_text": verbatim,
                "collect_text": verbatim,
                "preview": preview,
                "page_count": parsed.get("page_count", 0),
            }
        except Exception:
            return {**empty_exists, "page_count": 0}

    # Markdown / TXT / code
    try:
        raw_bytes = path.read_bytes()
    except (PermissionError, OSError):
        return empty_exists
    txt = decode_text_bytes(raw_bytes[:2_000_000])
    lines = txt.split("\n")
    numbered = "\n".join(f"[L{i}] {l}" for i, l in enumerate(lines, start=1))
    preview = next((l.strip() for l in lines if l.strip() and l.strip() != "---"), "")[:120]
    return {"exists": True, "verbatim_text": txt, "collect_text": numbered, "preview": preview}


def build_reader_payload(item: dict, subpath: str = "") -> dict:
    """Build full specialized ReaderPayload for the right-hand SwiftUI reader pane."""
    kind = item.get("kind", "document")
    fmt = item.get("format", "txt")
    path_str = item.get("path", "")
    path = Path(path_str).expanduser() if path_str else None

    if kind == "folder" and subpath:
        if not path or not path.is_dir():
            return {"ok": True, "item_id": item["id"], "exists": False, "kind": kind, "format": fmt, "title": item.get("title", ""), "path": path_str}
        target = (path / subpath).resolve()
        try:
            target.relative_to(path.resolve())
        except ValueError:
            return {"ok": False, "error": "Invalid subpath"}
        if not target.exists():
            return {"ok": True, "item_id": item["id"], "exists": False, "kind": "document", "format": "txt", "title": target.name, "path": str(target)}
        sub_kind, sub_fmt = classify_path(target)
        sub_item = {
            "id": item["id"],
            "kind": sub_kind,
            "format": sub_fmt,
            "path": str(target),
            "title": target.name,
        }
        payload = build_reader_payload(sub_item, subpath="")
        payload["subpath"] = subpath
        payload["parent_folder_path"] = path_str
        return payload

    if kind == "paste":
        if item.get("paste_kind") == "image":
            return {
                "ok": True,
                "item_id": item["id"],
                "exists": bool(path and path.is_file()),
                "kind": "paste",
                "format": "image",
                "title": item.get("title", "Image"),
                "path": path_str,
                "verbatim_text": "",
            }
        txt = decode_text_bytes(path.read_bytes()) if (path and path.is_file()) else str(item.get("inline_text") or "")
        lines = [{"line": i, "text": l} for i, l in enumerate(txt.split("\n"), start=1)]
        return {
            "ok": True,
            "item_id": item["id"],
            "exists": True,
            "kind": "paste",
            "format": "txt",
            "title": item.get("title", "Pasted Context"),
            "path": path_str,
            "verbatim_text": txt,
            "lines": lines,
            "transcript_segments": parse_timestamp_segments(txt),
        }

    if not path or not path.exists():
        return {
            "ok": True,
            "item_id": item["id"],
            "exists": False,
            "kind": kind,
            "format": fmt,
            "title": item.get("title", Path(path_str).name if path_str else ""),
            "path": path_str,
        }

    if kind == "session":
        parsed = parse_session_file(path, fmt)
        item = codex_display_item(item, goal=_first_user_text(parsed["turns"]))
        raw_preview = decode_text_bytes(path.read_bytes()[:400_000])
        return {
            "ok": True,
            "item_id": item["id"],
            "exists": True,
            "kind": "session",
            "format": parsed["provider"],
            "title": item.get("title", path.stem),
            "path": str(path),
            "session_meta": parsed["meta"],
            "turns": parsed["turns"],
            "raw_text": raw_preview,
        }

    if kind == "audio":
        audio_meta = probe_audio_metadata(path)
        t_path = resolve_audio_transcript_path(path, str(item.get("transcript_path") or ""))
        txt = decode_text_bytes(t_path.read_bytes()) if t_path else ""
        segments = parse_timestamp_segments(txt) if txt else []
        return {
            "ok": True,
            "item_id": item["id"],
            "exists": True,
            "kind": "audio",
            "format": fmt,
            "title": item.get("title", path.name),
            "path": str(path),
            "audio": audio_meta,
            "transcript_path": str(t_path) if t_path else "",
            "verbatim_text": txt,
            "transcript_segments": segments,
        }

    if kind == "folder":
        return {
            "ok": True,
            "item_id": item["id"],
            "exists": True,
            "kind": "folder",
            "format": "folder",
            "title": item.get("title", path.name),
            "path": str(path),
            "folder_entries": list_folder_entries(path),
        }

    if fmt == "md":
        txt = decode_text_bytes(path.read_bytes()[:2_000_000])
        parsed = parse_markdown_text(txt)
        return {
            "ok": True,
            "item_id": item["id"],
            "exists": True,
            "kind": "document",
            "format": "md",
            "title": item.get("title", path.name),
            "path": str(path),
            "frontmatter": parsed["frontmatter"],
            "headings": parsed["headings"],
            "lines": parsed["lines"],
            "verbatim_text": txt,
        }

    if fmt == "docx":
        parsed = parse_docx_file(path)
        return {
            "ok": True,
            "item_id": item["id"],
            "exists": True,
            "kind": "document",
            "format": "docx",
            "title": item.get("title", path.name),
            "path": str(path),
            "docx_blocks": parsed["blocks"],
            "verbatim_text": parsed["verbatim_text"],
        }

    if fmt == "pdf":
        parsed = parse_pdf_file(path)
        return {
            "ok": True,
            "item_id": item["id"],
            "exists": True,
            "kind": "document",
            "format": "pdf",
            "title": item.get("title", path.name),
            "path": str(path),
            "page_count": parsed["page_count"],
            "pdf_pages": parsed["pages"],
            "verbatim_text": parsed["verbatim_text"],
            "error": parsed.get("error"),
        }

    txt = decode_text_bytes(path.read_bytes()[:2_000_000])
    lines = [{"line": i, "text": l} for i, l in enumerate(txt.split("\n"), start=1)]
    payload = {
        "ok": True,
        "item_id": item["id"],
        "exists": True,
        "kind": "document",
        "format": fmt,
        "title": item.get("title", path.name),
        "path": str(path),
        "lines": lines,
        "verbatim_text": txt,
        "transcript_segments": parse_timestamp_segments(txt),
    }
    if fmt == "csv":
        payload["csv_rows"] = parse_csv_file(path)
    return payload
