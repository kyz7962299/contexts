import Foundation

struct AudioMetadata: Codable, Equatable, Sendable {
    let durationSeconds: Double
    let format: String
    let sampleRate: Int
    let channels: Int
    let bitRate: Int

    enum CodingKeys: String, CodingKey {
        case durationSeconds = "duration_seconds"
        case format
        case sampleRate = "sample_rate"
        case channels
        case bitRate = "bit_rate"
    }
}
