import Foundation

struct SessionTurn: Codable, Equatable, Identifiable, Sendable {
    var id: Int { index }
    let index: Int
    let locator: String
    let role: String
    let timestamp: String
    let text: String
}

struct MarkdownHeading: Codable, Equatable, Identifiable, Sendable {
    var id: Int { line }
    let level: Int
    let title: String
    let line: Int
}

struct NumberedLine: Codable, Equatable, Identifiable, Sendable {
    var id: Int { line }
    let line: Int
    let text: String
}

struct PDFPageEntry: Codable, Equatable, Identifiable, Sendable {
    var id: Int { page }
    let page: Int
    let text: String
}

struct FolderEntry: Codable, Equatable, Identifiable, Sendable {
    var id: String { relativePath }
    let relativePath: String
    let name: String
    let isDir: Bool
    let kind: String
    let format: String
    let sizeBytes: Int

    enum CodingKeys: String, CodingKey {
        case relativePath = "relative_path"
        case name
        case isDir = "is_dir"
        case kind
        case format
        case sizeBytes = "size_bytes"
    }
}
