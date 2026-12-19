import Foundation

struct MemoryItem: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let scope: String
    var title: String?
    var content: String
    var status: String
    var pinned: Bool
    let createdAt: String
    let supersededById: String
    let sourceAnchor: SourceAnchor?
    var reviewReason: String?

    var reviewMessage: String? {
        switch reviewReason {
        case nil: nil
        case "incorrect": "来源已标为有误，请核对后再沿用。"
        case "superseded": "来源已过时，请查阅最新依据。"
        case "edited": "判断修改后还未重新核对原文。"
        case "quote_missing": "原文已找不到这段摘录，请重新核对。"
        default: "来源暂不可用，请核对后再沿用。"
        }
    }

    var isActive: Bool { status == "active" }
    var isSuperseded: Bool { status == "superseded" }

    var decisionTitle: String { decisionPreview.title }

    var decisionPreview: (title: String, detail: String?) {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        var text = trimmed
        if let label = trimmed.prefixMatch(of: /^(?:\p{Han}{2,6}：|[A-Za-z]{3,10}:\s+)/) {
            text = trimmed[label.range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let authored = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let (first, rest) = Self.openingClause(text.isEmpty ? trimmed : text, matching: authored)
        let heading = authored.isEmpty ? first : authored

        // Skip a repeated headline, including punctuation-only variations.
        let key = heading.filter { !$0.isPunctuation && !$0.isWhitespace }.lowercased()
        func repeatsHeading(_ clause: String) -> Bool {
            let candidate = clause.filter { !$0.isPunctuation && !$0.isWhitespace }.lowercased()
            return candidate.isEmpty || key.contains(candidate)
        }
        var detail = repeatsHeading(first) ? Self.openingClause(rest).first : first
        if detail.last == "。" { detail.removeLast() }
        // Prefer a complete thought over clipping a long paragraph in the card.
        let limit = detail.contains(/\p{Han}/) ? 30 : 56
        guard detail.count <= limit, !repeatsHeading(detail) else { return (heading, nil) }
        return (heading, detail)
    }

    // Legacy judgments only have a body. Reuse a complete opening clause without
    // rewriting the stored text or splitting a decimal, version or filename.
    private static func openingClause(_ text: String, matching title: String = "") -> (first: String, rest: String) {
        if let heading = text.prefixMatch(of: /^\*\*(.+?)\*\*/),
           heading.range.upperBound == text.endIndex || "：:，,。；;\n".contains(text[heading.range.upperBound]) {
            return (String(heading.1), String(text[heading.range.upperBound...].drop(while: {
                $0.isWhitespace || "：:，,。；;".contains($0)
            })))
        }
        let conditional = text.hasPrefix("如果") || text.hasPrefix("当") || text.hasPrefix("只有")
            || text.hasPrefix("If ") || text.hasPrefix("When ")
        let boundary = #/[。；;\n]|[.:,]\s| — |，|：|并且|从而|以便|以避免|以确保| to avoid | so that | because /#
        for match in text.matches(of: boundary) {
            if match.range.upperBound == text.endIndex { break }
            let clause = text[..<match.range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            let sentenceBreak = match.0.starts(with: /[。；;\n.：:]/)
            if !sentenceBreak && (conditional || (clause.count < 6 && clause != title)) { continue }
            if !clause.isEmpty {
                let keepConnector = !match.0.starts(with: /[。；;\n.：:，,]| — |并且/)
                let start = keepConnector ? match.range.lowerBound : match.range.upperBound
                return (clause, text[start...].trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        return (text, "")
    }

    enum CodingKeys: String, CodingKey {
        case id
        case scope
        case title
        case content
        case status
        case pinned
        case reviewReason = "review_reason"
        case createdAt = "created_at"
        case supersededById = "superseded_by_id"
        case sourceAnchor = "source_anchor"
    }
}
