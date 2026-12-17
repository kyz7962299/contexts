import Foundation

enum GlobalCollectMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case manual

    var id: String { rawValue }
}

enum TaskCollectPolicy: String, Codable, CaseIterable, Identifiable, Sendable {
    case inherit
    case auto
    case manual

    var id: String { rawValue }
}

enum AutoOrganizeMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case onSession = "on_session"
    case scheduled = "scheduled"

    var id: String { rawValue }
}

enum AutoOrganizeInterval: Int, CaseIterable, Identifiable, Sendable {
    case sixHours = 6
    case daily = 24
    case weekly = 168

    var id: Int { rawValue }

    var labelKey: String {
        switch self {
        case .sixHours: "每 6 小时"
        case .daily: "每天一次"
        case .weekly: "每周一次"
        }
    }
}
