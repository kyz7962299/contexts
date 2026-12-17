import Foundation

struct ASRSettings: Codable, Equatable, Sendable {
    var mode: String
    var localModel: String
    var customCommand: String

    enum CodingKeys: String, CodingKey {
        case mode
        case localModel = "local_model"
        case customCommand = "custom_command"
    }
}
