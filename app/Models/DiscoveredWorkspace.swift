import Foundation

struct DiscoveredWorkspace: Codable, Equatable, Identifiable, Sendable {
    var id: String { workspacePath.isEmpty ? "__general__" : workspacePath }
    let workspacePath: String
    let title: String
    let sessionCount: Int
    let providers: [String]
    let sessionIds: [String]
    let latestUpdatedAt: String

    enum CodingKeys: String, CodingKey {
        case workspacePath = "workspace_path"
        case title
        case sessionCount = "session_count"
        case providers
        case sessionIds = "session_ids"
        case latestUpdatedAt = "latest_updated_at"
    }
}
