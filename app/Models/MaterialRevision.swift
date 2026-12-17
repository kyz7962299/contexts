import Foundation

struct MaterialRevision: Codable, Equatable, Identifiable, Sendable {
    var id: String { "\(at)-\(action)-\(status)" }
    let at: String
    let taskIds: [String]
    let note: String
    let status: String
    let action: String

    var statusDisplayKey: String {
        switch status {
        case "superseded": "过时"
        case "incorrect": "有误"
        default: "有效"
        }
    }

    enum CodingKeys: String, CodingKey {
        case at
        case taskIds = "task_ids"
        case note
        case status
        case action
    }
}
