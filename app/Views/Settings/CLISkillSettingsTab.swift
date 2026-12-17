import AppKit
import SwiftUI

struct CLISkillSettingsTab: View {
    @Environment(\.locale) private var locale
    @AppStorage(OrganizeAgentChoice.defaultsKey) private var organizeChoiceRaw = OrganizeAgentChoice.auto.rawValue
    @State private var installMessage = ""
    @State private var linkStatuses: [IntegrationLinkStatus] = []
    @State private var availableCLIs: [DetectedAgentCLI] = []

    private var workspaceURL: URL? {
        WorkspaceConfiguration.load()?.workspaceURL
    }

    private var clientStatuses: [IntegrationLinkStatus] {
        linkStatuses.filter(\.isAgentClient)
    }

    var body: some View {
        Form {
            Section {
                if clientStatuses.isEmpty {
                    Text(locale.text("未检测到本机 Agent 客户端"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(clientStatuses) { status in
                        HStack(spacing: 10) {
                            ProviderBrandIcon(provider: status.clientName, size: 15)
                                .foregroundStyle(status.enabled ? .primary : .secondary)

                            Text(locale.text(status.clientName))
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.primary)

                            Spacer()

                            Text(locale.text(status.enabled ? "已接入" : "已停用"))
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            Toggle("", isOn: Binding(
                                get: { status.enabled },
                                set: { enabled in
                                    linkStatuses = AgentIntegrationInstaller.setTargetEnabled(
                                        status.id,
                                        enabled: enabled,
                                        workspaceURL: workspaceURL
                                    )
                                    availableCLIs = AgentOrganizeDispatcher.detectAvailableCLIs()
                                }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                        }
                    }
                }

                HStack {
                    Button(locale.text("重新检测客户端")) {
                        syncLinks()
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)

                    Spacer()

                    if !installMessage.isEmpty {
                        Text(verbatim: installMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(locale.text("已识别的 Agent 客户端"))
            } footer: {
                Text(locale.text("开启后，你的 Agent 在对话中会自动感知并同步当前项目上下文，无需手动配置。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker(locale.text("整理执行客户端"), selection: $organizeChoiceRaw) {
                    Text(locale.text("自动选择")).tag(OrganizeAgentChoice.auto.rawValue)
                    let selectedChoice = OrganizeAgentChoice(rawValue: organizeChoiceRaw) ?? .auto
                    ForEach(OrganizeAgentChoice.selectableChoices(available: availableCLIs, selected: selectedChoice)) { choice in
                        let statusKey = availableCLIs.first { $0.choice == choice }?.readiness.labelKey ?? AgentCLIReadiness.notInstalled.labelKey
                        Text(verbatim: "\(choice.clientDisplayName) (\(locale.text(statusKey)))")
                            .tag(choice.rawValue)
                    }
                }
            } header: {
                Text(locale.text("一键整理默认 Agent"))
            } footer: {
                Text(locale.text("当你主动点击「交由 Agent 整理」时，Contexts 会调用你本机已登录的 Agent 完成项目地图梳理，不内置任何独立模型或额外费用。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            refreshStatus()
        }
    }

    private func refreshStatus() {
        linkStatuses = AgentIntegrationInstaller.inspectStatus(workspaceURL: workspaceURL)
        availableCLIs = AgentOrganizeDispatcher.detectAvailableCLIs()
    }

    private func syncLinks() {
        AgentOrganizeDispatcher.clearReadinessFailures()
        if let workspaceURL {
            do {
                linkStatuses = try AgentIntegrationInstaller.sync(workspaceURL: workspaceURL)
                availableCLIs = AgentOrganizeDispatcher.detectAvailableCLIs()
                installMessage = locale.text(availableCLIs.contains(where: \.isReady) ? "已就绪" : "请检查客户端登录状态")
                return
            } catch {
                refreshStatus()
                installMessage = error.localizedDescription
                return
            }
        }
        refreshStatus()
        installMessage = locale.text(availableCLIs.contains(where: \.isReady) ? "已就绪" : "请检查客户端登录状态")
    }
}
