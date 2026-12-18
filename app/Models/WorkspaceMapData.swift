import Foundation

struct WorkspaceMapData: Codable, Equatable, Sendable {
    let isCodeProject: Bool
    let projectMapPath: String
    let projectMapCreatedAt: String?
    let codeMapPath: String
    let background: String
    let currentSummary: String?
    let conventions: String
    let nextSteps: String
    let milestones: [String]?
    let codeModules: [CodeModuleInfo]

    var resolvedMilestones: [String] {
        milestones ?? []
    }

    enum CodingKeys: String, CodingKey {
        case isCodeProject = "is_code_project"
        case projectMapPath = "project_map_path"
        case projectMapCreatedAt = "project_map_created_at"
        case codeMapPath = "code_map_path"
        case background
        case currentSummary = "current_summary"
        case conventions
        case nextSteps = "next_steps"
        case milestones
        case codeModules = "code_modules"
    }
}
