"""Read-only project handoff. Keep current decisions separate from search leads."""
from __future__ import annotations

from pathlib import Path
import re

from contexts_core import collector, denoiser, evidence, map_parser, store


def _current_source(anchor: dict, item: dict, cache: dict) -> dict | None:
    """Check just the linked evidence, never replay an excerpt withdrawn on disk."""
    result = {k: anchor.get(k, "") for k in ("item_id", "locator", "quote")}
    if not result["quote"]:
        return result
    iid = item["id"]
    if iid not in cache:
        cache[iid] = denoiser.extract_for_index_and_collect(item)
    text = cache[iid].get("collect_text") or ""
    loc, quote = collector.verify_quote_and_locator(result["quote"], result["locator"], text, strict=False)
    if not quote:
        return None
    result.update(locator=loc, quote=quote)
    # Preserve a short surrounding utterance, including negation or scope
    # just outside a selected fragment. Never truncate an approval or denial.
    if loc and item.get("kind") == "session":
        match = re.search(r"^\[" + re.escape(loc) + r"\] \((user|assistant)\): (.*?)(?=^\[Turn \d+\] |\Z)", text, re.M | re.S)
        if match and quote in match[2]:
            result["source_role"] = match[1]
            if len(match[2].strip()) <= 320:
                result["quote"] = match[2].strip()
    elif loc.startswith("L"):
        line = re.search(r"^\[" + re.escape(loc) + r"\] (.*)$", text, re.M)
        if line and quote in line[1] and len(line[1]) <= 320:
            result["quote"] = line[1]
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
                               if quote in hit["snippet"]), None)
            if not record or record.get("status") != "superseded":
                continue
            seen = set()
            while record and record.get("status") == "superseded" and record["id"] not in seen:
                seen.add(record["id"])
                record = records.get(record.get("superseded_by_id"))
            if record and record.get("status") == "active":
                hit.update(memory_id=record["id"], status="active", review_reason="")
            else:
                hit["status"] = "superseded"


def build(home: Path, state: dict, scope: str, needs: list[str]) -> dict:
    kind, task = store.find_scope(state, scope)
    if kind == "global":
        raise ValueError("Choose one project for handoff. Use show global for global memory.")
    sources = {item["id"]: item for item in task["items"]}
    memories = task["memories"]
    if len(needs) > 4:
        raise ValueError("Use up to four missing facts per handoff.")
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
        reason = evidence.review_reason(m, sources)
        anchor = m.get("source_anchor")
        entry = {"id": m["id"], "content": m["content"]}
        if not reason and anchor and anchor.get("item_id"):
            citation = _current_source(anchor, sources[anchor["item_id"]], cache)
            if citation is None:
                reason = "quote_missing"
            else:
                entry["source"] = citation
        if reason:
            pending.append({"id": m["id"], "review_reason": reason})
            continue
        if m["id"] in previous:
            entry["replaces"] = previous[m["id"]]
        decisions.append(entry)

    _, policy = store.task_collect_modes(state["settings"], task)
    summary = ""
    if not needs:
        for anchor in task["map"].get("anchors", []):
            if evidence.review_reason(anchor, sources):
                break
            if anchor.get("item_id") and not _current_source(anchor, sources[anchor["item_id"]], cache):
                break
        else:
            summary = map_parser.build_workspace_map(home, task).get("current_summary") or ""
    packet = {"scope": scope, "title": task["title"], "collect_policy": policy,
              "goal": summary, "decisions": decisions, "needs_review": pending}
    if needs:
        packet.update(_lookup(matches, decisions, sources, cache))
    return packet


def _lookup(matches: dict, decisions: list[dict], sources: dict, cache: dict) -> dict:
    """At most one distinct piece of evidence per requested fact, never a guessed answer."""
    by_id = {d["id"]: d for d in decisions if d.get("source", {}).get("quote")}
    chosen, leads, unmatched = {}, {}, []
    for query, group in matches.items():
        for hit in group:
            if (hit.get("status") != "active" or hit.get("review_reason") or hit.get("partial_number")
                    or hit.get("partial_match")):
                continue
            if hit["memory_id"]:
                decision = by_id.get(hit["memory_id"])
                if not decision:
                    continue
                chosen[decision["id"]] = decision
                decision.setdefault("matches", []).append(query)
            else:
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
            break
        else:
            unmatched.append(query)
    # A topic and its exact wording may hit the same evidence through
    # different indexes. Keep the complete quote instead of a second snippet.
    for key, lead in list(leads.items()):
        for decision in chosen.values():
            source = decision["source"]
            if source["item_id"] == lead["item_id"] and source["quote"] in lead["snippet"]:
                decision["matches"].extend(lead["matches"])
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
