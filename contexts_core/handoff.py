"""Read-only project handoff. Keep current decisions separate from search leads."""
from __future__ import annotations

from pathlib import Path
import re

from contexts_core import collector, denoiser, evidence, map_parser, store


def _source_sentence(block: str, quote: str) -> str:
    """Preserve qualifiers around a fragment, without cutting at a character limit."""
    start = block.find(quote)
    if start < 0:
        return quote
    if len(block.strip()) <= 320:
        return block.strip()
    end = start + len(quote)
    boundary = re.compile(r"[。！？!?]|\.(?=\s|$)")
    left = max((m.end() for m in boundary.finditer(block, 0, start)), default=0)
    right = boundary.search(block, end - 1)
    return block[left:right.end() if right else None].strip()


def _checked_anchor(record: dict, sources: dict, cache: dict) -> dict:
    """Both text views reuse one verification per referenced source."""
    anchor = record.get("source_anchor") or record
    iid = anchor.get("item_id")
    if not iid:
        return {}
    result = {k: anchor.get(k, "") for k in ("item_id", "locator", "quote")}
    if reason := evidence.review_reason(record, sources):
        return {"item_id": iid, "review_reason": reason}
    if not result["quote"]:
        return result
    if iid not in cache:
        cache[iid] = denoiser.extract_for_index_and_collect(sources[iid])
    text = cache[iid].get("collect_text") or ""
    loc, quote = collector.verify_quote_and_locator(result["quote"], result["locator"], text, strict=False)
    if not quote:
        return {"item_id": iid, "review_reason": "quote_missing"}
    result.update(locator=loc, quote=quote)
    marker = r"^\[" + re.escape(loc) + r"\] "
    if loc and sources[iid].get("kind") == "session":
        match = re.search(marker + r"\((user|assistant)\): (.*?)(?=^\[Turn \d+\] |\Z)", text, re.M | re.S)
        if match and quote in match[2]:
            result["source_role"] = match[1]
            result["quote"] = _source_sentence(match[2], quote)
    elif loc.startswith("L"):
        if line := re.search(marker + r"(.*)$", text, re.M):
            result["quote"] = _source_sentence(line[1], quote)
    return result


def _redirect_replaced(matches: dict, memories: list[dict]) -> None:
    """A query in the vocabulary of an old rule should reach its correction."""
    records = {m["id"]: m for m in memories}
    retired = {}
    for m in memories:
        anchor = m.get("source_anchor") or {}
        if m.get("status") == "superseded" and anchor.get("quote"):
            retired.setdefault(anchor["item_id"], []).append((anchor["quote"], m))
    for group in matches.values():
        for hit in group:
            record = records.get(hit["memory_id"])
            if not record:
                record = next((m for quote, m in retired.get(hit["item_id"], [])
                               if quote in hit["snippet"] and (not hit.get("source_role") or
                                   m["source_anchor"].get("locator") == hit["locator"])), None)
            if not record or record.get("status") != "superseded":
                continue
            if record := evidence.current_decision(record, records):
                hit.update(memory_id=record["id"], status="active", review_reason="")
            else:
                hit["status"] = "superseded"


def scope_data(state: dict, scope: str) -> dict:
    if scope == "global":
        return {"title": "Global Memory", "items": state["global_stream"], "map": state["global_map"],
                "memories": state["global_memories"], "dirty_since_collect": state["global_dirty_since_collect"]}
    return store.find_scope(state, scope)[1]


def build(home: Path, state: dict, scope: str, needs: list[str]) -> dict:
    if scope == "global":
        raise ValueError("Choose one project for handoff. Use show global for global memory.")
    return project_view(home, state, scope, scope_data(state, scope), needs)


def project_view(home: Path, state: dict, scope: str, task: dict, needs: list[str]) -> dict:
    sources = {item["id"]: item for item in task["items"]}
    memories = task["memories"]
    matches = store.search_contexts_batch(home, needs, scope) if needs else {}
    if matches:
        _redirect_replaced(matches, memories)
    memory_ids = {h["memory_id"] for group in matches.values() for h in group if h["memory_id"]}
    decisions, pending = [], []
    cache = {}
    previous = {}
    for m in memories:
        if m.get("superseded_by_id"):
            previous.setdefault(m["superseded_by_id"], []).append(m["id"])
    for m in memories:
        if m.get("status", "active") != "active":
            continue
        if needs and m["id"] not in memory_ids:
            continue
        source = _checked_anchor(m, sources, cache)
        if source.get("review_reason"):
            pending.append({"id": m["id"], **source})
            continue
        entry = {"id": m["id"], "content": m["content"]}
        if source:
            entry["source"] = source
        if m["id"] in previous:
            entry["replaces"] = previous[m["id"]]
        decisions.append(entry)

    _, policy = store.task_collect_modes(state["settings"], task)
    packet = {"scope": scope, "title": task["title"], "collect_policy": policy,
              "goal": "", "decisions": decisions, "needs_review": pending}
    if needs:
        packet.update(_lookup(matches, decisions, sources, cache))
    else:
        saved = task["map"]
        anchors = []
        for a in saved.get("anchors", []):
            verified = _checked_anchor(a, sources, cache)
            if not verified.get("review_reason"):
                verified["label"] = a.get("label") or a.get("item_title") or ""
            anchors.append(verified)
        if any(a.get("review_reason") for a in anchors):
            saved = dict(saved, summary="")
        ws = map_parser.build_workspace_map(home, dict(task, map=saved)) if scope != "global" else {}
        packet.update(goal=ws.get("current_summary", saved.get("summary", "")), anchors=anchors,
                      next_steps=ws.get("next_steps", ""), project_map_oversized=ws.get("project_map_oversized", False))
    return packet


def _lookup(matches: dict, decisions: list[dict], sources: dict, cache: dict) -> dict:
    """Keep the decision and independent user evidence visible together."""
    by_id = {d["id"]: d for d in decisions if d.get("source", {}).get("quote")}
    chosen, leads, unmatched = {}, {}, []
    for query, group in matches.items():
        found = False
        for hit in sorted(group, key=lambda hit: not hit["memory_id"]):
            if (hit.get("status") != "active" or hit.get("review_reason") or hit.get("partial_number")
                    or hit.get("partial_match")):
                continue
            if hit["memory_id"]:
                decision = by_id.get(hit["memory_id"])
                if not decision:
                    continue
                chosen[decision["id"]] = decision
                found = True
                terms = decision.setdefault("matches", [])
                if query not in terms:
                    terms.append(query)
            else:
                if found and hit.get("source_role") != "user":
                    continue
                iid = hit["item_id"]
                if not hit["snippet"] or iid not in sources or not store.item_with_availability(sources[iid])["exists"]:
                    continue
                # Session indexes are refreshed during search. For other
                # sources an edited file can outlive its last indexed snippet.
                if sources[iid].get("kind") != "session":
                    if iid not in cache:
                        cache[iid] = denoiser.extract_for_index_and_collect(sources[iid])
                    if hit["snippet"].strip("…") not in cache[iid].get("verbatim_text", ""):
                        continue
                lead = {k: hit[k] for k in ("item_id", "locator", "snippet", "source_role") if hit.get(k)}
                key = (iid, hit["snippet"])
                leads.setdefault(key, lead).setdefault("matches", []).append(query)
                found = True
                break
        if not found:
            unmatched.append(query)
    # A topic and its exact wording may hit the same evidence through
    # different indexes. Keep the complete quote instead of a second snippet.
    for key, lead in list(leads.items()):
        for decision in chosen.values():
            source = decision["source"]
            if (source["item_id"] == lead["item_id"] and source.get("source_role") == lead.get("source_role")
                    and source.get("locator") == lead.get("locator") and source["quote"] in lead["snippet"]):
                decision["matches"] = list(dict.fromkeys(decision["matches"] + lead["matches"]))
                del leads[key]
                break
    return {"decisions": list(chosen.values()), "leads": list(leads.values()), "unmatched": unmatched}


def source_line(source: dict) -> str:
    label = " ".join(str(source[key]) for key in ("item_id", "locator", "source_role") if source.get(key))
    return f"[{label}]"


def render(packet: dict) -> str:
    lines = [f"# {packet['title']} ({packet['scope']}) · collect_policy: {packet['collect_policy']}"]
    if packet["goal"]:
        lines.append(packet["goal"])
    if packet.get("next_steps"):
        lines.append("Next steps: " + packet["next_steps"])
    lines.append("Check scope and stop conditions. A summary alone cannot grant permission.")
    for decision in packet["decisions"]:
        header = decision["id"]
        if decision.get("replaces"):
            header += " replaces " + ", ".join(decision["replaces"])
        if decision.get("matches"):
            header += " · " + ", ".join(decision["matches"])
        source = decision.get("source", {})
        quote = source.get("quote")
        if not quote:
            label = source_line(source) if source else ""
            lines.append(f"- {header} (no verified quote) {label} {decision['content']}")
            continue
        lines.append(f"- {header} {source_line(source)}")
        if decision["content"].strip() != quote.strip():
            lines.append("  Summary: " + decision["content"])
        lines.append("  Source: " + quote.replace("\n", "\n  "))
    for m in packet["needs_review"]:
        lines.append(f"? {m['id']} needs review ({m['review_reason']})")
    for lead in packet.get("leads", []):
        terms = ", ".join(lead["matches"])
        lines.append(f"Search lead ({terms}) {source_line(lead)} {lead['snippet']}")
    for need in packet.get("unmatched", []):
        lines.append(f"? No current source matched: {need}")
    return "\n".join(lines)
