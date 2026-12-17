import Foundation

struct AppSnapshot: Codable, Equatable, Sendable {
    let ok: Bool
    let home: String
    let onboardingCompleted: Bool
    let settings: AppSettings
    let asrStatus: ASRStatusSnapshot
    let globalMap: ContextMap
    let globalMemories: [MemoryItem]
    let globalStream: [ContextItem]
    let globalMissingCount: Int
    let globalDirtySinceCollect: Bool
    let recentActivities: [ActivityEvent]?
    let tasks: [ContextTask]

    enum CodingKeys: String, CodingKey {
        case ok
        case home
        case onboardingCompleted = "onboarding_completed"
        case settings
        case asrStatus = "asr_status"
        case globalMap = "global_map"
        case globalMemories = "global_memories"
        case globalStream = "global_stream"
        case globalMissingCount = "global_missing_count"
        case globalDirtySinceCollect = "global_dirty_since_collect"
        case recentActivities = "recent_activities"
        case tasks
    }
}
