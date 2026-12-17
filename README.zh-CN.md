<div align="center">
  <br />
  <img src="docs/assets/app-icon.png" width="88" height="88" alt="Contexts" />
  <h1>Contexts</h1>
  <p><strong>你不需要学会怎么写好 Prompt，你只需要 Contexts。</strong></p>
  <p>
    本地优先的只读 macOS 菜单栏伴侣与 <code>ctxs</code> CLI，跨编码 Agent 持续带走项目的关键决策、原件依据与演进历程。
  </p>
  <p>
    <a href="README.md">English</a> ·
    <strong>简体中文</strong> ·
    <a href="https://github.com/kyz7962299/contexts/releases">发布版本</a> ·
    <a href="https://github.com/kyz7962299/contexts/issues">问题反馈</a> ·
    macOS 26+ · Apple Silicon
  </p>
</div>

<br />

## 为什么做 Contexts

- **本地只读索引** — 在本机维护确定的 `.contexts/` 软链索引库与 SQLite FTS5 检索库，不上传、不锁定、不改写你的工作区原件。
- **原话依据与结论更替** — 每条关键判断都保留原文出处；旧方案会自然降级或标记覆盖，新对话直接承接最新口径。
- **跨 Agent 通用共享** — 通过统一的 `ctxs` CLI 与轻量 Skill（`skills/contexts`），在 Codex、Claude Code、Antigravity、Gemini CLI、Grok Build、TRAE、OpenCode、Pi 等客户端间无缝接力。

## 真机界面

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="website/shots/study.jpg" alt="项目资料分类筛选与实时 FTS5 检索" />
      <p><strong>资料与检索</strong><br />按全部 / 收藏 / 人工维护 / AI / 已过时筛选项目资料，支持毫秒级 FTS5 全文检索与 PDF 逐页摘录。</p>
    </td>
    <td width="50%" valign="top">
      <img src="website/shots/organize.jpg" alt="上下文整洁度评分与本地 Agent 整理" />
      <p><strong>整洁度与唤醒整理</strong><br />0–100 分实时评估工作区上下文整洁度，一键无痕调度本机已安装的 Agent CLI 完成梳理。</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="website/shots/history.jpg" alt="项目目标变更与演进时间线" />
      <p><strong>目标变更与历程</strong><br />清晰记录目标曾如何调整、每一次取舍发生的时间节点以及紧接着的下一步。</p>
    </td>
    <td width="50%" valign="top">
      <img src="website/shots/overview.jpg" alt="菜单栏多工作区切换与关联" />
      <p><strong>多项目切换与关联</strong><br />置顶主力项目、关联跨目录参考资料，在菜单栏一键切换不同工作流。</p>
    </td>
  </tr>
</table>

## 安装与系统兼容

前往直接下载 [`Contexts.dmg`](https://github.com/kyz7962299/contexts/releases/latest/download/Contexts.dmg)（或查看 [Releases](https://github.com/kyz7962299/contexts/releases)），将 `Contexts.app` 拖入 **Applications（应用程序）** 即可。

> **首次打开说明（开源未付费公证）：** 若首次打开弹出「无法验证开发者」，直接双击镜像内的 **macOS 新手指南**，即可一键复制提示词问任意 AI 或按 3 步前往 **系统设置 → 隐私与安全性 → 仍要打开** 放行。

> [!NOTE]
> **macOS 26 兼容性说明**  
> **支持 macOS 26 与 macOS 27（Apple Silicon）。**  
> 在 **macOS 26** 上可能会偶发界面或交互上的轻微 bug，但**不会存在任何数据安全风险**——Contexts 仅在本地建立只读符号链接与状态索引，从不修改你的工作区原文件。建议在设置中打开 **「自动更新」**，以便及时获取兼容性修复版本。

## 快速上手

```bash
# 1. 在终端用 CLI 只读查看当前项目上下文
./bin/ctxs ls
./bin/ctxs show --cwd .
./bin/ctxs search "关键词"
./bin/ctxs read <item_id>

# 2. 本地打包正式版 .app 或 .dmg（Apple Silicon）
CONTEXTS_REGISTER_APP=0 bash scripts/build_app.sh
CONTEXTS_REGISTER_APP=0 bash scripts/build_dmg.sh

# 3. 运行单元测试与本地官网预览
PYTHONDONTWRITEBYTECODE=1 python3 -B -m unittest discover -s tests -v
python3 website/preview.py
```

## 仓库结构

| 目录 | 用途 |
| --- | --- |
| [`app/`](app/) | Swift 6.4 / SwiftUI + AppKit 原生菜单栏端（`NSPopover`、Metal 物理光波、`.contexts/` 健康评分）。 |
| [`contexts_core/`](contexts_core/) | Python 标准库索引核心、SQLite FTS5 存储、原话逐字核验与会话解析器。 |
| [`skills/contexts/`](skills/contexts/) 与 [`bin/ctxs`](bin/ctxs) | 跨 Agent CLI 唯一入口（`ls`、`show`、`search`、`read`、`collect`）与轻量 Skill。 |
| [`native/`](native/) | `pdf_text.swift`（打包为 `Contents/Helpers/contexts-pdf`），基于 PDFKit 提取逐页原文本。 |
| [`scripts/`](scripts/) | 应用与 DMG 构建脚本（`build_app.sh`、`build_dmg.sh`）、离线新手指南页、桌面桥接与演示注入脚本。 |
| [`website/`](website/) | 中英双语产品官网（Apple G² 超椭圆、[Liquid Glass UI](https://liquidglass.onemorethink.dev/docs) 与本地预览服务器）。 |
| [`tests/`](tests/) | Python `unittest` 测试集，覆盖存储隔离、FTS5 检索、工作区索引与多格式剥壳提取。 |

## 致谢与授权

UI 控件、品牌图标及音效署名请见 [`website/credits.html`](website/credits.html)、[`website/glass/LICENSE.txt`](website/glass/LICENSE.txt) 与 [`website/providers/ATTRIBUTION.md`](website/providers/ATTRIBUTION.md)。
