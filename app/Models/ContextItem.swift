import Foundation

struct ContextItem: Codable, Equatable, Identifiable, Hashable, Sendable {
    let id: String
    let kind: String
    let format: String
    let title: String
    let path: String
    let addedAt: String
    let status: String
    let locatorTag: String
    let preview: String
    let exists: Bool?
    let pasteKind: String?
    let transcriptPath: String?
    let hasTranscript: Bool?
    let audioDurationSeconds: Double?
    let pageCount: Int?
    let turnCount: Int?
    let canonicalKey: String?
    let folderLabel: String?
    let sourceLabel: String?
    let starred: Bool?
    let note: String?
    let fileMtime: String?
    let fileCreatedAt: String?
    let authorOrigin: String?
    let revisions: [MaterialRevision]?

    var isMissingOnDisk: Bool { exists == false }
    var isSuperseded: Bool { status == "superseded" }
    var isIncorrect: Bool { status == "incorrect" }
    var isStarred: Bool { starred ?? false }
    var resolvedAuthorOrigin: String { authorOrigin ?? "human" }
    var resolvedCanonicalKey: String {
        if let canonicalKey, !canonicalKey.isEmpty { return canonicalKey }
        return path.isEmpty ? id : path
    }
    var displayLocation: String {
        if let folderLabel, !folderLabel.isEmpty { return folderLabel }
        if !path.isEmpty { return path }
        return sourceLabel ?? ""
    }

    var kindFilterKey: String {
        switch kind {
        case "session": "会话"
        case "audio": "音频"
        case "folder": "文件夹"
        case "paste": "文本"
        default:
            switch format.lowercased() {
            case "csv", "xlsx": "表格"
            case "pdf": "PDF"
            case "txt": "文本"
            default: "文档"
            }
        }
    }

    var statusDisplayKey: String {
        switch status {
        case "superseded": "过时"
        case "incorrect": "有误"
        default: "有效"
        }
    }

    static func == (lhs: ContextItem, rhs: ContextItem) -> Bool {
        lhs.id == rhs.id && lhs.resolvedCanonicalKey == rhs.resolvedCanonicalKey && lhs.status == rhs.status && lhs.starred == rhs.starred && lhs.note == rhs.note
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(resolvedCanonicalKey)
    }

    enum CodingKeys: String, CodingKey {
        case id
        case kind
        case format
        case title
        case path
        case addedAt = "added_at"
        case status
        case locatorTag = "locator_tag"
        case preview
        case exists
        case pasteKind = "paste_kind"
        case transcriptPath = "transcript_path"
        case hasTranscript = "has_transcript"
        case audioDurationSeconds = "audio_duration_seconds"
        case pageCount = "page_count"
        case turnCount = "turn_count"
        case canonicalKey = "canonical_key"
        case folderLabel = "folder_label"
        case sourceLabel = "source_label"
        case starred
        case note
        case fileMtime = "file_mtime"
        case fileCreatedAt = "file_created_at"
        case authorOrigin = "author_origin"
        case revisions
    }
}
