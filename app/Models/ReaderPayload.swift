import Foundation

struct ReaderPayload: Codable, Equatable, Sendable {
    let ok: Bool
    let error: String?
    let itemId: String?
    let exists: Bool?
    let kind: String?
    let format: String?
    let title: String?
    let path: String?
    let subpath: String?
    let parentFolderPath: String?
    let verbatimText: String?
    let rawText: String?
    let turns: [SessionTurn]?
    let headings: [MarkdownHeading]?
    let lines: [NumberedLine]?
    let pageCount: Int?
    let pdfPages: [PDFPageEntry]?
    let audio: AudioMetadata?
    let transcriptPath: String?
    let transcriptSegments: [TranscriptSegment]?
    let folderEntries: [FolderEntry]?
    let csvRows: [[String]]?

    enum CodingKeys: String, CodingKey {
        case ok
        case error
        case itemId = "item_id"
        case exists
        case kind
        case format
        case title
        case path
        case subpath
        case parentFolderPath = "parent_folder_path"
        case verbatimText = "verbatim_text"
        case rawText = "raw_text"
        case turns
        case headings
        case lines
        case pageCount = "page_count"
        case pdfPages = "pdf_pages"
        case audio
        case transcriptPath = "transcript_path"
        case transcriptSegments = "transcript_segments"
        case folderEntries = "folder_entries"
        case csvRows = "csv_rows"
    }
}
