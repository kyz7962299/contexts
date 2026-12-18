import AppKit
import SwiftUI

private struct DecisionCardModel: Identifiable {
    let id: String
    let title: String
    let sourceLabel: String
    let target: AnchoredPopoverTarget
    let task: ContextTask
    let memory: MemoryItem?
    let anchorItem: ContextItem?
}

private struct PopoverWindowFinder: NSViewRepresentable {
    let onWindowChange: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = FinderView()
        view.wantsLayer = true
        view.onWindowChange = onWindowChange
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let finder = nsView as? FinderView {
            finder.onWindowChange = onWindowChange
            finder.reportIfNeeded()
        }
    }

    private final class FinderView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?
        private weak var lastReported: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            reportIfNeeded()
        }

        func reportIfNeeded() {
            guard lastReported !== window else { return }
            lastReported = window
            let captured = window
            DispatchQueue.main.async { [weak self] in
                _ = self
                self?.onWindowChange?(captured)
            }
        }
    }
}

@MainActor
private final class SwipePagingCoordinator {
    private enum AxisLock {
        case undecided
        case vertical
        case horizontal
    }

    weak var hostWindow: NSWindow?
    var canSwipe: (() -> Bool)?
    var isAtBoundary: ((CGFloat) -> Bool)?
    var onOffsetChange: ((CGFloat) -> Void)?
    var onGestureEnd: ((CGFloat, CGFloat) -> Void)?
    var onDiscreteStep: ((Int) -> Void)?

    private var monitor: Any?
    private var axis: AxisLock = .undecided
    private var accumulatedDeltaX: CGFloat = 0
    private var swallowMomentum = false
    private var lastDiscreteStepAt: TimeInterval = 0

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let windowNumber = event.windowNumber
            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            let isPrecise = event.hasPreciseScrollingDeltas
            let phaseRaw = event.phase.rawValue
            let momentumRaw = event.momentumPhase.rawValue

            let shouldConsume = MainActor.assumeIsolated {
                guard let self else { return false }
                return self.handleScroll(
                    windowNumber: windowNumber,
                    dx: dx,
                    dy: dy,
                    isPrecise: isPrecise,
                    phaseRaw: phaseRaw,
                    momentumRaw: momentumRaw
                )
            }
            return shouldConsume ? nil : event
        }
    }

    func uninstall() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func handleScroll(
        windowNumber: Int,
        dx: CGFloat,
        dy: CGFloat,
        isPrecise: Bool,
        phaseRaw: UInt,
        momentumRaw: UInt
    ) -> Bool {
        guard let hostWindow, hostWindow.windowNumber == windowNumber, canSwipe?() == true else {
            return false
        }

        if !isPrecise {
            if abs(dx) > abs(dy) * 1.15 && abs(dx) > 0.35 {
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastDiscreteStepAt >= 0.30 {
                    lastDiscreteStepAt = now
                    onDiscreteStep?(dx < 0 ? 1 : -1)
                }
                return true
            }
            return false
        }

        let phase = NSEvent.Phase(rawValue: phaseRaw)
        let momentumPhase = NSEvent.Phase(rawValue: momentumRaw)

        if momentumPhase != [] {
            if swallowMomentum {
                if momentumPhase.contains(.ended) || momentumPhase.contains(.cancelled) {
                    swallowMomentum = false
                }
                return true
            }
            return false
        }

        if phase.contains(.mayBegin) || phase.contains(.began) {
            swallowMomentum = false
            axis = .undecided
            accumulatedDeltaX = 0
        }

        if phase.contains(.ended) || phase.contains(.cancelled) {
            if axis == .horizontal {
                let total = accumulatedDeltaX
                swallowMomentum = true
                axis = .undecided
                accumulatedDeltaX = 0
                onGestureEnd?(total, dx)
                return true
            }
            axis = .undecided
            return false
        }

        if axis == .undecided {
            if abs(dx) < 1.2 && abs(dy) < 1.2 {
                return false
            }
            if abs(dx) > abs(dy) * 1.15 {
                axis = .horizontal
            } else {
                axis = .vertical
                return false
            }
        }

        if axis == .vertical {
            return false
        }

        accumulatedDeltaX += dx
        let damped = (isAtBoundary?(accumulatedDeltaX) == true) ? accumulatedDeltaX * 0.28 : accumulatedDeltaX
        onOffsetChange?(damped)
        return true
    }
}

struct MenuBarPrimaryView: View {
    @Environment(\.locale) private var locale
    let store: ContextsStore
    @Bindable var state: MenuBarState
    var onIdealHeightChange: ((CGFloat) -> Void)? = nil

    @AppStorage(MenuBarState.localSessionScanAuthorizedKey) private var localSessionScanAuthorized = false
    @Namespace private var onboardingLogoNamespace

    @State private var isDropTargeted = false
    @State private var isHoveringGoalArea = false
    @State private var isHoveringGoalPopover = false
    @State private var hoverExpandTask: Task<Void, Never>?
    @State private var isHoveringOrganizeRow = false
    @State private var pageDragOffset: CGFloat = 0
    @State private var pagingCoordinator = SwipePagingCoordinator()
    @State private var pageContentHeights: [String: CGFloat] = [:]
    @State private var heightSettleTask: Task<Void, Never>?
    @State private var heightSettleTargetDate: ContinuousClock.Instant?
    @State private var isHorizontalSwiping = false
    @State private var allowPagerTransition = false
    @State private var pagerTransitionTask: Task<Void, Never>?
    private enum OnboardingLowerSlotPhase: Equatable {
        case folderCard
        case transitioning
        case recentPicker
    }

    @State private var emptyOnboardingHeight: CGFloat = 240
    @State private var guideHeight: CGFloat = 310
    @State private var onboardingRecentExpanded = false
    @State private var onboardingLowerSlot: OnboardingLowerSlotPhase = .folderCard
    @State private var onboardingTransitionTask: Task<Void, Never>? = nil
    @State private var onboardingBusyId: String? = nil
    @State private var openUnlinkedSwipeKey: String? = nil
    @State private var hoveredDotTaskId: String? = nil
    @State private var dotHoverClearTask: Task<Void, Never>?
    @State private var copiedGuidePrompt = false
    @State private var guideBrandIconOrigin = CGPoint(x: 0.5, y: 0.22)
    @State private var detectedAgentClients: [IntegrationLinkStatus] = []
    @State private var onboardingMultiSelect = false
    @State private var selectedOnboardingPaths: Set<String> = []
    @State private var availableOrganizeCLIs: [DetectedAgentCLI] = []

    private let pageWidth: CGFloat = 412
    private let maxPopoverHeight: CGFloat = 548
    private let minPopoverHeight: CGFloat = 220

    private var activeTasks: [ContextTask] {
        store.snapshot?.tasks.filter { !$0.archived } ?? []
    }

    private var orderedTasks: [ContextTask] {
        store.sortedActiveTasks(mode: state.projectSortMode)
    }

    private var currentIndex: Int {
        let tasks = orderedTasks
        guard !tasks.isEmpty else { return 0 }
        if let id = state.selectedTaskId, let idx = tasks.firstIndex(where: { $0.id == id }) {
            return idx
        }
        return 0
    }

    private var currentTask: ContextTask? {
        let tasks = orderedTasks
        guard tasks.indices.contains(currentIndex) else { return nil }
        return tasks[currentIndex]
    }

    private var visibleOnboardingWorkspaces: [DiscoveredWorkspace] {
        let linkedPaths = Set(activeTasks.map(\.workspacePath))
        return store.discoveredWorkspaces.filter { ws in
            !ws.workspacePath.isEmpty
            && !linkedPaths.contains(ws.workspacePath)
            && !state.isDiscoveredWorkspaceIgnored(ws.workspacePath)
        }
    }

    private func estimatedPageHeight(for task: ContextTask, showPageDots: Bool) -> CGFloat {
        let activeCount = min(task.memories.count { $0.isActive && !store.optimisticallyDeletedMemoryIds.contains($0.id) }, 6)
        let decisionRows = Int(ceil(Double(activeCount) / 2.0))
        let decisionsEstimate: CGFloat = activeCount > 0 ? CGFloat(42 + decisionRows * 98) : 0
        let bottomReserve: CGFloat = showPageDots ? 34 : 12
        let raw = 54 + 86 + 72 + decisionsEstimate + 64 + bottomReserve
        return min(max(ceil(raw), minPopoverHeight), maxPopoverHeight)
    }

    private var desiredPopoverHeight: CGFloat {
        if store.onboardingBatch != nil { return 240 }
        if store.snapshot == nil {
            return 260
        }
        if state.postOnboardingGuide != nil {
            return min(max(ceil(guideHeight), 260), maxPopoverHeight)
        }
        if orderedTasks.isEmpty {
            return min(max(ceil(emptyOnboardingHeight), 220), maxPopoverHeight)
        }
        guard let task = currentTask else { return 360 }
        let measured = pageContentHeights[task.id] ?? estimatedPageHeight(for: task, showPageDots: orderedTasks.count > 1)
        return min(max(measured, minPopoverHeight), maxPopoverHeight)
    }

    private func sharedProjectCount(for task: ContextTask) -> Int {
        let shared = store.allMaterials.filter {
            $0.linkedTaskIds.contains(task.id) && $0.linkedTaskIds.count > 1
        }
        let neighborIds = Set(shared.flatMap(\.linkedTaskIds)).subtracting([task.id])
        return activeTasks.count { neighborIds.contains($0.id) }
    }

    private func popoverBinding(for target: AnchoredPopoverTarget, isActivePage: Bool = true) -> Binding<Bool> {
        guard isActivePage else {
            return .constant(false)
        }
        return Binding(
            get: { state.activePopover == target },
            set: { presented in
                if presented {
                    state.presentPopover(target)
                } else {
                    state.notePopoverDismissed(target)
                }
            }
        )
    }

    private func schedulePagerTransitionWindow(ms: Int = 380) {
        allowPagerTransition = true
        pagerTransitionTask?.cancel()
        pagerTransitionTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(ms))
            guard !Task.isCancelled else { return }
            allowPagerTransition = false
        }
    }

    private func scheduleHeightUpdate(delayMs: Int, keepLongerPending: Bool = true) {
        let targetDate = ContinuousClock.now.advanced(by: .milliseconds(delayMs))
        if keepLongerPending,
           let task = heightSettleTask, !task.isCancelled,
           let existingDate = heightSettleTargetDate, existingDate > targetDate {
            return
        }
        heightSettleTask?.cancel()
        heightSettleTargetDate = targetDate
        heightSettleTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, !isHorizontalSwiping else { return }
            heightSettleTargetDate = nil
            onIdealHeightChange?(desiredPopoverHeight)
        }
    }

    var body: some View {
        let tasks = orderedTasks
        let idx = currentIndex

        ZStack(alignment: .top) {
            Group {
                if store.snapshot == nil {
                    VStack(spacing: 14) {
                        SparkleLoadingView(size: 38)
                        Text(locale.text("正在载入上下文…"))
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.primary)
                    }
                    .frame(width: pageWidth, height: 260, alignment: .center)
                } else if let batch = store.onboardingBatch {
                    OnboardingProgressView(batch: batch, retry: retryOnboardingBatch, dismiss: finishOnboardingBatch)
                } else if let guide = state.postOnboardingGuide {
                    onboardingCompletionGuideView(guide)
                } else if tasks.isEmpty {
                    onboardingStarterScrollView
                } else {
                    HStack(spacing: 0) {
                        ForEach(Array(tasks.enumerated()), id: \.element.id) { itemIdx, task in
                            if abs(itemIdx - idx) <= 1 {
                                projectPageScrollView(for: task, isActivePage: itemIdx == idx, showPageDots: tasks.count > 1)
                                    .frame(width: pageWidth)
                            } else {
                                Color.clear
                                    .frame(width: pageWidth)
                            }
                        }
                    }
                    .frame(width: pageWidth, alignment: .leading)
                    .offset(x: -CGFloat(idx) * pageWidth + pageDragOffset.rounded())
                    .transaction { txn in
                        if !isHorizontalSwiping && !allowPagerTransition {
                            txn.animation = nil
                        }
                    }
                    .clipped()
                }
            }
            .overlay(alignment: .top) {
                if store.onboardingBatch == nil && state.postOnboardingGuide == nil {
                    topBar
                }
            }
            .overlay(alignment: .bottom) {
                if store.onboardingBatch == nil && state.postOnboardingGuide == nil {
                    Group {
                        if tasks.count > 1 {
                            pageIndicatorDots(tasks: tasks, activeIndex: idx)
                                .padding(.bottom, 7)
                        } else {
                            Color.clear
                                .frame(width: 84, height: 14)
                                .padding(.bottom, 4)
                        }
                    }
                    .appKitPopover(
                        isPresented: popoverBinding(for: .projectsDrawer),
                        arrowEdge: .bottom,
                        width: 412,
                        initialHeight: 280,
                        interactiveDismissDisabled: state.isAddingProjectInDrawer,
                        anchorState: state
                    ) { onIdealHeightChange in
                        ProjectsListPopoverView(
                            store: store,
                            state: state,
                            onIdealHeightChange: onIdealHeightChange
                        )
                        .applyAppLocale()
                    }
                }
            }

            if isDropTargeted {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .background(Color.accentColor.opacity(0.08), in: .rect(cornerRadius: 16, style: .continuous))
                    .overlay {
                        VStack(spacing: 6) {
                            Image(systemName: "arrow.down.doc")
                                .font(.title2)
                                .foregroundStyle(Color.accentColor)
                            Text(locale.text("放开以添加本地文件"))
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.primary)
                        }
                    }
                    .padding(10)
            }
        }
        .frame(width: 412)
        .frame(minHeight: minPopoverHeight, maxHeight: .infinity)
        .coordinateSpace(name: "primaryPanel")
        .background {
            PopoverWindowFinder { win in
                pagingCoordinator.hostWindow = win
            }
        }
        .shockwaveGlow(
            event: store.shockwaveEvent,
            cornerRadius: 20,
            clipsToCorners: true,
            surfaceBackgroundColor: .clear
        )
        .dropDestination(for: URL.self) { urls, location in
            guard !state.isAddingProjectInDrawer, !urls.isEmpty else { return false }
            let scope = currentTask?.id ?? "global"
            store.triggerDropShockwave(at: location, in: CGSize(width: pageWidth, height: desiredPopoverHeight))
            Task {
                let added = await store.addPaths(scope: scope, urls: urls)
                state.showToast(String(format: locale.text("已添加 %lld 份资料"), added.count))
            }
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted && !state.isAddingProjectInDrawer
        }
        .onAppear {
            configureSwipeCoordinator()
            pagingCoordinator.install()
            availableOrganizeCLIs = AgentOrganizeDispatcher.detectAvailableCLIs()
            onIdealHeightChange?(desiredPopoverHeight)
        }
        .onChange(of: state.selectedTaskId) { _, _ in
            dismissGoalHoverPopoverImmediately()
            isHoveringOrganizeRow = false
            availableOrganizeCLIs = AgentOrganizeDispatcher.detectAvailableCLIs()
        }
        .onChange(of: onboardingMultiSelect) { _, isMulti in
            if !isMulti {
                selectedOnboardingPaths.removeAll()
            }
        }
        .onChange(of: state.activePopover) { _, next in
            if next != nil {
                dismissGoalHoverPopoverImmediately()
            }
        }
        .onChange(of: state.postOnboardingGuide) { _, _ in
            copiedGuidePrompt = false
            scheduleHeightUpdate(delayMs: 16, keepLongerPending: false)
        }
        .onChange(of: desiredPopoverHeight) { _, next in
            guard !isHorizontalSwiping else { return }
            if let task = heightSettleTask, !task.isCancelled {
                scheduleHeightUpdate(delayMs: 40, keepLongerPending: true)
            } else {
                heightSettleTargetDate = nil
                onIdealHeightChange?(next)
            }
        }
        .onDisappear {
            dismissGoalHoverPopoverImmediately()
            isHoveringOrganizeRow = false
            dotHoverClearTask?.cancel()
            dotHoverClearTask = nil
            state.setHoverPreviewToast(nil)
            heightSettleTask?.cancel()
            heightSettleTask = nil
            heightSettleTargetDate = nil
            pagerTransitionTask?.cancel()
            pagerTransitionTask = nil
            onboardingTransitionTask?.cancel()
            onboardingTransitionTask = nil
            pagingCoordinator.uninstall()
        }
    }

    @ViewBuilder
    private func projectPageScrollView(for task: ContextTask, isActivePage: Bool, showPageDots: Bool) -> some View {
        let measuredHeight = pageContentHeights[task.id] ?? 0
        let overflows = measuredHeight > maxPopoverHeight
        let bottomReserve: CGFloat = showPageDots ? 34 : 12

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                goalHeroCard(for: task, isActivePage: isActivePage)
                bentoMetricsRow(for: task, isActivePage: isActivePage)
                decisionsGridSection(for: task, isActivePage: isActivePage)
                projectShiftsAndNextSection(for: task, isActivePage: isActivePage)
            }
            .padding(.horizontal, 10)
            .padding(.top, 54)
            .padding(.bottom, bottomReserve)
            .nativeScrollEdgeFeather(
                enabled: overflows,
                topClearHeight: 50,
                topFeather: 36,
                bottomClearHeight: showPageDots ? 24 : 0,
                bottomFeather: 34
            )
            .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
                guard h > 80 else { return }
                let total = h
                DispatchQueue.main.async {
                    if abs((pageContentHeights[task.id] ?? 0) - total) >= 1.5 {
                        pageContentHeights[task.id] = total
                    }
                }
            }
        }
        .scrollIndicators(.never)
        .scrollDisabled(!overflows)
    }

    private func configureSwipeCoordinator() {
        pagingCoordinator.canSwipe = { [self] in
            store.onboardingBatch == nil && state.postOnboardingGuide == nil && !state.hasActiveChildPopover && orderedTasks.count > 1
        }
        pagingCoordinator.isAtBoundary = { [self] rawDelta in
            let tasks = orderedTasks
            let idx = currentIndex
            if idx <= 0 && rawDelta > 0 { return true }
            if idx >= tasks.count - 1 && rawDelta < 0 { return true }
            return false
        }
        pagingCoordinator.onOffsetChange = { [self] offset in
            isHorizontalSwiping = true
            dismissGoalHoverPopoverImmediately()
            heightSettleTask?.cancel()
            heightSettleTargetDate = nil
            pageDragOffset = offset
        }
        pagingCoordinator.onGestureEnd = { [self] totalDelta, lastVelocityX in
            isHorizontalSwiping = false
            let tasks = orderedTasks
            let idx = currentIndex
            var targetIdx = idx
            if (totalDelta < -56 || lastVelocityX < -14), idx + 1 < tasks.count {
                targetIdx = idx + 1
            } else if (totalDelta > 56 || lastVelocityX > 14), idx - 1 >= 0 {
                targetIdx = idx - 1
            }
            scheduleHeightUpdate(delayMs: 260, keepLongerPending: false)
            schedulePagerTransitionWindow()
            withAnimation(.spring(duration: 0.34, bounce: 0.06)) {
                pageDragOffset = 0
                if tasks.indices.contains(targetIdx) {
                    state.selectedTaskId = tasks[targetIdx].id
                }
            }
        }
        pagingCoordinator.onDiscreteStep = { [self] step in
            isHorizontalSwiping = false
            let tasks = orderedTasks
            let nextIdx = min(max(currentIndex + step, 0), max(tasks.count - 1, 0))
            guard tasks.indices.contains(nextIdx), nextIdx != currentIndex else { return }
            scheduleHeightUpdate(delayMs: 260, keepLongerPending: false)
            schedulePagerTransitionWindow()
            withAnimation(.spring(duration: 0.32, bounce: 0.05)) {
                state.selectedTaskId = tasks[nextIdx].id
            }
        }
    }

    @ViewBuilder
    private func pageDotLabel(isCurrent: Bool, isHovered: Bool) -> some View {
        let dotFill = Color.primary.opacity(isCurrent ? 0.92 : 0.30)

        Group {
            if isHovered {
                let hoverTint: Color = (isCurrent ? Color.accentColor : Color.primary).opacity(0.18)
                ZStack {
                    Circle()
                        .fill(.clear)
                        .frame(width: 11, height: 11)
                        .glassEffect(.regular.tint(hoverTint).interactive(), in: .circle)
                    if isCurrent {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 4, height: 4)
                    }
                }
            } else {
                let d: CGFloat = isCurrent ? 5.5 : 4.5
                Circle()
                    .fill(dotFill)
                    .frame(width: d, height: d)
            }
        }
        .frame(width: isHovered ? 13 : 8, height: 14)
        .contentShape(.rect)
    }

    private func pageIndicatorDots(tasks: [ContextTask], activeIndex: Int) -> some View {
        let pinnedCount = tasks.prefix(while: \.isPinned).count

        return HStack(spacing: 4) {
            ForEach(Array(tasks.enumerated()), id: \.element.id) { idx, task in
                let isCurrent = idx == activeIndex
                let isDotHovered = hoveredDotTaskId == task.id
                if pinnedCount > 0 && pinnedCount < tasks.count && idx == pinnedCount {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(0.32))
                        .frame(width: 1.5, height: 7)
                        .padding(.horizontal, 1.5)
                }

                Button {
                    guard idx != activeIndex else { return }
                    dotHoverClearTask?.cancel()
                    dotHoverClearTask = nil
                    hoveredDotTaskId = nil
                    state.setHoverPreviewToast(nil)
                    isHorizontalSwiping = false
                    allowPagerTransition = false
                    pagerTransitionTask?.cancel()
                    pagerTransitionTask = nil
                    pageDragOffset = 0
                    state.selectedTaskId = task.id
                    onIdealHeightChange?(desiredPopoverHeight)
                } label: {
                    pageDotLabel(isCurrent: isCurrent, isHovered: isDotHovered)
                }
                .buttonStyle(NoFlashButtonStyle())
                .onHover { inside in
                    if inside {
                        dotHoverClearTask?.cancel()
                        dotHoverClearTask = nil
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                            hoveredDotTaskId = task.id
                        }
                        state.setHoverPreviewToast(task.title)
                    } else {
                        dotHoverClearTask?.cancel()
                        let targetId = task.id
                        dotHoverClearTask = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(85))
                            guard !Task.isCancelled, hoveredDotTaskId == targetId else { return }
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                hoveredDotTaskId = nil
                            }
                            state.setHoverPreviewToast(nil)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 7)
        .frame(height: 18)
        .background(Color.primary.opacity(0.06), in: .capsule)
    }

    private func projectDateSubtitle(for task: ContextTask) -> String? {
        let effectiveCreated = task.effectiveCreatedAt
        let hasUpdated = ContextDateFormatter.parse(task.updatedAt) != nil
        let hasCreated = ContextDateFormatter.parse(effectiveCreated) != nil
        if hasUpdated && hasCreated {
            let updated = ContextDateFormatter.relativeDateTime(for: task.updatedAt, locale: locale)
            let created = ContextDateFormatter.dayLabel(for: effectiveCreated, locale: locale)
            return String(format: locale.text("更新 %@ · 始于 %@"), updated, created)
        }
        if hasUpdated {
            return String(format: locale.text("更新 %@"), ContextDateFormatter.relativeDateTime(for: task.updatedAt, locale: locale))
        }
        if hasCreated {
            return String(format: locale.text("始于 %@"), ContextDateFormatter.dayLabel(for: effectiveCreated, locale: locale))
        }
        return nil
    }

    // MARK: - Top Header

    private struct InstallUpdateButton: View {
        @Environment(AppUpdateManager.self) private var updateManager
        @Environment(\.locale) private var locale

        var body: some View {
            if case .readyToInstall(let release, _) = updateManager.state {
                let title = updateManager.installButtonTitle(in: locale)
                LiquidGlassCircleIconButton(
                    systemImage: "square.and.arrow.down",
                    tintColor: Color(red: 0.25, green: 0.66, blue: 1),
                    isLoading: updateManager.isInstalling
                ) {
                    updateManager.performPrimaryBannerAction()
                }
                .disabled(updateManager.isInstalling)
                .accessibilityLabel(title)
                .accessibilityValue("v\(release.version)")
                .help("\(title) · v\(release.version)")
            }
        }
    }

    private var folderCircleLabel: some View {
        LiquidGlassCircleIconLabel(systemImage: AppSymbols.folderOpen, fontSize: 14, weight: .medium)
    }

    private var topBar: some View {
        let isOnboarding = orderedTasks.isEmpty

        return GlassEffectContainer(spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                if isOnboarding {
                    ContextsGlassBrandIcon(size: 28)
                        .matchedGeometryEffect(id: "contextsBrandMark", in: onboardingLogoNamespace)
                } else {
                    Button {
                        if state.activePopover == .newProject {
                            MenuBarState.resignTextFocus()
                            state.presentPopover(nil)
                        } else {
                            state.togglePopover(.projectsDrawer)
                        }
                    } label: {
                        folderCircleLabel
                    }
                    .buttonStyle(NoFlashButtonStyle())
                    .help(locale.text("全部项目"))
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(verbatim: currentTask?.title ?? "Contexts")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if let subtitle = currentTask.flatMap(projectDateSubtitle(for:)) {
                        Text(verbatim: subtitle)
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                }
                .id(currentTask?.id ?? "none")
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.18), value: currentTask?.id)

                Spacer(minLength: 4)

                if isOnboarding {
                    if onboardingMultiSelect && !selectedOnboardingPaths.isEmpty {
                        Button {
                            commitOnboardingBatchImport()
                        } label: {
                            Text(locale.text("新接入"))
                                .font(.callout.weight(.semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .menuBarProminentGlassCapsule(tint: .contextsActionBlue)
                        }
                        .buttonStyle(NoFlashButtonStyle())
                    } else if localSessionScanAuthorized && (store.isDiscoveringWorkspaces || !store.hasLoadedDiscoveredWorkspaces) {
                        SparkleLoadingView(size: 15)
                            .frame(width: 32, height: 32, alignment: .center)
                            .transition(.opacity)
                    } else if localSessionScanAuthorized && onboardingRecentExpanded {
                        Button {
                            Task {
                                await store.refreshDiscoveredWorkspaces(providers: enabledScannerProviders, force: true)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 12, weight: .semibold))
                                Text(locale.text("刷新"))
                                    .font(.callout.weight(.medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 11)
                            .frame(height: 32)
                            .glassEffect(.regular.interactive(), in: .capsule)
                            .contentShape(.capsule)
                        }
                        .buttonStyle(NoFlashButtonStyle())
                        .transition(.opacity)
                    }
                } else {
                    if let activeAgent = currentTask.flatMap({ store.organizingAgentByTaskId[$0.id] }) {
                        HStack(spacing: 5) {
                            SparkleLoadingView(size: 12)
                            Text(verbatim: activeAgent)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        .padding(.trailing, 2)
                        .transition(.opacity)
                    } else if store.isRefreshingWorkspace {
                        SparkleLoadingView(size: 13)
                            .padding(.trailing, 2)
                    }
                }

                InstallUpdateButton()

                if !isOnboarding {
                    LiquidGlassCircleIconButton(
                        systemImage: "magnifyingglass",
                        fontSize: 14,
                        weight: .medium
                    ) {
                        state.searchAllProjects = false
                        state.materialFilter = .all
                        state.togglePopover(.materials(searchFocused: true))
                    }
                    .help(locale.text("搜索资料与原话"))
                    .appKitPopover(
                        isPresented: popoverBinding(for: .materials(searchFocused: true)),
                        arrowEdge: .top,
                        width: 368,
                        initialHeight: MaterialsListPopoverView.searchHeight(for: currentTask),
                        anchorState: state
                    ) { onIdealHeightChange in
                        MaterialsListPopoverView(
                            currentTask: currentTask,
                            store: store,
                            state: state,
                            focusSearch: true,
                            onIdealHeightChange: onIdealHeightChange
                        )
                        .applyAppLocale()
                    }
                }
            }
            .frame(height: 32)
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private func commitOnboardingBatchImport() {
        let chosen = visibleOnboardingWorkspaces.filter { selectedOnboardingPaths.contains($0.workspacePath) }
        guard !chosen.isEmpty, !store.isBusy else { return }
        Task {
            await store.startOnboardingBatch(chosen)
            if store.onboardingBatch?.pending.isEmpty == true { finishOnboardingBatch() }
        }
    }

    private func retryOnboardingBatch() {
        Task {
            await store.runOnboardingBatch()
            if store.onboardingBatch?.pending.isEmpty == true { finishOnboardingBatch() }
        }
    }

    private func finishOnboardingBatch() {
        guard let batch = store.onboardingBatch else { return }
        selectedOnboardingPaths.removeAll()
        withAnimation(.spring(duration: 0.56, bounce: 0.16)) {
            store.dismissOnboardingBatch()
            if let first = batch.successes.first {
                state.selectedTaskId = first.id
                state.postOnboardingGuide = PostOnboardingGuideContext(tasks: batch.successes, isTakeover: true)
            }
        }
    }

    private func triggerOrganize(for task: ContextTask) {
        AgentOrganizeActionRunner.trigger(for: task, store: store, state: state, locale: locale)
    }

    // MARK: - Hero Goal

    private func goalHeroCard(for task: ContextTask, isActivePage: Bool) -> some View {
        let wsMap = task.workspaceMap
        let summaryLines = nonEmptyLines(task.currentSummary)
        let bgLines = nonEmptyLines(wsMap?.background ?? "")
        let rawLead = summaryLines.first ?? bgLines.first
        let splitLead = rawLead.map(splitGlanceableGoal)
        let primaryGoal = splitLead?.lead
        let extraBg = (splitLead?.overflow ?? [])
            + Array(summaryLines.dropFirst())
            + bgLines.filter { line in
                !summaryLines.contains(line) &&
                line != rawLead && line != primaryGoal && !(splitLead?.overflow.contains(line) ?? false)
            }

        let goalPopoverBinding = Binding<Bool>(
            get: { isActivePage && !extraBg.isEmpty && state.isGoalHoverPopoverPresented && state.activePopover == nil },
            set: { presented in
                if !presented {
                    isHoveringGoalPopover = false
                    state.isGoalHoverPopoverPresented = false
                } else if isActivePage && !extraBg.isEmpty && state.activePopover == nil {
                    state.isGoalHoverPopoverPresented = true
                }
            }
        )

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: "flag.pattern.checkered.2.crossed")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)

                Text(locale.text("目标与上下文"))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 4)

            if let primaryGoal {
                Text(verbatim: primaryGoal)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineSpacing(3.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            } else {
                let runningAgent = store.organizingAgentByTaskId[task.id]
                let isOrganizing = runningAgent != nil || store.organizingTaskIds.contains(task.id)

                VStack(alignment: .leading, spacing: 8) {
                    Text(locale.text("拖入文件或交由外部 Agent 写入目标与摘要后，这里会自动展示项目脉络。"))
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .lineSpacing(3)

                    if !task.workspacePath.isEmpty && !isOrganizing {
                        let _ = store.organizePreferenceVersion
                        let chosen = store.preferredOrganizeAgent(forTaskId: task.id)
                        let resolved = AgentOrganizeDispatcher.resolvedTarget(forChoice: chosen, available: availableOrganizeCLIs)
                        let resolvedName = resolved?.clientName ?? chosen.clientDisplayName
                        let showPicker = isHoveringOrganizeRow

                        GlassEffectContainer(spacing: 6) {
                            HStack(spacing: 6) {
                                Button {
                                    triggerOrganize(for: task)
                                } label: {
                                    HStack(spacing: 6) {
                                        if let iconKey = resolved?.choice.providerIconKey ?? chosen.providerIconKey {
                                            ProviderBrandIcon(provider: iconKey, size: 12)
                                                .foregroundStyle(.primary)
                                        } else {
                                            Image(systemName: "sparkles")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                        }
                                        Text(
                                            verbatim: resolved != nil
                                                ? String(format: locale.text("交由 %@ 整理"), resolvedName)
                                                : locale.text("交由 Agent 整理")
                                        )
                                        .font(.footnote.weight(.medium))
                                        .foregroundStyle(.primary)
                                    }
                                    .padding(.horizontal, 12)
                                    .frame(height: 28)
                                    .glassEffect(.regular.interactive(), in: .capsule)
                                    .contentShape(.capsule)
                                }
                                .buttonStyle(NoFlashButtonStyle())

                                if showPicker {
                                    AgentOrganizePickerMenu(
                                        taskId: task.id,
                                        store: store,
                                        availableCLIs: availableOrganizeCLIs,
                                        diameter: 28,
                                        iconSize: 9,
                                        disabled: false
                                    )
                                    .transition(.scale(scale: 0.78).combined(with: .opacity))
                                }
                            }
                            .contentShape(.rect)
                            .onHover { inside in
                                withAnimation(.spring(duration: 0.22, bounce: 0.14)) {
                                    isHoveringOrganizeRow = inside
                                }
                            }
                            .animation(.spring(duration: 0.22, bounce: 0.14), value: showPicker)
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .leading)))
                    }
                }
                .padding(.horizontal, 4)
                .animation(.easeInOut(duration: 0.20), value: isOrganizing)
            }
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .onHover { inside in
            handleGoalAreaHover(inside, hasExtra: isActivePage && !extraBg.isEmpty)
        }
        .appKitPopover(
            isPresented: goalPopoverBinding,
            arrowEdge: .trailing,
            width: 320,
            initialHeight: 160,
            anchorState: nil
        ) { onIdealHeightChange in
            GoalContextHoverPopoverView(
                primaryGoal: primaryGoal,
                extraLines: extraBg,
                onIdealHeightChange: onIdealHeightChange,
                onHoverChange: { handleGoalPopoverHover($0) }
            )
            .applyAppLocale()
        }
    }

    private func handleGoalAreaHover(_ inside: Bool, hasExtra: Bool) {
        isHoveringGoalArea = inside
        hoverExpandTask?.cancel()
        hoverExpandTask = nil

        guard hasExtra else {
            if !inside && !isHoveringGoalPopover {
                state.isGoalHoverPopoverPresented = false
            }
            return
        }

        if inside {
            guard state.activePopover == nil, !isHorizontalSwiping else { return }
            hoverExpandTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(110))
                guard !Task.isCancelled,
                      isHoveringGoalArea,
                      state.activePopover == nil,
                      !isHorizontalSwiping else {
                    return
                }
                state.isGoalHoverPopoverPresented = true
            }
        } else {
            hoverExpandTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(160))
                guard !Task.isCancelled,
                      !isHoveringGoalArea,
                      !isHoveringGoalPopover else {
                    return
                }
                state.isGoalHoverPopoverPresented = false
            }
        }
    }

    private func handleGoalPopoverHover(_ inside: Bool) {
        isHoveringGoalPopover = inside
        hoverExpandTask?.cancel()
        hoverExpandTask = nil
        guard !inside else { return }

        hoverExpandTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled,
                  !isHoveringGoalArea,
                  !isHoveringGoalPopover else {
                return
            }
            state.isGoalHoverPopoverPresented = false
        }
    }

    private func dismissGoalHoverPopoverImmediately() {
        hoverExpandTask?.cancel()
        hoverExpandTask = nil
        isHoveringGoalArea = false
        isHoveringGoalPopover = false
        state.isGoalHoverPopoverPresented = false
    }

    // MARK: - 2D Bento Row (Project-Scoped, Equal-Height 3 Columns)

    private func bentoMetricsRow(for task: ContextTask, isActivePage: Bool) -> some View {
        let matCount = task.nonSessionItems.count
        let sharedCount = sharedProjectCount(for: task)
        let health = task.workspaceHealth
        let healthLabel = locale.text(health?.gradeKey ?? "未就绪")
        let materialsTarget = AnchoredPopoverTarget.materials(searchFocused: false)
        let sharedTarget = AnchoredPopoverTarget.sharedProjects
        let healthTarget = AnchoredPopoverTarget.workspaceHealth

        return GlassEffectContainer(spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Button {
                    state.searchAllProjects = false
                    state.materialFilter = .all
                    state.togglePopover(materialsTarget)
                } label: {
                    bentoTileContent(
                        id: "bento:materials:\(task.id)",
                        icon: AppSymbols.allMaterials,
                        metric: "\(matCount)",
                        caption: locale.text("项目资料"),
                        isLoading: store.isRefreshingWorkspace && matCount == 0
                    )
                }
                .buttonStyle(NoFlashButtonStyle())
                .appKitPopover(
                    isPresented: popoverBinding(for: materialsTarget, isActivePage: isActivePage),
                    arrowEdge: .trailing,
                    width: 368,
                    initialHeight: 360,
                    anchorState: state
                ) { onIdealHeightChange in
                    MaterialsListPopoverView(
                        currentTask: task,
                        store: store,
                        state: state,
                        focusSearch: false,
                        onIdealHeightChange: onIdealHeightChange
                    )
                    .applyAppLocale()
                }

                Button {
                    state.togglePopover(sharedTarget)
                } label: {
                    bentoTileContent(
                        id: "bento:shared:\(task.id)",
                        icon: "point.3.connected.trianglepath.dotted",
                        metric: "\(sharedCount)",
                        caption: locale.text("关联项目")
                    )
                }
                .buttonStyle(NoFlashButtonStyle())
                .appKitPopover(
                    isPresented: popoverBinding(for: sharedTarget, isActivePage: isActivePage),
                    arrowEdge: .trailing,
                    width: 368,
                    initialHeight: 280,
                    anchorState: state
                ) { onIdealHeightChange in
                    SharedProjectsPopoverView(
                        currentTask: task,
                        store: store,
                        state: state,
                        onIdealHeightChange: onIdealHeightChange
                    )
                    .applyAppLocale()
                }

                Button {
                    state.togglePopover(healthTarget)
                } label: {
                    bentoTileContent(
                        id: "bento:health:\(task.id)",
                        icon: health?.aqiSymbol ?? "aqi.high",
                        metric: healthLabel,
                        caption: locale.text("上下文整洁度"),
                        metricColor: .primary,
                        metricFontSize: 18,
                        isLoading: store.isRefreshingWorkspace
                    )
                }
                .buttonStyle(NoFlashButtonStyle())
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("primaryPanel")) } action: { rect in
                    guard isActivePage else { return }
                    let w = pageWidth
                    let h = pageContentHeights[task.id] ?? desiredPopoverHeight
                    guard w > 1, h > 1 else { return }
                    let next = CGPoint(
                        x: min(max(rect.midX / w, 0.08), 0.92),
                        y: min(max(rect.midY / h, 0.08), 0.92)
                    )
                    DispatchQueue.main.async {
                        if abs(state.healthTileShockwaveOrigin.x - next.x) >= 0.005
                            || abs(state.healthTileShockwaveOrigin.y - next.y) >= 0.005 {
                            state.healthTileShockwaveOrigin = next
                        }
                    }
                }
                .appKitPopover(
                    isPresented: popoverBinding(for: healthTarget, isActivePage: isActivePage),
                    arrowEdge: .trailing,
                    width: 348,
                    initialHeight: 320,
                    anchorState: state
                ) { onIdealHeightChange in
                    WorkspaceHealthPopoverView(
                        task: task,
                        store: store,
                        state: state,
                        onIdealHeightChange: onIdealHeightChange
                    )
                    .applyAppLocale()
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func bentoTileContent(
        id _: String,
        icon: String,
        metric: String,
        caption: String,
        metricColor: Color = .primary,
        metricFontSize: CGFloat = 24,
        isLoading: Bool = false
    ) -> some View {
        BentoMetricTileView(
            icon: icon,
            metric: metric,
            caption: caption,
            metricColor: metricColor,
            metricFontSize: metricFontSize,
            isLoading: isLoading
        )
    }

    // MARK: - 2D Key Decisions Grid (uniform 2-column rows; odd trailing card stays half-width)

    @ViewBuilder
    private func decisionsGridSection(
        for task: ContextTask,
        isActivePage: Bool
    ) -> some View {
        let activeMemories = task.memories.filter { $0.isActive && !store.optimisticallyDeletedMemoryIds.contains($0.id) }
        let cards: [DecisionCardModel] = activeMemories.prefix(6).map { mem in
            let anchor = mem.sourceAnchor.flatMap { anc in task.items.first { $0.id == anc.itemId } }
            return DecisionCardModel(
                id: "mem:\(mem.id)",
                title: cleanGlanceableDecision(mem.content),
                sourceLabel: anchor?.title ?? mem.sourceAnchor?.label ?? task.title,
                target: .decisionMemory(taskId: task.id, memoryId: mem.id),
                task: task,
                memory: mem,
                anchorItem: anchor
            )
        }

        if !cards.isEmpty {
            let rowStarts = Array(stride(from: 0, to: cards.count, by: 2))

            VStack(alignment: .leading, spacing: 9) {
                MenuBarHairlineDivider()
                    .padding(.horizontal, 4)

                sectionLabel(locale.text("关键判断"), systemImage: "checkmark.seal.fill")
                    .padding(.horizontal, 4)

                GlassEffectContainer(spacing: 12) {
                    VStack(spacing: 12) {
                        ForEach(rowStarts, id: \.self) { rowStart in
                            HStack(alignment: .top, spacing: 12) {
                                decisionGridCard(cards[rowStart], isActivePage: isActivePage)
                                if rowStart + 1 < cards.count {
                                    decisionGridCard(cards[rowStart + 1], isActivePage: isActivePage)
                                } else {
                                    Color.clear
                                        .frame(maxWidth: .infinity)
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func decisionGridCard(_ card: DecisionCardModel, isActivePage: Bool) -> some View {
        let active = isActivePage && state.activePopover == card.target

        return Button {
            state.togglePopover(card.target)
        } label: {
            DecisionCardLabelView(card: card, isSelected: active)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .buttonStyle(NoFlashButtonStyle())
        .appKitPopover(
            isPresented: popoverBinding(for: card.target, isActivePage: isActivePage),
            arrowEdge: .trailing,
            width: (card.memory != nil || card.anchorItem.flatMap { store.materialsByKey[$0.resolvedCanonicalKey] } != nil) ? 368 : 280,
            initialHeight: card.memory != nil ? 260 : (card.anchorItem.flatMap { store.materialsByKey[$0.resolvedCanonicalKey] } != nil ? 360 : 180),
            anchorState: state
        ) { onIdealHeightChange in
            Group {
                if let memory = card.memory {
                    DecisionMemoryPopoverView(
                        task: card.task,
                        memory: memory,
                        anchorItem: card.anchorItem,
                        store: store,
                        state: state,
                        onIdealHeightChange: onIdealHeightChange
                    )
                } else if let mat = card.anchorItem.flatMap({ store.materialsByKey[$0.resolvedCanonicalKey] }) {
                    MaterialDetailPopoverView(
                        material: mat,
                        store: store,
                        state: state,
                        onIdealHeightChange: onIdealHeightChange
                    )
                } else {
                    EmptyPlaceholderView(systemImage: "doc.text", title: card.sourceLabel)
                        .frame(width: 280, height: 180)
                        .onAppear {
                            DispatchQueue.main.async {
                                onIdealHeightChange(180)
                            }
                        }
                }
            }
            .applyAppLocale()
        }
    }

    private func sectionLabel(_ title: String, systemImage: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.primary)
            Text(verbatim: title)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.primary)
        }
    }

    @ViewBuilder
    private func projectShiftsAndNextSection(for task: ContextTask, isActivePage: Bool) -> some View {
        let nextLine = ProjectMapPresentation.steps(task.workspaceMap?.nextSteps ?? "").first { !$0.completed }?.text
        let shiftCount = task.directionShiftCount
        let active = isActivePage && state.activePopover == .projectHistory
        let previewText = nextLine ?? (shiftCount > 0 ? String(format: locale.text("%lld 条方向调整"), shiftCount) : locale.text("沿初始目标推进"))

        VStack(alignment: .leading, spacing: 9) {
            MenuBarHairlineDivider()
                .padding(.horizontal, 4)

            GlassEffectContainer(spacing: 12) {
                Button {
                    state.togglePopover(.projectHistory)
                } label: {
                    ProjectShiftRowLabelView(
                        previewText: previewText,
                        shiftCount: shiftCount,
                        isSelected: active
                    )
                }
                .buttonStyle(NoFlashButtonStyle())
                .appKitPopover(
                    isPresented: popoverBinding(for: .projectHistory, isActivePage: isActivePage),
                    arrowEdge: .trailing,
                    width: 368,
                    initialHeight: 300,
                    anchorState: state
                ) { onIdealHeightChange in
                    ProjectHistoryPopoverView(
                        task: task,
                        store: store,
                        state: state,
                        onIdealHeightChange: onIdealHeightChange
                    )
                    .applyAppLocale()
                }
            }
        }
    }

    private var onboardingStarterScrollView: some View {
        let overflows = emptyOnboardingHeight > maxPopoverHeight

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                Text(locale.text("选择一种情景开始"))
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 4)

                VStack(spacing: 10) {
                    scenarioOptionCard(
                        id: "onboarding:recent",
                        icon: "sparkles.rectangle.stack",
                        title: locale.text("接手进行中的工作"),
                        subtitle: onboardingRecentSubtitle,
                        accessory: onboardingRecentExpanded ? "chevron.down" : "chevron.right"
                    ) {
                        setOnboardingRecentExpanded(!onboardingRecentExpanded)
                    }

                    switch onboardingLowerSlot {
                    case .recentPicker:
                        onboardingRecentPicker
                            .transition(
                                .asymmetric(
                                    insertion: .opacity.combined(with: .offset(y: 6)),
                                    removal: .opacity.combined(with: .offset(y: -4))
                                )
                            )
                    case .folderCard:
                        scenarioOptionCard(
                            id: "onboarding:folder",
                            icon: "folder.badge.plus",
                            title: locale.text("从零开始新项目"),
                            subtitle: locale.text("连接一个本地文件夹，为新任务建立独立上下文索引"),
                            accessory: nil
                        ) {
                            state.togglePopover(.newProject)
                        }
                        .appKitPopover(
                            isPresented: popoverBinding(for: .newProject),
                            arrowEdge: .bottom,
                            width: pageWidth,
                            initialHeight: 142,
                            interactiveDismissDisabled: true,
                            anchorState: state
                        ) { onIdealHeightChange in
                            NewProjectPopoverView(
                                store: store,
                                state: state,
                                panelWidth: pageWidth,
                                showRecentWorkspaces: false,
                                suppressDefaultShockwave: true,
                                onIdealHeightChange: onIdealHeightChange,
                                onCreated: { created in
                                    MenuBarState.resignTextFocus()
                                    state.presentPopover(nil)
                                    withAnimation(.spring(duration: 0.56, bounce: 0.16)) {
                                        state.selectedTaskId = created.id
                                        state.postOnboardingGuide = PostOnboardingGuideContext(
                                            tasks: [
                                                PostOnboardingTaskSummary(
                                                    id: created.id,
                                                    title: created.title,
                                                    workspacePath: created.workspacePath
                                                )
                                            ],
                                            isTakeover: false
                                        )
                                    }
                                }
                            )
                            .applyAppLocale()
                        }
                        .transition(
                            .asymmetric(
                                insertion: .opacity.combined(with: .offset(y: 6)),
                                removal: .opacity.combined(with: .offset(y: -4))
                            )
                        )
                    case .transitioning:
                        EmptyView()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.horizontal, 10)
            .padding(.top, 54)
            .padding(.bottom, 12)
            .nativeScrollEdgeFeather(
                enabled: overflows,
                topClearHeight: 50,
                topFeather: 34,
                bottomClearHeight: 0,
                bottomFeather: 30
            )
            .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
                guard onboardingLowerSlot != .transitioning else { return }
                let total = h
                DispatchQueue.main.async {
                    if h > 100 && abs(emptyOnboardingHeight - total) >= 1.5 {
                        emptyOnboardingHeight = total
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: max(desiredPopoverHeight, minPopoverHeight), alignment: .topLeading)
        }
        .defaultScrollAnchor(.top)
        .scrollIndicators(.never)
        .scrollDisabled(!overflows)
        .onAppear {
            refreshDetectedAgentClients()
        }
        .task(id: localSessionScanAuthorized) {
            guard localSessionScanAuthorized else { return }
            await store.refreshDiscoveredWorkspaces(providers: enabledScannerProviders)
        }
    }

    private func setOnboardingRecentExpanded(_ expand: Bool) {
        guard onboardingRecentExpanded != expand else { return }
        if expand && state.activePopover == .newProject {
            state.presentPopover(nil)
        }
        onboardingTransitionTask?.cancel()
        onboardingRecentExpanded = expand
        if expand && localSessionScanAuthorized && (!store.hasLoadedDiscoveredWorkspaces || visibleOnboardingWorkspaces.isEmpty) {
            Task { await store.refreshDiscoveredWorkspaces(providers: enabledScannerProviders, force: true) }
        }
        withAnimation(.easeOut(duration: 0.14)) {
            onboardingLowerSlot = .transitioning
        }
        onboardingTransitionTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(135))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
                onboardingLowerSlot = expand ? .recentPicker : .folderCard
            }
        }
    }

    @ViewBuilder
    private func onboardingCompletionGuideView(_ guide: PostOnboardingGuideContext) -> some View {
        let takeoverPrompt: String = if guide.isBatch {
            String(
                format: locale.text("请依次为以下 %lld 个项目运行 ctxs show --cwd \"<工作区路径>\" 读取项目地图与索引上下文，再对照我们之前的讨论继续推进；如有新的关键判断、资料或方向调整，也请同步更新："),
                guide.tasks.count
            ) + "\n" + guide.tasks.map { "- \($0.title): \($0.workspacePath)" }.joined(separator: "\n")
        } else {
            String(
                format: locale.text("请先运行 ctxs show --cwd \"%@\" 读取项目地图与索引上下文，再对照我们之前的讨论继续推进；如有新的关键判断、资料或方向调整，也请同步更新。"),
                guide.workspacePath
            )
        }

        let headingText: String = if guide.isBatch {
            String(format: locale.text(guide.isTakeover ? "已接手 %lld 个项目" : "已接入 %lld 个项目"), guide.tasks.count)
        } else {
            String(format: locale.text(guide.isTakeover ? "已接手「%@」" : "已接入「%@」"), guide.taskTitle)
        }

        let subtitleText: String = if guide.isTakeover {
            guide.isBatch
                ? String(format: locale.text("点击下方复制提示词，切回你与 Agent 的对话窗口粘贴发送，即可一次性按 Contexts 接手这 %lld 个项目。"), guide.tasks.count)
                : locale.text("点击下方复制提示词，切回你刚才与 Agent 的对话窗口粘贴发送，即可直观对比接入 Contexts 前后的上下文整理效果。")
        } else {
            locale.text("已为该工作区建立独立索引。接下来只需正常与 Agent 对话，或把重要文件拖入此处，项目地图会自动保持同步。")
        }

        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 14) {
                ContextsGlassBrandIcon(size: 68)
                    .matchedGeometryEffect(id: "contextsBrandMark", in: onboardingLogoNamespace)
                    .padding(.top, 6)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("onboardingGuideSpace")) } action: { rect in
                        let containerHeight = min(max(ceil(guideHeight), 260), maxPopoverHeight)
                        let nx = min(max(rect.midX / pageWidth, 0.10), 0.90)
                        let ny = min(max(rect.midY / containerHeight, 0.08), 0.90)
                        let next = CGPoint(x: nx, y: ny)
                        DispatchQueue.main.async {
                            if abs(guideBrandIconOrigin.x - next.x) >= 0.005 || abs(guideBrandIconOrigin.y - next.y) >= 0.005 {
                                guideBrandIconOrigin = next
                            }
                        }
                    }

                VStack(spacing: 6) {
                    Text(verbatim: headingText)
                        .font(.system(size: 16.5, weight: .bold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)

                    if guide.isBatch {
                        let previewNames = guide.tasks.prefix(4).map(\.title).joined(separator: " · ")
                        let extraSuffix = guide.tasks.count > 4
                            ? " " + String(format: locale.text("等 %lld 个项目"), guide.tasks.count)
                            : ""
                        Text(verbatim: previewNames + extraSuffix)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .padding(.horizontal, 12)
                    }

                    Text(verbatim: subtitleText)
                        .font(.footnote)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .padding(.horizontal, 8)
                }

                GlassEffectContainer(spacing: 10) {
                    VStack(spacing: 8) {
                        if guide.isTakeover {
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(takeoverPrompt, forType: .string)
                                withAnimation(.spring(duration: 0.28, bounce: 0.12)) {
                                    copiedGuidePrompt = true
                                }
                                store.triggerShockwave(
                                    origin: CGPoint(x: 0.5, y: 0.72),
                                    intensity: .subtle,
                                    waveKind: .center,
                                    preset: .blue,
                                    respectCooldown: false
                                )
                                state.showToast(locale.text("已复制提示词"))
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: copiedGuidePrompt ? "checkmark" : "doc.on.doc")
                                        .font(.callout.weight(.semibold))
                                    Text(locale.text(copiedGuidePrompt ? "已复制，回到对话粘贴发送即可" : "复制提示词"))
                                        .font(.callout.weight(.semibold))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 36)
                                .menuBarProminentGlassCapsule(tint: .contextsActionBlue)
                            }
                            .buttonStyle(NoFlashButtonStyle())
                        }

                        Button {
                            withAnimation(.spring(duration: 0.42, bounce: 0.12)) {
                                state.postOnboardingGuide = nil
                            }
                        } label: {
                            Text(locale.text("进入 Contexts"))
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 34)
                                .glassEffect(.regular.interactive(), in: .capsule)
                                .contentShape(.capsule)
                        }
                        .buttonStyle(NoFlashButtonStyle())
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 18)
            .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
                DispatchQueue.main.async {
                    if h > 160 && abs(guideHeight - h) >= 1.5 {
                        guideHeight = h
                    }
                }
            }
        }
        .coordinateSpace(name: "onboardingGuideSpace")
        .scrollIndicators(.never)
        .task(id: guide.taskId) {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            store.triggerShockwave(
                origin: guideBrandIconOrigin,
                intensity: .full,
                waveKind: .center,
                preset: .blue,
                respectCooldown: false
            )
        }
    }

    private var onboardingDetectedClientsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)

                Text(locale.text(detectedAgentClients.isEmpty ? "未检测到本机 Agent 客户端" : "已自动识别本机 Agent 客户端"))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
            }

            if !detectedAgentClients.isEmpty {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 14),
                        GridItem(.flexible(), spacing: 14),
                    ],
                    alignment: .leading,
                    spacing: 8
                ) {
                    ForEach(detectedAgentClients) { client in
                        HStack(spacing: 7) {
                            ProviderBrandIcon(provider: client.clientName, size: 15)
                                .foregroundStyle(client.enabled ? Color.primary : Color.secondary)

                            Text(locale.text(client.clientName))
                                .font(.callout.weight(.medium))
                                .foregroundStyle(client.enabled ? Color.primary : Color.secondary)
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            Toggle("", isOn: Binding(
                                get: { client.enabled },
                                set: { enabled in
                                    setDetectedAgentClientEnabled(client, enabled: enabled)
                                }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                        }
                        .padding(.horizontal, 2)
                        .padding(.vertical, 3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
    }

    private var enabledScannerProviders: [String] {
        let activeClients = detectedAgentClients.filter(\.enabled).map(\.clientName)
        var keys: [String] = []
        for name in activeClients {
            let lower = name.lowercased()
            if lower.contains("codex"), !keys.contains("codex") { keys.append("codex") }
            if lower.contains("claude"), !keys.contains("claude") { keys.append("claude") }
            if lower.contains("antigravity") || lower.contains("gemini"), !keys.contains("antigravity") {
                keys.append("antigravity")
            }
            if lower == "pi" || lower.hasPrefix("pi "), !keys.contains("pi") { keys.append("pi") }
        }
        return keys
    }

    private func refreshDetectedAgentClients(sync: Bool = false) {
        let wsURL = WorkspaceConfiguration.load()?.workspaceURL
        if sync, let wsURL, let synced = try? AgentIntegrationInstaller.sync(workspaceURL: wsURL) {
            detectedAgentClients = synced.filter(\.isAgentClient)
            return
        }
        detectedAgentClients = AgentIntegrationInstaller
            .inspectStatus(workspaceURL: wsURL)
            .filter(\.isAgentClient)
    }

    private func setDetectedAgentClientEnabled(_ client: IntegrationLinkStatus, enabled: Bool) {
        let wsURL = WorkspaceConfiguration.load()?.workspaceURL
        let updated = AgentIntegrationInstaller.setTargetEnabled(
            client.id,
            enabled: enabled,
            workspaceURL: wsURL
        )
        detectedAgentClients = updated.filter(\.isAgentClient)
        if localSessionScanAuthorized {
            Task {
                await store.refreshDiscoveredWorkspaces(providers: enabledScannerProviders, force: true)
            }
        }
    }

    private var onboardingRecentSubtitle: String {
        if !localSessionScanAuthorized {
            return locale.text("扫描本机近期 Agent 对话，直接接手你正在做的项目")
        }
        if store.isDiscoveringWorkspaces || !store.hasLoadedDiscoveredWorkspaces {
            return locale.text("正在扫描本机近期会话…")
        }
        let visible = visibleOnboardingWorkspaces
        if visible.isEmpty {
            return locale.text("尚未扫到可接入的本机近期工作区")
        }
        return String(format: locale.text("已发现 %lld 个进行中的项目，点选直接接手"), visible.count)
    }

    @ViewBuilder
    private var onboardingRecentPicker: some View {
        let visible = visibleOnboardingWorkspaces
        if !localSessionScanAuthorized {
            VStack(alignment: .leading, spacing: 10) {
                onboardingDetectedClientsSection

                Text(locale.text("仅只读扫描已识别 Agent 客户端的近期会话目录，不改动原文件，由你挑选要接入的项目。"))
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .lineSpacing(2.5)
                    .padding(.horizontal, 4)

                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        Spacer(minLength: 4)

                        Button {
                            setOnboardingRecentExpanded(false)
                        } label: {
                            Text(locale.text("取消"))
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 14)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: .capsule)
                                .contentShape(.capsule)
                        }
                        .buttonStyle(NoFlashButtonStyle())

                        Button {
                            localSessionScanAuthorized = true
                            Task {
                                await store.refreshDiscoveredWorkspaces(providers: enabledScannerProviders, force: true)
                            }
                        } label: {
                            Text(locale.text("授权并扫描"))
                                .font(.callout.weight(.semibold))
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 14)
                                .frame(height: 32)
                                .menuBarProminentGlassCapsule(tint: .contextsActionBlue)
                        }
                        .buttonStyle(NoFlashButtonStyle())
                    }
                }
            }
            .padding(.vertical, 4)
        } else if visible.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                onboardingDetectedClientsSection
                if let err = store.lastDiscoveryError, !err.isEmpty {
                    Text(verbatim: err)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .padding(.horizontal, 4)
                }
            }
            .padding(.vertical, 4)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(locale.text("本机近期工作"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 4)
                    HStack(spacing: 5) {
                        Text(locale.text("多选"))
                            .font(.footnote)
                            .foregroundStyle(.primary)
                        Toggle("", isOn: $onboardingMultiSelect)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                    }
                }
                .padding(.horizontal, 4)

                LazyVStack(spacing: 6) {
                    ForEach(visible.prefix(24)) { ws in
                        let isBusy = onboardingBusyId == ws.id
                        SwipeableUnlinkedWorkspaceRow(
                            workspace: ws,
                            isHovered: false,
                            isBusy: isBusy,
                            isDisabled: onboardingBusyId != nil || store.isBusy,
                            isMultiSelect: onboardingMultiSelect,
                            isChecked: selectedOnboardingPaths.contains(ws.workspacePath),
                            openSwipeRowId: $openUnlinkedSwipeKey,
                            onHoverChanged: { _ in },
                            onConnect: {
                                if onboardingMultiSelect {
                                    if selectedOnboardingPaths.contains(ws.workspacePath) {
                                        selectedOnboardingPaths.remove(ws.workspacePath)
                                    } else {
                                        selectedOnboardingPaths.insert(ws.workspacePath)
                                    }
                                    return
                                }
                                guard onboardingBusyId == nil else { return }
                                onboardingBusyId = ws.id
                                Task {
                                    defer { onboardingBusyId = nil }
                                    if let created = await store.importDiscoveredWorkspace(
                                        ws,
                                        sessions: store.discoveredSessions,
                                        shockwaveOrigin: nil
                                    ) {
                                        withAnimation(.spring(duration: 0.56, bounce: 0.16)) {
                                            state.selectedTaskId = created.id
                                            state.postOnboardingGuide = PostOnboardingGuideContext(
                                                tasks: [
                                                    PostOnboardingTaskSummary(
                                                        id: created.id,
                                                        title: created.title,
                                                        workspacePath: created.workspacePath
                                                    )
                                                ],
                                                isTakeover: true
                                            )
                                        }
                                    } else {
                                        state.showToast(locale.text("连接项目失败，请重试"))
                                    }
                                }
                            },
                            onIgnore: {
                                selectedOnboardingPaths.remove(ws.workspacePath)
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    state.ignoreDiscoveredWorkspace(ws.workspacePath)
                                }
                                state.showToast(locale.text("已忽略该目录"))
                            }
                        )
                    }
                }
            }
        }
    }

    private func scenarioOptionCard(
        id _: String,
        icon: String,
        title: String,
        subtitle: String,
        accessory: String? = "chevron.right",
        busy: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ScenarioOptionCardLabelView(
                icon: icon,
                title: title,
                subtitle: subtitle,
                accessory: accessory,
                busy: busy
            )
        }
        .buttonStyle(NoFlashButtonStyle())
    }

    private func nonEmptyLines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func splitGlanceableGoal(_ text: String) -> (lead: String, overflow: [String]) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 88 else { return (trimmed, []) }

        let boundaries: [Character] = ["。", "；"]
        var splitIndex: String.Index?
        for idx in trimmed.indices {
            let ch = trimmed[idx]
            let dist = trimmed.distance(from: trimmed.startIndex, to: idx) + 1
            let isSentencePeriod = ch == "." && (trimmed.index(after: idx) == trimmed.endIndex || trimmed[trimmed.index(after: idx)] == " ")
            if (boundaries.contains(ch) || isSentencePeriod) && dist >= 20 {
                splitIndex = trimmed.index(after: idx)
                break
            }
        }
        guard let splitIndex, splitIndex < trimmed.endIndex else {
            return (trimmed, [])
        }
        let lead = String(trimmed[..<splitIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = String(trimmed[splitIndex...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if rest.isEmpty { return (lead, []) }
        return (lead, [rest])
    }

    private func cleanGlanceableDecision(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let fillerPrefixes = [
            "项目定位：", "研究判断：", "核心取舍：", "叙事与覆盖口径：",
            "证据分级：", "视觉与措辞：", "研究主轴：", "核心判断：",
            "Decision: ", "Principle: ", "Judgment: ",
        ]
        for prefix in fillerPrefixes where trimmed.hasPrefix(prefix) {
            let stripped = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !stripped.isEmpty { return stripped }
        }
        return trimmed
    }

}

private struct BentoMetricTileView: View {
    let icon: String
    let metric: String
    let caption: String
    var metricColor: Color = .primary
    var metricFontSize: CGFloat = 24
    var isLoading: Bool = false

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 20, height: 28, alignment: .leading)
                Spacer(minLength: 4)
                if isLoading {
                    SparkleLoadingView(size: 15)
                        .frame(height: 28)
                } else {
                    Text(verbatim: metric)
                        .font(.system(size: metricFontSize, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(metricColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.70)
                        .frame(height: 28, alignment: .trailing)
                }
            }

            Spacer(minLength: 2)

            Text(verbatim: caption)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 64, maxHeight: .infinity, alignment: .topLeading)
        .menuBarCard(cornerRadius: 16, isHovered: isHovered, isInteractive: true)
        .contentShape(.rect(cornerRadius: 16, style: .continuous))
        .onHover { isHovered = $0 }
    }
}

private struct DecisionCardLabelView: View {
    let card: DecisionCardModel
    let isSelected: Bool

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(verbatim: card.title)
                .font(.callout.weight(.medium))
                .foregroundStyle(.primary)
                .lineSpacing(2.5)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 2)

            Text(verbatim: card.sourceLabel)
                .font(.footnote)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(11)
        .frame(maxWidth: .infinity, minHeight: 86, maxHeight: .infinity, alignment: .topLeading)
        .menuBarCard(cornerRadius: 16, isHovered: isHovered, isSelected: isSelected, isInteractive: true)
        .contentShape(.rect(cornerRadius: 16, style: .continuous))
        .onHover { isHovered = $0 }
    }
}

private struct ProjectShiftRowLabelView: View {
    @Environment(\.locale) private var locale
    let previewText: String
    let shiftCount: Int
    let isSelected: Bool

    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 2.5) {
                Text(locale.text("目标变更与下一步"))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)

                Text(verbatim: previewText)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

            Spacer(minLength: 4)

            if shiftCount > 0 {
                Text(verbatim: "\(shiftCount)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Color.contextsOutdatedYellow)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.contextsOutdatedYellow.opacity(0.16), in: .capsule)
            }

            Image(systemName: "chevron.right")
                .font(.footnote)
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .menuBarCard(cornerRadius: 12, isHovered: isHovered, isSelected: isSelected, isInteractive: true)
        .contentShape(.rect(cornerRadius: 12, style: .continuous))
        .onHover { isHovered = $0 }
    }
}

private struct ScenarioOptionCardLabelView: View {
    let icon: String
    let title: String
    let subtitle: String
    var accessory: String? = "chevron.right"
    var busy: Bool = false

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.contextsActionBlue)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2.5) {
                Text(verbatim: title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(verbatim: subtitle)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

            Spacer(minLength: 4)

            if busy {
                SparkleLoadingView(size: 14)
            } else if let accessory {
                Image(systemName: accessory)
                    .font(.footnote)
                    .foregroundStyle(.primary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .menuBarCard(cornerRadius: 12, isHovered: isHovered, isInteractive: true)
        .contentShape(.rect(cornerRadius: 12, style: .continuous))
        .onHover { isHovered = $0 }
    }
}
