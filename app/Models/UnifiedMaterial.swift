import Foundation

struct UnifiedMaterial: Identifiable, Equatable, Hashable, Sendable {
    var id: String { canonicalKey }
    let canonicalKey: String
    let primaryItem: ContextItem
    let primaryScopeId: String
    let itemIdsByScope: [String: String]
    let linkedTaskIds: [String]
    let linkedTaskTitles: [String]
    var starredOverride: Bool? = nil

    var title: String { primaryItem.title }
    var kind: String { primaryItem.kind }
    var format: String { primaryItem.format }
    var kindFilterKey: String { primaryItem.kindFilterKey }
    var addedAt: String { primaryItem.addedAt }
    var status: String { primaryItem.status }
    var statusDisplayKey: String { primaryItem.statusDisplayKey }
    var note: String { primaryItem.note ?? "" }
    var starred: Bool { starredOverride ?? primaryItem.isStarred }
    var exists: Bool { primaryItem.exists ?? true }
    var folderLabel: String { primaryItem.displayLocation }
    var sourceLabel: String { primaryItem.sourceLabel ?? "" }
    var authorOrigin: String { primaryItem.resolvedAuthorOrigin }
    var isCoedited: Bool { authorOrigin == "coedited" }
    var revisions: [MaterialRevision] { primaryItem.revisions ?? [] }

    var latestActivityAt: String {
        let mtime = primaryItem.fileMtime ?? ""
        let revAt = revisions.first?.at ?? ""
        return [mtime, revAt, addedAt].filter { !$0.isEmpty }.max() ?? addedAt
    }

    var effectiveCreatedAt: String {
        if let fc = primaryItem.fileCreatedAt, !fc.isEmpty {
            return fc
        }
        return addedAt
    }

    func itemId(in scopeId: String) -> String {
        itemIdsByScope[scopeId] ?? primaryItem.id
    }

    func matches(query: String, kindFilter: String) -> Bool {
        if kindFilter != "全部", kindFilterKey != kindFilter {
            return false
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let q = trimmed.lowercased()
        let fields = [
            title,
            primaryItem.preview,
            folderLabel,
            sourceLabel,
            note,
            primaryItem.path,
            linkedTaskTitles.joined(separator: " "),
        ]
        return fields.contains { $0.lowercased().contains(q) }
    }
}
