import SwiftUI

@MainActor @Observable
final class SettingsNavigation {
    enum SettingsTab: Hashable {
        case general
        case agentAccess
        case debug
    }

    var selectedTab: SettingsTab = .general
    var pendingSoftwareUpdate = false

    func showSoftwareUpdate() {
        selectedTab = .general
        pendingSoftwareUpdate = true
    }
}

struct ContextsSettingsView: View {
    @Environment(\.locale) private var locale
    let store: ContextsStore
    let updateManager: AppUpdateManager
    @State var navigation = SettingsNavigation()
    var onOpenPrimaryPopover: (() -> Void)? = nil

    private var showsDebugTab: Bool {
        let bundleId = Bundle.main.bundleIdentifier ?? "local.contexts.app"
        let envFlag = ProcessInfo.processInfo.environment["CONTEXTS_SHOW_DEBUG"] == "1"
        return bundleId != "local.contexts.app" || envFlag
    }

    var body: some View {
        @Bindable var navigation = navigation
        Group {
            if let snapshot = store.snapshot {
                TabView(selection: $navigation.selectedTab) {
                    Tab(locale.text("通用"), systemImage: "gearshape", value: .general) {
                        GeneralSettingsTab(snapshot: snapshot, store: store, updateManager: updateManager, navigation: navigation)
                    }
                    Tab(locale.text("Agent 接入"), systemImage: "sparkles.rectangle.stack", value: .agentAccess) {
                        CLISkillSettingsTab()
                    }
                    if showsDebugTab {
                        Tab(locale.text("调试"), systemImage: "ladybug", value: .debug) {
                            DebugSettingsTab(
                                snapshot: snapshot,
                                store: store,
                                updateManager: updateManager,
                                onOpenPrimaryPopover: onOpenPrimaryPopover
                            )
                        }
                    }
                }
                .scrollIndicators(.never)
                .frame(width: 540, height: 450)
            } else {
                SparkleLoadingView(size: 32)
                    .frame(width: 540, height: 320)
                    .task { await store.refresh() }
            }
        }
    }
}
