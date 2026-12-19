import AppKit
import QuartzCore
import SwiftUI

@MainActor
private final class MenuBarDropOverlayView: NSView {
    var onToggle: (() -> Void)?
    var onRightClick: ((NSEvent) -> Void)?
    var onDropURLs: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            onRightClick?(event)
        } else {
            onToggle?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?(event)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let urls = extractFileURLs(from: sender)
        return urls.isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = extractFileURLs(from: sender)
        guard !urls.isEmpty else { return false }
        onDropURLs?(urls)
        return true
    }

    private func extractFileURLs(from info: any NSDraggingInfo) -> [URL] {
        let objects = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true,
        ])
        return (objects as? [URL]) ?? []
    }
}

private enum FloatingGlassPanel {
    static let margin: CGFloat = 18
}

private enum FloatingToastContent: Equatable {
    case action(message: String)
    case hoverPreview(message: String)
    case notice(notice: GoalUpdateNotice, index: Int, total: Int)
    case availableUpdate(version: String)
    case downloadingUpdate(version: String, progress: Double)

    var isInteractive: Bool {
        switch self {
        case .notice, .availableUpdate:
            return true
        case .action, .hoverPreview, .downloadingUpdate:
            return false
        }
    }
}

@MainActor @Observable
private final class UnifiedFloatingToastModel {
    var content: FloatingToastContent? = nil
    var isPresented: Bool = false
}

private struct UnifiedFloatingToastView: View {
    let model: UnifiedFloatingToastModel
    let onSelectNotice: (GoalUpdateNotice) -> Void
    let onCycleNotice: () -> Void
    let onAutoExpireNotice: (GoalUpdateNotice) -> Void
    let updateManager: AppUpdateManager

    @Environment(\.locale) private var locale
    @State private var isHovering: Bool = false

    private var noticeTaskKey: String {
        guard case .notice(let notice, _, _) = model.content else { return "none" }
        return "\(notice.id)|\(isHovering)|\(model.isPresented)"
    }

    var body: some View {
        Group {
            if let content = model.content {
                pillContent(for: content)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassEffect(
                        content.isInteractive ? .regular.interactive() : .regular,
                        in: .capsule
                    )
                    .padding(FloatingGlassPanel.margin)
                    .offset(y: model.isPresented ? 0 : -10)
                    .scaleEffect(model.isPresented ? 1.0 : 0.96, anchor: .top)
                    .opacity(model.isPresented ? 1.0 : 0.0)
                    .animation(.smooth(duration: 0.24), value: model.content)
                    .animation(.spring(response: 0.30, dampingFraction: 0.85), value: model.isPresented)
                    .onHover { inside in
                        isHovering = inside
                    }
                    .task(id: noticeTaskKey) {
                        guard case .notice(let notice, _, _) = model.content,
                              model.isPresented,
                              !isHovering else { return }
                        try? await Task.sleep(for: .seconds(5.0))
                        guard !Task.isCancelled,
                              case .notice(let current, _, _) = model.content,
                              current.id == notice.id,
                              model.isPresented,
                              !isHovering else { return }
                        onAutoExpireNotice(notice)
                    }
            }
        }
    }

    @ViewBuilder
    private func pillContent(for content: FloatingToastContent) -> some View {
        switch content {
        case .action(let message):
            HStack(spacing: 7) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Color.contextsActionBlue)
                Text(verbatim: message)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
            }
            .contentTransition(.opacity)

        case .hoverPreview(let message):
            Text(verbatim: message)
                .font(.callout.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
                .contentTransition(.opacity)

        case .notice(let notice, let index, let total):
            let accent: Color = notice.category.isHighlightWarning ? .orange : .accentColor
            HStack(spacing: 7) {
                Button {
                    onSelectNotice(notice)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: notice.category.symbol)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(accent)
                        Text(locale.text(notice.category.headlineKey))
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(accent)
                            .fixedSize()
                        if !notice.taskTitle.isEmpty {
                            Text(verbatim: "·")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text(verbatim: notice.taskTitle)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        if notice.count > 1 {
                            Text(verbatim: "(+\(notice.count))")
                                .font(.caption.weight(.medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .fixedSize()
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if total > 1 {
                    Button {
                        onCycleNotice()
                    } label: {
                        Text("\(index + 1)/\(total)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }
            }
            .contentTransition(.opacity)

        case .availableUpdate(let version):
            HStack(spacing: 8) {
                Button {
                    updateManager.openReleaseNotes()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(Color.contextsActionBlue)
                        Text(String(format: locale.text("有新版本 %@"), "v\(version)"))
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    updateManager.performPrimaryBannerAction()
                } label: {
                    Text(locale.text("更新"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(Color.contextsActionBlue, in: .capsule)
                }
                .buttonStyle(.plain)
                .fixedSize()

                Button {
                    updateManager.dismissBanner()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
            .contentTransition(.opacity)

        case .downloadingUpdate(let version, let progress):
            let pct = Int((progress * 100).rounded())
            let msg = pct > 0
                ? String(format: locale.text("正在下载 %@ · %lld%%"), "v\(version)", pct)
                : String(format: locale.text("正在下载 %@…"), "v\(version)")
            HStack(spacing: 7) {
                SparkleLoadingView(size: 12)
                Text(verbatim: msg)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            .contentTransition(.opacity)
        }
    }
}

@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate, NSWindowDelegate {
    let store: ContextsStore
    let state: MenuBarState
    let updateManager: AppUpdateManager
    private let localeProvider: () -> Locale

    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private var activityPopover: NSPopover?
    private var settingsWindow: NSWindow?
    private let settingsNavigation = SettingsNavigation()
    private lazy var dockAnchor = DockPopoverAnchor()
    private var isDockPresentation = false
    private var placement: AppIconPlacement?
    private var hasPresentedInterface = false
    private var closingPrimary = false
    private var pendingReopen = false
    private let toastModel = UnifiedFloatingToastModel()
    private var toastPanel: NSPanel?
    private var primaryVisibility: NSKeyValueObservation?
    private var toastHostingController: SafeHostingController<AnyView>?
    private var toastHideTask: Task<Void, Never>?
    private var noticeDisplayIndex: Int = 0
    private var floatingAnchorObservers: [NSObjectProtocol] = []
    private var observedFloatingAnchorWindows: [ObjectIdentifier: NSWindow] = [:]

    private var observationTask: Task<Void, Never>?
    private var resignTask: Task<Void, Never>?
    private var lastPopoverCloseTime: TimeInterval = 0
    private var currentPrimaryHeight: CGFloat = 380
    private var currentActivityHeight: CGFloat = 210
    private var pendingPrimaryResizeWorkItem: DispatchWorkItem?
    private var isSwitchingDemoLanguage = false

    init(
        store: ContextsStore,
        state: MenuBarState = MenuBarState(),
        updateManager: AppUpdateManager,
        localeProvider: @escaping () -> Locale
    ) {
        self.store = store
        self.state = state
        self.updateManager = updateManager
        self.localeProvider = localeProvider

        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.popover = NSPopover()

        super.init()
        ShockwaveSoundPlayer.shared.primaryPopover = popover
        self.state.onToastChange = { [weak self] _ in
            self?.syncUnifiedFloatingPill()
        }
        self.state.onHoverPreviewToastChange = { [weak self] _ in
            self?.syncUnifiedFloatingPill()
        }
        self.store.onGoalNoticesChange = { [weak self] _ in
            self?.syncUnifiedFloatingPill()
        }
        self.updateManager.onBannerStateChange = { [weak self] _ in
            self?.syncUnifiedFloatingPill()
        }
        self.updateManager.onTransientToast = { [weak self] msg in
            self?.state.showToast(msg)
        }
        configureStatusItem()
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshIconPlacement), name: UserDefaults.didChangeNotification,
            object: UserDefaults.standard
        )
        applyIconPlacement()
        configurePopover()
        startStateSync()
        observeResignActive()
    }

    @objc private nonisolated func refreshIconPlacement() {
        Task { @MainActor [weak self] in self?.applyIconPlacement() }
    }

    private func applyIconPlacement() {
        let raw = UserDefaults.standard.string(forKey: AppIconPlacement.preferenceKey)
        let next = raw.flatMap(AppIconPlacement.init(rawValue:)) ?? .menuBar
        guard placement != next else { return }
        placement = next
        // Establish the new entry point before hiding the old one.
        if next.showsMenuBarIcon { statusItem.isVisible = true }
        let policy: NSApplication.ActivationPolicy = next.showsDockIcon ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            let restoreSettings = settingsWindow?.isKeyWindow == true
            NSApp.setActivationPolicy(policy)
            if restoreSettings {
                NSApp.activate()
                settingsWindow?.makeKeyAndOrderFront(nil)
            }
        }
        statusItem.isVisible = next.showsMenuBarIcon || NSApp.activationPolicy() != .regular
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        button.title = ""
        button.image = nil
        button.setAccessibilityLabel("Contexts")
        button.target = self
        button.action = #selector(handleStatusButtonPress)

        let iconHost = SafeHostingView(rootView: MenuBarIconView(store: store))
        iconHost.wantsLayer = true
        iconHost.sizingOptions = []
        iconHost.frame = NSRect(x: 0, y: 0, width: 22, height: 22)
        iconHost.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(iconHost)

        let overlay = MenuBarDropOverlayView(frame: button.bounds)
        overlay.translatesAutoresizingMaskIntoConstraints = false
        overlay.onToggle = { [weak self] in
            self?.togglePopover()
        }
        overlay.onRightClick = { [weak self] event in
            self?.showStatusContextMenu(event: event)
        }
        overlay.onDropURLs = { [weak self] urls in
            self?.handleDroppedURLs(urls)
        }
        button.addSubview(overlay)

        NSLayoutConstraint.activate([
            iconHost.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            iconHost.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            iconHost.widthAnchor.constraint(equalToConstant: 22),
            iconHost.heightAnchor.constraint(equalToConstant: 22),
            overlay.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: button.trailingAnchor),
            overlay.topAnchor.constraint(equalTo: button.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: button.bottomAnchor),
        ])
    }

    private func configurePopover() {
        popover.animates = true
        popover.behavior = .transient
        popover.delegate = self
        popover.contentSize = NSSize(width: 412, height: currentPrimaryHeight)

        let root = MenuBarPrimaryView(
            store: store,
            state: state,
            onIdealHeightChange: { [weak self] h in
                self?.updatePrimaryPopoverHeight(h)
            }
        )
        .environment(updateManager)
        .applyAppLocale()
        let hostController = SafeHostingController(rootView: root)
        popover.contentViewController = hostController
    }

    private func updatePrimaryPopoverHeight(_ targetHeight: CGFloat) {
        let clamped = min(max(ceil(targetHeight), 220), 548)
        guard abs(clamped - currentPrimaryHeight) >= 2.0 else { return }
        currentPrimaryHeight = clamped
        pendingPrimaryResizeWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let nextSize = NSSize(width: 412, height: self.currentPrimaryHeight)
            if self.popover.isShown {
                let hasVisibleToast = self.toastPanel?.isVisible == true
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.20
                    ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                    ctx.allowsImplicitAnimation = true
                    self.popover.contentSize = nextSize
                    if hasVisibleToast {
                        self.repositionFloatingOverlays(predictedHeight: self.currentPrimaryHeight, animated: true)
                    }
                }
            } else {
                self.popover.contentSize = nextSize
            }
        }
        pendingPrimaryResizeWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016, execute: item)
    }

    private func updateActivityPopoverHeight(_ targetHeight: CGFloat) {
        let clamped = min(max(ceil(targetHeight), 200), 420)
        guard abs(clamped - currentActivityHeight) >= 1.5 else { return }
        currentActivityHeight = clamped
        let nextSize = NSSize(width: 350, height: clamped)
        guard let activityPopover else { return }
        if activityPopover.isShown && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = CollaborationDisclosureStyle.duration
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                ctx.allowsImplicitAnimation = true
                activityPopover.contentSize = nextSize
            }
        } else {
            activityPopover.contentSize = nextSize
        }
    }

    private func startStateSync() {
        observationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.store.refresh()
            self.state.sync(with: self.store)

            var lastPulse = self.store.activityPulseToken
            var lastChildLock = false
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { break }

                if self.store.activityPulseToken != lastPulse {
                    lastPulse = self.store.activityPulseToken
                    self.state.followLatestActivity(from: self.store)
                }

                let shouldLockParent = self.state.hasActiveChildPopover || self.state.isPresentingModalPanel
                if shouldLockParent != lastChildLock {
                    lastChildLock = shouldLockParent
                    self.popover.behavior = shouldLockParent ? .applicationDefined : .transient
                    if self.toastPanel?.isVisible == true {
                        Task { @MainActor [weak self] in
                            try? await Task.sleep(for: .milliseconds(30))
                            self?.repositionFloatingOverlays(animated: true)
                            self?.syncFloatingAnchorObservers()
                        }
                    }
                }
            }
        }
    }

    private func observeResignActive() {
        resignTask = Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: NSApplication.didResignActiveNotification).map({ _ in () }) {
                guard !Task.isCancelled, let self else { continue }
                self.handleAppResignedActive()
            }
        }
    }

    private func closeActivityPopoverIfShown() {
        if let activityPopover, activityPopover.isShown {
            activityPopover.performClose(nil)
        }
    }

    private func handleAppResignedActive() {
        closeActivityPopoverIfShown()
        hideFloatingPill(animated: false)
        guard !state.isPresentingModalPanel, !state.allowsDropWhileInactive, popover.isShown else { return }
        MenuBarState.resignTextFocus()
        state.presentPopover(nil)
        popover.behavior = .transient
        popover.performClose(nil)
    }

    @objc private func handleStatusButtonPress() {
        togglePopover()
    }

    private func togglePopover() {
        closeActivityPopoverIfShown()
        if popover.isShown {
            MenuBarState.resignTextFocus()
            state.presentPopover(nil)
            popover.behavior = .transient
            popover.performClose(nil)
            return
        }

        let elapsedSinceClose = ProcessInfo.processInfo.systemUptime - lastPopoverCloseTime
        guard elapsedSinceClose >= 0.25 else { return }
        openPopover()
    }

    func openInitialPopover() {
        guard !hasPresentedInterface else { return }
        openPopover()
    }

    func reopen() {
        // A transient popover can already be invisible while AppKit still
        // reports isShown. Wait for didClose before reusing its window.
        if closingPrimary {
            pendingReopen = true
            return
        }
        openPopover(fromDock: placement?.showsDockIcon == true)
    }

    private func present(_ panel: NSPopover, fromDock: Bool) {
        if fromDock || !statusItem.isVisible || statusItem.button?.window == nil {
            isDockPresentation = true
            dockAnchor.show(panel)
        } else if let button = statusItem.button {
            isDockPresentation = false
            panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            button.highlight(true)
        }
    }

    func openPopover(fromDock: Bool = false) {
        hasPresentedInterface = true
        closeActivityPopoverIfShown()
        state.sync(with: store)
        popover.behavior = (state.hasActiveChildPopover || state.isPresentingModalPanel) ? .applicationDefined : .transient

        NSApp.activate()
        if !popover.isShown {
            present(popover, fromDock: fromDock)
        }
        popover.contentViewController?.view.window?.makeKeyAndOrderFront(nil)

        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(45))
            self?.syncUnifiedFloatingPill()
        }
        Task { await store.refresh() }
    }

    private var currentWorkspacePath: String? {
        let tasks = store.snapshot?.tasks.filter { !$0.archived } ?? []
        let task = tasks.first(where: { $0.id == state.selectedTaskId }) ?? tasks.first
        guard let path = task?.workspacePath, !path.isEmpty else { return nil }
        return path
    }

    private func showStatusContextMenu(event _: NSEvent) {
        guard let button = statusItem.button else { return }
        closeActivityPopoverIfShown()
        if popover.isShown {
            MenuBarState.resignTextFocus()
            state.presentPopover(nil)
            popover.behavior = .transient
            popover.performClose(nil)
        }

        let menu = makeContextMenu(forDock: false)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    func makeContextMenu(forDock: Bool) -> NSMenu {
        let loc = localeProvider()
        let menu = NSMenu()
        menu.appearance = NSApp.effectiveAppearance
        menu.autoenablesItems = false

        let hasTasksOrActivities = !(store.snapshot?.tasks.isEmpty ?? true) || !store.recentActivities.isEmpty
        if (store.snapshot?.onboardingCompleted ?? false) && hasTasksOrActivities {
            let recentItem = NSMenuItem(
                title: loc.text("最近协作动态…"),
                action: forDock ? #selector(handleDockRecentActivity) : #selector(handleMenuRecentActivity),
                keyEquivalent: ""
            )
            recentItem.target = self
            recentItem.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
            menu.addItem(recentItem)
        }

        let refreshItem = NSMenuItem(
            title: loc.text("刷新上下文"),
            action: #selector(handleMenuRefresh),
            keyEquivalent: "r"
        )
        refreshItem.target = self
        refreshItem.image = NSImage(systemSymbolName: AppSymbols.collect, accessibilityDescription: nil)
        menu.addItem(refreshItem)

        if currentWorkspacePath != nil {
            let workspaceItem = NSMenuItem(
                title: loc.text("在访达中打开工作区"),
                action: #selector(handleMenuOpenWorkspace),
                keyEquivalent: ""
            )
            workspaceItem.target = self
            workspaceItem.image = NSImage(systemSymbolName: AppSymbols.folder, accessibilityDescription: nil)
            menu.addItem(workspaceItem)
        }

        menu.addItem(.separator())

        if let demoLanguage = store.demoLanguage {
            let isZh = demoLanguage == "zh"
            let demoLangItem = NSMenuItem(
                title: isZh ? loc.text("Demo 切换: 中文 → EN") : loc.text("Demo 切换: EN → 中文"),
                action: #selector(handleMenuToggleDemoLanguage(_:)),
                keyEquivalent: ""
            )
            demoLangItem.target = self
            demoLangItem.representedObject = isZh ? "en" : "zh"
            demoLangItem.isEnabled = !isSwitchingDemoLanguage
            demoLangItem.image = NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
            menu.addItem(demoLangItem)
        }

        let updateItem = NSMenuItem(
            title: loc.text("检查更新…"),
            action: #selector(handleMenuCheckForUpdates),
            keyEquivalent: ""
        )
        updateItem.target = self
        updateItem.isEnabled = !updateManager.isInstalling
        updateItem.image = NSImage(systemSymbolName: AppSymbols.update, accessibilityDescription: nil)
        menu.addItem(updateItem)

        let settingsItem = NSMenuItem(
            title: loc.text("设置…"),
            action: #selector(handleMenuOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        settingsItem.image = NSImage(systemSymbolName: AppSymbols.settings, accessibilityDescription: nil)
        menu.addItem(settingsItem)
        if forDock { return menu } // The Dock supplies its own Quit item.

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: loc.text("退出 Contexts"),
            action: #selector(handleMenuQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    @objc private func handleDockRecentActivity() {
        openRecentActivityPopover(fromDock: true)
    }

    @objc private func handleMenuRecentActivity() {
        openRecentActivityPopover()
    }

    @objc private func handleMenuRefresh() {
        Task { await store.triggerManualRefreshWithWave() }
    }

    @objc private func handleMenuOpenWorkspace() {
        guard let ws = currentWorkspacePath else { return }
        NSWorkspace.shared.open(URL(filePath: ws, directoryHint: .isDirectory))
    }

    @objc private func handleMenuToggleDemoLanguage(_ sender: NSMenuItem) {
        guard !isSwitchingDemoLanguage, let nextDemoLang = sender.representedObject as? String else { return }
        isSwitchingDemoLanguage = true
        state.presentPopover(nil)
        let currentTaskId = state.selectedTaskId

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isSwitchingDemoLanguage = false }
            guard let result = await self.store.switchDemoLanguage(to: nextDemoLang, selectedTaskId: currentTaskId) else {
                if !self.popover.isShown {
                    self.openPopover()
                }
                self.state.showToast(self.localeProvider().text("无法切换演示语言"), duration: 3.6)
                return
            }
            let appLanguage: AppLanguage = result.lang == "en" ? .en : .zhHans
            UserDefaults.standard.set(appLanguage.rawValue, forKey: "appLanguage")
            if !result.selectedTaskId.isEmpty {
                self.state.selectedTaskId = result.selectedTaskId
            }
            self.state.sync(with: self.store)
            if !self.popover.isShown {
                self.openPopover()
            }
            let newLoc = self.localeProvider()
            let toastKey = appLanguage == .en ? "已切换演示语言：English" : "已切换演示语言：简体中文"
            self.state.showToast(newLoc.text(toastKey), duration: 2.6)
        }
    }

    @objc private func handleMenuCheckForUpdates() {
        settingsNavigation.showSoftwareUpdate()
        openSettings()
        Task { await updateManager.checkForUpdates(userInitiated: true) }
    }

    @objc private func handleMenuOpenSettings() {
        openSettings()
    }

    @objc private func handleMenuQuit() {
        NSApp.terminate(nil)
    }

    private func openRecentActivityPopover(fromDock: Bool = false) {
        pendingReopen = false
        hasPresentedInterface = true
        if popover.isShown { popover.performClose(nil) }
        if activityPopover == nil {
            currentActivityHeight = RecentCollaborationPopoverView.initialHeight(for: store.recentActivities)
            let pop = NSPopover()
            pop.animates = true
            pop.behavior = .transient
            pop.delegate = self
            pop.contentSize = NSSize(width: 350, height: currentActivityHeight)
            let root = RecentCollaborationPopoverView(
                store: store,
                onIdealHeightChange: { [weak self] h in
                    self?.updateActivityPopoverHeight(h)
                }
            )
            .applyAppLocale()
            let hostController = SafeHostingController(rootView: root)
            pop.contentViewController = hostController
            activityPopover = pop
        }
        guard let activityPopover else { return }
        NSApp.activate()
        present(activityPopover, fromDock: fromDock)
        activityPopover.contentViewController?.view.window?.makeKeyAndOrderFront(nil)
        Task { await store.refresh() }
    }

    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        if popover === activityPopover {
            return true
        }
        return !state.isPresentingModalPanel && !state.allowsDropWhileInactive
    }

    private func beginPrimaryToasts() {
        if !store.goalUpdateNotices.isEmpty { store.clearGoalUpdateNotices() }
        state.beginToastSession()
        syncUnifiedFloatingPill()
    }

    private func endPrimaryToasts() {
        state.endToastSession()
        hideFloatingPill(animated: false)
    }

    func popoverDidShow(_ notification: Notification) {
        guard notification.object as? NSPopover === popover,
              let window = popover.contentViewController?.view.window else { return }
        // AppKit can order the host window out without closing NSPopover.
        // A child window would prevent transient popovers from dismissing.
        primaryVisibility = window.observe(\.isVisible, options: [.new]) { [weak self] _, change in
            let visible = change.newValue == true
            MainActor.assumeIsolated {
                guard let self else { return }
                if !visible {
                    self.endPrimaryToasts()
                } else if self.state.toastSession == nil && self.popover.isShown {
                    self.beginPrimaryToasts()
                }
            }
        }
        if window.isVisible { beginPrimaryToasts() }
    }

    func popoverWillClose(_ notification: Notification) {
        if notification.object as? NSPopover === popover {
            closingPrimary = true
            primaryVisibility = nil
            endPrimaryToasts()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        let closedPopover = notification.object as? NSPopover
        if !popover.isShown && activityPopover?.isShown != true {
            statusItem.button?.highlight(false)
            if isDockPresentation { dockAnchor.hide() }
        }
        if closedPopover === popover {
            closingPrimary = false
            primaryVisibility = nil
            endPrimaryToasts()
            lastPopoverCloseTime = ProcessInfo.processInfo.systemUptime
            state.activePopover = nil
            popover.behavior = .transient
            if pendingReopen {
                pendingReopen = false
                reopen()
            }
        }
    }

    private func createFloatingPillPanel(ignoresMouseEvents: Bool, rootView: AnyView) -> (NSPanel, SafeHostingController<AnyView>) {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 70),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.ignoresMouseEvents = ignoresMouseEvents
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.level = .popUpMenu

        let hosting = SafeHostingController(rootView: rootView)
        hosting.view.wantsLayer = true
        hosting.view.layer?.backgroundColor = .clear
        panel.contentViewController = hosting
        return (panel, hosting)
    }

    private func makeToastRootView() -> AnyView {
        AnyView(
            UnifiedFloatingToastView(
                model: toastModel,
                onSelectNotice: { [weak self] notice in
                    guard let self else { return }
                    self.state.selectedTaskId = notice.taskId
                    self.store.dismissGoalUpdateNotice(id: notice.id)
                    switch notice.category {
                    case .directionShifted:
                        self.state.presentPopover(.projectHistory)
                    case .materialStatusChanged:
                        self.state.searchAllProjects = false
                        self.state.materialFilter = .all
                        self.state.presentPopover(.materials(searchFocused: false))
                    case .goalUpdated, .decisionsUpdated:
                        break
                    }
                    self.store.triggerShockwave(
                        origin: CGPoint(x: 0.5, y: 0.5),
                        intensity: .subtle,
                        waveKind: .center,
                        preset: .blue,
                        respectCooldown: true
                    )
                },
                onCycleNotice: { [weak self] in
                    guard let self else { return }
                    self.noticeDisplayIndex += 1
                    self.syncUnifiedFloatingPill()
                },
                onAutoExpireNotice: { [weak self] notice in
                    self?.store.dismissGoalUpdateNotice(id: notice.id)
                },
                updateManager: updateManager
            )
            .applyAppLocale()
        )
    }

    private func ensureToastPanel() -> (NSPanel, SafeHostingController<AnyView>) {
        if let toastPanel, let toastHostingController {
            return (toastPanel, toastHostingController)
        }
        let created = createFloatingPillPanel(ignoresMouseEvents: true, rootView: makeToastRootView())
        self.toastPanel = created.0
        self.toastHostingController = created.1
        return created
    }

    private func resolvedPrimaryPopoverRect(predictedHeight: CGFloat? = nil) -> (rect: NSRect, window: NSWindow?) {
        if popover.isShown,
           let contentView = popover.contentViewController?.view,
           let popWin = contentView.window,
           popWin.isVisible {
            let boundsInWindow = contentView.convert(contentView.bounds, to: nil)
            var screenRect = popWin.convertToScreen(boundsInWindow)
            if let predictedHeight {
                let delta = predictedHeight - screenRect.height
                if !isDockPresentation { screenRect.origin.y -= delta }
                screenRect.size.height = predictedHeight
            }
            return (screenRect, popWin)
        }
        return (.zero, nil)
    }

    private func resolvedToastAnchor(predictedPrimaryHeight: CGFloat? = nil) -> (rect: NSRect, window: NSWindow?) {
        let primary = resolvedPrimaryPopoverRect(predictedHeight: predictedPrimaryHeight)
        guard primary.window != nil else { return primary }
        if case .hoverPreview = toastModel.content { return primary }
        if state.hasActiveChildPopover,
           let secView = state.activeSecondaryAnchorView,
           let secWin = secView.window,
           secWin.isVisible {
            let boundsInWindow = secView.convert(secView.bounds, to: nil)
            let screenRect = secWin.convertToScreen(boundsInWindow)
            return (screenRect, secWin)
        }

        return primary
    }

    private func bindFloatingAnchorWindows(_ windows: [NSWindow?]) {
        let validWindows = windows.compactMap { $0 }
        let ids = Set(validWindows.map { ObjectIdentifier($0) })
        if ids == Set(observedFloatingAnchorWindows.keys), !floatingAnchorObservers.isEmpty || ids.isEmpty {
            return
        }
        clearFloatingAnchorObservers()
        for win in validWindows {
            observedFloatingAnchorWindows[ObjectIdentifier(win)] = win
            let resizeObs = NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification,
                object: win,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.repositionFloatingOverlays(animated: false)
                }
            }
            let moveObs = NotificationCenter.default.addObserver(
                forName: NSWindow.didMoveNotification,
                object: win,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.repositionFloatingOverlays(animated: false)
                }
            }
            floatingAnchorObservers.append(contentsOf: [resizeObs, moveObs])
        }
    }

    private func clearFloatingAnchorObservers() {
        for obs in floatingAnchorObservers {
            NotificationCenter.default.removeObserver(obs)
        }
        floatingAnchorObservers.removeAll()
        observedFloatingAnchorWindows.removeAll()
    }

    private func clampedFrame(x: CGFloat, y: CGFloat, size: NSSize, relativeTo anchorWindow: NSWindow?) -> NSRect {
        if let visible = (anchorWindow?.screen ?? NSScreen.main)?.visibleFrame {
            let margin = FloatingGlassPanel.margin
            let minY = visible.minY + 6 - margin
            let maxX = visible.maxX - size.width - 8 + margin
            let clampedX = min(max(x, visible.minX + 8 - margin), max(visible.minX + 8 - margin, maxX))
            return NSRect(x: clampedX, y: max(y, minY), width: size.width, height: size.height)
        }
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func targetToastFrame(for panelSize: NSSize, predictedHeight: CGFloat? = nil) -> NSRect {
        let (anchorRect, anchorWindow) = resolvedToastAnchor(predictedPrimaryHeight: predictedHeight)
        guard anchorRect != .zero else {
            return .zero
        }
        let margin = FloatingGlassPanel.margin
        let pillHeight = panelSize.height - margin * 2
        let x = round(anchorRect.midX - panelSize.width * 0.5)
        var y = round(anchorRect.minY - 8 - pillHeight - margin)
        if isDockPresentation, let visible = anchorWindow?.screen?.visibleFrame,
           anchorRect.maxY + 8 + pillHeight < visible.maxY {
            y = round(anchorRect.maxY + 8 - margin)
        }
        return clampedFrame(x: x, y: y, size: panelSize, relativeTo: anchorWindow)
    }

    private func syncFloatingAnchorObservers() {
        guard toastPanel?.isVisible == true else {
            clearFloatingAnchorObservers()
            return
        }
        let toastAnchor = resolvedToastAnchor()
        let primaryAnchor = resolvedPrimaryPopoverRect()
        bindFloatingAnchorWindows([toastAnchor.window, primaryAnchor.window])
    }

    private func minimumPillWidthFloor(for content: FloatingToastContent) -> CGFloat {
        let loc = localeProvider()
        let font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        switch content {
        case .action(let message):
            let w = ceil((message as NSString).size(withAttributes: attrs).width)
            return w + 58
        case .hoverPreview(let message):
            let w = ceil((message as NSString).size(withAttributes: attrs).width)
            return w + 34
        case .notice(let notice, _, let total):
            let headline = loc.text(notice.category.headlineKey)
            let combined = headline + (notice.taskTitle.isEmpty ? "" : " · \(notice.taskTitle)")
            let w = ceil((combined as NSString).size(withAttributes: attrs).width)
            return w + (total > 1 ? 104 : 68)
        case .availableUpdate(let version):
            let badgeAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .semibold)]
            let label = String(format: loc.text("有新版本 %@"), "v\(version)")
            let btnW = ceil((loc.text("更新") as NSString).size(withAttributes: badgeAttrs).width)
            return ceil((label as NSString).size(withAttributes: attrs).width) + 88 + btnW
        case .downloadingUpdate(let version, let progress):
            let pct = Int((progress * 100).rounded())
            let label = pct > 0
                ? String(format: loc.text("正在下载 %@ · %lld%%"), "v\(version)", pct)
                : String(format: loc.text("正在下载 %@…"), "v\(version)")
            return ceil((label as NSString).size(withAttributes: attrs).width) + 56
        }
    }

    private func measurePaddedPanelSize(
        _ hosting: SafeHostingController<AnyView>,
        content: FloatingToastContent,
        maxPillWidth: CGFloat,
        minPillWidth: CGFloat,
        pillHeightRange: ClosedRange<CGFloat>
    ) -> NSSize {
        let m2 = FloatingGlassPanel.margin * 2
        let fitted = hosting.sizeThatFits(in: NSSize(width: maxPillWidth + m2, height: 64 + m2))
        let floorWidth = minimumPillWidthFloor(for: content) + m2
        let desiredWidth = max(minPillWidth + m2, max(ceil(fitted.width), floorWidth))
        let width = min(desiredWidth, maxPillWidth + m2)
        let height = min(max(pillHeightRange.lowerBound + m2, ceil(fitted.height)), pillHeightRange.upperBound + m2)
        return NSSize(width: width, height: height)
    }

    private func resolvedFloatingContent() -> FloatingToastContent? {
        if let actionMsg = state.toastMessage, !actionMsg.isEmpty {
            return .action(message: actionMsg)
        }
        if let previewMsg = state.hoverPreviewToast, !previewMsg.isEmpty {
            return .hoverPreview(message: previewMsg)
        }
        let notices = store.goalUpdateNotices
        if !notices.isEmpty {
            let safeIdx = noticeDisplayIndex % notices.count
            noticeDisplayIndex = safeIdx
            return .notice(notice: notices[safeIdx], index: safeIdx, total: notices.count)
        }
        noticeDisplayIndex = 0
        switch updateManager.bannerState {
        case .available(let version, _):
            return .availableUpdate(version: version)
        case .downloading(let version, let progress):
            return .downloadingUpdate(version: version, progress: progress)
        case .readyToInstall, nil:
            return nil
        }
    }

    private func syncUnifiedFloatingPill() {
        guard let session = state.toastSession, popover.isShown,
              let primary = popover.contentViewController?.view.window, primary.isVisible else {
            hideFloatingPill(animated: false)
            return
        }
        guard let nextContent = resolvedFloatingContent() else {
            hideFloatingPill(animated: true)
            return
        }

        toastHideTask?.cancel()
        toastHideTask = nil

        let (panel, hosting) = ensureToastPanel()
        let wasVisible = panel.isVisible && toastModel.isPresented
        panel.ignoresMouseEvents = !nextContent.isInteractive
        toastModel.content = nextContent
        hosting.rootView = makeToastRootView()

        let minWidth: CGFloat = nextContent.isInteractive ? 120 : 68
        let panelSize = measurePaddedPanelSize(
            hosting,
            content: nextContent,
            maxPillWidth: 388,
            minPillWidth: minWidth,
            pillHeightRange: 30...42
        )
        let target = targetToastFrame(for: panelSize)
        guard target.width > 0 else { return hideFloatingPill(animated: false) }

        if wasVisible {
            hosting.view.frame = NSRect(origin: .zero, size: panelSize)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                panel.animator().setFrame(target, display: true)
            }
        } else {
            toastModel.isPresented = false
            panel.setFrame(target, display: true)
            hosting.view.frame = NSRect(origin: .zero, size: panelSize)
            Task { @MainActor [weak self] in
                await Task.yield()
                guard let self, self.toastHideTask == nil, self.toastModel.content != nil,
                      self.state.toastSession == session else { return }
                self.toastModel.isPresented = true
            }
        }
        panel.orderFront(nil)
        syncFloatingAnchorObservers()
    }

    private func hideFloatingPill(animated: Bool) {
        toastHideTask?.cancel()
        toastHideTask = nil
        toastPanel?.ignoresMouseEvents = true
        toastModel.isPresented = false
        guard animated, toastPanel?.isVisible == true else {
            removeFloatingPill()
            return
        }
        toastHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(240))
            guard !Task.isCancelled, let self, !self.toastModel.isPresented else { return }
            self.removeFloatingPill()
        }
    }

    private func removeFloatingPill() {
        toastModel.content = nil
        toastPanel?.orderOut(nil)
        clearFloatingAnchorObservers()
    }

    private func repositionFloatingOverlays(predictedHeight: CGFloat? = nil, animated: Bool) {
        guard let toastPanel, toastPanel.isVisible else { return }
        let target = targetToastFrame(for: toastPanel.frame.size, predictedHeight: predictedHeight)
        guard target.width > 0 else { return hideFloatingPill(animated: false) }
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                toastPanel.animator().setFrame(target, display: true)
            }
        } else {
            toastPanel.setFrame(target, display: true)
        }
    }

    private func handleDroppedURLs(_ urls: [URL]) {
        let scope = state.selectedTaskId ?? store.snapshot?.tasks.first(where: { !$0.archived })?.id ?? "global"
        Task {
            let added = await store.addPaths(scope: scope, urls: urls)
            if popover.isShown {
                store.triggerShockwave(
                    origin: CGPoint(x: 0.90, y: 0.08),
                    intensity: .subtle,
                    waveKind: .center,
                    preset: .blue,
                    respectCooldown: true
                )
            }
            state.showToast(String(format: localeProvider().text("已添加 %lld 份资料"), added.count))
        }
    }

    func openSettings() {
        pendingReopen = false
        hasPresentedInterface = true
        closeActivityPopoverIfShown()
        hideFloatingPill(animated: false)
        MenuBarState.resignTextFocus()
        state.presentPopover(nil)
        popover.behavior = .transient
        if popover.isShown {
            popover.performClose(nil)
        }
        if settingsWindow == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 540, height: 450),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            win.title = localeProvider().text("Contexts 设置")
            win.isReleasedWhenClosed = false
            win.center()
            win.delegate = self
            let host = SafeHostingController(
                rootView: ContextsSettingsView(
                    store: store,
                    updateManager: updateManager,
                    navigation: settingsNavigation,
                    onOpenPrimaryPopover: { [weak self] in
                        self?.openPopover()
                    }
                ).applyAppLocale()
            )
            win.contentViewController = host
            settingsWindow = win
        }
        NSApp.activate()
        if settingsWindow?.isMiniaturized == true { settingsWindow?.deminiaturize(nil) }
        settingsWindow?.title = localeProvider().text("Contexts 设置")
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if let closed = notification.object as? NSWindow, closed === settingsWindow {
            closed.orderOut(nil)
        }
    }
}
