import Foundation

struct ProjectMapMatch: Codable, Equatable, Hashable, Identifiable, Sendable {
    let taskId: String
    let taskTitle: String
    let mapPath: String
    let lineNumber: Int
    let text: String

    var id: String { "\(mapPath):\(lineNumber)" }

    enum CodingKeys: String, CodingKey {
        case taskId = "task_id"
        case taskTitle = "task_title"
        case mapPath = "map_path"
        case lineNumber = "line_number"
        case text
    }
}

struct PrivateErasePreview: Codable, Equatable, Sendable {
    let ok: Bool
    let title: String
    let originalPath: String
    let existsOnDisk: Bool
    let isPaste: Bool
    let linkedTaskCount: Int
    let revisionCount: Int
    let affectedMemoryCount: Int
    let mapMatches: [ProjectMapMatch]

    enum CodingKeys: String, CodingKey {
        case ok
        case title
        case originalPath = "original_path"
        case existsOnDisk = "exists_on_disk"
        case isPaste = "is_paste"
        case linkedTaskCount = "linked_task_count"
        case revisionCount = "revision_count"
        case affectedMemoryCount = "affected_memory_count"
        case mapMatches = "map_matches"
    }
}

struct PrivateEraseResult: Decodable, Sendable {
    let ok: Bool
    let removedCount: Int
    let removedMemories: Int
    let removedMapLines: Int
    let originalPath: String
    let existsOnDisk: Bool
    let snapshot: AppSnapshot

    enum CodingKeys: String, CodingKey {
        case ok
        case removedCount = "removed_count"
        case removedMemories = "removed_memories"
        case removedMapLines = "removed_map_lines"
        case originalPath = "original_path"
        case existsOnDisk = "exists_on_disk"
        case snapshot
    }
}
