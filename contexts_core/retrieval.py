"""Rank indexed evidence, keeping source identity distinct from an agent's summary."""
from __future__ import annotations

from collections import defaultdict
import re
import sqlite3


_MARKERS = {
    "session": re.compile(r"^\[(Turn \d+)\] \((user|assistant)\): ", re.M),
    "pdf": re.compile(r"^\[(p\.\d+)\]", re.M),
    "docx": re.compile(r"^\[(§\d+)\]", re.M),
}


def _term_pattern(term: str) -> re.Pattern:
    # A substring of a different quantity remains searchable, but isn't evidence
    # for the requested number. Chinese often attaches numbers directly to units.
    left = r"(?<!\d)(?<!\d[.,])" if term[0].isdigit() else ""
    right = r"(?!\d)(?![.,]\d)" if term[-1].isdigit() else ""
    return re.compile(left + re.escape(term) + right, re.I)


def partial_number(query: str, text: str) -> bool:
    return any(any(c.isdigit() for c in term) and not _term_pattern(term).search(text)
               for term in query.split())


def _matching_rows(conn: sqlite3.Connection, queries: list[str], scope: str):
    """Gather candidate row IDs before applying any per-query output cap."""
    condition = " AND scope_id = ?" if scope else ""
    args = [scope] if scope else []
    matches = defaultdict(dict)
    fallbacks = {}
    for q in queries:
        terms = q.replace('"', '').split()
        if not terms or "\0" in q:
            continue
        expression = " ".join(f'"{term}"' for term in terms)
        rows = conn.execute("SELECT rowid, rank FROM fts_docs WHERE fts_docs MATCH ?" + condition,
                            [expression, *args])
        found = False
        for rowid, rank in rows:
            matches[rowid][q] = rank
            found = True
        # unicode61 merges adjacent CJK and digits into a single token. Look up
        # substrings even if another file happened to have a standalone token.
        if not found or not q.isascii() or any(c.isdigit() for c in q):
            fallbacks[q] = terms

    # Share a single scope scan across all fallback terms. Only return matching
    # row IDs to Python here, then stream each matching body once below.
    if fallbacks:
        clauses, params = [], []
        contains = "(title LIKE ? ESCAPE '\\' OR body LIKE ? ESCAPE '\\')"
        for terms in fallbacks.values():
            clauses.append(" AND ".join([contains] * len(terms)))
            for term in terms:
                pat = "%" + re.sub(r"([\\%_])", r"\\\1", term) + "%"
                params.extend([pat, pat])
        sql = "SELECT rowid, " + ", ".join(clauses) + " FROM fts_docs WHERE 1" + condition
        for rowid, *flags in conn.execute(sql, [*params, *args]):
            for q, matched in zip(fallbacks, flags):
                if matched:
                    matches[rowid].setdefault(q, 0)
    ids = list(matches)
    for offset in range(0, len(ids), 500):
        batch = ids[offset:offset + 500]
        placeholders = ",".join("?" * len(batch))
        sql = f"SELECT rowid, scope_id, item_id, body FROM fts_docs WHERE rowid IN ({placeholders})"
        for rowid, sid, iid, body in conn.execute(sql, batch):
            yield sid, iid, body, matches[rowid]


def _window(body, terms, start, end, width):
    """Return the start of the first compact passage covering every term."""
    positions = [m.start() for term in terms if (m := term.search(body, start, end))]
    if not positions:
        return None, 0, False
    pos = min(positions)
    if len(positions) == len(terms):
        if max(positions) - pos < width:
            return pos, len(positions), True
        # A term might occur early in an unrelated passage and again near
        # the other terms. Probe around the last term we first encountered.
        pivot = terms[positions.index(max(positions))]
        for match in pivot.finditer(body, start, end):
            left = max(start, match.start() - width)
            right = min(end, match.end() + width)
            nearby = [m.start() for term in terms if (m := term.search(body, left, right))]
            if len(nearby) == len(terms) and max(nearby) - min(nearby) < width:
                return min(nearby), len(nearby), True
    return pos, len(positions), False


def _best_excerpt(item, body, q, quotes, blocks):
    """Prefer a matching cited excerpt or user turn over unrelated recaps."""
    terms = [_term_pattern(t) for t in q.split()]
    width = max(120, len(q))
    best = None
    for i, block in enumerate(blocks or [None]):
        start = block.end() if block else 0
        end = blocks[i + 1].start() if i + 1 < len(blocks) else len(body)
        pos, count, together = _window(body, terms, start, end, width)
        if pos is None:
            continue
        locator = block[1] if block else ""
        role = block[2] if block and item["kind"] == "session" else ""
        # An agent quoting itself does not outweigh a user's correction.
        # For documents, a cited passage can disambiguate otherwise equal hits.
        cited = False
        for quote in (() if role else quotes):
            at = body.find(quote, start, end)
            if at < 0:
                continue
            anchor, _, near = _window(body, terms, at, at + len(quote), width)
            if near:
                pos, together, cited = anchor, True, True
                break
        complete = together and all(term.search(body, pos, min(end, pos + width)) for term in terms)
        key = (complete, count, role == "user", role != "assistant", cited)
        if best is None or key > best[0] or (role == "user" and key == best[0]):
            best = key, start, end, pos, locator, role
    if best is None:
        # Preserve substring matches in ordinary search without treating e.g.
        # “15” as evidence for a query about “5”. Do not substitute an
        # unrelated paragraph for title-only matches.
        raw = re.search(re.escape(q), body, re.I)
        excerpt = body[max(0, raw.start() - 44):raw.end() + 100] if raw else ""
        return (False, 0, False, False, False), excerpt, "", ""
    key, start, end, pos, locator, role = best
    if not blocks and item["kind"] not in ("audio", "folder", "session"):
        line = 1 + body.count("\n", 0, pos)
        locator = f"L{line}"
    lo, hi = max(start, pos - 44), min(end, pos + width)
    excerpt = ("…" if lo > start else "") + body[lo:hi].strip() + ("…" if hi < end else "")
    return key, excerpt, locator, role


def ranked_items(conn, queries, scope, sources, quotes):
    results = {q: [] for q in queries}
    for sid, iid, body, ranks in _matching_rows(conn, queries, scope):
        item = sources.get((sid, iid))
        if not item:
            continue
        title = item.get("title", "")
        marker = _MARKERS.get(item["kind"]) or _MARKERS.get(item.get("format"))
        blocks = list(marker.finditer(body)) if marker else []
        for q, rank in ranks.items():
            score, snippet, locator, role = _best_excerpt(item, body, q, quotes.get((sid, iid), []), blocks)
            hit = {"id": f"item:{sid}:{iid}", "kind": "item", "scope_id": sid,
                   "status": item.get("status", "active"), "item_id": iid, "memory_id": "",
                   "title": title, "snippet": snippet, "locator": locator}
            if role:
                hit["source_role"] = role
            if not score[0]:
                hit["partial_match"] = True
            if not score[0] and partial_number(q, title) and partial_number(q, body):
                hit["partial_number"] = True
            priority = (hit["status"] == "active", not hit.get("partial_number"), score,
                        q.casefold() in title.casefold(), -rank)
            results[q].append((priority, hit))
    for q, candidates in results.items():
        candidates.sort(key=lambda pair: pair[0], reverse=True)
        # Repeated exports of the same excerpt should not fill the first
        # page. Keep their distinct source IDs available after unique hits.
        seen, unique, repeats = set(), [], []
        for _, hit in candidates:
            key = hit["scope_id"], hit.get("source_role"), hit["snippet"]
            if hit["snippet"] and key in seen:
                repeats.append(hit)
            else:
                seen.add(key)
                unique.append(hit)
        ordered = unique + repeats
        ordered.sort(key=lambda hit: (hit["status"] != "active", bool(hit.get("partial_match"))))
        results[q] = ordered[:40]
    return results
