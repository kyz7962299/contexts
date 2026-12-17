import Foundation

struct ContextMap: Codable, Equatable, Sendable {
    let summary: String
    let updatedAt: String
    let anchors: [SourceAnchor]

    enum CodingKeys: String, CodingKey {
        case summary
        case updatedAt = "updated_at"
        case anchors
    }
}
