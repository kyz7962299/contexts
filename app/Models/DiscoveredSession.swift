import Foundation

struct DiscoveredSession: Codable, Equatable, Identifiable, Hashable, Sendable {
    let id: String
    let sessionId: String
    let provider: String
    let path: String
    let cwd: String
    let title: String
    let turnCount: Int
    let updatedAt: String
    let sizeBytes: Int
    let alreadyLinked: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case sessionId = "session_id"
        case provider
        case path
        case cwd
        case title
        case turnCount = "turn_count"
        case updatedAt = "updated_at"
        case sizeBytes = "size_bytes"
        case alreadyLinked = "already_linked"
    }
}
