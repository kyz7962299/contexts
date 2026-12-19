"""Evidence status is separate from a decision's lifecycle and pin."""
from __future__ import annotations

from pathlib import Path


def withdrawn_paths(items: list[dict]) -> set[Path]:
    paths = set()
    for item in items:
        if item.get("status") in ("incorrect", "superseded") and item.get("path"):
            try:
                paths.add(Path(item["path"]).expanduser().resolve())
            except (OSError, RuntimeError):
                continue
    return paths


def review_reason(record: dict, items: dict[str, dict]) -> str:
    """Return a concrete reason to withhold a decision or map citation.

    No source is different from an invalidated source. A manually entered
    decision stays visible and is identified as having no attached evidence.
    """
    anchor = record.get("source_anchor") or record
    item_id = anchor.get("item_id")
    if not item_id:
        return ""
    source = items.get(item_id)
    if source is None:
        return "missing"
    if source.get("status") in ("incorrect", "superseded"):
        return source["status"]
    if source.get("exists") is False:
        return "missing"
    if "exists" not in source and source.get("path") and not Path(source["path"]).expanduser().exists():
        return "missing"
    if anchor.get("quote_missing"):
        return "quote_missing"
    if record.get("edited_since_quote"):
        return "edited"
    return ""


def with_review_status(memories: list[dict], items: list[dict]) -> list[dict]:
    by_id = {it["id"]: it for it in items}
    return [dict(m, review_reason=reason) if (reason := review_reason(m, by_id)) else m
            for m in memories]


def reviewed_map(saved: dict, items: list[dict]) -> dict:
    """Keep the original summary in JSON but disclose withdrawn citations."""
    by_id = {item["id"]: item for item in items}
    for anchor in saved.get("anchors", []):
        if reason := review_reason(anchor, by_id):
            return dict(saved, review_reason=reason)
    return saved


def current_decision(record: dict, records: dict[str, dict]) -> dict | None:
    """Follow a correction chain without promoting archived or broken links."""
    seen = set()
    while record and record.get("status") == "superseded" and record["id"] not in seen:
        seen.add(record["id"])
        record = records.get(record.get("superseded_by_id"))
    return record if record and record.get("status", "active") == "active" else None
