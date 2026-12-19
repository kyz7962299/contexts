import Foundation
import Observation

struct OnboardingEvent: Decodable, Sendable {
    enum Stage: String, Decodable, Sendable {
        case create, sessions, scan, index, snapshot

        func label(in locale: Locale) -> String {
            switch self {
            case .create: locale.text("创建项目")
            case .sessions: locale.text("导入会话")
            case .scan: locale.text("扫描文档")
            case .index: locale.text("建立索引")
            case .snapshot: locale.text("生成项目概览")
            }
        }
    }

    let index: Int
    let completed: Int
    let stage: Stage
    var done: Int?
    var total: Int?

    var fraction: Double? {
        guard let done, let total, total > 0 else { return nil }
        return Double(done) / Double(total)
    }
}

struct OnboardingFailure: Decodable, Sendable {
    let index: Int
    let stage: OnboardingEvent.Stage
    let error: String

    func description(in locale: Locale) -> String {
        let format = error == "PermissionError" ? locale.text("%@失败，请检查访问权限") : locale.text("%@失败")
        return String(format: format, stage.label(in: locale))
    }
}

/// Lives with the store across popover closes. A retry keeps the original session paths.
@MainActor @Observable
final class OnboardingBatch {
    let total: Int
    let isTakeover: Bool
    private(set) var pending: [[String: Any]]
    private(set) var successes: [PostOnboardingTaskSummary] = []
    private(set) var failures: [OnboardingFailure] = []
    private(set) var started = Date()
    private(set) var event = OnboardingEvent(index: 0, completed: 0, stage: .create)

    private var stageStarted = Date()
    private var lastUpdate = Date()

    init(entries: [[String: Any]], isTakeover: Bool = true) {
        self.isTakeover = isTakeover
        total = entries.count
        pending = entries
    }

    var completed: Int { successes.count + event.completed }
    var title: String {
        let index = failures.isEmpty ? event.index : 0
        guard pending.indices.contains(index) else { return "" }
        return pending[index]["title"] as? String ?? ""
    }

    func update(_ event: OnboardingEvent, at now: Date = Date()) {
        if event.index != self.event.index || event.stage != self.event.stage {
            stageStarted = now
        }
        lastUpdate = now
        self.event = event
    }

    // Workspaces differ greatly in size. Estimate only the current measured step.
    func estimatedStageSeconds(at now: Date) -> Int? {
        guard let done = event.done, let total = event.total, done >= 3, done < total else { return nil }
        let elapsed = lastUpdate.timeIntervalSince(stageStarted)
        guard elapsed >= 2, now.timeIntervalSince(lastUpdate) < 5 else { return nil }
        let remaining = elapsed * Double(total - done) / Double(done)
        return Int(ceil(remaining / 5)) * 5
    }

    func beginRetry() {
        failures = []
        started = Date()
        stageStarted = started
        lastUpdate = started
        event = OnboardingEvent(index: 0, completed: 0, stage: .create)
    }

    func finish(tasks: [ContextTask], failures: [OnboardingFailure]) {
        successes += tasks.map { PostOnboardingTaskSummary(id: $0.id, title: $0.title, workspacePath: $0.workspacePath) }
        pending = failures.compactMap { pending.indices.contains($0.index) ? pending[$0.index] : nil }
        self.failures = failures
        event = OnboardingEvent(index: -1, completed: 0, stage: .snapshot)
    }
}
