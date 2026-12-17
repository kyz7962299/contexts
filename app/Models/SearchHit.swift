import Foundation

struct SearchHit: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let kind: String
    let scopeId: String
    let scopeTitle: String
    let itemId: String
    let memoryId: String
    let title: String
    let snippet: String
    let locator: String

    enum CodingKeys: String, CodingKey {
        case id
        case kind
        case scopeId = "scope_id"
        case scopeTitle = "scope_title"
        case itemId = "item_id"
        case memoryId = "memory_id"
        case title
        case snippet
        case locator
    }
}
