import AppKit
import Foundation
import Observation

enum AnchoredPopoverTarget: Equatable, Hashable, Sendable {
    case materialDetail(canonicalKey: String)
    case decisionList(taskId: String)
    case decisionMemory(taskId: String, memoryId: String)
    case materials(searchFocused: Bool = false)
    case sharedProjects
    case workspaceHealth
    case projectHistory
    case projectsDrawer
    case recentActivity
    case quickAdd
    case newProject
}

enum ProjectSortMode: String, CaseIterable, Sendable {
    case recentActivity = "按近期活跃"
    case createdTime = "按创建时间"
}

enum MaterialSortMode: String, CaseIterable, Sendable {
    case recentActivity = "按近期活跃"
    case createdTime = "按创建时间"
}

enum SharedProjectSortMode: String, CaseIterable, Sendable {
    case sharedCount = "按共享文件数"
    case recentActivity = "按近期活跃"
}

enum MaterialCategoryFilter: String, CaseIterable, Sendable {
    case all = "全部"
    case starred = "已收藏"
    case human = "人工维护"
    case ai = "AI 产出"
}

struct PostOnboardingTaskSummary: Equatable, Sendable, Identifiable {
    let id: String
    let title: String
    let workspacePath: String
}

struct PostOnboardingGuideContext: Equatable, Sendable {
    let tasks: [PostOnboardingTaskSummary]
    let isTakeover: Bool

    var primaryTask: PostOnboardingTaskSummary? { tasks.first }
    var isBatch: Bool { tasks.count > 1 }
    var taskId: String { tasks.map(\.id).joined(separator: ",") }
    var taskTitle: String { primaryTask?.title ?? "" }
    var workspacePath: String { primaryTask?.workspacePath ?? "" }
}

@MainActor @Observable
final class MenuBarState {
    private static let sortModeDefaultsKey = "contexts.projectSortMode"
    private static let materialSortModeDefaultsKey = "contexts.materialSortMode"
    private static let sharedSortModeDefaultsKey = "contexts.sharedProjectSortMode"
    private static let ignoredWorkspacesDefaultsKey = "contexts.ignoredDiscoveredWorkspaces"
    private static let selectedTaskIdDefaultsKey = "contexts.selectedTaskId"
    static let localSessionScanAuthorizedKey = "contexts.localSessionScanAuthorized"

    var selectedTaskId: String? {
        didSet {
            if let selectedTaskId, !selectedTaskId.isEmpty {
                UserDefaults.standard.set(selectedTaskId, forKey: Self.selectedTaskIdDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.selectedTaskIdDefaultsKey)
            }
        }
    }
    var activePopover: AnchoredPopoverTarget? {
        didSet {
            if oldValue == .projectsDrawer && activePopover != .projectsDrawer {
                isAddingProjectInDrawer = false
            }
        }
    }
    var isAddingProjectInDrawer = false
    var isGoalHoverPopoverPresented = false
    var isPresentingModalPanel = false
    var searchText = ""
    var materialFilter: MaterialCategoryFilter = .all
    var searchAllProjects = false
    @ObservationIgnored private(set) var toastSession: UUID?
    var toastMessage: String?
    var hoverPreviewToast: String?
    var postOnboardingGuide: PostOnboardingGuideContext?

    var ignoredDiscoveredWorkspaces: Set<String> {
        didSet {
            UserDefaults.standard.set(Array(ignoredDiscoveredWorkspaces).sorted(), forKey: Self.ignoredWorkspacesDefaultsKey)
        }
    }

    var projectSortMode: ProjectSortMode {
        didSet {
            UserDefaults.standard.set(projectSortMode.rawValue, forKey: Self.sortModeDefaultsKey)
        }
    }

    var materialSortMode: MaterialSortMode {
        didSet {
            UserDefaults.standard.set(materialSortMode.rawValue, forKey: Self.materialSortModeDefaultsKey)
        }
    }

    var sharedProjectSortMode: SharedProjectSortMode {
        didSet {
            UserDefaults.standard.set(sharedProjectSortMode.rawValue, forKey: Self.sharedSortModeDefaultsKey)
        }
    }

    init() {
        let rawSort = UserDefaults.standard.string(forKey: Self.sortModeDefaultsKey) ?? ""
        if rawSort == "按活跃时间" {
            self.projectSortMode = .recentActivity
        } else {
            self.projectSortMode = ProjectSortMode(rawValue: rawSort) ?? .recentActivity
        }
        let rawMatSort = UserDefaults.standard.string(forKey: Self.materialSortModeDefaultsKey) ?? ""
        self.materialSortMode = MaterialSortMode(rawValue: rawMatSort) ?? .recentActivity
        let rawSharedSort = UserDefaults.standard.string(forKey: Self.sharedSortModeDefaultsKey) ?? ""
        self.sharedProjectSortMode = SharedProjectSortMode(rawValue: rawSharedSort) ?? .sharedCount
        let rawIgnored = UserDefaults.standard.stringArray(forKey: Self.ignoredWorkspacesDefaultsKey) ?? []
        self.ignoredDiscoveredWorkspaces = Set(rawIgnored)
        self.selectedTaskId = UserDefaults.standard.string(forKey: Self.selectedTaskIdDefaultsKey)
    }

    private static func normalizedWorkspacePath(_ path: String) -> String? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(filePath: trimmed).standardizedFileURL.path
    }

    func ignoreDiscoveredWorkspace(_ path: String) {
        guard let std = Self.normalizedWorkspacePath(path) else { return }
        ignoredDiscoveredWorkspaces.insert(std)
    }

    func isDiscoveredWorkspaceIgnored(_ path: String) -> Bool {
        guard let std = Self.normalizedWorkspacePath(path) else { return false }
        return ignoredDiscoveredWorkspaces.contains(std)
    }

    var hasActiveChildPopover: Bool {
        activePopover != nil
    }

    var allowsDropWhileInactive: Bool {
        activePopover == .quickAdd || activePopover == .newProject || activePopover == .projectsDrawer
    }

    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored var onToastChange: ((String?) -> Void)?
    @ObservationIgnored var onHoverPreviewToastChange: ((String?) -> Void)?
    @ObservationIgnored var presentationEdge: NSRectEdge = .minY
    @ObservationIgnored var onSecondaryAnchorChange: (() -> Void)?
    @ObservationIgnored weak var activeSecondaryAnchorView: NSView? {
        didSet {
            if oldValue !== activeSecondaryAnchorView { onSecondaryAnchorChange?() }
        }
    }
    @ObservationIgnored var healthTileShockwaveOrigin = CGPoint(x: 0.81, y: 0.54)
    @ObservationIgnored private var switchPopoverTask: Task<Void, Never>?
    @ObservationIgnored private var lastDismissedTarget: AnchoredPopoverTarget?
    @ObservationIgnored private var lastDismissedAt: TimeInterval = 0
    private var initialSynced = false

    @MainActor
    static func resignTextFocus() {
        for win in NSApp.windows where win.isVisible && win.attachedSheet == nil {
            if let textView = win.firstResponder as? NSTextView, textView.window === win {
                win.endEditing(for: nil)
            }
        }
    }

    func presentPopover(_ target: AnchoredPopoverTarget?) {
        Self.resignTextFocus()
        isGoalHoverPopoverPresented = false
        switchPopoverTask?.cancel()
        switchPopoverTask = nil

        guard let target else {
            activePopover = nil
            return
        }

        if activePopover == nil || activePopover == target {
            activePopover = target
            return
        }

        activePopover = nil
        switchPopoverTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled, let self else { return }
            self.activePopover = target
        }
    }

    func dismissProjectDrawerIfOutside(_ location: NSPoint) {
        guard isAddingProjectInDrawer, let window = activeSecondaryAnchorView?.window,
              !window.frame.contains(location) else { return }
        notePopoverDismissed(.projectsDrawer)
    }

    func notePopoverDismissed(_ target: AnchoredPopoverTarget) {
        lastDismissedTarget = target
        lastDismissedAt = ProcessInfo.processInfo.systemUptime
        if activePopover == target {
            switchPopoverTask?.cancel()
            switchPopoverTask = nil
            isGoalHoverPopoverPresented = false
            activePopover = nil
        }
    }

    func togglePopover(_ target: AnchoredPopoverTarget) {
        if activePopover == target {
            presentPopover(nil)
            return
        }
        if lastDismissedTarget == target, (ProcessInfo.processInfo.systemUptime - lastDismissedAt) < 0.25 {
            lastDismissedTarget = nil
            return
        }
        presentPopover(target)
    }

    func sync(with store: ContextsStore) {
        guard let snap = store.snapshot else { return }
        let active = snap.tasks.filter { !$0.archived }

        if !initialSynced {
            initialSynced = true
            if let cur = selectedTaskId, active.contains(where: { $0.id == cur }) {
                return
            }
            if let actScope = store.lastActiveScopeId,
               active.contains(where: { $0.id == actScope }) {
                selectedTaskId = actScope
            } else {
                selectedTaskId = active.first?.id
            }
            return
        }

        if let cur = selectedTaskId, !active.contains(where: { $0.id == cur }) {
            selectedTaskId = active.first?.id
        } else if selectedTaskId == nil {
            selectedTaskId = active.first?.id
        }
    }

    func followLatestActivity(from store: ContextsStore) {
        guard let snap = store.snapshot,
              let actScope = store.lastActiveScopeId,
              snap.tasks.contains(where: { !$0.archived && $0.id == actScope })
        else {
            return
        }
        selectedTaskId = actScope
    }

    func beginToastSession() {
        toastSession = UUID()
    }

    func endToastSession() {
        toastSession = nil
        clearToast()
        setHoverPreviewToast(nil)
    }

    func showToast(_ message: String, duration: TimeInterval = 3.2) {
        guard toastSession != nil else { return }
        toastTask?.cancel()
        toastMessage = message
        onToastChange?(message)
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(max(1.2, duration)))
            guard !Task.isCancelled, let self else { return }
            self.toastMessage = nil
            self.onToastChange?(nil)
        }
    }

    func clearToast() {
        toastTask?.cancel()
        toastTask = nil
        guard toastMessage != nil else { return }
        toastMessage = nil
        onToastChange?(nil)
    }

    func setHoverPreviewToast(_ message: String?) {
        guard message == nil || toastSession != nil else { return }
        let clean = message?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = (clean?.isEmpty == false) ? clean : nil
        guard hoverPreviewToast != normalized else { return }
        hoverPreviewToast = normalized
        onHoverPreviewToastChange?(normalized)
    }
}
