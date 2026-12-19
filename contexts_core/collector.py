"""Pure-deterministic context collection & verbatim anchor verification for external Agents/CLI.

Never invokes any LLM, network call, or subprocess. External AI Agents call the
`contexts` CLI to read raw context and submit verified MAP / MEMORY / Superseded mutations.
"""
from __future__ import annotations

from pathlib import Path
import re

from contexts_core import denoiser
from contexts_core import store


class CollectValidationError(ValueError):
    """Raised when an Agent submits an invalid scope, item_id, or non-verbatim quote."""


def resolve_scope(state: dict, identifier: str = "", cwd: str = "") -> str:
    """Resolve 'global', task ID, exact title, workspace cwd match, or unique title substring."""
    ident = identifier.strip()
    if ident.lower() == "global":
        return "global"

    tasks = state.get("tasks", [])
    if ident:
        for t in tasks:
            if t.get("id") == ident:
                return ident
        cf = ident.casefold()
        exact_title = [t["id"] for t in tasks if str(t.get("title", "")).casefold() == cf]
        if len(exact_title) == 1:
            return exact_title[0]
        if len(exact_title) > 1:
            raise CollectValidationError(f"Ambiguous task title '{ident}': pass explicit task id")
        partial = [t["id"] for t in tasks if cf in str(t.get("title", "")).casefold()]
        if len(partial) == 1:
            return partial[0]
        if len(partial) > 1:
            raise CollectValidationError(f"Multiple tasks match '{ident}': pass explicit task id")
        raise CollectValidationError(f"Unknown scope or task: {ident}")

    if cwd:
        norm_cwd = str(Path(cwd).expanduser().resolve())
        best_id = ""
        best_len = -1
        for t in tasks:
            if t.get("archived"):
                continue
            ws = str(t.get("workspace_path") or "").strip()
            if not ws:
                continue
            try:
                norm_ws = str(Path(ws).expanduser().resolve())
            except OSError:
                continue
            if norm_cwd == norm_ws or norm_cwd.startswith(norm_ws.rstrip("/") + "/"):
                if len(norm_ws) > best_len:
                    best_len = len(norm_ws)
                    best_id = t["id"]
        if best_id:
            return best_id

    raise CollectValidationError("No matching scope specified (pass 'global', task id/title, or --cwd)")


def find_item_across_scopes(state: dict, item_id: str, scope_hint: str = "") -> tuple[str, dict]:
    if scope_hint:
        resolved = resolve_scope(state, scope_hint)
        items = state["global_stream"] if resolved == "global" else next(t["items"] for t in state["tasks"] if t["id"] == resolved)
        for it in items:
            if it.get("id") == item_id:
                return resolved, it
        raise CollectValidationError(f"Item '{item_id}' not found in scope '{resolved}'")

    for it in state.get("global_stream", []):
        if it.get("id") == item_id:
            return "global", it
    for t in state.get("tasks", []):
        for it in t.get("items", []):
            if it.get("id") == item_id:
                return t["id"], it
    raise CollectValidationError(f"Item '{item_id}' not found")


def _normalize_ws(text: str) -> str:
    return re.sub(r"\s+", " ", text).strip()


def verify_quote_and_locator(
    quote: str,
    requested_locator: str,
    collect_text: str,
    *,
    strict: bool = True,
) -> tuple[str, str]:
    q = quote.strip()
    req_loc = requested_locator.strip()
    if not q:
        return req_loc, ""
    if not collect_text:
        if strict:
            raise CollectValidationError("Cannot verify quote against an empty/unreadable item")
        return req_loc, ""

    # A proposal and a later user confirmation can contain identical words.
    # Preserve the specified occurrence if it really contains the quote.
    if req_loc:
        start = re.search(r"^\[" + re.escape(req_loc) + r"\] ", collect_text, re.M)
        if start:
            end = re.compile(r"^\[(?:Turn \d+|L\d+|§\d+|p\.\d+)\] ", re.M).search(collect_text, start.end())
            at = collect_text.find(q, start.end(), end.start() if end else len(collect_text))
            if at >= 0:
                return req_loc, q

    idx = collect_text.find(q)
    if idx < 0:
        idx = collect_text.casefold().find(q.casefold())
    if idx >= 0:
        prefix = collect_text[:idx]
        markers = re.findall(r"\[(Turn \d+|L\d+|§\d+|p\.\d+|\d{2}:\d{2}(?::\d{2})?)\]", prefix)
        resolved_loc = markers[-1] if markers else req_loc
        return resolved_loc, collect_text[idx: idx + len(q)]

    if _normalize_ws(q).casefold() in _normalize_ws(collect_text).casefold():
        return req_loc, q

    if strict:
        raise CollectValidationError(
            f"Quote not found verbatim in source item (locator='{req_loc}'): {q[:80]!r}. "
            "Read the item first and copy an exact verbatim substring."
        )
    return req_loc, ""


def _load_active_item_texts(
    state: dict, scope: str, *, for_index: dict[str, dict] | None = None, only_item: str | None = None,
) -> tuple[dict[str, str], dict[str, str]]:
    kind, task = store.find_scope(state, scope)
    items = state["global_stream"] if kind == "global" else task["items"]
    texts_by_id: dict[str, str] = {}
    titles_by_id: dict[str, str] = {}
    for it in items:
        if only_item is not None and it["id"] != only_item:
            continue
        ext = denoiser.extract_for_index_and_collect(it)
        if for_index is not None:
            # Keep the latest turns of long sessions searchable. The session
            # extractor already shares one string for collect and index text.
            for_index[it["id"]] = ext if it.get("kind") == "session" else {
                "exists": ext.get("exists", True),
                "preview": ext.get("preview", ""),
                "verbatim_text": str(ext.get("verbatim_text") or "")[:store.INDEX_BODY_LIMIT],
            }
        if not ext.get("exists", True):
            continue
        ct = str(ext.get("collect_text") or ext.get("verbatim_text") or "").strip()
        texts_by_id[it["id"]] = ct
        titles_by_id[it["id"]] = str(it.get("title") or "")
    return texts_by_id, titles_by_id


def _check_new_sources(anchors, items, annotations):
    """A correction cannot be grounded in evidence retired by this same write."""
    by_id = {it["id"]: it for it in items}
    for anchor in anchors:
        if not anchor:
            continue
        iid = anchor["item_id"]
        item = by_id.get(iid)
        if not item or item.get("status") in ("incorrect", "superseded") or annotations.get(iid, {}).get("superseded") is True:
            raise CollectValidationError(f"Source {iid} is missing, incorrect or superseded. Use current evidence.")


def _validate_replacements(ids, memories):
    current = {m["id"] for m in memories if m.get("status", "active") == "active"}
    if stale := set(ids) - current:
        raise CollectValidationError(f"Decision no longer active: {sorted(stale)}. Read current decisions again.")


def _require_replacement_quote(old: dict, replacement: dict) -> None:
    # Do not silently attach the old evidence to a different claim.
    if (old.get("source_anchor") or {}).get("quote") and not (replacement.get("source_anchor") or {}).get("quote"):
        raise CollectValidationError(
            f"Replacing {old['id']} would lose its source. Provide item_id and quote supporting the new "
            "decision, or keep the current decision if only the wording changed."
        )


def _recheck_quote(anchor: dict | None, texts: dict[str, str]) -> None:
    # Reuse texts already extracted for collect. A match proves only that
    # the excerpt exists, not that the agent interpreted it correctly.
    if not anchor or not anchor.get("quote"):
        return
    text = texts.get(anchor.get("item_id", ""), "")
    loc, quote = verify_quote_and_locator(anchor["quote"], anchor.get("locator", ""), text, strict=False)
    if quote:
        anchor.pop("quote_missing", None)
        anchor["locator"] = loc
    else:
        anchor["quote_missing"] = True


def apply_collect_payload(home: Path, scope: str, payload: dict, *, strict_quotes: bool = True) -> dict:
    """Validate and persist an external Agent's Collect JSON payload."""
    if not isinstance(payload, dict):
        raise CollectValidationError("Collect payload must be a JSON object")

    state = store.load_state(home)
    kind, task = store.find_scope(state, scope)
    requested = payload.get("archive_memory_ids", [])
    if not isinstance(requested, list) or any(not isinstance(mid, str) or not mid for mid in requested):
        raise CollectValidationError("archive_memory_ids must be an array of active decision IDs")
    archive_ids = set(requested)
    if archive_ids and kind == "global":
        raise CollectValidationError("archive_memory_ids is only supported for projects")
    for_index: dict[str, dict] = {}
    texts_by_id, titles_by_id = _load_active_item_texts(state, scope, for_index=for_index)

    verified_anchors: list[dict] = []
    for raw_a in payload.get("map_anchors", []) if isinstance(payload.get("map_anchors"), list) else []:
        if not isinstance(raw_a, dict):
            continue
        iid = str(raw_a.get("item_id") or "").strip()
        if iid not in texts_by_id:
            if strict_quotes and iid:
                raise CollectValidationError(f"map_anchors references unknown/missing item_id: {iid}")
            continue
        loc, verified_q = verify_quote_and_locator(
            str(raw_a.get("quote") or ""),
            str(raw_a.get("locator") or ""),
            texts_by_id[iid],
            strict=strict_quotes,
        )
        verified_anchors.append({
            "label": str(raw_a.get("label") or titles_by_id[iid]).strip(),
            "item_id": iid,
            "item_title": titles_by_id[iid],
            "locator": loc,
            "quote": verified_q,
        })

    ts = store.now_iso()
    new_memories: list[dict] = []
    superseded_map: dict[str, str] = {}

    for raw_m in payload.get("add_memories", []) if isinstance(payload.get("add_memories"), list) else []:
        if not isinstance(raw_m, dict):
            continue
        content = str(raw_m.get("content") or "").strip()
        if not content:
            continue
        iid = str(raw_m.get("item_id") or "").strip()
        anchor = None
        if iid:
            if iid not in texts_by_id:
                if strict_quotes:
                    raise CollectValidationError(f"add_memories references unknown/missing item_id: {iid}")
            else:
                loc, verified_q = verify_quote_and_locator(
                    str(raw_m.get("quote") or ""),
                    str(raw_m.get("locator") or ""),
                    texts_by_id[iid],
                    strict=strict_quotes,
                )
                anchor = {
                    "label": titles_by_id[iid],
                    "item_id": iid,
                    "item_title": titles_by_id[iid],
                    "locator": loc,
                    "quote": verified_q,
                }
        mem_id = store.new_id("mem")
        new_memories.append({
            "id": mem_id,
            "scope": "global" if kind == "global" else "task",
            **store.memory_title_fields(raw_m.get("title")),
            "content": content,
            "status": "active",
            "pinned": bool(raw_m.get("pinned", False)),
            "created_at": ts,
            "superseded_by_id": "",
            "source_anchor": anchor,
        })
        for old_id in raw_m.get("supersedes_ids", []) if isinstance(raw_m.get("supersedes_ids"), list) else []:
            superseded_map[str(old_id)] = mem_id

    annotations_by_id: dict[str, dict] = {}
    for ann in payload.get("item_annotations", []) if isinstance(payload.get("item_annotations"), list) else []:
        if isinstance(ann, dict):
            iid = str(ann.get("item_id") or "").strip()
            if iid in texts_by_id:
                annotations_by_id[iid] = ann

    with store.state_lock(home):
        latest = store.load_state(home)
        l_kind, l_task = store.find_scope(latest, scope)
        target_memories = latest["global_memories"] if l_kind == "global" else l_task["memories"]
        target_items = latest["global_stream"] if l_kind == "global" else l_task["items"]

        _check_new_sources(verified_anchors + [m["source_anchor"] for m in new_memories],
                           target_items, annotations_by_id)
        _validate_replacements(superseded_map, target_memories)
        eligible = {m["id"]: m for m in target_memories
                    if m.get("status", "active") == "active" and not m.get("pinned")}
        for mid in archive_ids:
            if mid not in eligible:
                raise CollectValidationError(f"Cannot archive a pinned, missing or inactive decision: {mid}")
            if mid in superseded_map:
                raise CollectValidationError(f"Cannot archive and supersede the same decision: {mid}")
        intended = set(superseded_map.values())
        superseded_map = {mid: replacement for mid, replacement in superseded_map.items() if mid in eligible}
        store.check_memory_capacity(scope, target_memories, additions=len(new_memories),
                                    removals=len(archive_ids) + len(superseded_map))
        if intended - set(superseded_map.values()):
            raise CollectValidationError("Cannot replace a pinned decision. Resolve the conflict with the user.")
        additions_by_id = {m["id"]: m for m in new_memories}
        for mid, replacement in superseded_map.items():
            _require_replacement_quote(eligible[mid], additions_by_id[replacement])
        for mid in archive_ids:
            eligible[mid]["status"] = "archived"
        for mid, replacement in superseded_map.items():
            eligible[mid]["status"] = "superseded"
            eligible[mid]["superseded_by_id"] = replacement

        for memory in target_memories:
            if memory.get("status", "active") == "active":
                _recheck_quote(memory.get("source_anchor"), texts_by_id)

        for new_m in reversed(new_memories):
            target_memories.insert(0, new_m)

        for it in target_items:
            ann = annotations_by_id.get(it.get("id", ""))
            if ann:
                tag = str(ann.get("locator_tag") or "").strip()
                if tag:
                    it["locator_tag"] = tag[:120]
                if ann.get("superseded") is True:
                    it["status"] = "superseded"
                # Only an explicit item update may restore a withdrawn source.
                # A routine annotation can carry a stale superseded=false.

        existing_map = latest["global_map"] if l_kind == "global" else l_task["map"]
        summary_val = payload.get("map_summary")
        final_summary = str(summary_val).strip() if isinstance(summary_val, str) else str(existing_map.get("summary") or "")
        final_anchors = verified_anchors if "map_anchors" in payload else existing_map.get("anchors", [])
        if "map_anchors" not in payload:
            for existing in final_anchors:
                _recheck_quote(existing, texts_by_id)
        updated_map = {
            "summary": final_summary,
            "updated_at": ts if isinstance(summary_val, str) else existing_map.get("updated_at", ""),
            "anchors": final_anchors,
        }
        if l_kind == "global":
            latest["global_map"] = updated_map
            latest["global_dirty_since_collect"] = False
        else:
            l_task["map"] = updated_map
            l_task["dirty_since_collect"] = False
            l_task["last_collected_at"] = ts
            l_task["updated_at"] = ts

        store.refresh_collected_items(home, scope, target_items, for_index)
        store.save_state(home, latest)

    if l_kind == "task":
        store._refresh_existing_vaults(home, {scope})

    return {
        "ok": True,
        "scope": scope,
        "added_memories": len(new_memories),
        "archived_memories": len(archive_ids),
        "superseded_memories": len(superseded_map),
        "anchors": len(verified_anchors),
    }


def set_map(home: Path, scope: str, summary: str, anchors: list[dict], *, strict_quotes: bool = True) -> dict:
    return apply_collect_payload(
        home,
        scope,
        {"map_summary": summary, "map_anchors": anchors},
        strict_quotes=strict_quotes,
    )


def add_memory_with_supersede(
    home: Path,
    scope: str,
    content: str,
    *,
    title: str = "",
    supersedes_ids: list[str] | None = None,
    item_id: str = "",
    locator: str = "",
    quote: str = "",
    pinned: bool = False,
    strict_quotes: bool = True,
) -> dict:
    clean = content.strip()
    if not clean:
        raise CollectValidationError("Memory content cannot be empty")
    state = store.load_state(home)
    kind, task = store.find_scope(state, scope)
    texts_by_id, titles_by_id = _load_active_item_texts(state, scope, only_item=item_id)

    anchor = None
    if item_id:
        if item_id not in texts_by_id:
            raise CollectValidationError(f"Unknown or missing item_id: {item_id}")
        loc, verified_q = verify_quote_and_locator(quote, locator, texts_by_id[item_id], strict=strict_quotes)
        anchor = {
            "label": titles_by_id[item_id],
            "item_id": item_id,
            "item_title": titles_by_id[item_id],
            "locator": loc,
            "quote": verified_q,
        }

    ts = store.now_iso()
    mem_id = store.new_id("mem")
    mem = {
        "id": mem_id,
        "scope": "global" if kind == "global" else "task",
        **store.memory_title_fields(title),
        "content": clean,
        "status": "active",
        "pinned": bool(pinned),
        "created_at": ts,
        "superseded_by_id": "",
        "source_anchor": anchor,
    }
    sup_ids = set(supersedes_ids or [])
    with store.state_lock(home):
        latest = store.load_state(home)
        l_kind, l_task = store.find_scope(latest, scope)
        memories = latest["global_memories"] if l_kind == "global" else l_task["memories"]
        _check_new_sources([anchor], store._scope_items_list(latest, scope), {})
        _validate_replacements(sup_ids, memories)
        replaced = [m for m in memories if m["id"] in sup_ids and m.get("status", "active") == "active" and not m.get("pinned")]
        store.check_memory_capacity(scope, memories, additions=1, removals=len(replaced))
        if sup_ids and not replaced:
            raise CollectValidationError("Cannot replace a pinned decision. Resolve the conflict with the user.")
        for m in replaced:
            _require_replacement_quote(m, mem)
        for m in replaced:
            m["status"] = "superseded"
            m["superseded_by_id"] = mem_id
        memories.insert(0, mem)
        if l_kind == "task":
            l_task["updated_at"] = ts
        store.save_state(home, latest)

    if l_kind == "task":
        store._refresh_existing_vaults(home, {scope})
    return {"ok": True, "memory": mem, "superseded_count": len(replaced)}
