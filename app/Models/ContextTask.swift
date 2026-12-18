import Foundation

struct ContextTask: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let workspacePath: String
    let collectMode: TaskCollectPolicy
    let effectiveCollectMode: GlobalCollectMode
    let archived: Bool
    var pinned: Bool?
    let pinRevision: Int?
    let createdAt: String
    let updatedAt: String
    let lastCollectedAt: String
    let dirtySinceCollect: Bool
    let missingCount: Int
    let activeMemoryCount: Int
    let map: ContextMap
    let memories: [MemoryItem]
    let items: [ContextItem]
    let sessionRuns: [SessionRun]?
    let workspaceMap: WorkspaceMapData?
    let workspaceHealth: WorkspaceHealth?

    var isPinned: Bool { pinned ?? false }

    var currentSummary: String { workspaceMap?.currentSummary ?? map.summary }

    var needsInitialOrganization: Bool {
        !workspacePath.isEmpty
            && currentSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (workspaceMap?.background ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var nonSessionItems: [ContextItem] {
        items.filter { $0.kind != "session" }
    }

    var effectiveCreatedAt: String {
        if let pmCreated = workspaceMap?.projectMapCreatedAt,
           !pmCreated.isEmpty,
           ContextDateFormatter.parse(pmCreated) != nil {
            return pmCreated
        }
        return createdAt
    }

    var resolvedSessionRuns: [SessionRun] {
        sessionRuns ?? []
    }

    static let decisionLimit = 10
    static let decisionCardLimit = 6

    var needsDecisionReview: Bool { activeMemoryCount > Self.decisionLimit }

    func currentDecisions(excluding hidden: Set<String>) -> [MemoryItem] {
        let active = memories.filter { $0.isActive && !hidden.contains($0.id) }
        return active.filter(\.pinned) + active.filter { !$0.pinned }
    }

    var directionShiftCount: Int {
        let supersededMemories = memories.count(where: \.isSuperseded)
        let supersededItems = nonSessionItems.count { $0.status == "superseded" }
        return supersededMemories + supersededItems
    }

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case workspacePath = "workspace_path"
        case collectMode = "collect_mode"
        case effectiveCollectMode = "effective_collect_mode"
        case archived
        case pinned
        case pinRevision = "pin_revision"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case lastCollectedAt = "last_collected_at"
        case dirtySinceCollect = "dirty_since_collect"
        case missingCount = "missing_count"
        case activeMemoryCount = "active_memory_count"
        case map
        case memories
        case items
        case sessionRuns = "session_runs"
        case workspaceMap = "workspace_map"
        case workspaceHealth = "workspace_health"
    }
}
