import Foundation

struct TranscriptSegment: Codable, Equatable, Identifiable, Sendable {
    var id: Int { index }
    let index: Int
    let startSeconds: Double
    let timestamp: String
    let locator: String
    let text: String

    enum CodingKeys: String, CodingKey {
        case index
        case startSeconds = "start_seconds"
        case timestamp
        case locator
        case text
    }
}
