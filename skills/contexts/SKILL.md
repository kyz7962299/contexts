---
name: contexts
description: >-
  Read, search, feed, and collect personal cross-session context via the `ctxs` CLI. Use
  proactively whenever the user works on a real project, ongoing task, review/OKR/PRD/paper/diagnosis,
  or asks for advice or decisions where prior project history, local materials, constraints, or
  cross-project facts could change the answer — even if the user never says "context", "上下文",
  "以前", or "记忆" (and also on explicit cues: 全局记忆, 项目记忆, 事项记忆, 跨 session, 之前的原话,
  电波对齐, 归集, 整合, collect, 路标, MAP, MEMORY, superseded, 往事项里加, 记进全局记忆, 看看这个项目背景).
  If the request is self-contained and prior personal/project information cannot change the answer
  (e.g., standalone calculation, generic syntax, small talk), skip retrieval.
---

# Contexts (`ctxs` CLI)

You (the current Agent) own all reasoning and `Collect` decisions; **Contexts.app never calls an LLM on its own**. Use the `ctxs` CLI to read verbatim user context and write back verified `MAP` / `MEMORY` / `superseded` updates.

Both `ctxs` (preferred, e.g. `~/.local/bin/ctxs` or `bin/ctxs`) and `bin/contexts` wrap `skills/contexts/scripts/contexts` and share the same JSON/text protocol. `ctxs search` defaults to compact 5-hit text output with follow-up commands. The installed CLI defaults to the app’s data directory (`~/.contexts-beta` for Beta). The source checkout defaults to `~/.contexts`.

## 1. Core Laws (Respect Every Context)

1. **Skip when truly self-contained**: If the request can be answered completely from the current input and prior history or project constraints cannot change the answer (e.g., standalone math, generic language syntax, small talk), skip `ctxs`. When an existing handoff already supplies the needed original evidence, reuse it without fetching the same context again.
2. **Check what changes the action.** For a fresh project handoff start with `ctxs handoff --cwd "$PWD"` (older CLI versions support `ctxs show`). This reads the goal and current decisions with their supporting excerpts. If you already have the handoff, fetch only unresolved facts with a single `ctxs handoff <scope> --need "action object" --need "owner"` call. Use up to four specific phrases from the project, including the action or destination rather than a bare number. This returns only matching evidence. Search leads are candidates. If the excerpt omits a needed qualifier, conflicts or lacks the right speaker, follow its locator or refine the action once. Never count a partial numeric match as evidence. If the shell is unavailable, use native file reads on the workspace’s `.contexts/INDEX.md` and its relevant links. Only retrieve missing details that change the next step, owner, scope or stopping point. Use a complete, applicable source excerpt directly. Always verify permissions and stop conditions against the applicable original words (`ctxs read <item_id>` or the linked source). Leave unresolved parts pending and proceed with independent work. Do not infer consent from a summary, pin, timestamp, silence or another agent’s prior answer.
3. **Never rewrite raw human text**: Raw files, sessions, and pastes are immutable. Structure lives strictly in `MAP`, `MEMORY`, and `superseded` flags.
4. **Enforce crisp, non-overlapping layers in `collect` & `PROJECT_MAP.md`**:
   - **`map_summary` Line 1**: Write **one crisp sentence** stating the active deliverable or core goal (what is being built/resolved now). Never cram file counts, decision lists, or next steps into Line 1.
   - **`map_summary` Lines 2–3 (optional, `\n`-separated)**: Only if needed, add 1–2 short lines for hard constraints or the current blocker.
   - **Key decisions**: Each project may have **at most 10 active decisions total**, including pins. Global memory has no limit. Before organizing, review `ctxs show <SCOPE>` for existing decisions. Keep only current constraints, trade-offs or choices that a new Agent could get wrong. Omit routine progress, duplicates and details already covered by the map. Leave unused slots empty.
   - **`add_memories` / `ctxs memory-add`**: Give each decision a standalone `title` (`--title` on the CLI) of about 4–10 words or 8–20 Chinese characters. Preserve negation and important limits. Use `content` for the full decision and its rationale. Avoid filler prefixes and do not paraphrase `map_summary`.
   - **Consolidate in one collect**: Put redundant or no longer essential decisions in top-level `archive_memory_ids`. When combining equivalent decisions, archive their IDs and add a concise combined decision in the same batch if needed. Only use `supersedes_ids` on a new decision when correcting an error or when the user's choice or its governing conditions actually changed. A replacement of a quoted decision must supply the supporting item and exact quote. Preserve the action, destination, scope, exception and expiry when relevant. A restatement alone needs no new entry.
   - **Respect constraints**: Keep pinned decisions intact. Never retire decisions based on age alone. If a legacy project exceeds 10, reduce its active count until it fits. If the limit rejects a batch, review the decisions before retrying. The rejected batch leaves the project intact.
   - **Review history**: `ctxs show <SCOPE> --superseded` separates superseded decisions from archived ones. Search reports each decision’s status. Both retain their original text and sources. Restore an archived decision with `ctxs memory-update <SCOPE> <MEM_ID> --status active` when space permits.
   - To add a missing title to an existing decision, use `ctxs memory-update <SCOPE> <MEM_ID> --title "..."`. This keeps the original body, source and history intact. Changing the body clears the previous title unless you supply a new one.
   - **`PROJECT_MAP.md` layout**: Keep at most 150 lines with `## 项目目标` (1-sentence lead + constraints), `## 关键判断与取舍`, `## 项目历程` (3–5 short dated milestones), and `## 下一步` (1–3 concrete actions using `- ` bullets, never `1.` numbering).
   - During an authorized map organization, move excess history and rationale into the existing archives or `product/HISTORY.md` and `product/PHILOSOPHY.md`. Preserve hand edits, append missing content only, verify the archive before trimming and link to it from the map. Keep the goal aligned with `map_summary`.
   - **Correct the record.** Exclude entries with `review_reason` or marked for review from current instructions. A verbatim excerpt can still be interpreted backwards. Check speaker, scope, negation, duration and applicable corrections before carrying a decision forward. Never treat a repeated summary as independent evidence. When authorized, replace an incorrect decision via `supersedes_ids` with its original `item_id`, `locator` and `quote` supporting the correction. Keep pinned conflicts visible for user review. Never mark a correct source as wrong to fix a bad summary.
5. **Every `quote` must be verbatim**: Both `map_anchors` and memory `source_anchor` quotes are strictly verified against the item's denoised text; fabricated quotes are rejected.
6. **Respect `collect_policy` (`auto` vs `manual`)**:
   - `auto`: When you notice `dirty_since_collect: true`, new decisions superseding old ones, or newly produced context worth preserving, proactively run `ctxs collect` / `ctxs memory-add` / `ctxs paste` without asking.
   - `manual`: Read freely anytime, **do not mutate `MAP` or `MEMORY` unprompted** unless the user explicitly asks to collect/record/update context.

## 2. Pre-Released CLI Usage (`--help`)

Add `--json` for machine JSON output. The data directory is selected in this order

1. `--home DIR`
2. `CONTEXTS_HOME`
3. The installed app or source checkout default

```text
READ & PROGRESSIVE DISCLOSURE
  ctxs ls [--all] [--cwd DIR]
  ctxs handoff [PROJECT] [--cwd DIR] [--need TERM]...
  ctxs show [SCOPE] [--cwd DIR] [--superseded]
  ctxs read <ITEM_ID> [--scope S] [--locator L] [--lines A:B] [--subpath P] [--raw]
  ctxs search <QUERY> [--scope S] [--limit N]
  ctxs sessions [--cwd DIR] [--provider P] [--query Q] [--limit N]

FEED & MANAGE REFERENCES (READ-ONLY)
  ctxs task-create <TITLE> [--workspace DIR] [--policy inherit|auto|manual]
  ctxs task-update <SCOPE> [--title T] [--workspace DIR] [--policy inherit|auto|manual] [--archive|--unarchive]
  ctxs add <SCOPE> <PATH...>
  ctxs link-session <SCOPE> <ID_OR_PATH...>
  ctxs paste <SCOPE> [--title T] [--text STR]          # reads stdin when --text omitted
  ctxs transcribe <SCOPE> <ITEM_ID>
  ctxs prune-missing <SCOPE>

COLLECT & MEMORY MUTATIONS (VERBATIM QUOTES VERIFIED)
  ctxs collect <SCOPE> [--payload JSON]               # reads JSON from stdin
  ctxs map-set <SCOPE> --summary STR [--anchor JSON ...]
  ctxs memory-add <SCOPE> <CONTENT> [--title T] [--supersedes ID,...] [--item ID] [--locator L] [--quote Q] [--pin]
  ctxs memory-update <SCOPE> <MEM_ID> [--title T] [--content STR] [--status active|superseded] [--pin|--unpin]
  ctxs item-tag <SCOPE> <ITEM_ID> [--tag STR] [--status active|superseded]
```

`SCOPE` accepts `'global'`, `task_id` (`task_...`), task title, or is auto-resolved from `--cwd "$PWD"`.

### `collect` Payload Example

```bash
ctxs collect <SCOPE> <<'JSON'
{
  "map_summary": "One crisp sentence describing the active goal or deliverable.\nOptional short constraint or current blocker.",
  "map_anchors": [
    {"label": "Final storage choice", "item_id": "item_abc123", "locator": "Turn 4", "quote": "exact substring copied from ctxs read"}
  ],
  "archive_memory_ids": ["mem_completed_pilot"],
  "add_memories": [
    {"title": "Keep documents in their original folders", "content": "The user switched from importing copies to storing references so edits in the original workspace remain visible.", "supersedes_ids": ["mem_import_copies"], "item_id": "item_abc123", "locator": "Turn 4", "quote": "exact substring"}
  ],
  "item_annotations": [
    {"item_id": "item_old456", "locator_tag": "Superseded week-1 draft", "superseded": true}
  ]
}
JSON
```
