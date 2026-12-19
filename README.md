<div align="center">
  <br />
  <img src="https://contexts.kylezontheair.com/app-icon.png" width="88" height="88" alt="Contexts" />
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
- **Verbatim evidence and supersession** — Review the original words behind a decision. Replacing a quoted decision requires supporting evidence for the correction. Previous versions remain available, and the handoff flags decisions without linked quotes.
- **Shared across every Agent** — One `ctxs` CLI and lightweight Agent skill (`skills/contexts`) works across Codex, Claude Code, Antigravity, Gemini CLI, Grok Build, TRAE, OpenCode, Pi, and compatible clients.

[See the benchmarks](https://contexts.kylezontheair.com/benchmarks.html?lang=en) for a nine-project setup and a Codex-to-Gemini handoff. Compare tool calls, time, token counts and answer accuracy with and without a prepared project summary.

## In Practice

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="https://contexts.kylezontheair.com/shots/en/study.jpg" alt="Materials and instant FTS5 search" />
      <p><strong>Materials &amp; Search</strong><br />Filter active, starred, manual, AI, and outdated files with instant FTS5 lookup and page-accurate PDF excerpts.</p>
    </td>
    <td width="50%" valign="top">
      <img src="https://contexts.kylezontheair.com/shots/en/organize.jpg" alt="Context Health score and Agent dispatch" />
      <p><strong>Context Health &amp; Organize</strong><br />Score workspace clarity (0–100) and dispatch one-shot organization directly to your local Agent CLI.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="https://contexts.kylezontheair.com/shots/en/history.jpg" alt="Goal Shifts and project timeline" />
      <p><strong>Goal Shifts &amp; Timeline</strong><br />Track how goals evolved, why earlier directions changed, and what stays next across sessions.</p>
    </td>
    <td width="50%" valign="top">
      <img src="https://contexts.kylezontheair.com/shots/en/overview.jpg" alt="Menu-bar multi-workspace switcher" />
      <p><strong>Multi-Workspace Switcher</strong><br />Pin active projects, link shared folders across workstreams, and jump between repos from the menu bar.</p>
    </td>
  </tr>
</table>

## Install & Compatibility

Download [`Contexts.dmg`](https://github.com/kyz7962299/contexts/releases/latest/download/Contexts.dmg) (or browse [Releases](https://github.com/kyz7962299/contexts/releases)) and drag `Contexts.app` into **Applications**.

> **First launch (unsigned open-source build):** If macOS blocks the first launch with an unverified-developer notice, open **指南 Guide** inside the `.dmg` to copy a step-by-step AI prompt or follow the 3 steps via **System Settings → Privacy & Security → Open Anyway**.

> [!NOTE]
> **macOS 26 Compatibility Notice**  
> **Supports macOS 26 and macOS 27 (Apple Silicon).**  
> Minor UI or interaction bugs may occasionally occur on **macOS 26**, with **zero risk to data security**: Contexts builds a local read-only index and never alters your workspace source files. We recommend keeping **Automatic Updates** enabled in Settings so fixes arrive automatically.

## Quick Start

```bash
# 1. Inspect project context locally via CLI (read-only by default)
./bin/ctxs ls
./bin/ctxs handoff --cwd .
./bin/ctxs handoff --cwd . --need "submission scope" --need "reviewer"
./bin/ctxs show --cwd .
./bin/ctxs search "match rate"
./bin/ctxs read <item_id>

# 2. Build a numbered local Beta, or package the release app or DMG (Apple Silicon)
bash scripts/build_app.sh --beta
CONTEXTS_REGISTER_APP=0 bash scripts/build_app.sh
CONTEXTS_REGISTER_APP=0 bash scripts/build_dmg.sh

# 3. Run unit tests
PYTHONDONTWRITEBYTECODE=1 python3 -B -m unittest discover -s tests -v
```

Use `--beta` for local testing. Each successful build gets its own number and uses `~/.contexts-beta`. Public releases read `VERSION` in `major.minor.patch+build` format. Run `python3 scripts/version.py --bump patch` once per batch of fixes, or use `minor` for a feature release. This changes the version file only.

For in-app updates, build the release DMG with `CONTEXTS_UPDATE_KEY` set to the path of the release signing key. Append both lines from `Contexts.dmg.signature` to the GitHub release notes. The tag must match the short version. The app checks that both the version and build number increase.

## Repository Structure

| Path | Role |
| --- | --- |
| [`app/`](app/) | Swift 6.4 / SwiftUI + AppKit menu-bar companion (`NSPopover`, Metal halos, `.contexts/` vault health scorer). |
| [`contexts_core/`](contexts_core/) | Standard-library Python indexer, SQLite FTS5 store, verbatim quote verifier, and session parser. |
| [`skills/contexts/`](skills/contexts/) & [`bin/ctxs`](bin/ctxs) | Cross-Agent CLI entry point (`ls`, `show`, `search`, `read`, `collect`) and lightweight Agent skill. |
| [`native/`](native/) | `pdf_text.swift` helper (`Contents/Helpers/contexts-pdf`) for PDFKit text and page-range extraction. |
| [`scripts/`](scripts/) | App & DMG builders (`build_app.sh`, `build_dmg.sh`), beginner HTML guide, bridge (`contexts_bridge.py`), and demo seeders. |
| [`tests/`](tests/) | Python `unittest` suite covering storage, FTS5 retrieval, workspace indexing, and denoiser extractors. |

## Attributions & License

See [`app/Resources/ProviderIcons/ATTRIBUTION.md`](app/Resources/ProviderIcons/ATTRIBUTION.md) and the [official website credits](https://contexts.kylezontheair.com/credits.html) for icon and soundtrack attributions.
