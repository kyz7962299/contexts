<div align="center">
  <br />
  <img src="docs/assets/app-icon.png" width="88" height="88" alt="Contexts" />
  <h1>Contexts</h1>
  <p><strong>You shouldn’t have to learn prompt engineering. You just need Contexts.</strong></p>
  <p>
    A local-first, read-only macOS menu-bar companion and CLI (<code>ctxs</code>) that carries real project decisions, source materials, and history across AI coding agents.
  </p>
  <p>
    <strong>English</strong> ·
    <a href="README.zh-CN.md">简体中文</a> ·
    <a href="https://github.com/kyz7962299/contexts/releases">Releases</a> ·
    <a href="https://github.com/kyz7962299/contexts/issues">Issues</a> ·
    macOS 26+ · Apple Silicon
  </p>
</div>

<br />

## Why Contexts

- **Local read-only index** — Builds a deterministic `.contexts/` symlink vault and SQLite FTS5 store on your Mac; never alters, uploads, or locks your original workspace files.
- **Verbatim evidence and supersession** — Every recorded decision ties back to a verbatim source quote; superseded approaches stay archived instead of contradicting the active plan.
- **Shared across every Agent** — One `ctxs` CLI and lightweight Agent skill (`skills/contexts`) works across Codex, Claude Code, Antigravity, Gemini CLI, Grok Build, TRAE, OpenCode, Pi, and compatible clients.

## In Practice

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="website/shots/en/study.jpg" alt="Materials and instant FTS5 search" />
      <p><strong>Materials &amp; Search</strong><br />Filter active, starred, manual, AI, and outdated files with instant FTS5 lookup and page-accurate PDF excerpts.</p>
    </td>
    <td width="50%" valign="top">
      <img src="website/shots/en/organize.jpg" alt="Context Health score and Agent dispatch" />
      <p><strong>Context Health &amp; Organize</strong><br />Score workspace clarity (0–100) and dispatch one-shot organization directly to your local Agent CLI.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="website/shots/en/history.jpg" alt="Goal Shifts and project timeline" />
      <p><strong>Goal Shifts &amp; Timeline</strong><br />Track how goals evolved, why earlier directions changed, and what stays next across sessions.</p>
    </td>
    <td width="50%" valign="top">
      <img src="website/shots/en/overview.jpg" alt="Menu-bar multi-workspace switcher" />
      <p><strong>Multi-Workspace Switcher</strong><br />Pin active projects, link shared folders across workstreams, and jump between repos from the menu bar.</p>
    </td>
  </tr>
</table>

## Install & Compatibility

Download [`Contexts.dmg`](https://github.com/kyz7962299/contexts/releases/latest/download/Contexts.dmg) (or browse [Releases](https://github.com/kyz7962299/contexts/releases)) and drag `Contexts.app` into **Applications**.

> **First launch (unsigned open-source build):** If macOS blocks the first launch with an unverified-developer notice, open **macOS 新手指南** inside the `.dmg` to copy a step-by-step AI prompt or follow the 3 steps via **System Settings → Privacy & Security → Open Anyway**.

> [!NOTE]
> **macOS 26 Compatibility Notice**  
> **Supports macOS 26 and macOS 27 (Apple Silicon).**  
> Minor UI or interaction bugs may occasionally occur on **macOS 26**, with **zero risk to data security**: Contexts builds a local read-only index and never alters your workspace source files. We recommend keeping **Automatic Updates** enabled in Settings so fixes arrive automatically.

## Quick Start

```bash
# 1. Inspect project context locally via CLI (read-only by default)
./bin/ctxs ls
./bin/ctxs show --cwd .
./bin/ctxs search "match rate"
./bin/ctxs read <item_id>

# 2. Build the signed macOS app bundle or distributable DMG (Apple Silicon)
CONTEXTS_REGISTER_APP=0 bash scripts/build_app.sh
CONTEXTS_REGISTER_APP=0 bash scripts/build_dmg.sh

# 3. Run unit tests & preview the bilingual product website locally
PYTHONDONTWRITEBYTECODE=1 python3 -B -m unittest discover -s tests -v
python3 website/preview.py
```

## Repository Structure

| Path | Role |
| --- | --- |
| [`app/`](app/) | Swift 6.4 / SwiftUI + AppKit menu-bar companion (`NSPopover`, Metal halos, `.contexts/` vault health scorer). |
| [`contexts_core/`](contexts_core/) | Standard-library Python indexer, SQLite FTS5 store, verbatim quote verifier, and session parser. |
| [`skills/contexts/`](skills/contexts/) & [`bin/ctxs`](bin/ctxs) | Cross-Agent CLI entry point (`ls`, `show`, `search`, `read`, `collect`) and lightweight Agent skill. |
| [`native/`](native/) | `pdf_text.swift` helper (`Contents/Helpers/contexts-pdf`) for PDFKit text and page-range extraction. |
| [`scripts/`](scripts/) | App & DMG builders (`build_app.sh`, `build_dmg.sh`), beginner HTML guide, bridge (`contexts_bridge.py`), and demo seeders. |
| [`website/`](website/) | Bilingual (`ZH` / `EN`) showcase site with Apple continuous squircles, [Liquid Glass UI](https://liquidglass.onemorethink.dev/docs), and local preview server. |
| [`tests/`](tests/) | Python `unittest` suite covering storage, FTS5 retrieval, workspace indexing, and denoiser extractors. |

## Attributions & License

See [`website/credits.html`](website/credits.html), [`website/glass/LICENSE.txt`](website/glass/LICENSE.txt), and [`website/providers/ATTRIBUTION.md`](website/providers/ATTRIBUTION.md) for UI kit, icon, and soundtrack credits.
