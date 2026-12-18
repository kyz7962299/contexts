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
    private(set) var pending: [[String: Any]]
    private(set) var successes: [PostOnboardingTaskSummary] = []
    private(set) var failures: [OnboardingFailure] = []
    private(set) var started = Date()
    private(set) var event = OnboardingEvent(index: 0, completed: 0, stage: .create)

    init(entries: [[String: Any]]) {
        total = entries.count
        pending = entries
    }

    var completed: Int { successes.count + event.completed }
    var title: String {
        let index = failures.isEmpty ? event.index : 0
        guard pending.indices.contains(index) else { return "" }
        return pending[index]["title"] as? String ?? ""
    }

    func update(_ event: OnboardingEvent) {
        self.event = event
    }

    func beginRetry() {
        failures = []
        started = Date()
        event = OnboardingEvent(index: 0, completed: 0, stage: .create)
    }

    func finish(tasks: [ContextTask], failures: [OnboardingFailure]) {
        successes += tasks.map { PostOnboardingTaskSummary(id: $0.id, title: $0.title, workspacePath: $0.workspacePath) }
        pending = failures.compactMap { pending.indices.contains($0.index) ? pending[$0.index] : nil }
        self.failures = failures
        event = OnboardingEvent(index: -1, completed: 0, stage: .snapshot)
    }
}
