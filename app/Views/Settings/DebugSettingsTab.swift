import AppKit
import SwiftUI

/// 轻量应用层调试面板（仅承载 Xcode 无法感知的业务状态检视、动效模拟与出厂重置）。
struct DebugSettingsTab: View {
    @Environment(\.locale) private var locale
    let snapshot: AppSnapshot
    let store: ContextsStore
    let updateManager: AppUpdateManager
    var onOpenPrimaryPopover: (() -> Void)? = nil

    @State private var showFactoryResetAlert = false
    @State private var copiedTarget = ""

    private var workspaceURL: URL? {
        WorkspaceConfiguration.load()?.workspaceURL
    }

    private var cliPath: String {
        workspaceURL?.appending(path: "bin/ctxs").path(percentEncoded: false) ?? ""
    }

    private var skillFilePath: String {
        workspaceURL?.appending(path: "skills/contexts/SKILL.md").path(percentEncoded: false) ?? ""
    }

    private func copyText(_ value: String, tag: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        copiedTarget = tag
    }

    private var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "local.contexts.app"
    }

    private var isIsolatedBuild: Bool {
        bundleIdentifier != "local.contexts.app"
    }

    private var totalItemCount: Int {
        snapshot.globalStream.count + snapshot.tasks.reduce(0) { $0 + $1.items.count }
    }

    private var totalMemoryCount: Int {
        snapshot.globalMemories.count + snapshot.tasks.reduce(0) { $0 + $1.memories.count }
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Bundle ID") {
                    Text(verbatim: bundleIdentifier)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                LabeledContent(locale.text("更新源 (GitHub)")) {
                    Text(verbatim: updateManager.githubRepo)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                LabeledContent(locale.text("当前数据目录")) {
                    Text(verbatim: snapshot.home)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }

                LabeledContent(locale.text("状态快照")) {
                    Text(
                        String(
                            format: locale.text("%lld 个事项 · %lld 条引用 · %lld 条记忆"),
                            snapshot.tasks.count,
                            totalItemCount,
                            totalMemoryCount
                        )
                    )
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    Button(locale.text("查看 state.json")) {
                        let stateURL = URL(filePath: snapshot.home, directoryHint: .isDirectory)
                            .appending(path: "state.json")
                        if FileManager.default.fileExists(atPath: stateURL.path(percentEncoded: false)) {
                            NSWorkspace.shared.open(stateURL)
                        } else {
                            NSWorkspace.shared.open(URL(filePath: snapshot.home, directoryHint: .isDirectory))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button(locale.text("在访达中打开")) {
                        NSWorkspace.shared.open(URL(filePath: snapshot.home, directoryHint: .isDirectory))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Divider()

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(locale.text("CLI 命令路径"))
                            .font(.caption)
                        Text(verbatim: cliPath)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    Button(locale.text(copiedTarget == "cli" ? "已拷贝" : "拷贝")) {
                        copyText(cliPath, tag: "cli")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(locale.text("Skill 入口文件 (SKILL.md)"))
                            .font(.caption)
                        Text(verbatim: skillFilePath)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    Button(locale.text(copiedTarget == "skill" ? "已拷贝" : "拷贝")) {
                        copyText(skillFilePath, tag: "skill")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            } header: {
                Text(locale.text("运行环境与存储检视"))
            } footer: {
                Text(
                    locale.text(
                        isIsolatedBuild
                            ? "当前为独立试验包，数据与偏好已与正式版 ~/.contexts 完全隔离。"
                            : "当前连接正式版默认数据目录 ~/.contexts。"
                    )
                )
            }

            Section(locale.text("主窗口动效与流程模拟")) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Button {
                            store.triggerDemoActivityPulse()
                        } label: {
                            Label(locale.text("测试菜单栏对勾动画"), systemImage: "checkmark")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button(locale.text("蓝波（新增）")) {
                            store.triggerShockwave(
                                origin: CGPoint(x: 0.5, y: 0.93),
                                intensity: .full,
                                waveKind: .vertical,
                                preset: .blue
                            )
                        }
                        .buttonStyle(.bordered)
                        .tint(.blue)
                        .controlSize(.small)

                        Button(locale.text("绿波（保存）")) {
                            store.triggerShockwave(
                                origin: CGPoint(x: 0.5, y: 0.5),
                                intensity: .subtle,
                                waveKind: .center,
                                preset: .green
                            )
                        }
                        .buttonStyle(.bordered)
                        .tint(.green)
                        .controlSize(.small)
                    }

                    HStack(spacing: 8) {
                        Button(locale.text("黄波（收藏）")) {
                            store.triggerShockwave(
                                origin: CGPoint(x: 0.5, y: 0.5),
                                intensity: .subtle,
                                waveKind: .center,
                                preset: .yellow
                            )
                        }
                        .buttonStyle(.bordered)
                        .tint(.orange)
                        .controlSize(.small)

                        Button(locale.text("白波（移除/常规）")) {
                            store.triggerShockwave(
                                origin: CGPoint(x: 0.5, y: 0.5),
                                intensity: .subtle,
                                waveKind: .center,
                                preset: .white
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button(locale.text("测试目标变更轮播提示")) {
                            store.triggerTestGoalUpdateNotice()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button(locale.text("测试更新提示")) {
                            updateManager.triggerSimulatedUpdate(version: "0.2.0")
                            onOpenPrimaryPopover?()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    HStack {
                        Spacer()
                        Button(locale.text("仅重置引导并退出")) {
                            Task { await store.resetOnboardingAndQuit() }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(locale.text("完全重置并退出"))
                            .font(.body.weight(.medium))
                        Text(locale.text("清空当前应用的数据目录与偏好设置并退出，重开即进入首次引导（绝不删除磁盘原文件）。"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(role: .destructive) {
                        showFactoryResetAlert = true
                    } label: {
                        Text(locale.text("完全重置…"))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.small)
                }
            } header: {
                Text(locale.text("恢复初始状态"))
            }
        }
        .formStyle(.grouped)
        .alert(locale.text("确认完全重置并退出？"), isPresented: $showFactoryResetAlert) {
            Button(locale.text("取消"), role: .cancel) {}
            Button(locale.text("完全重置并退出"), role: .destructive) {
                Task { await store.factoryResetAndQuit() }
            }
        } message: {
            Text(
                String(
                    format: locale.text("将清空 %@ 下的索引、记忆、粘贴及当前应用偏好并立即退出，磁盘上的原始引用文件不受影响。下次启动将重新进入初始引导。"),
                    snapshot.home
                )
            )
        }
    }
}
