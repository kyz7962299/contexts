import SwiftUI

struct WorkspaceHealth: Codable, Equatable, Sendable {
    let score: Int
    let grade: String
    let vaultPath: String
    let vaultReady: Bool
    let symlinkCount: Int
    let brokenSymlinkCount: Int
    let workspaceDocCount: Int
    let indexedDocCount: Int
    let unindexedDocCount: Int
    let missingCount: Int
    let outdatedCount: Int
    let incorrectCount: Int
    let hasProjectMap: Bool
    let projectMapOversized: Bool?
    let hasGoal: Bool
    let activeMemoryCount: Int
    let ctxCallCount: Int?

    var resolvedCtxCallCount: Int { ctxCallCount ?? 0 }

    var gradeKey: String {
        switch grade {
        case "excellent": "健康"
        case "good": "良好"
        case "fair": "待整理"
        default: "未就绪"
        }
    }

    var aqiSymbol: String {
        switch grade {
        case "excellent": "aqi.low"
        case "good": "aqi.medium"
        default: "aqi.high"
        }
    }

    var gradeColor: Color {
        switch grade {
        case "excellent": .green
        case "good": .teal
        case "fair": .contextsOutdatedYellow
        default: .secondary
        }
    }

    enum CodingKeys: String, CodingKey {
        case score
        case grade
        case vaultPath = "vault_path"
        case vaultReady = "vault_ready"
        case symlinkCount = "symlink_count"
        case brokenSymlinkCount = "broken_symlink_count"
        case workspaceDocCount = "workspace_doc_count"
        case indexedDocCount = "indexed_doc_count"
        case unindexedDocCount = "unindexed_doc_count"
        case missingCount = "missing_count"
        case outdatedCount = "outdated_count"
        case incorrectCount = "incorrect_count"
        case hasProjectMap = "has_project_map"
        case projectMapOversized = "project_map_oversized"
        case hasGoal = "has_goal"
        case activeMemoryCount = "active_memory_count"
        case ctxCallCount = "ctx_call_count"
    }
}
