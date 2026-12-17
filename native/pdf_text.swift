// Standalone PDFKit verbatim text extractor for Contexts.
// Usage: contexts-pdf <path-to-pdf> [max-pages]
import Foundation
import PDFKit

struct PageText: Encodable {
    let page: Int
    let text: String
}

struct PDFDump: Encodable {
    let ok: Bool
    let pageCount: Int
    let pages: [PageText]
    let error: String?

    enum CodingKeys: String, CodingKey {
        case ok
        case pageCount = "page_count"
        case pages
        case error
    }
}

func emit(_ payload: PDFDump) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    if let data = try? encoder.encode(payload) {
        FileHandle.standardOutput.write(data)
    }
}

let args = CommandLine.arguments
guard args.count >= 2 else {
    emit(PDFDump(ok: false, pageCount: 0, pages: [], error: "Missing PDF path"))
    exit(1)
}

let url = URL(fileURLWithPath: args[1])
let maxPages = args.count >= 3 ? max(1, Int(args[2]) ?? 400) : 400

guard let document = PDFDocument(url: url) else {
    emit(PDFDump(ok: false, pageCount: 0, pages: [], error: "Could not open PDF"))
    exit(1)
}

let count = document.pageCount
let limit = min(count, maxPages)
var extracted: [PageText] = []
extracted.reserveCapacity(limit)

for index in 0..<limit {
    let text = document.page(at: index)?.string ?? ""
    extracted.append(PageText(page: index + 1, text: text))
}

emit(PDFDump(ok: true, pageCount: count, pages: extracted, error: nil))
