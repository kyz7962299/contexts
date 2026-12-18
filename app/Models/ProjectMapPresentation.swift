import Foundation

/// Readable labels for the two project-map surfaces. Keep the underlying map and anchors intact.
enum ProjectMapPresentation {
    /// The collected summary and the hand-written map often repeat the same constraint.
    /// Match only presentation differences and explicit emphasis, never edit distance.
    static func goalLines(summary: String, background: String) -> [String] {
        var lines: [String] = []
        var positions: [String: Int] = [:]
        for source in [summary, background] {
            for raw in source.split(whereSeparator: \.isNewline) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                guard !line.isEmpty else { continue }
                let text = line.replacing(#/^[-*•]\s+/#, with: "")
                    .replacing(#/[。.]$/#, with: "")
                    .replacing(#/[:：]\s*/#, with: "：")
                // Keep the original wording with the stronger qualifier. Never fold
                // negatives such as “不严格按照” into “不按照”.
                let key = text.contains(#/(?:不|非|未|无需|禁止|避免|不必|不得)\s*严格/#)
                    ? text
                    : text.replacing(#/严格(?=以|按|依据|遵守|遵循|执行)/#, with: "")
                if let i = positions[key] {
                    if key != text { lines[i] = line }
                } else {
                    positions[key] = lines.count
                    lines.append(line)
                }
            }
        }
        return lines
    }

    struct Step {
        let text: String
        let completed: Bool
    }

    static func steps(_ text: String) -> [Step] {
        text.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = String(raw.trimmingCharacters(in: .whitespaces))
                .replacing(#/^(?:\d+\s*[.)、](?!\d)\s*|[-+*•]\s+)/#, with: "")
            let checkbox = line.prefixMatch(of: #/^\[([ xX])\]\s*/#)
            let body = checkbox.map { String(line[$0.range.upperBound...]) } ?? line
            let label = plainText(body)
            return label.isEmpty ? nil : Step(text: label, completed: checkbox.map { $0.1 != " " } ?? false)
        }
    }

    private static func plainText(_ line: String) -> String {
        // Obsidian links use the alias, or the note name if there's no alias.
        var text = line.replacing(#/!?\[\[([^\]\n]+)\]\]/#) { match in
            let parts = match.1.split(separator: "|", maxSplits: 1)
            if parts.count == 2 { return String(parts[1]) }
            return String(match.1.split(separator: "/").last ?? match.1)
        }
        if text.contains("[") || text.contains("*") || text.contains("`") || text.contains("__") {
            if let rendered = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                text = String(rendered.characters)
            }
            // Relative Markdown destinations with unescaped spaces are common in local maps.
            text = text.replacing(#/!?\[([^\]]+)\]\([^\)]+\)/#) { String($0.1) }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    struct Milestone: Identifiable {
        let id: String
        let date: String?
        let title: String?
        let detail: String

        init(id: String, date: String? = nil, text: String) {
            self.id = id
            var body = plainText(text)
            // Preserve the precision and language in the map, including date ranges and yearless dates.
            let stamp = #/^(\d{4}[-.\/]\d{1,2}[-.\/]\d{1,2}(?:[~～–]\d{1,2})?|(?:\d{4}年)?\d{1,2}月\d{1,2}日|(?i:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\s+\d{1,2})(?:\s*[:：·—–|]\s*|\s+)/#
            if date == nil, let match = body.prefixMatch(of: stamp) {
                self.date = String(match.1)
                body = String(body[match.range.upperBound...])
            } else {
                self.date = date
            }
            // Only split on an explicit title boundary. Never invent a headline from a sentence.
            if let heading = body.prefixMatch(of: #/^([^。！？：:]{1,40}?)(?:：|:\s+|\s+[—–·|]\s+)\s*(?=\S)/#) {
                title = String(heading.1)
                detail = String(body[heading.range.upperBound...])
            } else {
                title = nil
                detail = body
            }
        }
    }
}
