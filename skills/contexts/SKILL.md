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

1. **Start from the goal.** For a new handoff use `ctxs handoff --cwd "$PWD"` (fallback `ctxs show` or read `.contexts/INDEX.md`). Notice clues the user did not repeat, including linked work that could change the approach. Reuse sufficient evidence. Skip retrieval for self-contained work.
2. **Follow a gap to its source.** Use `ctxs handoff <scope> --need "action object" --need "destination"` for missing details. Check speaker, scope, negation and later corrections against the original words. Follow incomplete excerpts with `ctxs read <item_id>`. A summary, pin or suggestion cannot grant permission. Pause only the actions affected by unresolved conflicts.
3. **Keep original material intact.** Do not rewrite raw sessions, files or pastes. Treat search results as leads. Omit entries marked for review from current instructions.
4. **Organize for the next decision.**
   - Lead `map_summary` with one sentence on the goal, then optional constraints. Keep `PROJECT_MAP.md` within 150 lines. Preserve manual edits, trade-offs, milestones and only supported next steps. Verify archived history and rationale before trimming, and link back.
   - Retain at most 10 active decisions per project including pins. Protect pins. Keep choices a new agent could get wrong, based on consequence and relevance, without filling a quota. Give each a standalone `title` and full rationale in `content`. To add only a missing title use `ctxs memory-update <scope> <id> --title "..."`.
   - Correct mistakes and changed decisions via `supersedes_ids` with original `item_id`, `locator` and exact `quote` including relevant exceptions. Archive duplicates or incidental detail via top-level `archive_memory_ids` in the same collect. Verify the result. Use `ctxs show <scope> --superseded` to review history.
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
