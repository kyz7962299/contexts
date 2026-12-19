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
        let selected = OrganizeAgentChoice(rawValue: organizeChoiceRaw) ?? .auto
        let automatic = AgentOrganizeDispatcher.resolvedTarget(forChoice: .auto, available: availableCLIs)
        let client = selected == .auto ? automatic?.choice ?? .auto : selected
        let options = OrganizeModelOptions(client: client)
        Form {
            Section {
                Picker(locale.text("客户端"), selection: $organizeChoiceRaw) {
                    let suffix = automatic.map { " · " + $0.clientName } ?? ""
                    Text(verbatim: locale.text("自动选择") + suffix).tag(OrganizeAgentChoice.auto.rawValue)
                    ForEach(OrganizeAgentChoice.selectableChoices(available: availableCLIs, selected: selected)) { choice in
                        let status = availableCLIs.first { $0.choice == choice }?.readiness ?? .notInstalled
                        Text(verbatim: "\(choice.clientDisplayName) (\(locale.text(status.labelKey)))")
                            .tag(choice.rawValue)
                    }
                }
                .help(locale.text(options.effortLevels.isEmpty
                    ? "整理时沿用客户端的模型与思考设置。"
                    : "模型和思考力度按客户端分别保存，仅用于 Contexts 整理。"))
                if !options.effortLevels.isEmpty {
                    OrganizeModelSettings(
                        options: options,
                        executable: availableCLIs.first { $0.choice == client }?.executableURL
                    )
                    .id(client)
                }
            } header: {
                Text(locale.text("一键整理默认 Agent"))
            }

            Section {
                if clientStatuses.isEmpty {
                    Text(locale.text("未检测到本机 Agent 客户端"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(clientStatuses) { status in
                        Toggle(isOn: Binding(
                            get: { status.enabled },
                            set: { enabled in
                                linkStatuses = AgentIntegrationInstaller.setTargetEnabled(
                                    status.id,
                                    enabled: enabled,
                                    workspaceURL: workspaceURL
                                )
                                availableCLIs = AgentOrganizeDispatcher.detectAvailableCLIs()
                            }
                        )) {
                            HStack(spacing: 10) {
                                ProviderBrandIcon(provider: status.clientName, size: 15)
                                    .foregroundStyle(status.enabled ? .primary : .secondary)
                                    .accessibilityHidden(true)
                                Text(locale.text(status.clientName))
                                    .font(.callout.weight(.medium))
                            }
                        }
                        .toggleStyle(.switch)
                        .controlSize(.mini)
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
                Text(locale.text("客户端接入"))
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
