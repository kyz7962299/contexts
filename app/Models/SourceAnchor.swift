import Foundation

struct SourceAnchor: Codable, Equatable, Hashable, Identifiable, Sendable {
    var id: String { "\(itemId):\(locator):\(label)" }
    let label: String
    let itemId: String
    let itemTitle: String?
    let locator: String
    let quote: String

    enum CodingKeys: String, CodingKey {
        case label
        case itemId = "item_id"
        case itemTitle = "item_title"
        case locator
        case quote
    }
}
