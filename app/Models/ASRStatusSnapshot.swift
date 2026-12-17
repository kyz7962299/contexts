import Foundation

struct ASRStatusSnapshot: Codable, Equatable, Sendable {
    let mode: String
    let localModel: String
    let customCommand: String
    let runtimeReady: Bool
    let runtimePath: String
    let installedModels: [String]
    let ready: Bool
    let asrDir: String

    enum CodingKeys: String, CodingKey {
        case mode
        case localModel = "local_model"
        case customCommand = "custom_command"
        case runtimeReady = "runtime_ready"
        case runtimePath = "runtime_path"
        case installedModels = "installed_models"
        case ready
        case asrDir = "asr_dir"
    }
}
