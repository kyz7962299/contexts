import AppKit
import SwiftUI

@MainActor
final class ContextsAppDelegate: NSObject, NSApplicationDelegate {
    let store = ContextsStore()
    let updateManager = AppUpdateManager()
    private var menuBarController: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task.detached(priority: .utility) {
            AgentIntegrationInstaller.syncIfConfigured()
        }
        updateManager.startAutomaticCheckScheduler()
        let controller = MenuBarController(store: store, updateManager: updateManager) {
            let raw = UserDefaults.standard.string(forKey: "appLanguage") ?? AppLanguage.system.rawValue
            return (AppLanguage(rawValue: raw) ?? .system).resolvedLocale
        }
        menuBarController = controller
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            self?.menuBarController?.openInitialPopover()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        menuBarController?.reopen()
        return false
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        menuBarController?.makeContextMenu(forDock: true)
    }

    func openPrimaryPopover() {
        menuBarController?.openPopover()
    }

    func openSettings() {
        menuBarController?.openSettings()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct ContextsApp: App {
    @NSApplicationDelegateAdaptor(ContextsAppDelegate.self) private var appDelegate
    @AppStorage("appLanguage") private var appLanguageRaw = AppLanguage.system.rawValue

    private var activeLocale: Locale {
        (AppLanguage(rawValue: appLanguageRaw) ?? .system).resolvedLocale
    }

    var body: some Scene {
        Settings {
            ContextsSettingsView(
                store: appDelegate.store,
                updateManager: appDelegate.updateManager,
                onOpenPrimaryPopover: { [weak appDelegate] in
                    appDelegate?.openPrimaryPopover()
                }
            )
            .environment(\.locale, activeLocale)
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(activeLocale.text("设置…")) {
                    appDelegate.openSettings()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}
