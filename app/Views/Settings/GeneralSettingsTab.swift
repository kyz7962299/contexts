import AppKit
import SwiftUI

extension AppUpdateManager {
    func installButtonTitle(in locale: Locale) -> String {
        if isInstalling { return locale.text("正在安装…") }
        return canRestartToUpdate ? locale.text("重启更新") : locale.text("打开安装包")
    }
}

struct GeneralSettingsTab: View {
    @Environment(\.locale) private var locale
    @AppStorage("appLanguage") private var appLanguageRaw = AppLanguage.system.rawValue
    @AppStorage(ShockwaveSoundPlayer.enabledKey) private var shockwaveSoundEnabled = true
    let snapshot: AppSnapshot
    let store: ContextsStore
    @Bindable var updateManager: AppUpdateManager
    let navigation: SettingsNavigation

    @State private var collectMode: GlobalCollectMode = .manual
    @State private var autoOrganizeMode: AutoOrganizeMode = .onSession
    @State private var autoOrganizeIntervalHours: Int = 24
    @State private var didSyncInitialSettings = false

    var body: some View {
        ScrollViewReader { proxy in
            generalForm
                .onChange(of: navigation.pendingSoftwareUpdate, initial: true) { _, requested in
                    guard requested else { return }
                    proxy.scrollTo("softwareUpdateStatus", anchor: .center)
                    navigation.pendingSoftwareUpdate = false
                }
        }
    }

    private var generalForm: some View {
        Form {
            Section {
                AppIconPlacementPicker()
                Picker(locale.text("显示语言"), selection: $appLanguageRaw) {
                    Text(locale.text("跟随系统")).tag(AppLanguage.system.rawValue)
                    Text(verbatim: "简体中文").tag(AppLanguage.zhHans.rawValue)
                    Text(verbatim: "English").tag(AppLanguage.en.rawValue)
                }
                Toggle(locale.text("光波音效"), isOn: $shockwaveSoundEnabled)
            } footer: {
                Text(locale.text("仅在主面板展开时播放。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Picker(locale.text("默认整理方式"), selection: $collectMode) {
                    Text(locale.text("手动触发整理")).tag(GlobalCollectMode.manual)
                    Text(locale.text("允许自动整理")).tag(GlobalCollectMode.auto)
                }

                if collectMode == .auto {
                    Picker(locale.text("自动整理时机"), selection: $autoOrganizeMode) {
                        Text(locale.text("对话中由个人 Agent 顺手整理")).tag(AutoOrganizeMode.onSession)
                        Text(locale.text("按间隔定时整理（仅目录有变动时）")).tag(AutoOrganizeMode.scheduled)
                    }

                    if autoOrganizeMode == .scheduled {
                        Picker(locale.text("整理间隔"), selection: $autoOrganizeIntervalHours) {
                            ForEach(AutoOrganizeInterval.allCases) { interval in
                                Text(locale.text(interval.labelKey)).tag(interval.rawValue)
                            }
                        }
                    }
                }
            } header: {
                Text(locale.text("Agent 协作策略"))
            } footer: {
                Text(
                    locale.text(
                        collectMode == .auto && autoOrganizeMode == .scheduled
                            ? "按设定间隔检查工作区，仅在检测到新增未索引文件或变动时调用已就绪的默认 Agent 自动整理。"
                            : (collectMode == .auto
                                ? "仅在你与个人 Agent 对话顺手处理时同步整理，不额外发起定时后台任务；各项目也可单独覆盖。"
                                : "仅在你点击整理或明确要求 Agent 时更新项目地图与判断，可由各项目在协作中单独调整。")
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section {
                Toggle(locale.text("自动检查更新"), isOn: $updateManager.automaticallyChecksForUpdates)

                if updateManager.automaticallyChecksForUpdates {
                    Toggle(locale.text("自动下载更新"), isOn: $updateManager.automaticallyDownloadsUpdates)
                }

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(
                            String(
                                format: locale.text("当前版本 %@"),
                                Bundle.main.bundleIdentifier == "local.contexts.beta"
                                    ? "Beta \(updateManager.currentBuildVersion)"
                                    : "v\(updateManager.currentShortVersion) (\(updateManager.currentBuildVersion))"
                            )
                        )
                        .font(.body)
                        Text(verbatim: updateStatusSubtitle)
                            .font(.caption)
                            .foregroundStyle(isUpdateError ? Color.red : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer()

                    if showsReleaseNotesButton {
                        Button(locale.text("查看发布说明")) {
                            updateManager.openReleaseNotes()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize()
                    }

                    updatePrimaryActionButton
                        .fixedSize()
                }
                .id("softwareUpdateStatus")
            } header: {
                Text(locale.text("软件更新"))
            } footer: {
                Text(locale.text("通过 GitHub Releases 检查新版本，不上传任何本地文件或上下文数据。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Text(verbatim: snapshot.home)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer()
                    Button(locale.text("在访达中打开")) {
                        NSWorkspace.shared.open(URL(filePath: snapshot.home, directoryHint: .isDirectory))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } header: {
                Text(locale.text("本地存储"))
            } footer: {
                Text(locale.text("仅保存索引与项目摘要，原文件始终留在磁盘原位。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            collectMode = snapshot.settings.defaultCollectMode
            autoOrganizeMode = snapshot.settings.resolvedAutoOrganizeMode
            autoOrganizeIntervalHours = snapshot.settings.resolvedAutoOrganizeIntervalHours
            DispatchQueue.main.async {
                didSyncInitialSettings = true
            }
        }
        .onChange(of: collectMode) { _, next in
            guard didSyncInitialSettings, next != snapshot.settings.defaultCollectMode else { return }
            Task { await store.updateSettings(["default_collect_mode": next.rawValue]) }
        }
        .onChange(of: autoOrganizeMode) { _, next in
            guard didSyncInitialSettings, next != snapshot.settings.resolvedAutoOrganizeMode else { return }
            Task { await store.updateSettings(["auto_organize_mode": next.rawValue]) }
        }
        .onChange(of: autoOrganizeIntervalHours) { _, next in
            guard didSyncInitialSettings, next != snapshot.settings.resolvedAutoOrganizeIntervalHours else { return }
            Task { await store.updateSettings(["auto_organize_interval_hours": next]) }
        }
    }

    private var isUpdateError: Bool {
        if case .failed = updateManager.state { return true }
        return false
    }

    private var showsReleaseNotesButton: Bool {
        switch updateManager.state {
        case .available, .downloading, .readyToInstall:
            return true
        case .idle, .checking, .upToDate, .failed:
            return false
        }
    }

    private var updateStatusSubtitle: String {
        switch updateManager.state {
        case .checking:
            return locale.text("正在检查更新…")
        case .available(let release):
            return String(format: locale.text("有新版本 %@"), "v\(release.version)")
        case .downloading(let release, let progress):
            let pct = Int((progress * 100).rounded())
            return pct > 0
                ? String(format: locale.text("正在下载 %@ · %lld%%"), "v\(release.version)", pct)
                : String(format: locale.text("正在下载 %@…"), "v\(release.version)")
        case .readyToInstall(let release, _):
            let version = "v\(release.version)"
            if updateManager.isInstalling {
                return String(format: locale.text("正在安装 %@…"), version)
            }
            let format = updateManager.canRestartToUpdate
                ? locale.text("%@ 已就绪")
                : locale.text("%@ 已就绪，请打开安装包并手动替换应用")
            return String(format: format, version)
        case .upToDate(let checkedAt):
            let ts = ContextDateFormatter.relativeDateTime(for: checkedAt.ISO8601Format(), locale: locale)
            return "\(locale.text("已是最新版本")) · \(String(format: locale.text("上次检查 %@"), ts))"
        case .failed(let message):
            return locale.text(message)
        case .idle:
            if let last = updateManager.lastUpdateCheckDate {
                let ts = ContextDateFormatter.relativeDateTime(for: last.ISO8601Format(), locale: locale)
                return String(format: locale.text("上次检查 %@"), ts)
            }
            return locale.text("从未检查")
        }
    }

    @ViewBuilder
    private var updatePrimaryActionButton: some View {
        switch updateManager.state {
        case .checking:
            Button(locale.text("正在检查更新…")) {}
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(true)
        case .available:
            Button(locale.text("更新")) {
                updateManager.performPrimaryBannerAction()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        case .downloading:
            Button(locale.text("正在下载…")) {}
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(true)
        case .readyToInstall:
            Button(updateManager.installButtonTitle(in: locale)) {
                updateManager.performPrimaryBannerAction()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(updateManager.isInstalling)
        case .idle, .upToDate, .failed:
            Button(locale.text("检查更新")) {
                Task { _ = await updateManager.checkForUpdates(userInitiated: true) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }
}
