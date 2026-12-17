import Foundation

struct CodeModuleInfo: Codable, Equatable, Identifiable, Hashable, Sendable {
    var id: String { "\(directory)/\(filename)" }
    let directory: String
    let filename: String
    let label: String
    let symbol: String
    let excerpt: String
    let path: String
    let ref: String
}
