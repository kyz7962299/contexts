import AppKit
import Darwin
import Foundation
import Observation

enum UpdateNoticeCategory: String, Equatable, Sendable {
    case goalUpdated
    case directionShifted
    case materialStatusChanged
    case decisionsUpdated

    var headlineKey: String {
        switch self {
        case .goalUpdated: "目标已更新"
        case .directionShifted: "方向变更"
        case .materialStatusChanged: "资料状态变更"
        case .decisionsUpdated: "关键判断更新"
        }
    }

    var symbol: String {
        switch self {
        case .goalUpdated: "flag.pattern.checkered.2.crossed"
        case .directionShifted: "arrow.triangle.branch"
        case .materialStatusChanged: "tag.fill"
        case .decisionsUpdated: "checkmark.seal.fill"
        }
    }

    var isHighlightWarning: Bool {
        self == .directionShifted || self == .materialStatusChanged
    }
}

struct GoalUpdateNotice: Identifiable, Equatable, Sendable {
    let id: String
    let taskId: String
    let taskTitle: String
    let category: UpdateNoticeCategory
    let count: Int
    let at: Date
}

struct WorkspaceOrganizeOutcome: Equatable, Sendable {
    let taskId: String
    let agentName: String
    let completedAt: Date
    let scoreBefore: Int
    let scoreAfter: Int
    let hadMapBefore: Bool
    let hasMapAfter: Bool
    let goalBefore: String
    let goalAfter: String
    let decisionsBefore: Int
    let decisionsAfter: Int
    let indexedBefore: Int
    let indexedAfter: Int
    var decisionsChanged = false

    var goalChanged: Bool {
        !goalAfter.isEmpty && goalAfter != goalBefore
    }

    var hasChanges: Bool {
        scoreAfter != scoreBefore
            || (!hadMapBefore && hasMapAfter)
            || goalChanged
            || decisionsAfter != decisionsBefore || decisionsChanged
            || indexedAfter != indexedBefore
    }

    func summaryText(locale: Locale) -> String {
        var parts: [String] = []
        if scoreAfter != scoreBefore {
            parts.append(String(format: locale.text("整洁度 %+lld"), scoreAfter - scoreBefore))
        }
        if !hadMapBefore && hasMapAfter {
            parts.append(locale.text("已生成项目地图"))
        } else if goalChanged {
            parts.append(locale.text("已更新项目目标"))
        }
        if decisionsAfter != decisionsBefore {
            parts.append(String(format: locale.text("判断 %+lld"), decisionsAfter - decisionsBefore))
        } else if decisionsChanged {
            parts.append(locale.text("已更新关键判断"))
        }
        if indexedAfter != indexedBefore {
            parts.append(String(format: locale.text("资料 %+lld"), indexedAfter - indexedBefore))
        }
        if parts.isEmpty {
            return locale.text("工作区已是最新")
        }
        return parts.joined(separator: " · ")
    }
}

private struct TaskChangeBaseline: Equatable {
    let goal: String
    let supersededMemoryCount: Int
    let activeMemoryCount: Int
    let nonActiveItemCount: Int
}

private final class WorkspaceMapFileWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.contexts.mapwatcher")
    private var sources: [String: DispatchSourceFileSystemObject] = [:]
    private var debounceWorkItem: DispatchWorkItem?
    private var watchedSet: Set<String> = []
    private var onChangeHandler: (@Sendable () -> Void)?

    func update(watchedPaths: [String], onChange: @escaping @Sendable () -> Void) {
        let nextSet = Set(watchedPaths.filter { !$0.isEmpty })
        queue.async { [weak self] in
            guard let self else { return }
            self.onChangeHandler = onChange
            guard nextSet != self.watchedSet else { return }

            for oldPath in self.watchedSet.subtracting(nextSet) {
                self.sources.removeValue(forKey: oldPath)?.cancel()
            }
            self.watchedSet = nextSet
            for newPath in nextSet where self.sources[newPath] == nil {
                self.armWatch(for: newPath)
            }
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.debounceWorkItem?.cancel()
            self.debounceWorkItem = nil
            for (_, src) in self.sources {
                src.cancel()
            }
            self.sources.removeAll()
            self.watchedSet.removeAll()
        }
    }

    private func armWatch(for path: String) {
        let fd = Darwin.open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend],
            queue: queue
        )
        src.setEventHandler { [weak self, weak src] in
            guard let self, let src else { return }
            let flags = src.data
            if flags.contains(.rename) || flags.contains(.delete) {
                self.sources.removeValue(forKey: path)?.cancel()
                self.queue.asyncAfter(deadline: .now() + 0.14) { [weak self] in
                    guard let self, self.watchedSet.contains(path) else { return }
                    self.armWatch(for: path)
                    self.scheduleDebounce()
                }
            } else {
                self.scheduleDebounce()
            }
        }
        src.setCancelHandler {
            Darwin.close(fd)
        }
        sources[path] = src
        src.resume()
    }

    private func scheduleDebounce() {
        debounceWorkItem?.cancel()
        let handler = onChangeHandler
        let item = DispatchWorkItem {
            handler?()
        }
        debounceWorkItem = item
        queue.asyncAfter(deadline: .now() + 0.40, execute: item)
    }
}

@MainActor @Observable
final class ContextsStore {
    private(set) var snapshot: AppSnapshot?
    private(set) var isBusy = false
    private(set) var onboardingBatch: OnboardingBatch?
    private(set) var failedImportPaths: Set<String> = []
    private(set) var isRefreshingWorkspace = false
    private(set) var isDiscoveringWorkspaces = false
    private(set) var hasLoadedDiscoveredWorkspaces = false
    private(set) var lastDiscoveryError: String? = nil
    private(set) var discoveredWorkspaces: [DiscoveredWorkspace] = []
    private(set) var discoveredSessions: [DiscoveredSession] = []
    private(set) var goalUpdateNotices: [GoalUpdateNotice] = []
    private(set) var transcribingItemIds: Set<String> = []
    private(set) var searchHits: [SearchHit] = []
    private(set) var shockwaveEvent: ShockwaveEvent?
    private(set) var recentActivities: [ActivityEvent] = []
    private(set) var activityPulseToken: Int = 0
    private(set) var backgroundWaveToken: Int = 0
    private(set) var lastActiveScopeId: String?
    private(set) var optimisticStarredByKey: [String: Bool] = [:]
    private(set) var optimisticallyDeletedMemoryIds: Set<String> = []
    private(set) var organizingTaskIds: Set<String> = []
    private(set) var organizingAgentByTaskId: [String: String] = [:]
    private(set) var lastOrganizeOutcomeByTaskId: [String: WorkspaceOrganizeOutcome] = [:]
    private(set) var organizePreferenceVersion: Int = 0
    var errorMessage: String?

    @ObservationIgnored private var starMutationSeqByKey: [String: Int] = [:]

    private struct PinRequest {
        let pinned: Bool
        let completion: (Bool, Bool) -> Void
    }

    private struct PinReceipt: Decodable, Sendable {
        let pinned: Bool
        let revision: Int
    }

    private var pendingPins: [String: PinRequest] = [:]
    private var confirmedPins: [String: PinReceipt] = [:]

    @ObservationIgnored var onGoalNoticesChange: (([GoalUpdateNotice]) -> Void)?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var watchTask: Task<Void, Never>?
    @ObservationIgnored private var externalMapRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var autoOrganizeSchedulerTask: Task<Void, Never>?
    @ObservationIgnored private var shockwaveResetTask: Task<Void, Never>?
    @ObservationIgnored private var lastStateModifiedDate: Date?
    @ObservationIgnored private var lastActivityModifiedDate: Date?
    @ObservationIgnored private var lastActivityFileSize: UInt64?
    @ObservationIgnored private var seenActivityIds: Set<String> = []
    @ObservationIgnored private var didInitializeActivities = false
    @ObservationIgnored private var didInitializeGoalBaseline = false
    @ObservationIgnored private var goalBaselineByTaskId: [String: TaskChangeBaseline] = [:]
    @ObservationIgnored private let mapFileWatcher = WorkspaceMapFileWatcher()
    @ObservationIgnored private var lastSubtleShockwaveAt: Date?
    @ObservationIgnored private var inFlightLocalMutations: Int = 0
    @ObservationIgnored private var suppressExternalWaveUntil: Date = .distantPast
    @ObservationIgnored private var didAutoSyncEmptyWorkspaces = false

    private func makeClient() throws -> BridgeClient {
        try BridgeClient()
    }

    private func withLocalMutation<T>(_ body: () async -> T) async -> T {
        inFlightLocalMutations += 1
        defer {
            inFlightLocalMutations = max(0, inFlightLocalMutations - 1)
            suppressExternalWaveUntil = Date().addingTimeInterval(1.1)
            if let home = snapshot?.home {
                let stateFile = URL(filePath: home, directoryHint: .isDirectory).appending(path: "state.json")
                if let attrs = try? FileManager.default.attributesOfItem(atPath: stateFile.path(percentEncoded: false)),
                   let modDate = attrs[.modificationDate] as? Date {
                    lastStateModifiedDate = modDate
                }
            }
        }
        return await body()
    }

    func startWatchingExternalUpdates() {
        guard watchTask == nil else { return }
        watchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled, let self, let home = self.snapshot?.home else { continue }
                let homeURL = URL(filePath: home, directoryHint: .isDirectory)

                // 1. Lightweight watch on activity.jsonl (triggers checkmark morph on ctx CLI / drop calls)
                let activityFile = homeURL.appending(path: "activity.jsonl")
                if let attrs = try? FileManager.default.attributesOfItem(atPath: activityFile.path(percentEncoded: false)) {
                    let modDate = attrs[.modificationDate] as? Date
                    let fileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
                    if self.lastActivityModifiedDate != modDate || self.lastActivityFileSize != fileSize {
                        self.lastActivityModifiedDate = modDate
                        self.lastActivityFileSize = fileSize
                        self.ingestActivityFile(at: activityFile, triggerPulse: self.didInitializeActivities)
                    }
                }

                // 2. Watch state.json for external Agent mutations
                let stateFile = homeURL.appending(path: "state.json")
                if self.inFlightLocalMutations == 0,
                   let attrs = try? FileManager.default.attributesOfItem(atPath: stateFile.path(percentEncoded: false)),
                   let modDate = attrs[.modificationDate] as? Date {
                    if let prev = self.lastStateModifiedDate, modDate > prev {
                        self.lastStateModifiedDate = modDate
                        let allowExternalWave = Date() >= self.suppressExternalWaveUntil && self.organizingTaskIds.isEmpty
                        await self.refresh()
                        if allowExternalWave {
                            self.triggerShockwave(
                                origin: CGPoint(x: 0.5, y: 0.94),
                                intensity: .full,
                                waveKind: .vertical,
                                preset: .white
                            )
                        }
                    } else if self.lastStateModifiedDate == nil {
                        self.lastStateModifiedDate = modDate
                    }
                }
            }
        }
    }

    func triggerDemoActivityPulse() {
        activityPulseToken &+= 1
    }

    private func ingestActivityFile(at fileURL: URL, triggerPulse: Bool) {
        guard let raw = try? String(contentsOf: fileURL, encoding: .utf8) else { return }
        let lines = raw.split(whereSeparator: \.isNewline).suffix(150)
        let decoder = JSONDecoder()
        var decoded: [ActivityEvent] = []
        for line in lines {
            if let data = line.data(using: .utf8),
               let ev = try? decoder.decode(ActivityEvent.self, from: data) {
                decoded.append(ev)
            }
        }
        guard !decoded.isEmpty else { return }

        let newestFirst = Array(decoded.reversed())
        let fresh = decoded.filter { !seenActivityIds.contains($0.id) }
        for ev in decoded {
            seenActivityIds.insert(ev.id)
        }
        recentActivities = newestFirst
        if let latestTaskScope = newestFirst.first(where: { !$0.scope.isEmpty && $0.scope != "global" })?.scope {
            lastActiveScopeId = latestTaskScope
        }
        if triggerPulse, !fresh.isEmpty {
            activityPulseToken &+= 1
        }
    }

    private func syncStateAndActivities(from snap: AppSnapshot, triggerPulseForNew: Bool) {
        let acts = snap.recentActivities ?? []
        let fresh = acts.filter { !seenActivityIds.contains($0.id) }
        for a in acts {
            seenActivityIds.insert(a.id)
        }
        recentActivities = acts
        if let latestTaskScope = acts.first(where: { !$0.scope.isEmpty && $0.scope != "global" })?.scope {
            lastActiveScopeId = latestTaskScope
        }
        if triggerPulseForNew, didInitializeActivities, !fresh.isEmpty {
            activityPulseToken &+= 1
        }
        didInitializeActivities = true
        let homeURL = URL(filePath: snap.home, directoryHint: .isDirectory)
        let stateFile = homeURL.appending(path: "state.json")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: stateFile.path(percentEncoded: false)),
           let modDate = attrs[.modificationDate] as? Date {
            lastStateModifiedDate = modDate
        }
        let actFile = homeURL.appending(path: "activity.jsonl")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: actFile.path(percentEncoded: false)) {
            lastActivityModifiedDate = attrs[.modificationDate] as? Date
            lastActivityFileSize = (attrs[.size] as? NSNumber)?.uint64Value
        }
        evaluateGoalAndShiftChanges(from: snap)
        updateMapWatcherPaths(from: snap)
    }

    private func primaryGoalLine(for task: ContextTask) -> String {
        let mapSummary = task.currentSummary
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        if let mapSummary {
            return mapSummary
        }
        return (task.workspaceMap?.background ?? "")
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
    }

    private func baseline(for task: ContextTask) -> TaskChangeBaseline {
        TaskChangeBaseline(
            goal: primaryGoalLine(for: task),
            supersededMemoryCount: task.memories.count(where: \.isSuperseded),
            activeMemoryCount: task.memories.count { $0.isActive },
            nonActiveItemCount: task.nonSessionItems.count { $0.status != "active" }
        )
    }

    private func appendOrCoalesceNotice(
        _ nextNotices: inout [GoalUpdateNotice],
        taskId: String,
        taskTitle: String,
        category: UpdateNoticeCategory,
        delta: Int
    ) {
        let countDelta = max(1, delta)
        if let existingIdx = nextNotices.firstIndex(where: { $0.taskId == taskId && $0.category == category }) {
            let existing = nextNotices.remove(at: existingIdx)
            nextNotices.insert(
                GoalUpdateNotice(
                    id: UUID().uuidString,
                    taskId: taskId,
                    taskTitle: taskTitle,
                    category: category,
                    count: existing.count + countDelta,
                    at: Date()
                ),
                at: 0
            )
        } else {
            nextNotices.insert(
                GoalUpdateNotice(
                    id: UUID().uuidString,
                    taskId: taskId,
                    taskTitle: taskTitle,
                    category: category,
                    count: countDelta,
                    at: Date()
                ),
                at: 0
            )
        }
    }

    private func evaluateGoalAndShiftChanges(from snap: AppSnapshot) {
        let activeTasks = snap.tasks.filter { !$0.archived }
        if !didInitializeGoalBaseline {
            for t in activeTasks {
                goalBaselineByTaskId[t.id] = baseline(for: t)
            }
            didInitializeGoalBaseline = true
            return
        }

        let suppressAll = inFlightLocalMutations > 0 || Date() < suppressExternalWaveUntil
        var nextNotices = goalUpdateNotices
        var changed = false

        for t in activeTasks {
            let next = baseline(for: t)
            if suppressAll || organizingTaskIds.contains(t.id) {
                goalBaselineByTaskId[t.id] = next
                continue
            }

            if let prev = goalBaselineByTaskId[t.id] {
                if next.supersededMemoryCount > prev.supersededMemoryCount {
                    appendOrCoalesceNotice(
                        &nextNotices,
                        taskId: t.id,
                        taskTitle: t.title,
                        category: .directionShifted,
                        delta: next.supersededMemoryCount - prev.supersededMemoryCount
                    )
                    changed = true
                } else if !next.goal.isEmpty && next.goal != prev.goal {
                    appendOrCoalesceNotice(
                        &nextNotices,
                        taskId: t.id,
                        taskTitle: t.title,
                        category: .goalUpdated,
                        delta: 1
                    )
                    changed = true
                }

                if next.activeMemoryCount > prev.activeMemoryCount {
                    appendOrCoalesceNotice(
                        &nextNotices,
                        taskId: t.id,
                        taskTitle: t.title,
                        category: .decisionsUpdated,
                        delta: next.activeMemoryCount - prev.activeMemoryCount
                    )
                    changed = true
                }

                if next.nonActiveItemCount != prev.nonActiveItemCount {
                    appendOrCoalesceNotice(
                        &nextNotices,
                        taskId: t.id,
                        taskTitle: t.title,
                        category: .materialStatusChanged,
                        delta: abs(next.nonActiveItemCount - prev.nonActiveItemCount)
                    )
                    changed = true
                }
            }
            goalBaselineByTaskId[t.id] = next
        }

        if nextNotices.count > 8 {
            nextNotices = Array(nextNotices.prefix(8))
        }
        if changed {
            goalUpdateNotices = nextNotices
            onGoalNoticesChange?(nextNotices)
        }
    }

    private func updateMapWatcherPaths(from snap: AppSnapshot) {
        let watched = snap.tasks.filter { !$0.archived }.compactMap { task -> String? in
            if let pm = task.workspaceMap?.projectMapPath, !pm.isEmpty {
                return pm
            }
            if !task.workspacePath.isEmpty {
                let candidate = URL(filePath: task.workspacePath, directoryHint: .isDirectory)
                    .appending(path: "PROJECT_MAP.md")
                    .path(percentEncoded: false)
                if FileManager.default.fileExists(atPath: candidate) {
                    return candidate
                }
            }
            return nil
        }
        mapFileWatcher.update(watchedPaths: watched) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.externalMapRefreshTask?.cancel()
                self.externalMapRefreshTask = Task { @MainActor [weak self] in
                    await self?.refresh()
                }
            }
        }
    }

    func dismissGoalUpdateNotice(id: String) {
        goalUpdateNotices.removeAll { $0.id == id }
        onGoalNoticesChange?(goalUpdateNotices)
    }

    func clearGoalUpdateNotices() {
        goalUpdateNotices.removeAll()
        onGoalNoticesChange?([])
    }

    func triggerTestGoalUpdateNotice(taskId: String? = nil) {
        let tasks = snapshot?.tasks.filter { !$0.archived } ?? []
        let target = taskId.flatMap { id in tasks.first { $0.id == id } } ?? tasks.first
        let id = target?.id ?? "global"
        let title = target?.title ?? "Contexts Beta"
        let categories: [UpdateNoticeCategory] = [.directionShifted, .goalUpdated, .decisionsUpdated, .materialStatusChanged]
        let cat = categories[goalUpdateNotices.count % categories.count]
        let notice = GoalUpdateNotice(
            id: UUID().uuidString,
            taskId: id,
            taskTitle: title,
            category: cat,
            count: 1,
            at: Date()
        )
        goalUpdateNotices.insert(notice, at: 0)
        if goalUpdateNotices.count > 8 {
            goalUpdateNotices = Array(goalUpdateNotices.prefix(8))
        }
        onGoalNoticesChange?(goalUpdateNotices)
    }

    private func recordStateTimestamp(from snap: AppSnapshot, triggerPulseForNew: Bool = true) {
        syncStateAndActivities(from: snap, triggerPulseForNew: triggerPulseForNew)
    }

    func refresh() async {
        guard onboardingBatch == nil else { return }
        do {
            let client = try makeClient()
            let snap = try await client.run(["snapshot"], as: AppSnapshot.self)
            snapshot = snap
            syncStateAndActivities(from: snap, triggerPulseForNew: false)
            startWatchingExternalUpdates()
            startAutoOrganizeSchedulerIfNeeded()
            if !didAutoSyncEmptyWorkspaces {
                didAutoSyncEmptyWorkspaces = true
                let needsSync = snap.tasks.contains {
                    !$0.archived && !$0.workspacePath.isEmpty && ($0.nonSessionItems.isEmpty || $0.workspaceHealth?.vaultReady != true)
                }
                if needsSync {
                    Task { [weak self] in
                        _ = await self?.refreshWorkspace(taskId: nil, showWave: false)
                    }
                }
            }
            if UserDefaults.standard.bool(forKey: MenuBarState.localSessionScanAuthorizedKey),
               !hasLoadedDiscoveredWorkspaces {
                Task { [weak self] in
                    await self?.refreshDiscoveredWorkspaces()
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    func refreshWorkspace(taskId: String? = nil, showWave: Bool = true) async -> Int {
        guard !isRefreshingWorkspace else { return 0 }
        isRefreshingWorkspace = true
        defer { isRefreshingWorkspace = false }

        return await withLocalMutation {
            do {
                let client = try makeClient()
                var args = ["workspace-refresh"]
                if let taskId, !taskId.isEmpty {
                    args.append(contentsOf: ["--task-id", taskId])
                }
                let res = try await client.run(args, as: WorkspaceRefreshResponse.self)
                snapshot = res.snapshot
                syncStateAndActivities(from: res.snapshot, triggerPulseForNew: false)
                if showWave {
                    triggerShockwave(
                        origin: CGPoint(x: 0.91, y: 0.06),
                        intensity: .subtle,
                        waveKind: .center,
                        preset: .white,
                        respectCooldown: true
                    )
                }
                return res.addedCount
            } catch {
                errorMessage = error.localizedDescription
                return 0
            }
        }
    }

    func triggerManualRefreshWithWave() async {
        _ = await refreshWorkspace(taskId: nil, showWave: true)
    }

    var demoLanguage: String? {
        guard let home = snapshot?.home, !home.isEmpty else { return nil }
        let manifestURL = URL(filePath: home, directoryHint: .isDirectory).appending(path: "demo_manifest.json")
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(DemoManifestLanguage.self, from: data)
        else { return nil }
        return manifest.lang?.lowercased().hasPrefix("en") == true ? "en" : "zh"
    }

    @discardableResult
    func switchDemoLanguage(to lang: String, selectedTaskId: String?) async -> DemoSwitchLangResponse? {
        isBusy = true
        defer { isBusy = false }

        let result = await withLocalMutation { () -> DemoSwitchLangResponse? in
            do {
                let client = try makeClient()
                var args = ["demo-switch-lang", "--lang", lang]
                if let tid = selectedTaskId, !tid.isEmpty {
                    args.append(contentsOf: ["--selected-task-id", tid])
                }
                let res = try await client.run(args, as: DemoSwitchLangResponse.self)
                didInitializeGoalBaseline = false
                goalBaselineByTaskId.removeAll()
                goalUpdateNotices.removeAll()
                onGoalNoticesChange?([])
                optimisticStarredByKey.removeAll()
                optimisticallyDeletedMemoryIds.removeAll()
                snapshot = res.snapshot
                syncStateAndActivities(from: res.snapshot, triggerPulseForNew: false)
                return res
            } catch {
                errorMessage = error.localizedDescription
                return nil
            }
        }
        if result != nil {
            await refreshDiscoveredWorkspaces(force: true)
        }
        return result
    }

    func refreshDiscoveredWorkspaces(providers: [String] = [], force: Bool = false) async {
        if hasLoadedDiscoveredWorkspaces && !force && providers.isEmpty {
            return
        }
        if isDiscoveringWorkspaces && !force {
            return
        }
        isDiscoveringWorkspaces = true
        defer { isDiscoveringWorkspaces = false }
        do {
            let res = try await fetchDiscoveredSessions(providers: providers, limit: 200)
            discoveredWorkspaces = res.workspaces.filter { !$0.workspacePath.isEmpty }
            discoveredSessions = res.sessions
            lastDiscoveryError = nil
            hasLoadedDiscoveredWorkspaces = true
        } catch {
            lastDiscoveryError = error.localizedDescription
            errorMessage = error.localizedDescription
            if !hasLoadedDiscoveredWorkspaces {
                hasLoadedDiscoveredWorkspaces = true
            }
        }
    }

    func fetchDiscoveredSessions(
        query: String = "",
        provider: String = "",
        providers: [String] = [],
        limit: Int = 200
    ) async throws -> DiscoverSessionsResponse {
        let client = try makeClient()
        var args = ["discover-sessions", "--limit", "\(limit)"]
        if !query.isEmpty { args.append(contentsOf: ["--query", query]) }
        if !provider.isEmpty { args.append(contentsOf: ["--provider", provider]) }
        if !providers.isEmpty { args.append(contentsOf: ["--providers", providers.joined(separator: ",")]) }
        return try await client.run(args, as: DiscoverSessionsResponse.self)
    }

    func completeOnboardingTasks(
        defaultMode: GlobalCollectMode, workspaces: [[String: Any]], batch: OnboardingBatch? = nil
    ) async -> [ContextTask] {
        isBusy = true
        defer { isBusy = false }
        return await withLocalMutation {
            do {
                let payload: [String: Any] = [
                    "default_collect_mode": defaultMode.rawValue,
                    "workspaces": workspaces,
                ]
                let jsonStr = try encodeJSON(payload)
                let client = try makeClient()
                var args = ["complete-onboarding", "--payload-json", jsonStr]
                if batch != nil { args.append("--progress") }
                let res = try await client.run(args, as: OnboardingResponse.self) { event in
                    batch?.update(event)
                }
                failedImportPaths = Set(res.failures.compactMap { failure in
                    guard workspaces.indices.contains(failure.index) else { return nil }
                    return workspaces[failure.index]["workspace_path"] as? String
                })
                batch?.finish(tasks: res.createdTasks, failures: res.failures)
                snapshot = res.snapshot
                recordStateTimestamp(from: res.snapshot)
                return res.createdTasks
            } catch {
                failedImportPaths = Set(workspaces.compactMap { $0["workspace_path"] as? String })
                if let batch {
                    let failures = workspaces.indices.map {
                        OnboardingFailure(index: $0, stage: batch.event.stage, error: "BridgeError")
                    }
                    batch.finish(tasks: [], failures: failures)
                }
                errorMessage = error.localizedDescription
                return []
            }
        }
    }

    func completeOnboarding(defaultMode: GlobalCollectMode, workspaces: [[String: Any]]) async -> ContextTask? {
        await completeOnboardingTasks(defaultMode: defaultMode, workspaces: workspaces).first
    }

    @discardableResult
    func seedDemoScenario(_ scenario: String = "paidads") async -> ContextTask? {
        await withLocalMutation {
            do {
                let client = try makeClient()
                let res = try await client.run([
                    "seed-demo-scenario",
                    "--scenario", scenario,
                ], as: TaskMutationResponse.self)
                snapshot = res.snapshot
                recordStateTimestamp(from: res.snapshot)
                triggerShockwave(
                    origin: CGPoint(x: 0.5, y: 0.35),
                    intensity: .full,
                    waveKind: .center,
                    preset: .blue
                )
                return res.task ?? res.snapshot.tasks.first
            } catch {
                errorMessage = error.localizedDescription
                return nil
            }
        }
    }

    private func workspaceEntries(
        _ workspaces: [DiscoveredWorkspace], extraFolderPath: String? = nil, sessions: [DiscoveredSession]
    ) -> [[String: Any]] {
        var entries: [[String: Any]] = []
        var seenPaths: Set<String> = []

        for ws in workspaces {
            let clean = ws.workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            let std = URL(filePath: clean).standardizedFileURL.path
            guard seenPaths.insert(std).inserted else { continue }
            let idSet = Set(ws.sessionIds)
            let matched = sessions.filter {
                idSet.contains($0.id) || (!$0.cwd.isEmpty && URL(filePath: $0.cwd).standardizedFileURL.path == std)
            }
            entries.append([
                "title": ws.title,
                "workspace_path": ws.workspacePath,
                "session_paths": matched.map(\.path),
            ])
        }

        if let extraFolderPath {
            let cleanExtra = extraFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanExtra.isEmpty {
                let std = URL(filePath: cleanExtra).standardizedFileURL.path
                if seenPaths.insert(std).inserted {
                    let derived = URL(filePath: cleanExtra).lastPathComponent
                    entries.append([
                        "title": derived.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? cleanExtra : derived,
                        "workspace_path": cleanExtra,
                        "session_paths": [String](),
                    ])
                }
            }
        }

        return entries
    }

    func startOnboardingBatch(_ workspaces: [DiscoveredWorkspace]) async {
        guard onboardingBatch == nil, !isBusy else { return }
        let entries = workspaceEntries(workspaces, sessions: discoveredSessions)
        guard !entries.isEmpty else { return }
        onboardingBatch = OnboardingBatch(entries: entries)
        await runOnboardingBatch()
    }

    func runOnboardingBatch() async {
        guard let batch = onboardingBatch, !batch.pending.isEmpty, !isBusy else { return }
        batch.beginRetry()
        _ = await completeOnboardingTasks(
            defaultMode: snapshot?.settings.defaultCollectMode ?? .manual, workspaces: batch.pending, batch: batch
        )
    }

    func dismissOnboardingBatch() {
        onboardingBatch = nil
    }

    @discardableResult
    func importDiscoveredWorkspaces(
        _ workspaces: [DiscoveredWorkspace],
        extraFolderPath: String? = nil,
        sessions: [DiscoveredSession],
        shockwaveOrigin: CGPoint? = CGPoint(x: 0.24, y: 0.08)
    ) async -> [ContextTask] {
        let entries = workspaceEntries(workspaces, extraFolderPath: extraFolderPath, sessions: sessions)
        guard !entries.isEmpty else { return [] }
        let mode = snapshot?.settings.defaultCollectMode ?? .manual
        let created = await completeOnboardingTasks(defaultMode: mode, workspaces: entries)
        if !created.isEmpty, let origin = shockwaveOrigin {
            triggerShockwave(
                origin: origin,
                intensity: .full,
                waveKind: .center,
                preset: .blue
            )
        }
        return created
    }

    @discardableResult
    func importDiscoveredWorkspace(
        _ workspace: DiscoveredWorkspace,
        sessions: [DiscoveredSession],
        shockwaveOrigin: CGPoint? = CGPoint(x: 0.24, y: 0.08)
    ) async -> ContextTask? {
        await importDiscoveredWorkspaces(
            [workspace],
            sessions: sessions,
            shockwaveOrigin: shockwaveOrigin
        ).first
    }

    func preferredOrganizeAgent(forTaskId taskId: String) -> OrganizeAgentChoice {
        AgentOrganizeDispatcher.preferredChoice(forTaskId: taskId)
    }

    func setPreferredOrganizeAgent(_ choice: OrganizeAgentChoice, forTaskId taskId: String) {
        AgentOrganizeDispatcher.setPreferredChoice(choice, forTaskId: taskId)
        organizePreferenceVersion &+= 1
    }

    func organizeWorkspaceWithAgent(
        task: ContextTask,
        preferred: OrganizeAgentChoice? = nil,
        shockwaveOrigin: CGPoint = CGPoint(x: 0.81, y: 0.54),
        locale: Locale = .current
    ) async -> OrganizeDispatchResult {
        guard !task.workspacePath.isEmpty else {
            return .unavailable(prompt: "")
        }
        let chosen = preferred ?? preferredOrganizeAgent(forTaskId: task.id)
        let available = AgentOrganizeDispatcher.detectAvailableCLIs()
        let resolvedTarget = AgentOrganizeDispatcher.resolvedTarget(forChoice: chosen, available: available)
        let activeAgentName = resolvedTarget?.clientName ?? chosen.clientDisplayName

        let scoreBefore = task.workspaceHealth?.score ?? 0
        let hadMapBefore = task.workspaceHealth?.hasProjectMap ?? false
        let goalBefore = primaryGoalLine(for: task)
        let decisionsBefore = task.activeMemoryCount
        let indexedBefore = task.nonSessionItems.count

        organizingTaskIds.insert(task.id)
        organizingAgentByTaskId[task.id] = activeAgentName
        defer {
            organizingTaskIds.remove(task.id)
            organizingAgentByTaskId.removeValue(forKey: task.id)
            organizePreferenceVersion &+= 1
        }

        let result = await AgentOrganizeDispatcher.runOrganize(
            workspacePath: task.workspacePath,
            contextsHome: snapshot?.home,
            taskID: task.id,
            preferred: chosen,
            locale: locale,
            onActiveClientChange: { [weak self, taskId = task.id] nextAgent in
                Task { @MainActor [weak self] in
                    self?.organizingAgentByTaskId[taskId] = nextAgent
                }
            }
        )

        if case .succeeded(let clientName) = result {
            _ = await refreshWorkspace(taskId: task.id, showWave: false)
            if let updatedTask = snapshot?.tasks.first(where: { $0.id == task.id }) {
                let outcome = WorkspaceOrganizeOutcome(
                    taskId: task.id,
                    agentName: clientName,
                    completedAt: Date(),
                    scoreBefore: scoreBefore,
                    scoreAfter: updatedTask.workspaceHealth?.score ?? scoreBefore,
                    hadMapBefore: hadMapBefore,
                    hasMapAfter: updatedTask.workspaceHealth?.hasProjectMap ?? hadMapBefore,
                    goalBefore: goalBefore,
                    goalAfter: primaryGoalLine(for: updatedTask),
                    decisionsBefore: decisionsBefore,
                    decisionsAfter: updatedTask.activeMemoryCount,
                    indexedBefore: indexedBefore,
                    indexedAfter: updatedTask.nonSessionItems.count,
                    decisionsChanged: task.memories.filter(\.isActive) != updatedTask.memories.filter(\.isActive)
                )
                lastOrganizeOutcomeByTaskId[task.id] = outcome
            }
            triggerShockwave(
                origin: shockwaveOrigin,
                intensity: .full,
                waveKind: .center,
                preset: .blue
            )
        }
        return result
    }

    @discardableResult
    func createTask(
        title: String,
        workspacePath: String = "",
        collectMode: TaskCollectPolicy = .inherit,
        shockwaveOrigin: CGPoint? = CGPoint(x: 0.24, y: 0.08)
    ) async -> ContextTask? {
        await withLocalMutation {
            do {
                let client = try makeClient()
                let res = try await client.run([
                    "task-create",
                    "--title", title,
                    "--workspace-path", workspacePath,
                    "--collect-mode", collectMode.rawValue,
                ], as: TaskMutationResponse.self)
                snapshot = res.snapshot
                recordStateTimestamp(from: res.snapshot)
                if let origin = shockwaveOrigin {
                    triggerShockwave(
                        origin: origin,
                        intensity: .full,
                        waveKind: .center,
                        preset: .blue
                    )
                }
                return res.task
                    ?? res.snapshot.tasks.first(where: { $0.title == title && $0.workspacePath == workspacePath })
                    ?? res.snapshot.tasks.first
            } catch {
                errorMessage = error.localizedDescription
                return nil
            }
        }
    }

    private func displayedPin(for task: ContextTask) -> Bool {
        if let request = pendingPins[task.id] { return request.pinned }
        // A full snapshot started before the write can arrive after its acknowledgement.
        if let saved = confirmedPins[task.id], saved.revision > (task.pinRevision ?? 0) {
            return saved.pinned
        }
        return task.isPinned
    }

    func toggleTaskPin(taskId: String, completion: @escaping (_ pinned: Bool, _ saved: Bool) -> Void) {
        guard let task = snapshot?.tasks.first(where: { $0.id == taskId }) else { return }
        let request = PinRequest(pinned: !displayedPin(for: task), completion: completion)
        // One writer per project. Further clicks immediately replace the desired state.
        guard pendingPins.updateValue(request, forKey: taskId) == nil else { return }
        Task {
            await withLocalMutation {
                while let next = pendingPins[taskId] {
                    let saved: Bool
                    do {
                        let json = try encodeJSON(["pinned": next.pinned])
                        let client = try makeClient()
                        let receipt = try await client.run([
                            "task-update", "--task-id", taskId, "--payload-json", json, "--pin-only",
                        ], as: PinReceipt.self)
                        confirmedPins[taskId] = receipt
                        saved = receipt.pinned == next.pinned
                    } catch {
                        errorMessage = error.localizedDescription
                        saved = false
                    }
                    guard pendingPins[taskId]?.pinned == next.pinned else { continue }
                    pendingPins.removeValue(forKey: taskId)?.completion(next.pinned, saved)
                }
            }
        }
    }

    func latestActivityTimestamp(for task: ContextTask) -> String {
        let latestEventAt = recentActivities.first(where: { $0.scope == task.id })?.at ?? ""
        let latestItemAt = task.nonSessionItems.map(\.addedAt).max() ?? ""
        return [latestEventAt, task.updatedAt, latestItemAt].filter { !$0.isEmpty }.max() ?? task.createdAt
    }

    func sortedActiveTasks(mode: ProjectSortMode) -> [ContextTask] {
        var active = snapshot?.tasks.filter { !$0.archived } ?? []
        for index in active.indices {
            active[index].pinned = displayedPin(for: active[index])
        }
        return active.sorted { a, b in
            if a.isPinned != b.isPinned {
                return a.isPinned && !b.isPinned
            }
            switch mode {
            case .recentActivity:
                let actA = latestActivityTimestamp(for: a)
                let actB = latestActivityTimestamp(for: b)
                if actA != actB { return actA > actB }
                return a.effectiveCreatedAt > b.effectiveCreatedAt
            case .createdTime:
                if a.effectiveCreatedAt != b.effectiveCreatedAt { return a.effectiveCreatedAt > b.effectiveCreatedAt }
                return a.updatedAt > b.updatedAt
            }
        }
    }

    func deleteTask(taskId: String) async {
        await withLocalMutation {
            do {
                let client = try makeClient()
                let res = try await client.run(["task-delete", "--task-id", taskId], as: SnapshotEnvelope.self)
                snapshot = res.snapshot
                recordStateTimestamp(from: res.snapshot)
                triggerShockwave(
                    origin: CGPoint(x: 0.5, y: 0.93),
                    intensity: .full,
                    waveKind: .vertical,
                    preset: .red
                )
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func addPaths(scope: String, urls: [URL]) async -> [ContextItem] {
        let paths = urls.map { $0.path(percentEncoded: false) }
        guard !paths.isEmpty else { return [] }
        return await withLocalMutation {
            do {
                let jsonStr = try encodeJSON(paths)
                let client = try makeClient()
                let res = try await client.run(["items-add", "--scope", scope, "--paths-json", jsonStr], as: ItemsAddResponse.self)
                snapshot = res.snapshot
                recordStateTimestamp(from: res.snapshot)
                triggerShockwave(
                    origin: CGPoint(x: 0.90, y: 0.08),
                    intensity: .subtle,
                    waveKind: .center,
                    preset: .blue,
                    respectCooldown: true
                )
                return res.items
            } catch {
                errorMessage = error.localizedDescription
                return []
            }
        }
    }

    func linkSessions(scope: String, sessions: [DiscoveredSession]) async -> [ContextItem] {
        guard !sessions.isEmpty else { return [] }
        let payload = sessions.map { ["path": $0.path, "title": $0.title] }
        return await withLocalMutation {
            do {
                let jsonStr = try encodeJSON(payload)
                let client = try makeClient()
                let res = try await client.run(["sessions-link", "--scope", scope, "--sessions-json", jsonStr], as: ItemsAddResponse.self)
                snapshot = res.snapshot
                recordStateTimestamp(from: res.snapshot)
                triggerShockwave(
                    origin: CGPoint(x: 0.90, y: 0.08),
                    intensity: .subtle,
                    waveKind: .center,
                    preset: .blue,
                    respectCooldown: true
                )
                return res.items
            } catch {
                errorMessage = error.localizedDescription
                return []
            }
        }
    }

    func pasteText(scope: String, text: String, title: String = "") async -> ContextItem? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return await withLocalMutation {
            do {
                let client = try makeClient()
                var args = ["paste-add", "--scope", scope, "--text-stdin"]
                if !title.isEmpty { args.append(contentsOf: ["--title", title]) }
                let res = try await client.run(args, stdin: text, as: SingleItemResponse.self)
                snapshot = res.snapshot
                recordStateTimestamp(from: res.snapshot)
                triggerShockwave(
                    origin: CGPoint(x: 0.90, y: 0.08),
                    intensity: .subtle,
                    waveKind: .center,
                    preset: .blue,
                    respectCooldown: true
                )
                return res.item
            } catch {
                errorMessage = error.localizedDescription
                return nil
            }
        }
    }

    func pasteImage(scope: String, imageURL: URL, title: String = "") async -> ContextItem? {
        await withLocalMutation {
            do {
                let client = try makeClient()
                var args = ["paste-add", "--scope", scope, "--image-path", imageURL.path(percentEncoded: false)]
                if !title.isEmpty { args.append(contentsOf: ["--title", title]) }
                let res = try await client.run(args, as: SingleItemResponse.self)
                snapshot = res.snapshot
                recordStateTimestamp(from: res.snapshot)
                triggerShockwave(
                    origin: CGPoint(x: 0.90, y: 0.08),
                    intensity: .subtle,
                    waveKind: .center,
                    preset: .blue,
                    respectCooldown: true
                )
                return res.item
            } catch {
                errorMessage = error.localizedDescription
                return nil
            }
        }
    }

    func triggerShockwave(
        origin: CGPoint = CGPoint(x: 0.5, y: 0.93),
        intensity: ShockwaveIntensity = .full,
        waveKind: DistortionWaveKind? = nil,
        preset: ShockwavePreset = .white,
        respectCooldown: Bool = false
    ) {
        guard ShockwaveSoundPlayer.shared.isPanelVisible else {
            backgroundWaveToken &+= 1
            return
        }
        if respectCooldown,
           let last = lastSubtleShockwaveAt,
           Date().timeIntervalSince(last) < 2.0
        {
            return
        }
        if intensity == .subtle {
            lastSubtleShockwaveAt = Date()
        }
        let event = ShockwaveEvent(
            normalizedOrigin: origin,
            intensity: intensity,
            waveKind: waveKind,
            presetOverride: preset
        )
        shockwaveEvent = event
        shockwaveResetTask?.cancel()
        shockwaveResetTask = Task { @MainActor [weak self] in
            let clearDelayMs = Int((intensity.duration + 0.3) * 1000)
            try? await Task.sleep(for: .milliseconds(clearDelayMs))
            guard !Task.isCancelled, let self, self.shockwaveEvent?.id == event.id else { return }
            self.shockwaveEvent = nil
        }
    }

    func triggerDropShockwave(at location: CGPoint, in size: CGSize) {
        let origin = CGPoint(
            x: size.width > 1 ? min(max(location.x / size.width, 0.08), 0.92) : 0.5,
            y: size.height > 1 ? min(max(location.y / size.height, 0.08), 0.92) : 0.5
        )
        triggerShockwave(origin: origin, intensity: .subtle, waveKind: .center, preset: .blue, respectCooldown: true)
    }

    func updateItemStatus(scope: String, itemId: String, status: String) async {
        await withLocalMutation {
            do {
                let jsonStr = try encodeJSON(["status": status])
                let client = try makeClient()
                let res = try await client.run(["item-update", "--scope", scope, "--item-id", itemId, "--payload-json", jsonStr], as: SnapshotEnvelope.self)
                snapshot = res.snapshot
                recordStateTimestamp(from: res.snapshot)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func updateMaterial(
        canonicalKey: String,
        scope: String,
        itemId: String,
        taskIds: [String],
        status: String,
        note: String,
        action: String = ""
    ) async -> Bool {
        await withLocalMutation {
            do {
                let payload: [String: Any] = [
                    "task_ids": taskIds,
                    "status": status,
                    "note": note,
                    "action": action,
                ]
                let jsonStr = try encodeJSON(payload)
                let client = try makeClient()
                let res = try await client.run([
                    "material-update",
                    "--canonical-key", canonicalKey,
                    "--scope", scope,
                    "--item-id", itemId,
                    "--payload-json", jsonStr,
                ], as: SnapshotEnvelope.self)
                snapshot = res.snapshot
                recordStateTimestamp(from: res.snapshot)
                return true
            } catch {
                errorMessage = error.localizedDescription
                return false
            }
        }
    }

    @discardableResult
    func setMaterialStarOptimistic(canonicalKey: String, starred: Bool) -> Int {
        let nextSeq = (starMutationSeqByKey[canonicalKey] ?? 0) + 1
        starMutationSeqByKey[canonicalKey] = nextSeq
        optimisticStarredByKey[canonicalKey] = starred
        return nextSeq
    }

    func toggleMaterialStar(canonicalKey: String, itemId: String, starred: Bool, seq: Int? = nil) async {
        let activeSeq = seq ?? setMaterialStarOptimistic(canonicalKey: canonicalKey, starred: starred)
        await withLocalMutation {
            defer {
                if starMutationSeqByKey[canonicalKey] == activeSeq {
                    optimisticStarredByKey.removeValue(forKey: canonicalKey)
                }
            }
            do {
                let client = try makeClient()
                let res = try await client.run([
                    "material-star",
                    "--canonical-key", canonicalKey,
                    "--item-id", itemId,
                    "--starred", starred ? "true" : "false",
                ], as: SnapshotEnvelope.self)
                if starMutationSeqByKey[canonicalKey] == activeSeq {
                    snapshot = res.snapshot
                    recordStateTimestamp(from: res.snapshot)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func previewPrivateErase(
        canonicalKey: String,
        itemId: String,
        extraTerms: [String] = []
    ) async -> PrivateErasePreview? {
        do {
            let termsJSON = try encodeJSON(extraTerms)
            let client = try makeClient()
            return try await client.run([
                "material-erase-preview",
                "--canonical-key", canonicalKey,
                "--item-id", itemId,
                "--extra-terms-json", termsJSON,
            ], as: PrivateErasePreview.self)
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func eraseMaterial(
        canonicalKey: String,
        itemId: String,
        removeMapMatches: Bool = false,
        extraTerms: [String] = []
    ) async -> PrivateEraseResult? {
        await withLocalMutation {
            do {
                let termsJSON = try encodeJSON(extraTerms)
                let client = try makeClient()
                var args = [
                    "material-erase",
                    "--canonical-key", canonicalKey,
                    "--item-id", itemId,
                    "--extra-terms-json", termsJSON,
                ]
                if removeMapMatches {
                    args.append("--remove-map-matches")
                }
                let res = try await client.run(args, as: PrivateEraseResult.self)
                snapshot = res.snapshot
                recordStateTimestamp(from: res.snapshot)
                return res
            } catch {
                errorMessage = error.localizedDescription
                return nil
            }
        }
    }

    var allMaterials: [UnifiedMaterial] {
        guard let snapshot else { return [] }
        struct Bucket {
            var primaryItem: ContextItem
            var primaryScopeId: String
            var itemIdsByScope: [String: String]
            var linkedTaskIds: [String]
            var linkedTaskTitles: [String]
        }
        var order: [String] = []
        var map: [String: Bucket] = [:]

        for task in snapshot.tasks where !task.archived {
            for item in task.items where item.kind != "session" {
                let ck = item.resolvedCanonicalKey
                if var existing = map[ck] {
                    existing.itemIdsByScope[task.id] = item.id
                    if !existing.linkedTaskIds.contains(task.id) {
                        existing.linkedTaskIds.append(task.id)
                        existing.linkedTaskTitles.append(task.title)
                    }
                    map[ck] = existing
                } else {
                    order.append(ck)
                    map[ck] = Bucket(
                        primaryItem: item,
                        primaryScopeId: task.id,
                        itemIdsByScope: [task.id: item.id],
                        linkedTaskIds: [task.id],
                        linkedTaskTitles: [task.title]
                    )
                }
            }
        }

        for item in snapshot.globalStream where item.kind != "session" {
            let ck = item.resolvedCanonicalKey
            if var existing = map[ck] {
                existing.itemIdsByScope["global"] = item.id
                map[ck] = existing
            } else {
                order.append(ck)
                map[ck] = Bucket(
                    primaryItem: item,
                    primaryScopeId: "global",
                    itemIdsByScope: ["global": item.id],
                    linkedTaskIds: [],
                    linkedTaskTitles: []
                )
            }
        }

        return order.compactMap { ck in
            guard let b = map[ck] else { return nil }
            return UnifiedMaterial(
                canonicalKey: ck,
                primaryItem: b.primaryItem,
                primaryScopeId: b.primaryScopeId,
                itemIdsByScope: b.itemIdsByScope,
                linkedTaskIds: b.linkedTaskIds,
                linkedTaskTitles: b.linkedTaskTitles,
                starredOverride: optimisticStarredByKey[ck]
            )
        }
    }

    var materialsByKey: [String: UnifiedMaterial] {
        Dictionary(uniqueKeysWithValues: allMaterials.map { ($0.canonicalKey, $0) })
    }

    func removeItem(scope: String, itemId: String) async {
        await withLocalMutation {
            do {
                let client = try makeClient()
                let res = try await client.run(["item-remove", "--scope", scope, "--item-id", itemId], as: SnapshotEnvelope.self)
                snapshot = res.snapshot
                recordStateTimestamp(from: res.snapshot)
                triggerShockwave(
                    origin: CGPoint(x: 0.5, y: 0.5),
                    intensity: .subtle,
                    waveKind: .center,
                    preset: .red
                )
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func pruneMissing(scope: String) async {
        await withLocalMutation {
            do {
                let client = try makeClient()
                let res = try await client.run(["prune-missing", "--scope", scope], as: SnapshotEnvelope.self)
                snapshot = res.snapshot
                recordStateTimestamp(from: res.snapshot)
                triggerShockwave(
                    origin: CGPoint(x: 0.5, y: 0.5),
                    intensity: .subtle,
                    waveKind: .center,
                    preset: .red
                )
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func readItem(scope: String, itemId: String, subpath: String = "") async -> ReaderPayload? {
        do {
            let client = try makeClient()
            var args = ["read-item", "--scope", scope, "--item-id", itemId]
            if !subpath.isEmpty { args.append(contentsOf: ["--subpath", subpath]) }
            return try await client.run(args, as: ReaderPayload.self)
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func addMemory(scope: String, content: String, pinned: Bool = false) async {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await withLocalMutation {
            do {
                let client = try makeClient()
                var args = ["memory-add", "--scope", scope, "--content", trimmed]
                if pinned { args.append("--pinned") }
                let res = try await client.run(args, as: SnapshotEnvelope.self)
                snapshot = res.snapshot
                recordStateTimestamp(from: res.snapshot)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func updateMemory(scope: String, memoryId: String, payload: [String: Any]) async {
        await withLocalMutation {
            do {
                let jsonStr = try encodeJSON(payload)
                let client = try makeClient()
                let res = try await client.run(["memory-update", "--scope", scope, "--memory-id", memoryId, "--payload-json", jsonStr], as: SnapshotEnvelope.self)
                snapshot = res.snapshot
                recordStateTimestamp(from: res.snapshot)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func deleteMemory(scope: String, memoryId: String) async {
        await withLocalMutation {
            do {
                let client = try makeClient()
                let res = try await client.run(["memory-delete", "--scope", scope, "--memory-id", memoryId], as: SnapshotEnvelope.self)
                snapshot = res.snapshot
                recordStateTimestamp(from: res.snapshot)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func markMemoryOptimisticallyDeleted(_ memoryId: String) {
        optimisticallyDeletedMemoryIds.insert(memoryId)
    }

    func dismissMemoryInBackground(scope: String, memoryId: String, minDeferMs: Int = 760) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let startedAt = ContinuousClock.now
            await self.withLocalMutation {
                do {
                    let client = try self.makeClient()
                    let res = try await client.run(
                        ["memory-delete", "--scope", scope, "--memory-id", memoryId],
                        as: SnapshotEnvelope.self
                    )
                    // Hold snapshot commit until the secondary popover finishes its local wave
                    // unless the user/timer already marked it optimistically deleted and closed.
                    if !self.optimisticallyDeletedMemoryIds.contains(memoryId) {
                        let elapsed = ContinuousClock.now - startedAt
                        let minDefer = Duration.milliseconds(max(0, minDeferMs))
                        if elapsed < minDefer {
                            try? await Task.sleep(for: minDefer - elapsed)
                        }
                    }
                    self.snapshot = res.snapshot
                    self.recordStateTimestamp(from: res.snapshot)
                    self.optimisticallyDeletedMemoryIds.remove(memoryId)
                } catch {
                    self.optimisticallyDeletedMemoryIds.remove(memoryId)
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func transcribeAudio(scope: String, itemId: String, onCompleted: (@MainActor () -> Void)? = nil) {
        guard !transcribingItemIds.contains(itemId) else { return }
        transcribingItemIds.insert(itemId)
        Task { [weak self] in
            guard let self else { return }
            defer { self.transcribingItemIds.remove(itemId) }
            do {
                let client = try self.makeClient()
                let res = try await client.run(["asr-transcribe", "--scope", scope, "--item-id", itemId], as: SnapshotEnvelope.self)
                self.snapshot = res.snapshot
                self.recordStateTimestamp(from: res.snapshot)
                onCompleted?()
            } catch {
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func exportTranscript(scope: String, itemId: String, destination: URL) async {
        do {
            let client = try makeClient()
            _ = try await client.run([
                "asr-export-txt", "--scope", scope, "--item-id", itemId,
                "--dest", destination.path(percentEncoded: false),
            ], as: OKEnvelope.self)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func runSearch(query: String, scope: String = "") {
        searchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchHits = []
            return
        }
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, let self else { return }
            do {
                let client = try self.makeClient()
                var args = ["search", "--query", trimmed]
                if !scope.isEmpty { args.append(contentsOf: ["--scope", scope]) }
                let res = try await client.run(args, as: SearchResponse.self)
                if !Task.isCancelled {
                    self.searchHits = res.hits
                }
            } catch {
                if !Task.isCancelled {
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func startAutoOrganizeSchedulerIfNeeded() {
        guard autoOrganizeSchedulerTask == nil else { return }
        autoOrganizeSchedulerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(900))
                guard !Task.isCancelled, let self else { continue }
                await self.runScheduledAutoOrganizePassIfDue()
            }
        }
    }

    private func runScheduledAutoOrganizePassIfDue() async {
        guard let snap = snapshot,
              snap.settings.defaultCollectMode == .auto,
              snap.settings.resolvedAutoOrganizeMode == .scheduled,
              organizingTaskIds.isEmpty,
              !isRefreshingWorkspace,
              AgentOrganizeDispatcher.detectAvailableCLIs().contains(where: \.isReady)
        else {
            return
        }

        let intervalSeconds = TimeInterval(snap.settings.resolvedAutoOrganizeIntervalHours * 3600)
        let now = Date()

        for task in snap.tasks where !task.archived && !task.workspacePath.isEmpty {
            let hasDirtyChanges = task.dirtySinceCollect
                || (task.workspaceHealth?.unindexedDocCount ?? 0) > 0
                || !(task.workspaceHealth?.hasProjectMap ?? true)
                || task.workspaceHealth?.projectMapOversized == true
            guard hasDirtyChanges else { continue }

            let lastSyncDate: Date? = [
                lastOrganizeOutcomeByTaskId[task.id]?.completedAt,
                ContextDateFormatter.parse(task.lastCollectedAt),
                ContextDateFormatter.parse(task.updatedAt),
            ]
            .compactMap { $0 }
            .max()

            if let lastSyncDate, now.timeIntervalSince(lastSyncDate) < intervalSeconds {
                continue
            }

            let chosen = preferredOrganizeAgent(forTaskId: task.id)
            let resolved = AgentOrganizeDispatcher.resolvedTarget(forChoice: chosen)
            guard resolved?.isReady == true else { continue }

            _ = await organizeWorkspaceWithAgent(task: task, preferred: chosen)
            break
        }
    }

    func updateSettings(_ payload: [String: Any]) async {
        await withLocalMutation {
            do {
                let jsonStr = try encodeJSON(payload)
                let client = try makeClient()
                _ = try await client.run(["settings-update", "--payload-json", jsonStr], as: OKEnvelope.self)
                await refresh()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func resetOnboardingAndQuit() async {
        watchTask?.cancel()
        watchTask = nil
        do {
            let client = try makeClient()
            _ = try await client.run(["reset-onboarding"], as: SnapshotEnvelope.self)
            NSApp.terminate(nil)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func factoryResetAndQuit() async {
        watchTask?.cancel()
        watchTask = nil
        do {
            let client = try makeClient()
            _ = try await client.run(["factory-reset"], as: OKEnvelope.self)
            if let bundleId = Bundle.main.bundleIdentifier {
                UserDefaults.standard.removePersistentDomain(forName: bundleId)
                UserDefaults.standard.synchronize()
            }
            NSApp.terminate(nil)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func encodeJSON(_ object: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [])
        return String(decoding: data, as: UTF8.self)
    }
}

struct SnapshotEnvelope: Decodable, Sendable {
    let ok: Bool
    let snapshot: AppSnapshot
}

struct OKEnvelope: Decodable, Sendable {
    let ok: Bool
}

struct OnboardingResponse: Decodable, Sendable {
    let ok: Bool
    let createdTasks: [ContextTask]
    let failures: [OnboardingFailure]
    let snapshot: AppSnapshot

    enum CodingKeys: String, CodingKey {
        case ok
        case createdTasks = "created_tasks"
        case failures
        case snapshot
    }
}

struct TaskMutationResponse: Decodable, Sendable {
    let ok: Bool
    let task: ContextTask?
    let snapshot: AppSnapshot
}

struct ItemsAddResponse: Decodable, Sendable {
    let ok: Bool
    let addedCount: Int
    let items: [ContextItem]
    let snapshot: AppSnapshot

    enum CodingKeys: String, CodingKey {
        case ok
        case addedCount = "added_count"
        case items
        case snapshot
    }
}

struct SingleItemResponse: Decodable, Sendable {
    let ok: Bool
    let item: ContextItem
    let snapshot: AppSnapshot
}

struct DiscoverSessionsResponse: Decodable, Sendable {
    let ok: Bool
    let sessions: [DiscoveredSession]
    let workspaces: [DiscoveredWorkspace]
    let totalCandidates: Int

    enum CodingKeys: String, CodingKey {
        case ok
        case sessions
        case workspaces
        case totalCandidates = "total_candidates"
    }
}

struct SearchResponse: Decodable, Sendable {
    let ok: Bool
    let hits: [SearchHit]
}

struct WorkspaceRefreshResponse: Decodable, Sendable {
    let ok: Bool
    let addedCount: Int
    let snapshot: AppSnapshot

    enum CodingKeys: String, CodingKey {
        case ok
        case addedCount = "added_count"
        case snapshot
    }
}

private struct DemoManifestLanguage: Decodable {
    let lang: String?
}

struct DemoSwitchLangResponse: Decodable, Sendable {
    let ok: Bool
    let lang: String
    let selectedTaskId: String
    let snapshot: AppSnapshot

    enum CodingKeys: String, CodingKey {
        case ok, lang, snapshot
        case selectedTaskId = "selected_task_id"
    }
}
