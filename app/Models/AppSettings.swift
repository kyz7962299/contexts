import Foundation

struct AppSettings: Codable, Equatable, Sendable {
    var defaultCollectMode: GlobalCollectMode
    var autoOrganizeMode: AutoOrganizeMode?
    var autoOrganizeIntervalHours: Int?
    var asr: ASRSettings

    var resolvedAutoOrganizeMode: AutoOrganizeMode {
        autoOrganizeMode ?? .onSession
    }

    var resolvedAutoOrganizeIntervalHours: Int {
        let raw = autoOrganizeIntervalHours ?? 24
        return AutoOrganizeInterval(rawValue: raw)?.rawValue ?? 24
    }

    enum CodingKeys: String, CodingKey {
        case defaultCollectMode = "default_collect_mode"
        case autoOrganizeMode = "auto_organize_mode"
        case autoOrganizeIntervalHours = "auto_organize_interval_hours"
        case asr
    }
}
