"""Seed Contexts Beta into an isolated 4-scenario bilingual Demo Mode (starting fresh from Onboarding).

Scenarios (per language: `zh` and `en`, 6 workspaces total):
1. Dev (1 workspace): highlights multi-agent handoff Codex -> Antigravity -> Gemini -> Antigravity.
   - zh: `Contexts · 桌面端迭代`; en: `Contexts · macOS Desktop`
   - Both run in an isolated sample workspace.
2. Office (3 linked workspaces under ONE unified Q4 Growth strategy sharing canonical CSV/MD files):
   - zh: `Q4 增长策略 · 预算与复盘`, `Q4 增长策略 · 拉美灰度实验`, `Q4 增长策略 · 创意与渠道归因`
   - en: `Q4 Growth · Budget & Review`, `Q4 Growth · LATAM 10% Pilot`, `Q4 Growth · Creative & Attribution`
3. Study (1 workspace): complex multi-format materials (5 multi-page PDFs, 6 Markdown notes, 2 DOCX drafts, 2 CSV datasets, 2 TXT transcripts):
   - zh: `研究生课程 · 因果推断与大模型评测`
   - en: `Grad Seminar · Causal ML & LLM Eval`
4. Life (1 workspace): personal travel planning & constraints (starred allergy/preference doc, dining shortlist, superseded packed v1 draft, 2-page PDF booking confirmation, CSV budget):
   - zh: `生活 · 东京京都七日行`
   - en: `Life · 7-Day Tokyo & Kyoto Trip`

Usage:
  python3 scripts/seed_beta_demo.py --mode start-fresh --lang zh
  python3 scripts/seed_beta_demo.py --mode hydrated --lang en --home /tmp/demo-check
  python3 scripts/seed_beta_demo.py --restore
"""
from __future__ import annotations

import argparse
from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import os
import shutil
import sys
from xml.sax.saxutils import escape as xml_escape
import zipfile

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from contexts_core import demo, store  # noqa: E402

DEFAULT_HOME = Path.home() / ".contexts-beta"
BACKUP_NAME = "state.json.pre-demo-mode.bak"


def _iso_ago(*, days: int = 0, hours: int = 0, minutes: int = 0) -> str:
    dt = datetime.now(tz=timezone.utc) - timedelta(days=days, hours=hours, minutes=minutes)
    return dt.isoformat()


def _write_text(path: Path, text: str) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text.lstrip("\n"), encoding="utf-8")
    return path


def _pdf_escape(text: str) -> str:
    ascii_safe = text.encode("latin-1", errors="replace").decode("latin-1")
    return ascii_safe.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")


def _write_pdf(path: Path, title: str, pages: list[list[str]]) -> Path:
    """Write a valid multi-page PDF 1.4 file with clean ASCII Helvetica text streams."""
    path.parent.mkdir(parents=True, exist_ok=True)
    if not pages:
        pages = [[title]]

    objects: dict[int, bytes] = {}
    objects[1] = b"<< /Type /Catalog /Pages 2 0 R >>"
    objects[3] = b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"

    page_ids: list[int] = []
    next_id = 4
    for page_lines in pages:
        page_id = next_id
        content_id = next_id + 1
        next_id += 2
        page_ids.append(page_id)

        stream_cmds = ["BT", "/F1 11 Tf", "54 748 Td", "15 TL"]
        for idx, line in enumerate(page_lines):
            escaped = _pdf_escape(line)
            if idx == 0:
                stream_cmds.append(f"({escaped}) Tj")
            else:
                stream_cmds.append(f"T* ({escaped}) Tj")
        stream_cmds.append("ET")
        stream_bytes = ("\n".join(stream_cmds) + "\n").encode("latin-1")

        objects[content_id] = (
            f"<< /Length {len(stream_bytes)} >>\nstream\n".encode("ascii")
            + stream_bytes
            + b"endstream"
        )
        objects[page_id] = (
            f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] "
            f"/Resources << /Font << /F1 3 0 R >> >> /Contents {content_id} 0 R >>"
        ).encode("ascii")

    kids_str = " ".join(f"{pid} 0 R" for pid in page_ids)
    objects[2] = f"<< /Type /Pages /Count {len(page_ids)} /Kids [{kids_str}] >>".encode("ascii")

    chunks = [b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n"]
    offsets: dict[int, int] = {}
    max_id = max(objects)
    for obj_id in range(1, max_id + 1):
        offsets[obj_id] = sum(len(c) for c in chunks)
        chunks.append(f"{obj_id} 0 obj\n".encode("ascii") + objects[obj_id] + b"\nendobj\n")

    xref_pos = sum(len(c) for c in chunks)
    xref_lines = [f"xref\n0 {max_id + 1}\n0000000000 65535 f \n".encode("ascii")]
    for obj_id in range(1, max_id + 1):
        xref_lines.append(f"{offsets[obj_id]:010d} 00000 n \n".encode("ascii"))
    trailer = (
        f"trailer\n<< /Size {max_id + 1} /Root 1 0 R >>\nstartxref\n{xref_pos}\n%%EOF\n"
    ).encode("ascii")
    path.write_bytes(b"".join(chunks + xref_lines + [trailer]))
    return path


def _write_docx(path: Path, title: str, paragraphs: list[str]) -> Path:
    """Write a valid OOXML .docx archive extractable by contexts_core.denoiser."""
    path.parent.mkdir(parents=True, exist_ok=True)
    body_paras = [f"<w:p><w:r><w:t>{xml_escape(title)}</w:t></w:r></w:p>"]
    for para in paragraphs:
        body_paras.append(f"<w:p><w:r><w:t>{xml_escape(para)}</w:t></w:r></w:p>")
    document_xml = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
        f"<w:body>{''.join(body_paras)}</w:body></w:document>"
    )
    content_types = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/word/document.xml" '
        'ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
        "</Types>"
    )
    rels = (
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" '
        'Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" '
        'Target="word/document.xml"/>'
        "</Relationships>"
    )
    with zipfile.ZipFile(path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("[Content_Types].xml", content_types)
        zf.writestr("_rels/.rels", rels)
        zf.writestr("word/document.xml", document_xml)
    return path


def _write_codex_session(path: Path, session_id: str, cwd: str, turns: list[tuple[str, str]], updated_at: str) -> Path:
    lines = [
        json.dumps(
            {
                "type": "session_meta",
                "timestamp": updated_at,
                "payload": {"id": session_id, "cwd": cwd, "timestamp": updated_at},
            },
            ensure_ascii=False,
        )
    ]
    for role, text in turns:
        lines.append(
            json.dumps(
                {
                    "type": "response_item",
                    "timestamp": updated_at,
                    "payload": {
                        "type": "message",
                        "role": role,
                        "content": [{"type": "input_text" if role == "user" else "output_text", "text": text}],
                    },
                },
                ensure_ascii=False,
            )
        )
    return _write_text(path, "\n".join(lines) + "\n")


def _write_agy_session(path: Path, turns: list[tuple[str, str]], updated_at: str) -> Path:
    lines: list[str] = []
    for role, text in turns:
        lines.append(
            json.dumps(
                {
                    "type": "USER_INPUT" if role == "user" else "PLANNER_RESPONSE",
                    "created_at": updated_at,
                    "content": text,
                },
                ensure_ascii=False,
            )
        )
    return _write_text(path, "\n".join(lines) + "\n")


def _write_pi_style_session(path: Path, session_id: str, cwd: str, turns: list[tuple[str, str]], updated_at: str) -> Path:
    lines = [
        json.dumps(
            {"type": "session", "version": 3, "id": session_id, "cwd": cwd, "timestamp": updated_at},
            ensure_ascii=False,
        )
    ]
    for role, text in turns:
        lines.append(
            json.dumps(
                {
                    "type": "message",
                    "timestamp": updated_at,
                    "message": {"role": role, "content": [{"type": "text", "text": text}]},
                },
                ensure_ascii=False,
            )
        )
    return _write_text(path, "\n".join(lines) + "\n")


def _build_zh_scenarios(demo_root: Path) -> list[dict]:
    base = demo_root / "zh"
    sess_dir = demo_root / ".mock_sessions" / "zh"

    dev_ws = base / "contexts-desktop-app"
    office_strategy_dir = base / "office-growth-strategy"
    office_latam_dir = base / "office-latam-pilot"
    office_creative_dir = base / "office-creative-attribution"
    study_dir = base / "study-causal-llm"
    life_dir = base / "life-tokyo-kyoto"

    # 1. Dev (ZH): a self-contained handoff workspace.
    _write_text(
        dev_ws / "PROJECT_MAP.md",
        """
# Contexts · 桌面端迭代

## 目标
打磨 macOS 原生状态栏 Beta，让不同 Agent 从同一份上下文接手迭代。

## 关键决策
- 主界面用原生 NSPopover，保留系统液态玻璃与光波反馈。
- 点击「不采纳」即刻切换为对勾与「已不采纳」，局部反馈独立于项目目标历程。

## 下一步
- 验收状态栏接入、资料原件和多客户端交接。
""",
    )
    _write_text(
        dev_ws / "CODEBASE.md",
        """
# 代码地图

- `app/` 用 SwiftUI 与 AppKit 提供状态栏界面。
- `contexts_core/` 解析原件并构建 SQLite 全文索引。
- `bin/ctxs` 是外部 Agent 的读写入口。
- App **不内置任何 LLM 调用或文档全套阅读器**，原件仍由系统应用打开。
""",
    )
    _write_text(
        dev_ws / "docs" / "CR_HANDOFF_feat-soft-scroll-edge.md",
        """
# 渐隐边缘与 Agent 整理交接

- 主命令改为 `ctxs`，避免与部分 TUI 内置命令冲突。
- 整理优先使用客户端无痕参数，对旧客户端采用精准事后清理。
- 验收窄面板、亮暗主题和切页收口。
""",
    )
    _write_text(
        dev_ws / "docs" / "agent_cli_ephemeral_matrix.md",
        """
# Agent 整理选项清单

| 客户端 | 整理方式 |
| --- | --- |
| Codex | 使用无痕运行参数 |
| Antigravity | 运行后清理该次生成的会话 |
| Gemini | 运行后清理该次生成的会话 |
""",
    )
    s_dev_codex = _write_codex_session(
        sess_dir / "dev" / "01_codex_initial_prototype.jsonl",
        "dev-zh-codex-01",
        str(dev_ws),
        [
            ("user", "先搭建 Contexts 菜单栏原型：确定 Python 确定性索引核心、NSPopover 浮窗与三项核心数据（资料/关联项目/整洁度）。"),
            ("assistant", "已完成 `contexts_core/` 确定性校验与初始菜单栏交互稿，后续交给 Antigravity 在 macOS 27 原生层逐版打磨。"),
        ],
        _iso_ago(days=2, hours=5),
    )
    s_dev_agy_main = _write_agy_session(
        sess_dir / "dev" / "02_antigravity_builds_1_to_39.jsonl",
        [
            ("user", "抛开传统三栏界面，落地原生液态玻璃 NSPopover、Metal 畸变光波、二级弹窗局部响应与 GitHub 自动更新。"),
            ("assistant", "已完成 Build 1–39：SafeHosting 防重入、CoreAnimation 垂直羽化遮罩、AppUpdateManager 与 C-halo-v3 光波音效闭环，记录已落入 PROJECT_MAP.md。"),
        ],
        _iso_ago(hours=6),
    )
    s_dev_gemini = _write_pi_style_session(
        sess_dir / "dev" / "03_gemini_soft_scroll_edge.jsonl",
        "dev-zh-gemini-03",
        str(dev_ws),
        [
            ("user", "在 feat/soft-scroll-edge 分支柔化滚动边缘羽化、把 CLI 从 ctx 迁为 ctxs，并调研 15 个 Agent CLI 无痕整理参数。"),
            ("assistant", "已完成 24 阶渐变柔化、`bin/ctxs` 迁移、15 个 CLI 无痕调度与 CR_HANDOFF_feat-soft-scroll-edge.md 交接文档，交回 Antigravity 收口。"),
        ],
        _iso_ago(hours=2, minutes=15),
    )
    s_dev_agy_cr = _write_agy_session(
        sess_dir / "dev" / "04_antigravity_cr_and_build40.jsonl",
        [
            ("user", "接手 Gemini 的 feat/soft-scroll-edge 交接棒，按 CR 逐项收口并推进 Build 40–42。"),
            ("assistant", "已接通 OpenCode/DeepSeek/Qwen 矢量图标、补全 qwen 无头授权、完成光波音效与四场景双语演示闭环。"),
        ],
        _iso_ago(minutes=25),
    )

    # 2. Office (ZH): 3 linked workspaces sharing canonical CSV + MD rules
    shared_csv = _write_text(
        office_strategy_dir / "Q4_核心渠道增量表.csv",
        """
Region,Channel,Mode,Spend_USD,Reported_New_Users,Overlap_Rate,Net_New_Users,Net_ROI,Owner_Workspace
Brazil,Paid_Video,Pilot_10pct,142000,198000,0.58,83160,1.18,office-latam-pilot
Brazil,Search_Ads,Auto_Bid,310000,405000,0.55,182250,1.26,office-latam-pilot
Indonesia,Feed_Ads,Auto_Bid,265000,460000,0.41,271400,1.39,office-growth-strategy
Australia,Search_Ads,Auto_Bid,118000,64000,0.31,44160,1.44,office-creative-attribution
Philippines,Reactivation,Manual_Guard,86000,124000,0.34,81840,1.31,office-creative-attribution
""",
    )
    shared_review = _write_text(
        office_strategy_dir / "12-11_增长与预算评审纪要.md",
        """
# 2026-12-11 Q4 增长与预算联合评审纪要

> 参会工作区：预算与复盘 · 拉美灰度实验 · 创意与渠道归因

## 三方共同决议
1. 拉美市场停止五国一次性放开，仅保留巴西 Android 10% 流量灰度试跑自动出价。
2. 所有跨区域汇报严禁直接加总平台报表新增，统一按去重后净新增（Net New Users）结算。
3. 预装 9 天归因窗口流量必须与竞价广告策略增益拆开核算，防止虚高归因。
4. 菲律宾拉活匹配率跌至 21%（低于 25% 红线）期间冻结加价，优先排查事件回传与两周素材衰退。
""",
    )
    shared_glossary = _write_text(
        office_strategy_dir / "品牌与渠道统一口径规范.md",
        """
# Q4 增长项目统一口径规范（预算与拉美实验共享）

- 净新增公式：`Net_New = Reported_Installs * (1 - Channel_Overlap_Rate)`。
- 灰度准出红线：连续 7 天净 ROI 低于 1.15 自动回退至人工出价档位。
- 跨工作区约定：拉美实验组原始明细归 `office-latam-pilot`，预算池配额与管理层汇报归 `office-growth-strategy`。
""",
    )
    _write_text(
        office_strategy_dir / "PROJECT_MAP.md",
        """
# Q4 增长策略 · 预算与复盘

## 项目目标
在「总预算 −8%、净活跃 +19%」总盘约束下统筹 Q4 预算重分配、拉美灰度风控与管理层年终汇报。

## 关键判断与取舍
- 停止按各渠道 CPI 粗放放量，全面切向去重净新增（Net New Users）与净 ROI 核算。
- 将大预算从高重叠成熟区迁往印尼、澳洲高净回报通道，拉美仅保留 10% 巴西实验窗口。

## 项目历程
- 2026-11-20：完成初版全量预算盘子与拉美五国放量草案（已过时）。
- 2026-12-11：三工作区联合评审推翻全量方案，确立 10% 灰度与净新增统口径。
- 2026-12-16：拉通拉美灰度首周与创意归因数据，生成管理层汇报大纲。

## 下一步
- 汇总巴西 10% 灰度 12 月 18 日 7 日净留存复核结果
- 与创意归因组确认菲律宾 2 周素材衰退替换排期
""",
    )
    _write_docx(
        office_strategy_dir / "管理层汇报大纲.docx",
        "2026 Q4 增长策略与预算复盘汇报大纲",
        [
            "一、核心结论：总预算下降 8% 的前提下，通过跨区预算再平衡实现净活跃 +19%。",
            "二、风险控制：拉美取消五国全量自动出价，收口为巴西 10% 灰度验证。",
            "三、跨工作区协同：预算总盘、拉美实验日志与创意归因看板共享同一份核心增量表与评审红线。",
        ],
    )
    _write_text(
        office_strategy_dir / "旧版_CPI考核口径_v1.md",
        """
# 旧版平台 CPI 考核口径（已标有误）

- 早期直接按各广告平台回传 CPI 均值衡量增量，未剔除 58% 高重叠人群与厂商预装自然量。
""",
    )

    _write_text(
        office_latam_dir / "PROJECT_MAP.md",
        """
# Q4 增长策略 · 拉美灰度实验

## 项目目标
负责巴西 Android 10% 自动出价灰度对照组监测与墨西哥/哥伦比亚熔断保护。

## 关键判断与取舍
- 拉美实验组连续 7 天净 ROI 低于 1.15 时自动触发熔断降权，不人工硬扛。
- 巴西重叠率高达 58%，实验评估必须联合 `office-growth-strategy` 的去重增量表执行。

## 项目历程
- 2026-12-01：搭建拉美五国放量配置（12-11 已废止）。
- 2026-12-11：按联合评审收窄为巴西 Android 10% 灰度实验。

## 下一步
- 输出 12 月 18 日巴西对照组 D7 留存与净新增成本报表
""",
    )
    _write_text(
        office_latam_dir / "巴西10pct灰度实验日志.md",
        """
# 巴西 Android 10% 灰度实验观测记录

- 实验窗口：12-11 起为期 7 天，对照组保持原有人工出价分档。
- 当前读数：巴西 Paid Video 重叠率 58%，净新增 83,160，净 ROI 1.18 暂处安全线以上。
- 止损线：墨西哥、哥伦比亚、阿根廷、智利保持冻结，待巴西样本显著性通过后再评审。
""",
    )
    _write_text(
        office_latam_dir / "旧版_拉美五国全量方案_v1.md",
        """
# 拉美五国全量自动出价方案 v1（已过时）

- 原定 12 月中旬一次性开放巴西、墨西哥、哥伦比亚、阿根廷、智利全量自动出价，现已由 12-11 联合评审正式废止。
""",
    )

    _write_text(
        office_creative_dir / "PROJECT_MAP.md",
        """
# Q4 增长策略 · 创意与渠道归因

## 项目目标
拆解厂商 9 天预装归因窗口污染，完成菲律宾拉活回传链路与素材两周衰退排查。

## 关键判断与取舍
- 预装 9 天归因窗口流量一律单列，不得并入投放策略自然增益。
- 菲律宾拉活人群匹配率低于 25% 前禁止提价，先定位回传丢失节点并轮换衰退素材。

## 项目历程
- 2026-12-09：识别菲律宾匹配率从 27% 下探至 21%。
- 2026-12-14：完成创意疲劳周期标定与共享增量表对齐。

## 下一步
- 完成菲律宾事件回传重放校验并更新高转化对照组素材
""",
    )
    _write_text(
        office_creative_dir / "预装归因隔离与素材衰退分析.md",
        """
# 预装 9 天归因窗口隔离与菲律宾素材衰退排查

- 厂商预装窗口（9 天）在澳洲、印尼会吸收部分搜寻再营销自然点击，必须按设备首激活来源剥离。
- 菲律宾主投视频组在第 14 天后 CTR 下滑 38%，叠加人群回传漏报导致匹配率跌至 21%。
""",
    )

    s_off_1 = _write_codex_session(
        sess_dir / "office" / "budget_okr.jsonl",
        "office-zh-budget-01",
        str(office_strategy_dir),
        [
            ("user", "结合 12-11 评审纪要和共享增量表，整理 Q4 预算与复盘重点以及关联工作区依赖。"),
            ("assistant", "已对齐三方共享指标：拉美收窄为巴西 10% 灰度，统一按净新增核算，管理层大纲已准备就绪。"),
        ],
        _iso_ago(hours=3, minutes=40),
    )
    s_off_2 = _write_agy_session(
        sess_dir / "office" / "latam_pilot.jsonl",
        [
            ("user", "核对巴西 10% 灰度实验组数据，并把共享的统一口径规范和评审纪要串联起来。"),
            ("assistant", "已将巴西 10% 灰度指标接入统一口径规范，五国全量旧方案标为过时。"),
        ],
        _iso_ago(hours=4, minutes=20),
    )
    s_off_3 = _write_codex_session(
        sess_dir / "office" / "creative_attr.jsonl",
        "office-zh-creative-03",
        str(office_creative_dir),
        [
            ("user", "对照共享核心渠道增量表，拆分菲律宾回传异常和厂商预装 9 天归因口径。"),
            ("assistant", "已隔离预装 9 天窗口并锁定菲律宾匹配率 21% 回传排查项。"),
        ],
        _iso_ago(hours=5, minutes=10),
    )

    # 3. Study (ZH): 17 heterogeneous files
    _write_text(
        study_dir / "PROJECT_MAP.md",
        """
# 研究生课程 · 因果推断与大模型评测

## 项目目标
打通 MAIB7009 因果归因、区域对照实验设计与 MAIB7011 可验证 RAG 评测基准，在期末前产出可复现实验报告与文献综述。

## 关键判断与取舍
- 因果评估拒绝直接拿历史平均 CPA 外推响应曲线，扩量与策略归因必须用 Geo Holdout 或合成控制法检验平行趋势。
- 大模型评测从单一 LLM-as-a-Judge 转向「原文逐字引用定位 + 拒答率 + 抗干扰注入」三指标硬门槛。

## 项目历程
- 2026-11-10：导入 Abadie Synthetic Control 论文、DID 讲义与实验数据表。
- 2026-11-28：导师评审驳回单纯平均打分指标，确立双模块可验证评测基线。
- 2026-12-15：汇编多模态课程资料（5 份 PDF、6 份 MD 笔记、2 份 DOCX 草稿与实验数据）。

## 下一步
- 复现 Abadie (2021) 安慰剂检验并输出 Geo Holdout 方差分析表
- 用 20 题多源干扰集合跑通 Verifiable RAG 引用准确率回归
""",
    )
    _write_pdf(
        study_dir / "Syllabus_MAIB7009_Causal_ML_2026.pdf",
        "MAIB7009 Causal Inference and Decision Science Syllabus 2026",
        [
            [
                "MAIB7009 & MAIB7011 Integrated Study Pack (2026)",
                "Instructor: Prof. Lin | Modules: Causal Attribution, Synthetic Control, Verifiable RAG",
                "Core Grading Split: 40% Empirical Replication, 35% Verifiable Eval Harness, 25% Defense",
                "Required Readings: Abadie 2021 JEL; Imbens & Rubin Ch.18-21; RAGAS vs Citation Verification",
            ],
            [
                "Weekly Lab Milestones:",
                "Week 3: Difference-in-Differences and Parallel Trends Diagnostics (lecture03 PDF)",
                "Week 7: Geo Holdout Experiment Power Calculation and Shadow Prices (lecture07 PDF)",
                "Week 10: Adversarial Context Distractor Stress Testing on Long PDF + Markdown Corpora",
            ],
        ],
    )
    _write_pdf(
        study_dir / "papers" / "Abadie_2021_Synthetic_Control_Methods.pdf",
        "Using Synthetic Controls: Feasibility, Data Requirements, and Methodological Aspects",
        [
            [
                "Abadie (2021) - Journal of Economic Literature Reading Summary",
                "Key idea: Construct a convex weighted combination of donor pool units matching",
                "pre-intervention outcomes and covariates when a single treated unit lacks an exact twin.",
                "In-space placebo tests shift intervention to every untreated unit to compute p-values.",
            ],
            [
                "Practical Guardrails highlighted in Seminar:",
                "1. Never extrapolate outside the convex hull of donor predictors.",
                "2. Long pre-treatment period reduces interpolation bias across unobserved shocks.",
                "3. Cross-check RMSE ratios between post-period and pre-period gaps before claiming lift.",
            ],
        ],
    )
    _write_pdf(
        study_dir / "papers" / "LLM_Verifiable_Eval_Harness_2026.pdf",
        "Verifiable Evaluation Harness for Citation-Grounded Assistants",
        [
            [
                "Benchmark Design: Exact Locator Fidelity Under Noisy Contexts",
                "Pure subjective LLM-as-a-Judge scores miss subtle hallucinated numbers and stale drafts.",
                "Every claim in assistant output must resolve to a verbatim quote and page/section locator.",
            ],
            [
                "Failure Taxonomy (Tracked in rag_benchmark_scores.csv):",
                "- Stale Citation Error: quoting a superseded draft labeled outdated.",
                "- Locator Drift: citing page 4 content under a page 1 label.",
                "- Uncalibrated Abstention: guessing when answerable evidence was removed.",
            ],
        ],
    )
    _write_pdf(
        study_dir / "slides" / "Lecture03_DID_and_Parallel_Trends.pdf",
        "Lecture 03: Difference-in-Differences and Event Study Pre-Trends",
        [
            [
                "Lecture 03 Slide Deck Notes: Two-Way Fixed Effects & Staggered Rollouts",
                "Parallel trends assumption is untestable post-treatment; inspect lead coefficients carefully.",
                "Callaway & Sant'Anna estimator avoids forbidden negative weighting with heterogeneous timing.",
            ],
            [
                "Common Pitfall in Marketing Experiments:",
                "Spillover across adjacent regions violates SUTVA unless clusters are geographically buffered.",
            ],
        ],
    )
    _write_pdf(
        study_dir / "slides" / "Lecture07_Geo_Holdout_Experiments.pdf",
        "Lecture 07: Geo Holdout Design & Marginal Response Curves",
        [
            [
                "Lecture 07: Why Historical Average CPA Misleads Budget Scaling",
                "Average CPA reflects infra-marginal users; scaling spend encounters diminishing marginal returns.",
                "Geo holdouts isolate incremental lift per dollar and reveal the binding budget shadow price.",
            ],
        ],
    )
    _write_docx(
        study_dir / "drafts" / "中期研究计划_初稿.docx",
        "因果归因与可验证知识评测中期研究计划",
        [
            "研究问题一：合成控制法与 Geo Holdout 在预算受限场景下的增量估计稳定性对比。",
            "研究问题二：在混杂 PDF、Word 与笔记的资料目录里，如何防止个人 Agent 误用已过时笔记。",
            "核心结论：必须区分有效资料与过时草案，并用逐字引用校验抑制幻觉。",
        ],
    )
    _write_docx(
        study_dir / "drafts" / "导师评审修改意见.docx",
        "导师第 8 周书面反馈与修改要求",
        [
            "1. 删去单纯依赖主观 5 分制 LLM 打分的章节，补入可复现引用精确率与拒答率指标。",
            "2. 对讲义 PDF 中的数值推导补充与 CSV 实验表的交叉核对，避免跨文件口径打架。",
        ],
    )
    _write_text(
        study_dir / "notes" / "Synthethic_Control_推导与安慰剂检验.md",
        """
# 合成控制法权重推导与安慰剂检验笔记

- 权重矩阵 `W*` 满足非负且和为 1（凸包约束），避免外推偏差。
- 若实验前拟合 RMSE 本身过高，直接做安慰剂检验会放大假阳性，须先剔除前驱拟合差的控制组样本。
""",
    )
    _write_text(
        study_dir / "notes" / "Geo_Holdout_与边际响应曲线笔记.md",
        """
# Geo Holdout 与边际响应曲线学习笔记

- 扩量前必须以区域对照（Geo Holdout）校验边际斜率，严禁直接用历史平均 CPA 外推预算上限。
- 约束最紧的分层对应最高影子价格，增量预算应优先配置到边际收益高于阴影阈值的区域池。
""",
    )
    _write_text(
        study_dir / "notes" / "LLM_评测指标_逐字锚点与拒答率.md",
        """
# 大模型评测三指标硬门槛设计

1. **Citation Precision**：答案中的数字、条款、结论必须能精确回溯至原件的逐字摘录（Verbatim Quote）与页码锚点。
2. **Stale Suppression**：当工作区同时存在新版规范与旧版已过时草稿时，禁止引用过时草稿作为现行依据。
3. **Abstention Calibration**：当关键依据被私密擦除或缺失时，必须主动拒答而非编造。
""",
    )
    _write_text(
        study_dir / "notes" / "实验01_双渠道预算影子价格.md",
        """
# 实验 01：双渠道预算分配与拉格朗日影子价格

- 在总预算约束下求极大化净增量的 KKT 条件：两渠道净边际收益必须相等，否则存在帕累托改进迁移空间。
""",
    )
    _write_text(
        study_dir / "notes" / "旧版_单模型主观打分方案_v1.md",
        """
# 旧版：纯 LLM-as-a-Judge 5 分制主观打分方案（已过时）

- 早期设想仅让大模型给回答从 1 到 5 打分，导师已在第 8 周评审否定该单一指标方案。
""",
    )
    _write_text(
        study_dir / "data" / "geo_holdout_results.csv",
        """
Cluster_ID,Group,Pre_RMSEP,Spend_Delta_Pct,Incremental_Users,Marginal_CPI,Geo_PValue
North_A,Treatment,0.018,+15%,4120,2.84,0.021
North_B,Control,0.019,0%,0,0.00,1.000
South_A,Treatment,0.022,+25%,5310,3.62,0.034
West_C,Control,0.021,0%,0,0.00,1.000
""",
    )
    _write_text(
        study_dir / "data" / "rag_benchmark_scores.csv",
        """
Model_Run,Corpus_Format_Mix,Citation_Precision,Stale_Leak_Rate,Abstention_F1,Notes
Baseline_No_Contexts,PDF+DOCX+MD+CSV,0.61,0.29,0.52,误引旧版v1方案与页码错位
With_Contexts_ctxs,PDF+DOCX+MD+CSV,0.94,0.02,0.89,按INDEX索引与过时标记过滤
""",
    )
    _write_text(
        study_dir / "transcripts" / "Week06_Seminar_Transcript.txt",
        """
[00:04:12] Prof. Lin: Remember, historical average CPA confuses average with marginal efficiency.
[00:11:35] TA Chen: Check Lecture 07 slides against geo_holdout_results.csv before writing section 3.
[00:24:08] Student: Adding stale drafts into the study folder tests whether the agent catches outdated assumptions.
""",
    )
    _write_text(
        study_dir / "transcripts" / "Week09_Office_Hour_QNA.txt",
        """
[00:02:18] Prof. Lin: Split your benchmark into three explicit assertions: verbatim quote check, stale suppression, and calibrated abstention.
[00:09:44] Student: Got it, we have 5 PDFs, 2 Word drafts, 6 markdown notes, 2 CSVs, and 2 transcripts in one folder.
""",
    )
    s_study_claude = _write_codex_session(
        sess_dir / "study" / "01_causal_synth_review.jsonl",
        "study-zh-causal-01",
        str(study_dir),
        [
            ("user", "先把 Syllabus、Abadie 2021 PDF 论文和 Lecture 03/07 讲义对照实验 CSV 梳理成复习骨架。"),
            ("assistant", "已关联 5 份 PDF、2 份 DOCX、6 份 Markdown 与实验数据表，锁定 Geo Holdout 检验边际斜率这一核心判据。"),
        ],
        _iso_ago(hours=8),
    )
    s_study_agy = _write_agy_session(
        sess_dir / "study" / "02_rag_eval_harness.jsonl",
        [
            ("user", "结合导师修改意见 DOCX 与 Week09 逐字稿，更新 LLM 可验证评测基线并标出过时草稿。"),
            ("assistant", "已完成三指标硬门槛更新，将旧版主观 5 分制笔记标为过时，引用精确率提升至 0.94。"),
        ],
        _iso_ago(hours=1, minutes=50),
    )

    # 4. Life (ZH): Personal travel planning & constraints
    _write_text(
        life_dir / "PROJECT_MAP.md",
        """
# 生活 · 东京京都七日行

## 项目目标
安排 2027 年春假 7 天东京—京都慢节奏自由行，控制预算 ¥22,000 以内并避开生食过敏原与高密度打卡。

## 关键判断与取舍
- 废止每日 6 个景点的特种兵草稿，改为每天最多 2 个核心区域、不早于 9:30 出发。
- 同伴对生贝类与生牡蛎过敏，行程与候选餐厅一律排除筑地生食摊位。
- 京都三晚固定住在鸭川东或东山步行圈，减少带行李换酒店消耗。

## 项目历程
- 2026-12-05：生成初版高密度打卡行程表 v1（已过时）。
- 2026-12-12：加入家庭饮食过敏原禁忌，定调慢节奏与东山连住方案。
- 2026-12-16：锁定 ANA NH962 往返航班与东山町屋三晚可退订房源。

## 下一步
- 预订东京—京都新干线のぞみ号指定席（富士侧 E 座）
- 在京都候选单中预约两家熟食怀石或拉面午市时段
""",
    )
    _write_text(
        life_dir / "家庭偏好与过敏禁忌.md",
        """
# 家庭出行偏好与饮食禁忌备忘

- **过敏红线**：同伴对生贝类与生牡蛎存在中度过敏，全程不得安排生蚝吧或鱼市早市生食拼盘。
- **每日节奏**：不早于 9:30 从酒店出门，每天最多安排 2 个核心片区，下午保留 1.5 小时咖啡或美术馆休息。
- **住宿要求**：京都三晚优先住在鸭川或东山步行圈内，避免清晨赶巴士；东京两晚选青山或代官山附近。
""",
    )
    _write_text(
        life_dir / "京都与东京餐厅候选单.md",
        """
# 东京与京都熟食餐厅候选清单（已筛除生食过敏店）

1. 京都 · 东山炭火鳗鱼饭与豆腐怀石（午市套餐需提前 14 天预约，无生贝类）。
2. 京都 · 出町柳手工荞麦面与焙茶甜品店（全熟热汤面）。
3. 东京 · 青山烘焙咖啡馆与和风洋食蛋包饭，步行可达表参道。
""",
    )
    _write_text(
        life_dir / "旧版_特种兵打卡行程_v1.md",
        """
# 旧版：东京京都五日特种兵打卡方案 v1（已过时）

- 每天 06:30 出发连跑 6 个景点，含筑地场外生蚝早餐拼盘，已被 12-12 家庭讨论正式否决。
""",
    )
    _write_pdf(
        life_dir / "机票与酒店确认单_ANA_NH962.pdf",
        "ANA NH962 & Kyoto Machiya Booking Confirmation",
        [
            [
                "Itinerary Confirmation Ref: TYO-KYO-2027-SPRING",
                "Outbound: ANA NH962 | PVG 09:50 -> HND 13:45 | 2 Adults",
                "Kyoto Stay: Higashiyama Machiya Suite (3 Nights, Free Cancellation Until T-7)",
                "Shinkansen Note: Book Tokyo -> Kyoto Nozomi Seat E for Mt. Fuji View",
            ],
            [
                "Dietary & Pace Safeguard:",
                "No raw shellfish / raw oysters in any group dining reservation.",
                "Daily cap: maximum 2 districts per day, morning departure after 09:30.",
            ],
        ],
    )
    _write_text(
        life_dir / "七日预算明细表.csv",
        """
Category,Item,Booked_Status,Estimated_CNY,Notes
Flight,ANA_NH962_RoundTrip_x2,Reserved,8600,含两件23kg托运行李
Hotel,Higashiyama_Machiya_3N,FreeCancel,5400,鸭川东山步行圈三晚连住
Hotel,Tokyo_Aoyama_3N,Shortlisted,3900,近银座线与表参道
Transit,Shinkansen_And_IC_Cards,Planned,1450,东京京都往返指定席
Dining,Cooked_Dining_And_Cafes,Planned,1500,已避开生贝类与生牡蛎
""",
    )
    s_life_claude = _write_codex_session(
        sess_dir / "life" / "01_travel_preferences.jsonl",
        "life-zh-claude-01",
        str(life_dir),
        [
            ("user", "结合家人的饮食过敏禁忌和 ANA 航班确认单，整理东京京都七日游路线并控制预算。"),
            ("assistant", "已淘汰高密度特种兵 v1 草稿，固定每天最多 2 个片区、9:30 后出发，并全面排除生贝类与生牡蛎餐厅。"),
        ],
        _iso_ago(hours=7, minutes=10),
    )
    s_life_agy = _write_agy_session(
        sess_dir / "life" / "02_kyoto_dining_budget.jsonl",
        [
            ("user", "核对七日预算明细表.csv 与京都东山酒店三晚可退订节点，把餐厅候选单收进工作区。"),
            ("assistant", "预算总计 ¥20,850 位于 ¥22,000 红线内，已标注餐厅候选单与新干线选座待办。"),
        ],
        _iso_ago(hours=1, minutes=20),
    )

    return [
        {
            "key": "dev_contexts",
            "title": "Contexts · 桌面端迭代",
            "workspace_path": str(dev_ws),
            "shared_paths": [
                str(dev_ws / "PROJECT_MAP.md"),
                str(dev_ws / "CODEBASE.md"),
                str(dev_ws / "docs" / "CR_HANDOFF_feat-soft-scroll-edge.md"),
                str(dev_ws / "docs" / "agent_cli_ephemeral_matrix.md"),
            ],
            "sessions": [
                {
                    "id": "demo:dev:antigravity_cr",
                    "session_id": "antigravity-cr-build42",
                    "provider": "antigravity",
                    "path": str(s_dev_agy_cr),
                    "title": "Antigravity · 接力 CR 收口与 Build 40–42",
                    "turn_count": 6,
                    "updated_at": _iso_ago(minutes=25),
                },
                {
                    "id": "demo:dev:gemini_edge",
                    "session_id": "gemini-soft-scroll-edge",
                    "provider": "gemini",
                    "path": str(s_dev_gemini),
                    "title": "Gemini · feat/soft-scroll-edge 与 15 CLI 调研",
                    "turn_count": 8,
                    "updated_at": _iso_ago(hours=2, minutes=15),
                },
                {
                    "id": "demo:dev:antigravity_core",
                    "session_id": "antigravity-native-menubar",
                    "provider": "antigravity",
                    "path": str(s_dev_agy_main),
                    "title": "Antigravity · 原生菜单栏浮窗 / 光波 / 更新",
                    "turn_count": 24,
                    "updated_at": _iso_ago(hours=6),
                },
                {
                    "id": "demo:dev:codex_proto",
                    "session_id": "codex-initial-prototype",
                    "provider": "codex",
                    "path": str(s_dev_codex),
                    "title": "Codex · 确定性索引与初始原型搭建",
                    "turn_count": 10,
                    "updated_at": _iso_ago(days=2, hours=5),
                },
            ],
            "item_overrides": [
                {
                    "match": "PROJECT_MAP.md",
                    "starred": True,
                    "note": "产品决策中枢：记录 Codex → Antigravity → Gemini 多 Agent 交接结论。",
                },
                {
                    "match": "CR_HANDOFF_feat-soft-scroll-edge.md",
                    "starred": True,
                    "note": "Gemini 分支交接文档：柔化羽化、ctxs 迁移与 15 CLI 无痕矩阵。",
                },
            ],
            "map_summary": "围绕「你许愿，我兜底」打磨原生菜单栏桌面端，让 Codex、Gemini 与 Antigravity 凭项目地图与 ctxs 无缝交接。\n下一步完善双语演示切换与官网截图实录。",
            "memories": [
                {
                    "match": "CODEBASE.md",
                    "quote": "App **不内置任何 LLM 调用或文档全套阅读器**",
                    "supersedes_content": "早期桌面版采用三栏重窗体并内置 Markdown/PDF/DOCX 全套阅读器。",
                    "content": "全面转向轻量菜单栏 NSPopover，App 不内置任何 LLM 调用或文档全套阅读器，由外部 Agent 通过 ctxs 静默同步上下文。",
                    "pinned": True,
                },
                {
                    "match": "CR_HANDOFF_feat-soft-scroll-edge.md",
                    "quote": "避免与部分 TUI 内置",
                    "content": "主 CLI 迁移为 ctxs 并保留 ctx 兼容入口，自动避开各终端 TUI 内置命令冲突。",
                    "pinned": True,
                },
                {
                    "match": "CR_HANDOFF_feat-soft-scroll-edge.md",
                    "quote": "采用精准事后清理",
                    "content": "一键整理优先采用原生无痕参数；暂缺无痕参数的 agy 与 gemini 退出后执行精准事后会话清理。",
                    "pinned": False,
                },
                {
                    "match": "PROJECT_MAP.md",
                    "quote": "点击「不采纳」即刻切换为对勾与「已不采纳」",
                    "content": "二级详情内保留「不采纳」轻动作：即时局部光波确认并后台静默落盘，不污染目标变更历史。",
                    "pinned": False,
                },
            ],
            "activities": [
                {"command": "show", "summary": "Codex 建立确定性索引与初始桌面规范", "client": "Codex"},
                {"command": "collect", "summary": "Antigravity 完成原生菜单栏 Build 1–39 与更新器", "client": "Antigravity"},
                {"command": "collect", "summary": "Gemini 交付 feat/soft-scroll-edge 交接与 ctxs 迁移", "client": "Gemini"},
                {"command": "search", "summary": "Antigravity 接手 CR 收口并推进 Build 42 双语演示模式", "client": "Antigravity"},
            ],
        },
        {
            "key": "office_strategy",
            "title": "Q4 增长策略 · 预算与复盘",
            "workspace_path": str(office_strategy_dir),
            "shared_paths": [str(shared_csv), str(shared_review), str(shared_glossary)],
            "sessions": [
                {
                    "id": "demo:office:budget",
                    "session_id": "office-budget-01",
                    "provider": "codex",
                    "path": str(s_off_1),
                    "title": "Codex · Q4 预算总盘与跨工作区净新增口径",
                    "turn_count": 7,
                    "updated_at": _iso_ago(hours=3, minutes=40),
                },
            ],
            "item_overrides": [
                {
                    "match": "12-11_增长与预算评审纪要.md",
                    "starred": True,
                    "note": "三工作区共同遵循的最终预算与灰度评审红线。",
                },
                {
                    "match": "Q4_核心渠道增量表.csv",
                    "starred": True,
                    "note": "预算、拉美实验、创意归因三方实时共享的数据基线。",
                },
                {
                    "match": "旧版_CPI考核口径_v1.md",
                    "status": "incorrect",
                    "note": "未剔除 58% 渠道重叠与预装窗口，口径已标有误。",
                },
            ],
            "map_summary": "在「总预算 −8%、净活跃 +19%」约束下统筹三方工作区，按去重净新增重配 Q4 预算。\n12 月 18 日拉通拉美灰度与创意归因数据终审汇报。",
            "memories": [
                {
                    "match": "12-11_增长与预算评审纪要.md",
                    "quote": "所有跨区域汇报严禁直接加总平台报表新增",
                    "supersedes_content": "早先按各广告平台回传 CPI 与报表新增直接累加评估区域扩量进度。",
                    "content": "废止按单一平台 CPI 核算，所有三方工作区统一按去重后净新增（Net New Users）结算。",
                    "pinned": True,
                },
                {
                    "match": "品牌与渠道统一口径规范.md",
                    "quote": "连续 7 天净 ROI 低于 1.15 自动回退至人工出价档位",
                    "content": "预算池与拉美实验共享 1.15 净 ROI 止损线，触发即自动回退人工出价。",
                    "pinned": True,
                },
            ],
            "activities": [
                {"command": "show", "summary": "跨 3 个增长工作区同步共享增量表与评审红线", "client": "Codex"},
                {"command": "search", "summary": "校验管理层汇报大纲.docx 与拉美灰度口径一致性", "client": "Antigravity"},
            ],
        },
        {
            "key": "office_latam",
            "title": "Q4 增长策略 · 拉美灰度实验",
            "workspace_path": str(office_latam_dir),
            "shared_paths": [str(shared_csv), str(shared_review), str(shared_glossary)],
            "sessions": [
                {
                    "id": "demo:office:latam",
                    "session_id": "office-latam-02",
                    "provider": "antigravity",
                    "path": str(s_off_2),
                    "title": "Antigravity · 巴西 10% 灰度对照组核对",
                    "turn_count": 5,
                    "updated_at": _iso_ago(hours=4, minutes=20),
                },
            ],
            "item_overrides": [
                {
                    "match": "巴西10pct灰度实验日志.md",
                    "starred": True,
                    "note": "追踪巴西 Android 10% 实验读数，当前净 ROI 1.18。",
                },
                {
                    "match": "旧版_拉美五国全量方案_v1.md",
                    "status": "superseded",
                    "note": "12-11 联合评审已推翻五国全量开放方案。",
                },
            ],
            "map_summary": "严控巴西 Android 10% 自动出价灰度样本，冻结墨西哥等其余四国放量。\n对照共享增量表于 12 月 18 日复核 D7 净留存。",
            "memories": [
                {
                    "match": "巴西10pct灰度实验日志.md",
                    "quote": "墨西哥、哥伦比亚、阿根廷、智利保持冻结",
                    "supersedes_content": "原计划 12 月中旬在拉美五国一次性切换自动出价全量放开。",
                    "content": "拉美仅保留巴西 Android 10% 流量灰度试跑，墨/哥/阿/智四国保持冻结。",
                    "pinned": True,
                },
            ],
            "activities": [
                {"command": "collect", "summary": "关联预算工作区共享指标并标废五国全量草案", "client": "Antigravity"},
            ],
        },
        {
            "key": "office_creative",
            "title": "Q4 增长策略 · 创意与渠道归因",
            "workspace_path": str(office_creative_dir),
            "shared_paths": [str(shared_csv), str(shared_review)],
            "sessions": [
                {
                    "id": "demo:office:creative",
                    "session_id": "office-creative-03",
                    "provider": "codex",
                    "path": str(s_off_3),
                    "title": "Codex · 预装 9 天归因剥离与菲律宾排查",
                    "turn_count": 5,
                    "updated_at": _iso_ago(hours=5, minutes=10),
                },
            ],
            "item_overrides": [
                {
                    "match": "预装归因隔离与素材衰退分析.md",
                    "starred": True,
                    "note": "解释菲律宾匹配率跌至 21% 的素材疲劳与回传双因。",
                },
            ],
            "map_summary": "隔离厂商 9 天预装自然归因干扰，定位菲律宾 21% 匹配率回传断层。\n冻结加价直至回传校验恢复且替换第 14 天疲劳素材。",
            "memories": [
                {
                    "match": "12-11_增长与预算评审纪要.md",
                    "quote": "菲律宾拉活匹配率跌至 21%（低于 25% 红线）期间冻结加价",
                    "content": "菲律宾拉活匹配率低于 25% 前禁止动出价，先修事件回传再轮换衰退素材。",
                    "pinned": True,
                },
            ],
            "activities": [
                {"command": "search", "summary": "同步共享增量表并隔离 9 天预装归因窗口", "client": "Codex"},
            ],
        },
        {
            "key": "study_causal",
            "title": "研究生课程 · 因果推断与大模型评测",
            "workspace_path": str(study_dir),
            "shared_paths": [],
            "sessions": [
                {
                    "id": "demo:study:agy",
                    "session_id": "study-rag-02",
                    "provider": "antigravity",
                    "path": str(s_study_agy),
                    "title": "Antigravity · 对齐导师 DOCX 反馈与 RAG 评测基准",
                    "turn_count": 6,
                    "updated_at": _iso_ago(hours=1, minutes=50),
                },
                {
                    "id": "demo:study:codex",
                    "session_id": "study-causal-01",
                    "provider": "codex",
                    "path": str(s_study_claude),
                    "title": "Codex · 汇编 5 份 PDF 讲义论文与 Geo CSV 数据",
                    "turn_count": 8,
                    "updated_at": _iso_ago(hours=8),
                },
            ],
            "item_overrides": [
                {
                    "match": "Abadie_2021_Synthetic_Control_Methods.pdf",
                    "starred": True,
                    "note": "合成控制法必读论文：凸包外推约束与安慰剂检验。",
                },
                {
                    "match": "LLM_Verifiable_Eval_Harness_2026.pdf",
                    "starred": True,
                    "note": "可验证引用准确率评测论文，支撑三指标硬门槛。",
                },
                {
                    "match": "导师评审修改意见.docx",
                    "starred": True,
                    "note": "第 8 周评审：废止主观 5 分打分，要求跨 PDF/CSV 核对。",
                },
                {
                    "match": "旧版_单模型主观打分方案_v1.md",
                    "status": "superseded",
                    "note": "已被可验证三指标（引用率/抗过时/拒答 F1）替代。",
                },
            ],
            "map_summary": "整理 17 份多格式课程资料（5 PDF / 6 MD / 2 DOCX / 2 CSV / 2 TXT），完成因果归因与可验证 RAG 期末实验。\n本周完成安慰剂检验复现与三指标自动化评测。",
            "memories": [
                {
                    "match": "LLM_评测指标_逐字锚点与拒答率.md",
                    "quote": "禁止引用过时草稿作为现行依据",
                    "supersedes_content": "早先仅采用单一 LLM-as-a-Judge 1–5 分制主观评价模型回答质量。",
                    "content": "改用可验证评测三指标（逐字引用精确率、过时草稿抑制率、缺失拒答校准 F1），淘汰单纯主观打分。",
                    "pinned": True,
                },
                {
                    "match": "Geo_Holdout_与边际响应曲线笔记.md",
                    "quote": "扩量前必须以区域对照（Geo Holdout）校验边际斜率",
                    "content": "严禁拿历史平均 CPA 外推策略上限，必须用 Geo Holdout 或合成控制法校验边际斜率与平行趋势。",
                    "pinned": True,
                },
                {
                    "match": "Synthethic_Control_推导与安慰剂检验.md",
                    "quote": "前驱拟合差的控制组样本",
                    "content": "Synthetic Control 安慰剂检验须先过滤前驱期拟合差的控制组样本，避免高 RMSE 放大假阳性。",
                    "pinned": False,
                },
            ],
            "activities": [
                {"command": "collect", "summary": "索引 17 份 PDF/DOCX/MD/CSV/TXT 课程材料与讲义", "client": "Codex"},
                {"command": "show", "summary": "交叉比对导师评审 DOCX 与 rag_benchmark_scores.csv", "client": "Antigravity"},
            ],
        },
        {
            "key": "life_tokyo_kyoto",
            "title": "生活 · 东京京都七日行",
            "workspace_path": str(life_dir),
            "shared_paths": [],
            "sessions": [
                {
                    "id": "demo:life:agy",
                    "session_id": "life-kyoto-02",
                    "provider": "antigravity",
                    "path": str(s_life_agy),
                    "title": "Antigravity · 核对东山住宿可退订节点与预算表",
                    "turn_count": 4,
                    "updated_at": _iso_ago(hours=1, minutes=20),
                },
                {
                    "id": "demo:life:claude",
                    "session_id": "life-travel-01",
                    "provider": "claude",
                    "path": str(s_life_claude),
                    "title": "Claude · 结合过敏禁忌梳理东京京都七日路线",
                    "turn_count": 6,
                    "updated_at": _iso_ago(hours=7, minutes=10),
                },
            ],
            "item_overrides": [
                {
                    "match": "家庭偏好与过敏禁忌.md",
                    "starred": True,
                    "note": "硬性禁忌：生贝类/生牡蛎过敏；每日最多 2 个片区且 9:30 后出门。",
                },
                {
                    "match": "京都与东京餐厅候选单.md",
                    "starred": True,
                    "note": "全熟食预约单：东山鳗鱼饭、荞麦面与青山咖啡店。",
                },
                {
                    "match": "旧版_特种兵打卡行程_v1.md",
                    "status": "superseded",
                    "note": "包含 06:30 早起与筑地生蚝拼盘，12-12 家庭讨论已否决。",
                },
            ],
            "map_summary": "在 ¥22,000 预算内安排 7 天东京—京都慢节奏自由行，严守同伴生食过敏与每日 2 片区红线。\n下一步预订新干线指定席与京都两家午市熟食餐厅。",
            "memories": [
                {
                    "match": "家庭偏好与过敏禁忌.md",
                    "quote": "同伴对生贝类与生牡蛎存在中度过敏",
                    "supersedes_content": "初版方案按每日 06:30 出发打卡 6 个景点并安排筑地生蚝早市拼盘。",
                    "content": "改为慢节奏每天最多 2 个片区、9:30 后出发，全程餐厅与早市彻底排除生贝类与生牡蛎。",
                    "pinned": True,
                },
                {
                    "match": "家庭偏好与过敏禁忌.md",
                    "quote": "京都三晚优先住在鸭川或东山步行圈内",
                    "content": "京都连住三晚锁定鸭川/东山步行圈町屋，减少跨区拖行李与早高峰折腾。",
                    "pinned": True,
                },
            ],
            "activities": [
                {"command": "collect", "summary": "标星家庭过敏禁忌并标废特种兵打卡草稿 v1", "client": "Claude"},
                {"command": "show", "summary": "核算 ANA NH962 确认单与七日预算明细表.csv", "client": "Antigravity"},
            ],
        },
    ]


def _build_en_scenarios(demo_root: Path) -> list[dict]:
    base = demo_root / "en"
    sess_dir = demo_root / ".mock_sessions" / "en"

    # 1. Dev (EN): Dedicated English workspace so PROJECT_MAP.md yields English timelines & next steps
    dev_ws = base / "contexts-desktop-app"
    _write_text(
        dev_ws / "PROJECT_MAP.md",
        """
# Contexts · macOS Desktop

## Project Goal
Deliver a lightweight macOS menu-bar companion so Codex, Gemini, and Antigravity hand off workspace goals, key decisions, and material history seamlessly via `ctxs`.

## Key Decisions
- Zero embedded LLM calls or full document viewers inside the app: external Agents own reasoning and sync curated state through `ctxs`.
- Separate the primary `NSPopover` into fast project overview cards and local secondary popovers for decisions, timelines, linked workspaces, and materials.
- Primary CLI command uses `ctxs` (with `ctx` kept as compatibility alias) and ephemeral clean-run flags across 15 supported Agent CLIs.

## Timeline
- Dec 11: Codex bootstrapped deterministic Python indexing core and initial SwiftUI menu-bar prototype.
- Dec 14: Antigravity shipped native Liquid Glass popovers, Metal shockwave feedback, and GitHub auto-updater.
- Dec 16: Gemini delivered softened scroll-edge feathering, `ctxs` migration, and 15-CLI ephemeral dispatch on `feat/soft-scroll-edge`.
- Dec 17: Antigravity merged the handoff CR, wired C-halo-v3 audio, and shipped bilingual 4-scenario Demo Mode.

## Next Steps
- Record interactive macOS menu-bar walkthrough clips in English and Chinese via right-click Demo Switch
- Publish bilingual screenshots across every website placeholder slot
""",
    )
    _write_text(
        dev_ws / "CODEBASE.md",
        """
# Contexts Desktop Codebase Architecture

- App bundles zero built-in LLM calls or full document readers: indexing, quote verification, and snapshot projection live in `contexts_core/`.
- `app/Services/ShockwaveSoundPlayer.swift` synchronizes `C-halo-v3.wav` playback with Metal ripple distortion events.
- `scripts/contexts_bridge.py` bridges SwiftUI views with deterministic store state and Demo Mode language switching.
""",
    )
    _write_text(
        dev_ws / "docs" / "CR_HANDOFF_feat-soft-scroll-edge.md",
        """
# Branch Handoff: feat/soft-scroll-edge (Gemini -> Antigravity)

- Softened scroll-edge feathering to a 24-stop eased gradient curve inside `MenuBarSurfaceStyle.swift`.
- Standardized command invocation around `ctxs`, avoiding built-in TUI slash-command collisions across terminal clients.
- Documented targeted post-run session cleanup for CLIs without native ephemeral flags (`agy`, `gemini`).
""",
    )
    _write_text(
        dev_ws / "docs" / "agent_cli_ephemeral_matrix.md",
        """
# Ephemeral Organize Matrix Across 15 Agent CLIs

- Native incognito/ephemeral flags: Codex (`--ephemeral`), Claude (`--no-session-persistence`), OpenCode, Qwen (`-p -y`), DeepSeek.
- Targeted post-run cleanup: Antigravity (`agy`) and Gemini CLI sessions older than trigger baseline are pruned cleanly after completion.
""",
    )
    _write_text(
        dev_ws / "Sources" / "ShockwaveSoundPlayer.swift",
        """
import AppKit

@MainActor
final class ShockwaveSoundPlayer {
    static let shared = ShockwaveSoundPlayer()
    func playSubtleHalo() {}
}
""",
    )
    s_dev_codex = _write_codex_session(
        sess_dir / "dev" / "01_codex_initial_prototype.jsonl",
        "dev-en-codex-01",
        str(dev_ws),
        [
            ("user", "Bootstrap the Contexts menu-bar prototype with deterministic Python indexing and three summary metrics."),
            ("assistant", "Completed deterministic checks in contexts_core/ and the initial NSPopover skeleton. Handing off UI polish to Antigravity."),
        ],
        _iso_ago(days=2, hours=5),
    )
    s_dev_agy_main = _write_agy_session(
        sess_dir / "dev" / "02_antigravity_builds_1_to_39.jsonl",
        [
            ("user", "Ship native Liquid Glass NSPopover interactions, Metal shockwaves, local secondary popovers, and GitHub auto-updates."),
            ("assistant", "Landed Builds 1-39 with SafeHosting re-entrancy guards, vertical feather masks, AppUpdateManager, and C-halo-v3 audio."),
        ],
        _iso_ago(hours=6),
    )
    s_dev_gemini = _write_pi_style_session(
        sess_dir / "dev" / "03_gemini_soft_scroll_edge.jsonl",
        "dev-en-gemini-03",
        str(dev_ws),
        [
            ("user", "Soften scroll-edge feathering on feat/soft-scroll-edge, migrate ctx to ctxs, and audit 15 Agent CLI ephemeral flags."),
            ("assistant", "Completed 24-stop scroll feathering, bin/ctxs migration, and CR_HANDOFF_feat-soft-scroll-edge.md for Antigravity."),
        ],
        _iso_ago(hours=2, minutes=15),
    )
    s_dev_agy_cr = _write_agy_session(
        sess_dir / "dev" / "04_antigravity_cr_and_build42.jsonl",
        [
            ("user", "Pick up Gemini's CR handoff, wire remaining vector icons, and deliver bilingual 4-scenario Demo Mode."),
            ("assistant", "Closed all CR items, wired OpenCode/DeepSeek/Qwen icons, and shipped Build 42 right-click ZH/EN Demo switching."),
        ],
        _iso_ago(minutes=25),
    )

    # 2. Office (EN): 3 linked workspaces sharing canonical English CSV & MD files
    office_strategy_dir = base / "office-growth-strategy"
    office_latam_dir = base / "office-latam-pilot"
    office_creative_dir = base / "office-creative-attribution"

    shared_csv = _write_text(
        office_strategy_dir / "Q4_Channel_Incrementality.csv",
        """
Region,Channel,Mode,Spend_USD,Reported_New_Users,Overlap_Rate,Net_New_Users,Net_ROI,Owner_Workspace
Brazil,Paid_Video,Pilot_10pct,142000,198000,0.58,83160,1.18,office-latam-pilot
Brazil,Search_Ads,Auto_Bid,310000,405000,0.55,182250,1.26,office-latam-pilot
Indonesia,Feed_Ads,Auto_Bid,265000,460000,0.41,271400,1.39,office-growth-strategy
Australia,Search_Ads,Auto_Bid,118000,64000,0.31,44160,1.44,office-creative-attribution
Philippines,Reactivation,Manual_Guard,86000,124000,0.34,81840,1.31,office-creative-attribution
""",
    )
    shared_review = _write_text(
        office_strategy_dir / "12-11_Growth_Budget_Review.md",
        """
# 2026-12-11 Joint Q4 Growth & Budget Review

> Participating Workspaces: Budget & Review · LATAM 10% Pilot · Creative & Attribution

## Shared Guardrails Across All 3 Workspaces
1. Cancel the 5-country LATAM rollout; keep only a 10% Android Auto-Bid pilot in Brazil.
2. Never sum raw platform installs across regions — settle strictly on deduplicated Net New Users.
3. Exclude 9-day OEM preload attribution windows from paid campaign incremental lift.
4. Freeze bid increases in the Philippines while reactivation match rate remains at 21% (below the 25% redline).
""",
    )
    shared_glossary = _write_text(
        office_strategy_dir / "Channel_Measurement_Glossary.md",
        """
# Unified Q4 Measurement Glossary (Shared Across Workspaces)

- Net New formula: `Net_New = Reported_Installs * (1 - Channel_Overlap_Rate)`.
- Pilot circuit breaker: any 7-day rolling Net ROI below 1.15 reverts automatically to manual bidding.
- Ownership split: raw LATAM pilot logs live in `office-latam-pilot`; executive budget allocation lives in `office-growth-strategy`.
""",
    )
    _write_text(
        office_strategy_dir / "PROJECT_MAP.md",
        """
# Q4 Growth · Budget & Review

## Project Goal
Reallocate Q4 spend under the "-8% Budget, +19% Net Active" mandate while keeping LATAM pilot risk capped.

## Key Decisions
- Replace raw CPI scaling with deduplicated Net New Users and Net ROI across all three workspaces.
- Shift surplus budget from high-overlap markets toward Indonesia and Australia incremental channels.

## Timeline
- Nov 20: Drafted initial full-region Q4 budget and 5-country LATAM expansion (Outdated).
- Dec 11: Joint 3-workspace review rejected full expansion and standardized Net New accounting.
- Dec 16: Synced week-1 Brazil pilot and creative attribution telemetry for the executive deck.

## Next Steps
- Consolidate Dec 18 D7 net retention numbers from the Brazil 10% pilot
- Confirm creative fatigue refresh dates for the Philippines reactivation queue
""",
    )
    _write_docx(
        office_strategy_dir / "Executive_Review_Outline.docx",
        "2026 Q4 Growth Strategy & Budget Review Outline",
        [
            "1. Headline Result: Achieved +19% Net Active growth while trimming total budget by 8%.",
            "2. Risk Contained: Capped LATAM auto-bidding to a 10% Brazil Android holdout pilot.",
            "3. Linked Governance: Budget, LATAM pilot, and creative attribution share canonical incrementality CSV and review rules.",
        ],
    )
    _write_text(
        office_strategy_dir / "Legacy_CPI_Metric_v1.md",
        """
# Legacy Raw Platform CPI Metric v1 (Marked Incorrect)

- Early scorecard summed raw ad-network installs directly without subtracting 58% cross-channel overlap or OEM preloads.
""",
    )
    _write_text(
        office_latam_dir / "PROJECT_MAP.md",
        """
# Q4 Growth · LATAM 10% Pilot

## Project Goal
Monitor the Brazil Android 10% Auto-Bid holdout while keeping Mexico, Colombia, Argentina, and Chile frozen.

## Key Decisions
- Trigger automatic fallback to manual bidding if 7-day rolling Net ROI drops below 1.15.
- Evaluate Brazil 58% channel overlap strictly against `office-growth-strategy` deduplicated incrementality tables.

## Timeline
- Dec 01: Prepared 5-country LATAM rollout configuration (Superseded Dec 11).
- Dec 11: Narrowed scope to Brazil Android 10% pilot after joint budget review.

## Next Steps
- Publish Dec 18 Brazil D7 retention and deduplicated CPA readout
""",
    )
    _write_text(
        office_latam_dir / "Brazil_10pct_Pilot_Log.md",
        """
# Brazil Android 10% Pilot Field Log

- Window: 7-day holdout starting Dec 11 against manual-bid control cohorts.
- Current telemetry: 58% Paid Video overlap rate, 83,160 Net New Users, 1.18 Net ROI (above 1.15 floor).
- Freeze rule: keep Mexico, Colombia, Argentina, and Chile paused until Brazil statistical power clears review.
""",
    )
    _write_text(
        office_latam_dir / "Legacy_LATAM_5Country_Plan_v1.md",
        """
# Legacy 5-Country LATAM Full Auto-Bid Plan v1 (Outdated)

- Originally proposed enabling Auto-Bid across Brazil, Mexico, Colombia, Argentina, and Chile in mid-December; formally superseded on Dec 11.
""",
    )
    _write_text(
        office_creative_dir / "PROJECT_MAP.md",
        """
# Q4 Growth · Creative & Attribution

## Project Goal
Isolate 9-day OEM preload attribution contamination and resolve the Philippines reactivation match-rate drop.

## Key Decisions
- Carve out 9-day preload traffic separately so OEM organic clicks never inflate paid lift.
- Block bid hikes in the Philippines while match rate sits at 21% (<25% floor) until postback telemetry recovers.

## Timeline
- Dec 09: Flagged Philippines match-rate drop from 27% to 21%.
- Dec 14: Quantified 14-day video creative fatigue curve alongside shared incrementality baselines.

## Next Steps
- Replay Philippines postback events and rotate fresh creative variants into control cohorts
""",
    )
    _write_text(
        office_creative_dir / "Preload_Isolation_and_Creative_Fatigue.md",
        """
# 9-Day Preload Isolation & Creative Fatigue Analysis

- OEM 9-day attribution windows in Indonesia and Australia absorb organic search clicks and must be excluded from paid ROI.
- Top-performing video hooks in the Philippines suffer a 38% CTR decay after day 14, compounding the postback drop to 21%.
""",
    )
    s_off_1 = _write_codex_session(
        sess_dir / "office" / "budget_okr.jsonl",
        "office-en-budget-01",
        str(office_strategy_dir),
        [
            ("user", "Draft the Q4 OKR review from the Dec 11 budget notes and shared incrementality table."),
            ("assistant", "Aligned all 3 linked workspaces: LATAM narrowed to Brazil 10% pilot and totals reported strictly in deduplicated Net New Users."),
        ],
        _iso_ago(hours=3, minutes=40),
    )
    s_off_2 = _write_agy_session(
        sess_dir / "office" / "latam_pilot.jsonl",
        [
            ("user", "Verify Brazil 10% pilot telemetry against the shared Net ROI floor and deprecation notes."),
            ("assistant", "Linked shared incrementality metrics, confirmed 1.18 Net ROI, and flagged the 5-country v1 rollout outdated."),
        ],
        _iso_ago(hours=4, minutes=20),
    )
    s_off_3 = _write_codex_session(
        sess_dir / "office" / "creative_attr.jsonl",
        "office-en-creative-03",
        str(office_creative_dir),
        [
            ("user", "Separate the 9-day OEM preload window and diagnose the 21% Philippines match-rate alert."),
            ("assistant", "Isolated preload traffic and locked bid freeze until event postbacks recover past the 25% redline."),
        ],
        _iso_ago(hours=5, minutes=10),
    )

    # 3. Study (EN): 17 heterogeneous files
    study_dir = base / "study-causal-llm"
    _write_text(
        study_dir / "PROJECT_MAP.md",
        """
# Grad Seminar · Causal ML & LLM Eval

## Project Goal
Connect MAIB7009 causal attribution and geo-holdout experiment design with MAIB7011 verifiable citation-grounded RAG evaluation before finals.

## Key Decisions
- Reject extrapolating historical average CPA curves; validate scaling headroom with Geo Holdouts or Synthetic Control parallel trends.
- Replace subjective single LLM-as-a-Judge scores with a three-metric verifiable floor: Citation Precision, Stale Suppression, and Calibrated Abstention.

## Timeline
- Nov 10: Imported Abadie (2021) Synthetic Control paper, DID slides, and holdout CSV datasets.
- Nov 28: Advisor review rejected 5-point subjective grading in favor of verifiable citation metrics.
- Dec 15: Consolidated all 17 multi-format course files (5 PDF, 6 MD, 2 DOCX, 2 CSV, 2 TXT).

## Next Steps
- Replicate Abadie (2021) in-space placebo checks alongside Geo Holdout variance tables
- Run the 20-prompt distractor benchmark for verifiable citation regression
""",
    )
    _write_pdf(
        study_dir / "Syllabus_MAIB7009_Causal_ML_2026.pdf",
        "MAIB7009 Causal Inference and Decision Science Syllabus 2026",
        [
            [
                "MAIB7009 & MAIB7011 Integrated Study Pack (2026)",
                "Instructor: Prof. Lin | Modules: Causal Attribution, Synthetic Control, Verifiable RAG",
                "Core Grading Split: 40% Empirical Replication, 35% Verifiable Eval Harness, 25% Defense",
                "Required Readings: Abadie 2021 JEL; Imbens & Rubin Ch.18-21; RAGAS vs Citation Verification",
            ],
            [
                "Weekly Lab Milestones:",
                "Week 3: Difference-in-Differences and Parallel Trends Diagnostics (lecture03 PDF)",
                "Week 7: Geo Holdout Experiment Power Calculation and Shadow Prices (lecture07 PDF)",
                "Week 10: Adversarial Context Distractor Stress Testing on Long PDF + Markdown Corpora",
            ],
        ],
    )
    _write_pdf(
        study_dir / "papers" / "Abadie_2021_Synthetic_Control_Methods.pdf",
        "Using Synthetic Controls: Feasibility, Data Requirements, and Methodological Aspects",
        [
            [
                "Abadie (2021) - Journal of Economic Literature Reading Summary",
                "Key idea: Construct a convex weighted combination of donor pool units matching",
                "pre-intervention outcomes and covariates when a single treated unit lacks an exact twin.",
                "In-space placebo tests shift intervention to every untreated unit to compute p-values.",
            ],
            [
                "Practical Guardrails highlighted in Seminar:",
                "1. Never extrapolate outside the convex hull of donor predictors.",
                "2. Long pre-treatment period reduces interpolation bias across unobserved shocks.",
                "3. Cross-check RMSE ratios between post-period and pre-period gaps before claiming lift.",
            ],
        ],
    )
    _write_pdf(
        study_dir / "papers" / "LLM_Verifiable_Eval_Harness_2026.pdf",
        "Verifiable Evaluation Harness for Citation-Grounded Assistants",
        [
            [
                "Benchmark Design: Exact Locator Fidelity Under Noisy Contexts",
                "Pure subjective LLM-as-a-Judge scores miss subtle hallucinated numbers and stale drafts.",
                "Every claim in assistant output must resolve to a verbatim quote and page/section locator.",
            ],
            [
                "Failure Taxonomy (Tracked in rag_benchmark_scores.csv):",
                "- Stale Citation Error: quoting a superseded draft labeled outdated.",
                "- Locator Drift: citing page 4 content under a page 1 label.",
                "- Uncalibrated Abstention: guessing when answerable evidence was removed.",
            ],
        ],
    )
    _write_pdf(
        study_dir / "slides" / "Lecture03_DID_and_Parallel_Trends.pdf",
        "Lecture 03: Difference-in-Differences and Event Study Pre-Trends",
        [
            [
                "Lecture 03 Slide Deck Notes: Two-Way Fixed Effects & Staggered Rollouts",
                "Parallel trends assumption is untestable post-treatment; inspect lead coefficients carefully.",
                "Callaway & Sant'Anna estimator avoids forbidden negative weighting with heterogeneous timing.",
            ],
            [
                "Common Pitfall in Marketing Experiments:",
                "Spillover across adjacent regions violates SUTVA unless clusters are geographically buffered.",
            ],
        ],
    )
    _write_pdf(
        study_dir / "slides" / "Lecture07_Geo_Holdout_Experiments.pdf",
        "Lecture 07: Geo Holdout Design & Marginal Response Curves",
        [
            [
                "Lecture 07: Why Historical Average CPA Misleads Budget Scaling",
                "Average CPA reflects infra-marginal users; scaling spend encounters diminishing marginal returns.",
                "Geo holdouts isolate incremental lift per dollar and reveal the binding budget shadow price.",
            ],
        ],
    )
    _write_docx(
        study_dir / "drafts" / "Midterm_Research_Proposal_Draft.docx",
        "Midterm Proposal: Causal Attribution and Verifiable Eval",
        [
            "Research Question 1: Stability of Synthetic Control vs Geo Holdout incremental lift under budget caps.",
            "Research Question 2: Preventing assistants from citing outdated drafts inside noisy PDF/DOCX/MD folders.",
            "Finding: Enforce status separation (Valid vs Outdated) and verbatim quote locators.",
        ],
    )
    _write_docx(
        study_dir / "drafts" / "Advisor_Week08_Feedback.docx",
        "Advisor Week 8 Written Review & Required Revisions",
        [
            "1. Drop sections relying solely on subjective 1-5 LLM scores; adopt citation precision and abstention metrics.",
            "2. Cross-validate slide PDF equations directly against experimental CSV readouts.",
        ],
    )
    _write_text(
        study_dir / "notes" / "Synthetic_Control_Placebo_Notes.md",
        """
# Synthetic Control Weights & In-Space Placebo Checks

- Weight vector `W*` must stay non-negative and sum to 1 (convex hull guardrail) to prevent extrapolation bias.
- Filter poorly fitted control units before computing placebo RMSE ratios so pre-treatment noise does not inflate false positives.
""",
    )
    _write_text(
        study_dir / "notes" / "Geo_Holdout_Marginal_Curves.md",
        """
# Geo Holdout & Marginal Response Curve Notes

- Before scaling spend, validate marginal slope with regional Geo Holdouts rather than extrapolating historical average CPA.
- Binding budget slices expose the highest shadow price; shift incremental budget toward regions above threshold lift.
""",
    )
    _write_text(
        study_dir / "notes" / "LLM_Eval_Verbatim_Citation_Rubric.md",
        """
# Three-Metric Verifiable LLM Eval Floor

1. **Citation Precision**: numeric claims and clauses must resolve back to verbatim quotes and section locators.
2. **Stale Suppression**: never cite superseded outdated drafts as active policy when newer revisions exist.
3. **Abstention Calibration**: abstain explicitly when redacted or deleted evidence leaves a question unanswerable.
""",
    )
    _write_text(
        study_dir / "notes" / "Lab01_Dual_Channel_Shadow_Price.md",
        """
# Lab 01: Dual-Channel Budget Shadow Price Derivation

- Under KKT optimality, marginal net return per dollar equalizes across channels before any reallocation gap closes.
""",
    )
    _write_text(
        study_dir / "notes" / "Legacy_Subjective_Rubric_v1.md",
        """
# Legacy Rubric: Subjective Single 1-5 LLM-as-a-Judge Score (Outdated)

- Initial rubric scored assistant responses from 1 to 5 without checking citations; rejected during Week 8 advisor review.
""",
    )
    _write_text(
        study_dir / "data" / "geo_holdout_results.csv",
        """
Cluster_ID,Group,Pre_RMSEP,Spend_Delta_Pct,Incremental_Users,Marginal_CPI,Geo_PValue
North_A,Treatment,0.018,+15%,4120,2.84,0.021
North_B,Control,0.019,0%,0,0.00,1.000
South_A,Treatment,0.022,+25%,5310,3.62,0.034
West_C,Control,0.021,0%,0,0.00,1.000
""",
    )
    _write_text(
        study_dir / "data" / "rag_benchmark_scores.csv",
        """
Model_Run,Corpus_Format_Mix,Citation_Precision,Stale_Leak_Rate,Abstention_F1,Notes
Baseline_No_Contexts,PDF+DOCX+MD+CSV,0.61,0.29,0.52,Leaked legacy v1 rubric and wrong page locators
With_Contexts_ctxs,PDF+DOCX+MD+CSV,0.94,0.02,0.89,Filtered via INDEX and outdated flags
""",
    )
    _write_text(
        study_dir / "transcripts" / "Week06_Seminar_Transcript.txt",
        """
[00:04:12] Prof. Lin: Remember, historical average CPA confuses average with marginal efficiency.
[00:11:35] TA Chen: Check Lecture 07 slides against geo_holdout_results.csv before writing section 3.
[00:24:08] Student: Adding stale drafts into the study folder tests whether the agent catches outdated assumptions.
""",
    )
    _write_text(
        study_dir / "transcripts" / "Week09_Office_Hour_QNA.txt",
        """
[00:02:18] Prof. Lin: Split your benchmark into three explicit assertions: verbatim quote check, stale suppression, and calibrated abstention.
[00:09:44] Student: Got it, we have 5 PDFs, 2 Word drafts, 6 markdown notes, 2 CSVs, and 2 transcripts in one folder.
""",
    )
    s_study_codex = _write_codex_session(
        sess_dir / "study" / "01_causal_synth_review.jsonl",
        "study-en-causal-01",
        str(study_dir),
        [
            ("user", "Synthesize the Syllabus, Abadie 2021 PDF, and Lecture 03/07 slides against the geo holdout CSV."),
            ("assistant", "Indexed 5 PDFs, 2 DOCX drafts, 6 Markdown notes, and experimental CSVs; anchored Geo Holdout marginal slope verification."),
        ],
        _iso_ago(hours=8),
    )
    s_study_agy = _write_agy_session(
        sess_dir / "study" / "02_rag_eval_harness.jsonl",
        [
            ("user", "Align Advisor Week 8 DOCX feedback and Week 9 QNA notes with the verifiable RAG evaluation floor."),
            ("assistant", "Locked the 3 verifiable eval assertions, flagged Legacy_Subjective_Rubric_v1.md outdated, and raised Citation Precision to 0.94."),
        ],
        _iso_ago(hours=1, minutes=50),
    )

    # 4. Life (EN): Personal travel planning & constraints
    life_dir = base / "life-tokyo-kyoto"
    _write_text(
        life_dir / "PROJECT_MAP.md",
        """
# Life · 7-Day Tokyo & Kyoto Trip

## Project Goal
Plan a relaxed 7-day spring break trip across Tokyo and Kyoto within $3,100 total while avoiding shellfish allergens and rushed sightseeing.

## Key Decisions
- Replace the 6-stops-a-day packed v1 draft with at most 2 neighborhoods per day and mornings starting no earlier than 09:30.
- Exclude all raw shellfish and raw oyster bars from every itinerary option due to travel companion allergy.
- Stay all 3 Kyoto nights in one Higashiyama / Kamogawa walkable machiya to skip hotel-hopping.

## Timeline
- Dec 05: Drafted high-density packed itinerary v1 (Outdated).
- Dec 12: Added companion allergy constraints and settled on slow pace + Higashiyama base.
- Dec 16: Reserved ANA NH962 round-trip flights and refundable 3-night Kyoto machiya suite.

## Next Steps
- Book Tokyo-Kyoto Nozomi Shinkansen Seat E (Mt. Fuji window side)
- Reserve two cooked-only lunch slots from the Kyoto dining shortlist
""",
    )
    _write_text(
        life_dir / "Travel_Preferences_and_Allergies.md",
        """
# Family Travel Preferences & Allergy Guardrails

- **Allergy Redline**: Travel companion has a moderate allergy to raw shellfish and raw oysters — never book oyster bars or raw seafood platters.
- **Daily Pace**: Start mornings after 09:30, cap each day at 2 neighborhoods max, and leave 90 minutes each afternoon for coffee or galleries.
- **Lodging Base**: Book 3 consecutive Kyoto nights inside the Kamogawa / Higashiyama walking zone; pick Aoyama or Daikanyama in Tokyo.
""",
    )
    _write_text(
        life_dir / "Tokyo_Kyoto_Dining_Shortlist.md",
        """
# Cooked Dining Shortlist (Allergen-Safe Verified)

1. Kyoto · Higashiyama Charcoal Unagi & Yuba Kaiseki (reserve lunch 14 days ahead; zero raw shellfish).
2. Kyoto · Demachiyanagi Handmade Soba & Roasted Hojicha Cafe (hot broth sets).
3. Tokyo · Aoyama Specialty Coffee Roastery & Yoshoku Omurice near Omotesando.
""",
    )
    _write_text(
        life_dir / "Legacy_Packed_Itinerary_v1.md",
        """
# Legacy Packed 5-Day Blitz Itinerary v1 (Outdated)

- Departed 06:30 daily across 6 checkpoints including Tsukiji raw oyster breakfast tastings; vetoed during Dec 12 family review.
""",
    )
    _write_pdf(
        life_dir / "Flight_Hotel_Confirmation_NH962.pdf",
        "ANA NH962 & Kyoto Machiya Booking Confirmation",
        [
            [
                "Itinerary Confirmation Ref: TYO-KYO-2027-SPRING",
                "Outbound: ANA NH962 | PVG 09:50 -> HND 13:45 | 2 Adults",
                "Kyoto Stay: Higashiyama Machiya Suite (3 Nights, Free Cancellation Until T-7)",
                "Shinkansen Note: Book Tokyo -> Kyoto Nozomi Seat E for Mt. Fuji View",
            ],
            [
                "Dietary & Pace Safeguard:",
                "No raw shellfish / raw oysters in any group dining reservation.",
                "Daily cap: maximum 2 districts per day, morning departure after 09:30.",
            ],
        ],
    )
    _write_text(
        life_dir / "Trip_Budget_Tracker.csv",
        """
Category,Item,Booked_Status,Estimated_USD,Notes
Flight,ANA_NH962_RoundTrip_x2,Reserved,1210,Includes two 23kg checked bags
Hotel,Higashiyama_Machiya_3N,FreeCancel,760,Three consecutive nights near Kamogawa
Hotel,Tokyo_Aoyama_3N,Shortlisted,550,Walkable to Ginza Line and Omotesando
Transit,Shinkansen_And_IC_Cards,Planned,205,Round-trip Nozomi reserved seats
Dining,Cooked_Dining_And_Cafes,Planned,215,Raw shellfish and oyster spots excluded
""",
    )
    s_life_claude = _write_codex_session(
        sess_dir / "life" / "01_travel_preferences.jsonl",
        "life-en-claude-01",
        str(life_dir),
        [
            ("user", "Plan our relaxed Tokyo-Kyoto week around companion allergies and our ANA flight confirmation."),
            ("assistant", "Deprecated the 6-stop blitz draft v1, capped pace to 2 districts after 09:30, and filtered out raw shellfish venues."),
        ],
        _iso_ago(hours=7, minutes=10),
    )
    s_life_agy = _write_agy_session(
        sess_dir / "life" / "02_kyoto_dining_budget.jsonl",
        [
            ("user", "Reconcile Trip_Budget_Tracker.csv with refundable Higashiyama lodging dates and dining shortlist."),
            ("assistant", "Total tracks at $2,940 inside the $3,100 cap; added Seat E Shinkansen and cooked kaiseki booking to next steps."),
        ],
        _iso_ago(hours=1, minutes=20),
    )

    return [
        {
            "key": "dev_contexts",
            "title": "Contexts · macOS Desktop",
            "workspace_path": str(dev_ws),
            "shared_paths": [
                str(dev_ws / "PROJECT_MAP.md"),
                str(dev_ws / "CODEBASE.md"),
                str(dev_ws / "docs" / "CR_HANDOFF_feat-soft-scroll-edge.md"),
                str(dev_ws / "docs" / "agent_cli_ephemeral_matrix.md"),
            ],
            "sessions": [
                {
                    "id": "demo:en:dev:antigravity_cr",
                    "session_id": "antigravity-cr-build42",
                    "provider": "antigravity",
                    "path": str(s_dev_agy_cr),
                    "title": "Antigravity · CR Closure & Build 42 Demo Mode",
                    "turn_count": 6,
                    "updated_at": _iso_ago(minutes=25),
                },
                {
                    "id": "demo:en:dev:gemini_edge",
                    "session_id": "gemini-soft-scroll-edge",
                    "provider": "gemini",
                    "path": str(s_dev_gemini),
                    "title": "Gemini · feat/soft-scroll-edge & 15-CLI Audit",
                    "turn_count": 8,
                    "updated_at": _iso_ago(hours=2, minutes=15),
                },
                {
                    "id": "demo:en:dev:antigravity_core",
                    "session_id": "antigravity-native-menubar",
                    "provider": "antigravity",
                    "path": str(s_dev_agy_main),
                    "title": "Antigravity · Liquid Glass Popover & Shockwaves",
                    "turn_count": 24,
                    "updated_at": _iso_ago(hours=6),
                },
                {
                    "id": "demo:en:dev:codex_proto",
                    "session_id": "codex-initial-prototype",
                    "provider": "codex",
                    "path": str(s_dev_codex),
                    "title": "Codex · Deterministic Index & Initial Prototype",
                    "turn_count": 10,
                    "updated_at": _iso_ago(days=2, hours=5),
                },
            ],
            "item_overrides": [
                {
                    "match": "PROJECT_MAP.md",
                    "starred": True,
                    "note": "Shared decision spine across Codex, Gemini, and Antigravity handoffs.",
                },
                {
                    "match": "CR_HANDOFF_feat-soft-scroll-edge.md",
                    "starred": True,
                    "note": "Gemini handoff brief covering scroll feathering, ctxs migration, and ephemeral CLI matrix.",
                },
            ],
            "map_summary": "Ship a lightweight macOS menu-bar companion so Codex, Gemini, and Antigravity hand off project state cleanly via PROJECT_MAP and ctxs.\nNext: capture bilingual website walkthrough clips and screenshots.",
            "memories": [
                {
                    "match": "CODEBASE.md",
                    "quote": "App bundles zero built-in LLM calls or full document readers",
                    "supersedes_content": "Early desktop prototype used a heavy 3-column window with built-in Markdown/PDF/DOCX viewers.",
                    "content": "Shifted to a native menu-bar NSPopover with zero built-in LLM calls or readers — external Agents sync context silently via ctxs.",
                    "pinned": True,
                },
                {
                    "match": "CR_HANDOFF_feat-soft-scroll-edge.md",
                    "quote": "avoiding built-in TUI slash-command collisions",
                    "content": "Primary CLI migrated to ctxs (keeping ctx as alias) to avoid built-in TUI slash-command collisions across clients.",
                    "pinned": True,
                },
                {
                    "match": "CR_HANDOFF_feat-soft-scroll-edge.md",
                    "quote": "targeted post-run session cleanup",
                    "content": "One-click Organize uses native incognito flags where available and runs targeted post-run cleanup for agy and gemini.",
                    "pinned": False,
                },
            ],
            "activities": [
                {"command": "show", "summary": "Codex established deterministic indexing and initial menu-bar spec", "client": "Codex"},
                {"command": "collect", "summary": "Antigravity shipped Liquid Glass Builds 1-39 & GitHub updater", "client": "Antigravity"},
                {"command": "collect", "summary": "Gemini handed off feat/soft-scroll-edge & ctxs migration", "client": "Gemini"},
                {"command": "search", "summary": "Antigravity closed CR & shipped Build 42 bilingual Demo Mode", "client": "Antigravity"},
            ],
        },
        {
            "key": "office_strategy",
            "title": "Q4 Growth · Budget & Review",
            "workspace_path": str(office_strategy_dir),
            "shared_paths": [str(shared_csv), str(shared_review), str(shared_glossary)],
            "sessions": [
                {
                    "id": "demo:en:office:budget",
                    "session_id": "office-budget-01",
                    "provider": "codex",
                    "path": str(s_off_1),
                    "title": "Codex · Q4 Budget Pool & Cross-Workspace Net New Rules",
                    "turn_count": 7,
                    "updated_at": _iso_ago(hours=3, minutes=40),
                },
            ],
            "item_overrides": [
                {
                    "match": "12-11_Growth_Budget_Review.md",
                    "starred": True,
                    "note": "Binding Dec 11 budget and LATAM pilot guardrails shared across all 3 workspaces.",
                },
                {
                    "match": "Q4_Channel_Incrementality.csv",
                    "starred": True,
                    "note": "Canonical incrementality baseline linked across Budget, LATAM Pilot, and Creative.",
                },
                {
                    "match": "Legacy_CPI_Metric_v1.md",
                    "status": "incorrect",
                    "note": "Ignores 58% overlap and OEM preloads — marked incorrect.",
                },
            ],
            "map_summary": "Reallocate Q4 spend across three linked workspaces under the -8% budget / +19% Net Active mandate.\nCompile Dec 18 D7 retention readout for executive sign-off.",
            "memories": [
                {
                    "match": "12-11_Growth_Budget_Review.md",
                    "quote": "settle strictly on deduplicated Net New Users",
                    "supersedes_content": "Earlier Q4 scorecards summed raw network-reported installs and blended CPI across regions.",
                    "content": "Retire raw CPI summation; all three growth workspaces report strictly on deduplicated Net New Users.",
                    "pinned": True,
                },
                {
                    "match": "Channel_Measurement_Glossary.md",
                    "quote": "any 7-day rolling Net ROI below 1.15 reverts automatically to manual bidding",
                    "content": "Budget and LATAM pilot share a 1.15 rolling Net ROI stop-loss that auto-reverts to manual bids.",
                    "pinned": True,
                },
            ],
            "activities": [
                {"command": "show", "summary": "Synced shared incrementality table and Dec 11 guardrails across 3 workspaces", "client": "Codex"},
                {"command": "search", "summary": "Verified Executive_Review_Outline.docx matches LATAM pilot figures", "client": "Antigravity"},
            ],
        },
        {
            "key": "office_latam",
            "title": "Q4 Growth · LATAM 10% Pilot",
            "workspace_path": str(office_latam_dir),
            "shared_paths": [str(shared_csv), str(shared_review), str(shared_glossary)],
            "sessions": [
                {
                    "id": "demo:en:office:latam",
                    "session_id": "office-latam-02",
                    "provider": "antigravity",
                    "path": str(s_off_2),
                    "title": "Antigravity · Brazil 10% Holdout Verification",
                    "turn_count": 5,
                    "updated_at": _iso_ago(hours=4, minutes=20),
                },
            ],
            "item_overrides": [
                {
                    "match": "Brazil_10pct_Pilot_Log.md",
                    "starred": True,
                    "note": "Tracks Brazil Android 10% cohort; currently holding 1.18 Net ROI.",
                },
                {
                    "match": "Legacy_LATAM_5Country_Plan_v1.md",
                    "status": "superseded",
                    "note": "Overturned by the Dec 11 joint review.",
                },
            ],
            "map_summary": "Run the 10% Brazil Android Auto-Bid pilot under strict ROI circuit breakers while freezing 4 neighboring markets.\nDeliver Dec 18 D7 cohort check against the shared CSV.",
            "memories": [
                {
                    "match": "Brazil_10pct_Pilot_Log.md",
                    "quote": "keep Mexico, Colombia, Argentina, and Chile paused",
                    "supersedes_content": "Original plan rolled out full Auto-Bid simultaneously across 5 LATAM countries.",
                    "content": "Limit LATAM Auto-Bid to a 10% Brazil Android holdout; keep Mexico, Colombia, Argentina, and Chile paused.",
                    "pinned": True,
                },
            ],
            "activities": [
                {"command": "collect", "summary": "Linked shared incrementality baseline and flagged 5-country v1 plan outdated", "client": "Antigravity"},
            ],
        },
        {
            "key": "office_creative",
            "title": "Q4 Growth · Creative & Attribution",
            "workspace_path": str(office_creative_dir),
            "shared_paths": [str(shared_csv), str(shared_review)],
            "sessions": [
                {
                    "id": "demo:en:office:creative",
                    "session_id": "office-creative-03",
                    "provider": "codex",
                    "path": str(s_off_3),
                    "title": "Codex · Preload Isolation & Philippines Drop Debug",
                    "turn_count": 5,
                    "updated_at": _iso_ago(hours=5, minutes=10),
                },
            ],
            "item_overrides": [
                {
                    "match": "Preload_Isolation_and_Creative_Fatigue.md",
                    "starred": True,
                    "note": "Explains 21% Philippines match rate via postback loss and day-14 video decay.",
                },
            ],
            "map_summary": "Carve out 9-day OEM preload clicks and isolate the Philippines 21% reactivation postback drop.\nHold bids flat until telemetry clears 25% and fresh creative rotates in.",
            "memories": [
                {
                    "match": "12-11_Growth_Budget_Review.md",
                    "quote": "match rate remains at 21% (below the 25% redline)",
                    "content": "Freeze Philippines reactivation bid increases whenever match rate drops below the 25% floor.",
                    "pinned": True,
                },
            ],
            "activities": [
                {"command": "search", "summary": "Synced shared CSV baseline and isolated 9-day OEM preload window", "client": "Codex"},
            ],
        },
        {
            "key": "study_causal",
            "title": "Grad Seminar · Causal ML & LLM Eval",
            "workspace_path": str(study_dir),
            "shared_paths": [],
            "sessions": [
                {
                    "id": "demo:en:study:agy",
                    "session_id": "study-rag-02",
                    "provider": "antigravity",
                    "path": str(s_study_agy),
                    "title": "Antigravity · Advisor DOCX Revisions & Verifiable Eval Floor",
                    "turn_count": 6,
                    "updated_at": _iso_ago(hours=1, minutes=50),
                },
                {
                    "id": "demo:en:study:codex",
                    "session_id": "study-causal-01",
                    "provider": "codex",
                    "path": str(s_study_codex),
                    "title": "Codex · Consolidating 5 PDFs, Lectures & Holdout CSVs",
                    "turn_count": 8,
                    "updated_at": _iso_ago(hours=8),
                },
            ],
            "item_overrides": [
                {
                    "match": "Abadie_2021_Synthetic_Control_Methods.pdf",
                    "starred": True,
                    "note": "Core Synthetic Control reading: convex hull guardrails and placebo p-values.",
                },
                {
                    "match": "LLM_Verifiable_Eval_Harness_2026.pdf",
                    "starred": True,
                    "note": "Defines verbatim quote fidelity and stale citation failure taxonomy.",
                },
                {
                    "match": "Advisor_Week08_Feedback.docx",
                    "starred": True,
                    "note": "Week 8 critique: drop subjective 1-5 scores and cross-check CSV data.",
                },
                {
                    "match": "Legacy_Subjective_Rubric_v1.md",
                    "status": "superseded",
                    "note": "Replaced by Citation Precision, Stale Suppression, and Abstention F1.",
                },
            ],
            "map_summary": "Synthesize 17 mixed-format course files (5 PDF / 6 MD / 2 DOCX / 2 CSV / 2 TXT) for causal replication and verifiable RAG grading.\nFinish placebo checks and 20-prompt distractor benchmark this week.",
            "memories": [
                {
                    "match": "LLM_Eval_Verbatim_Citation_Rubric.md",
                    "quote": "never cite superseded outdated drafts as active policy",
                    "supersedes_content": "Earlier benchmark draft scored answers solely with a 1-5 LLM-as-a-Judge rubric.",
                    "content": "Enforce three verifiable eval gates (Citation Precision, Stale Suppression, Abstention F1) instead of subjective 1-5 scores.",
                    "pinned": True,
                },
                {
                    "match": "Geo_Holdout_Marginal_Curves.md",
                    "quote": "rather than extrapolating historical average CPA",
                    "content": "Verify budget scaling headroom with Geo Holdout marginal slopes rather than historical average CPA.",
                    "pinned": True,
                },
                {
                    "match": "Synthetic_Control_Placebo_Notes.md",
                    "quote": "Filter poorly fitted control units before computing placebo RMSE ratios",
                    "content": "Discard poor pre-period control fits before running Synthetic Control in-space placebo ratios.",
                    "pinned": False,
                },
            ],
            "activities": [
                {"command": "collect", "summary": "Indexed 17 PDF, DOCX, Markdown, CSV, and TXT seminar materials", "client": "Codex"},
                {"command": "show", "summary": "Cross-checked Advisor_Week08_Feedback.docx with rag_benchmark_scores.csv", "client": "Antigravity"},
            ],
        },
        {
            "key": "life_tokyo_kyoto",
            "title": "Life · 7-Day Tokyo & Kyoto Trip",
            "workspace_path": str(life_dir),
            "shared_paths": [],
            "sessions": [
                {
                    "id": "demo:en:life:agy",
                    "session_id": "life-kyoto-02",
                    "provider": "antigravity",
                    "path": str(s_life_agy),
                    "title": "Antigravity · Kyoto Cancel Window & Budget Reconciliation",
                    "turn_count": 4,
                    "updated_at": _iso_ago(hours=1, minutes=20),
                },
                {
                    "id": "demo:en:life:claude",
                    "session_id": "life-travel-01",
                    "provider": "claude",
                    "path": str(s_life_claude),
                    "title": "Claude · Slow-Pace Tokyo/Kyoto Plan & Allergy Screening",
                    "turn_count": 6,
                    "updated_at": _iso_ago(hours=7, minutes=10),
                },
            ],
            "item_overrides": [
                {
                    "match": "Travel_Preferences_and_Allergies.md",
                    "starred": True,
                    "note": "Hard constraints: raw shellfish/oyster allergy, 2 districts/day max, start after 09:30.",
                },
                {
                    "match": "Tokyo_Kyoto_Dining_Shortlist.md",
                    "starred": True,
                    "note": "Cooked-only shortlist: Higashiyama charcoal unagi, hot soba, and Aoyama cafes.",
                },
                {
                    "match": "Legacy_Packed_Itinerary_v1.md",
                    "status": "superseded",
                    "note": "Included 06:30 starts and Tsukiji raw oyster tastings — vetoed Dec 12.",
                },
            ],
            "map_summary": "Keep our 7-day Tokyo & Kyoto spring trip under $3,100 with zero raw shellfish and a relaxed 2-district daily cap.\nNext: book Nozomi Seat E and two cooked Kyoto lunch slots.",
            "memories": [
                {
                    "match": "Travel_Preferences_and_Allergies.md",
                    "quote": "moderate allergy to raw shellfish and raw oysters",
                    "supersedes_content": "Initial 5-day blitz draft kicked off at 06:30 across 6 sights plus raw oyster breakfast stalls.",
                    "content": "Switch to a slow-pace 2-district/day cap starting after 09:30 and ban raw shellfish and oyster venues.",
                    "pinned": True,
                },
                {
                    "match": "Travel_Preferences_and_Allergies.md",
                    "quote": "3 consecutive Kyoto nights inside the Kamogawa / Higashiyama walking zone",
                    "content": "Anchor all 3 Kyoto nights in one Kamogawa / Higashiyama machiya to avoid dragging luggage across hotels.",
                    "pinned": True,
                },
            ],
            "activities": [
                {"command": "collect", "summary": "Starred allergy guardrails and deprecated blitz itinerary v1", "client": "Claude"},
                {"command": "show", "summary": "Reconciled ANA NH962 confirmation PDF with Trip_Budget_Tracker.csv", "client": "Antigravity"},
            ],
        },
    ]


def materialize_demo_workspaces(demo_root: Path, lang: str = "zh") -> dict:
    scenarios_by_lang = {
        "zh": _build_zh_scenarios(demo_root),
        "en": _build_en_scenarios(demo_root),
    }
    return {
        "version": 3,
        "lang": lang,
        "generated_at": store.now_iso(),
        "scenarios": scenarios_by_lang[lang],
        "scenarios_by_lang": scenarios_by_lang,
    }


def hydrate_workspaces(home: Path, manifest: dict) -> dict:
    from scripts import contexts_bridge

    ws_entries = [
        {
            "title": sc["title"],
            "workspace_path": sc["workspace_path"],
            "session_paths": [s["path"] for s in sc["sessions"]],
        }
        for sc in manifest["scenarios"]
    ]
    res = store.complete_onboarding(
        home,
        {"default_collect_mode": "manual", "workspaces": ws_entries},
    )
    created_ids = [t["id"] for t in res["created_tasks"]]
    contexts_bridge._hydrate_demo_tasks(home, created_ids, manifest)
    return store.build_snapshot(home)


def seed_home(base: Path, *, mode: str, lang: str) -> Path:
    # A legacy demo lived in the personal library. Restore that library before
    # activating the isolated one so the next restore has a normal target.
    if (base / demo.MANIFEST_NAME).is_file():
        restore_home(base)

    pointer = base / demo.ACTIVE_POINTER
    run = pointer.parent / store.new_id("run")
    run.mkdir(parents=True)
    manifest = materialize_demo_workspaces(run / "demo-workspaces", lang=lang)
    store.save_state(run, store.default_state())
    demo.write_manifest(run, manifest)
    if mode == "hydrated":
        hydrate_workspaces(run, manifest)

    tmp_pointer = pointer.with_name(f"current.tmp.{run.name}")
    tmp_pointer.write_text(run.name + "\n", encoding="utf-8")
    os.replace(tmp_pointer, pointer)
    print(f"Activated {lang} Demo Mode at {run}")
    return run


def restore_home(base: Path) -> None:
    pointer = base / demo.ACTIVE_POINTER
    if pointer.is_file():
        run = demo.active_home(base)
        pointer.unlink()
        print(f"Restored the personal library at {base}. Demo data remains at {run}")
        return

    manifest_file = base / demo.MANIFEST_NAME
    if not manifest_file.is_file():
        print(f"No active Demo Mode at {base}")
        return
    if base.parent.name == demo.ACTIVE_POINTER.parent.name and base.name.startswith("run_"):
        raise ValueError("Pass the base library directory to --home when restoring an isolated demo")

    # Preserve the current legacy demo state as well as the original backup.
    # The old seeder discarded some owned files before this script could preserve them.
    backup_file = base / BACKUP_NAME
    state_file = base / "state.json"
    with store.state_lock(base):
        if backup_file.is_file():
            restored = json.loads(backup_file.read_text(encoding="utf-8"))
            if not isinstance(restored, dict):
                raise ValueError(f"Invalid pre-demo state backup at {backup_file}")
        else:
            restored = store.default_state()

        if state_file.is_file():
            archive = base / f"state.json.legacy-demo.{store.new_id('backup')}.bak"
            shutil.copy2(state_file, archive)
        store.rebuild_search_index(base, restored)
        store.save_state(base, restored)
        activity_file = base / "activity.jsonl"
        if activity_file.is_file():
            activity_file.rename(base / f"activity.jsonl.legacy-demo.{store.new_id('backup')}.bak")
        manifest_file.unlink()
    if backup_file.is_file():
        print(f"Restored legacy state from {backup_file} and rebuilt the search index.")
    else:
        print(f"Initialized the personal library at {base}; no legacy state backup was found.")


def main() -> None:
    parser = argparse.ArgumentParser(description="Seed a separate bilingual Contexts Beta Demo library.")
    parser.add_argument(
        "--mode",
        choices=["start-fresh", "hydrated"],
        default="start-fresh",
        help="start-fresh: clean onboarding; hydrated: pre-connect all six demo workspaces",
    )
    parser.add_argument("--lang", choices=["zh", "en"], default="zh", help="Initial demo language")
    parser.add_argument("--home", type=Path, default=DEFAULT_HOME, help="Base Contexts data directory")
    parser.add_argument("--restore", action="store_true", help="Return to the personal library")
    args = parser.parse_args()

    base = args.home.expanduser().resolve()
    if args.restore:
        restore_home(base)
    else:
        seed_home(base, mode=args.mode, lang=args.lang)


if __name__ == "__main__":
    main()
