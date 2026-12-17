"""Demo configuration and session discovery shared by the app and CLI."""
from __future__ import annotations

from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re


MANIFEST_NAME = "demo_manifest.json"
ACTIVE_POINTER = Path("beta-demo/current")


def active_home(base: Path) -> Path:
    pointer = base / ACTIVE_POINTER
    try:
        run_name = pointer.read_text(encoding="utf-8").strip()
    except FileNotFoundError:
        return base
    if not re.fullmatch(r"run_[a-f0-9]{10}", run_name):
        raise ValueError(f"Invalid demo library pointer: {pointer}")
    demo_home = pointer.parent / run_name
    if not (demo_home / MANIFEST_NAME).is_file():
        raise ValueError(f"Missing demo library manifest: {demo_home}")
    return demo_home


def write_manifest(home: Path, manifest: dict) -> None:
    path = home / MANIFEST_NAME
    tmp = home / f"{MANIFEST_NAME}.tmp.{os.getpid()}"
    tmp.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    os.replace(tmp, path)


def workspace_root(home: Path) -> Path | None:
    root = home / "demo-workspaces"
    if (home / MANIFEST_NAME).is_file():
        return root
    return None


def load_manifest(home: Path) -> dict | None:
    manifest_path = home / MANIFEST_NAME
    if not manifest_path.is_file():
        return None
    try:
        data = json.loads(manifest_path.read_text(encoding="utf-8"))
        if isinstance(data, dict) and isinstance(data.get("scenarios"), list):
            return data
    except (OSError, ValueError) as exc:
        raise ValueError(f"Unable to read demo manifest: {manifest_path}") from exc
    raise ValueError(f"Invalid demo manifest: {manifest_path}")


def normalize_path(raw: str) -> str:
    clean = str(raw or "").strip()
    if not clean:
        return ""
    try:
        return str(Path(clean).expanduser().resolve())
    except OSError:
        return clean


def discover_sessions(
    manifest: dict,
    linked_paths: set[str] | None = None,
    *,
    query: str = "",
    provider: str = "",
    providers: set[str] | list[str] | None = None,
    limit: int = 120,
) -> dict:
    linked_norms = {normalize_path(p) for p in (linked_paths or ()) if p}
    q = query.strip().casefold()
    allowed_providers = set(providers or ())
    sessions: list[dict] = []
    workspaces: list[dict] = []

    for sc in manifest.get("scenarios", []):
        if not isinstance(sc, dict):
            continue
        ws_path = str(sc.get("workspace_path") or "").strip()
        title = str(sc.get("title") or Path(ws_path).name or "Workspace")
        raw_sessions = sc.get("sessions", []) if isinstance(sc.get("sessions"), list) else []
        matched_sessions: list[dict] = []
        workspace_providers: list[str] = []
        session_ids: list[str] = []
        latest_updated = ""

        for raw_s in raw_sessions:
            if not isinstance(raw_s, dict):
                continue
            s_path = str(raw_s.get("path") or "").strip()
            s_norm = normalize_path(s_path)
            sess_obj = {
                "id": str(raw_s.get("id") or ""),
                "session_id": str(raw_s.get("session_id") or raw_s.get("id") or ""),
                "provider": str(raw_s.get("provider") or "codex"),
                "path": s_path,
                "cwd": ws_path,
                "title": str(raw_s.get("title") or title),
                "turn_count": int(raw_s.get("turn_count") or 6),
                "updated_at": str(raw_s.get("updated_at") or datetime.now(timezone.utc).isoformat()),
                "size_bytes": int(raw_s.get("size_bytes") or 2048),
                "already_linked": bool(s_norm and s_norm in linked_norms),
            }
            if (provider and sess_obj["provider"] != provider) or (
                allowed_providers and sess_obj["provider"] not in allowed_providers
            ):
                continue
            if q:
                haystack = " ".join([title, sess_obj["title"], ws_path, sess_obj["provider"]]).casefold()
                if q not in haystack:
                    continue
            if len(sessions) >= limit:
                break
            matched_sessions.append(sess_obj)
            sessions.append(sess_obj)
            prov = sess_obj["provider"]
            if prov not in workspace_providers:
                workspace_providers.append(prov)
            session_ids.append(sess_obj["id"])
            if sess_obj["updated_at"] > latest_updated:
                latest_updated = sess_obj["updated_at"]

        if not matched_sessions:
            continue
        workspaces.append({
            "workspace_path": ws_path,
            "title": title,
            "session_count": len(matched_sessions),
            "providers": workspace_providers,
            "session_ids": session_ids,
            "latest_updated_at": latest_updated or datetime.now(timezone.utc).isoformat(),
        })

    return {
        "sessions": sessions,
        "workspaces": workspaces,
        "total_candidates": len(sessions),
    }
