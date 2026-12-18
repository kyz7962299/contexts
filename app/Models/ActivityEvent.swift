import Foundation

struct ActivityEvent: Codable, Equatable, Hashable, Identifiable, Sendable {
    let id: String
    let at: String
    let command: String
    let scope: String
    let taskTitle: String
    let summary: String
    let query: String
    let itemId: String
    let itemTitle: String
    let hitCount: Int
    let client: String
    let runID: String?

    static func clientKey(_ raw: String) -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return ["", "ctx", "ctxs", "终端"].contains(name) ? "终端" : name
    }

    enum CodingKeys: String, CodingKey {
        case id
        case at
        case command
        case scope
        case taskTitle = "task_title"
        case summary
        case query
        case itemId = "item_id"
        case itemTitle = "item_title"
        case hitCount = "hit_count"
        case client
        case runID = "run_id"
    }
}
