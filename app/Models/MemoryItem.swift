import Foundation

struct MemoryItem: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let scope: String
    var content: String
    var status: String
    var pinned: Bool
    let createdAt: String
    let supersededById: String
    let sourceAnchor: SourceAnchor?

    var isActive: Bool { status != "superseded" }

    enum CodingKeys: String, CodingKey {
        case id
        case scope
        case content
        case status
        case pinned
        case createdAt = "created_at"
        case supersededById = "superseded_by_id"
        case sourceAnchor = "source_anchor"
    }
}
