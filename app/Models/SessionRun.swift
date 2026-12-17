import Foundation

struct SessionRun: Codable, Equatable, Identifiable, Hashable, Sendable {
    let id: String
    let itemId: String
    let taskId: String
    let title: String
    let client: String
    let at: String
    let path: String
    let goal: String
    let turnCount: Int
    let usage: [String: Int]

    var totalTokens: Int {
        usage.values.reduce(0, +)
    }

    enum CodingKeys: String, CodingKey {
        case id
        case itemId = "item_id"
        case taskId = "task_id"
        case title
        case client
        case at
        case path
        case goal
        case turnCount = "turn_count"
        case usage
    }
}
