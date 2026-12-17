import Foundation

struct IntegrationLinkStatus: Identifiable, Sendable, Equatable {
    let id: String
    let clientName: String
    let displayPath: String
    let detectedMarker: String?
    let isAgentClient: Bool
    let enabled: Bool
    let hostPresent: Bool
    let linked: Bool
}

enum AgentIntegrationInstaller: Sendable {
    private static let disabledTargetsDefaultsKey = "contexts.disabledAgentIntegrationTargets"

    private static let agentMarkdownMarkers: Set<String> = [
        "agents.md",
        "agent.md",
        "claude.md",
        "gemini.md",
        "codex.md",
        "opencode.md",
        "windsurf.md",
        "cursor.md",
        "copilot.md",
        "goose.md",
        "cline.md",
    ]

    private static let knownUniversalAgentRoots: Set<String> = [
        ".agents",
        ".cursor",
        ".windsurf",
        ".opencode",
        ".cline",
        ".roo",
    ]

    private static let knownClientRoots: Set<String> = [
        ".codex", ".claude", ".gemini", ".pi/agent",
    ]

    private static let ignoredDotDirs: Set<String> = [
        ".Trash", ".cache", ".npm", ".nvm", ".cargo", ".rustup", ".pyenv", ".rbenv",
        ".venv", ".git", ".ssh", ".gnupg", ".local", ".config", ".docker", ".kube",
        ".gradle", ".m2", ".swiftpm", ".oh-my-zsh", ".zsh", ".vscode", ".vscode-insiders",
        ".cursor-server", ".Spotlight-V100", ".fseventsd", ".TemporaryItems",
    ]

    private enum SourceKind: Sendable {
        case cliExecutable
        case skillDirectory

        var workspaceRelativePath: String {
            switch self {
            case .cliExecutable: "bin/ctxs"
            case .skillDirectory: "skills/contexts"
            }
        }
    }

    private struct TargetSpec: Sendable {
        let clientName: String
        let displayPath: String
        let hostRootRelativePath: String?
        let targetRelativePath: String
        let detectedMarker: String?
        let isAgentClient: Bool
        let sourceKind: SourceKind
        let expectedLeafRelativePath: String
    }

    static func disabledTargetPaths() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: disabledTargetsDefaultsKey) ?? [])
    }

    static func isTargetEnabled(_ targetRelativePath: String) -> Bool {
        !disabledTargetPaths().contains(targetRelativePath)
    }

    @discardableResult
    static func setTargetEnabled(
        _ targetRelativePath: String,
        enabled: Bool,
        workspaceURL: URL?
    ) -> [IntegrationLinkStatus] {
        var disabled = disabledTargetPaths()
        if enabled {
            disabled.remove(targetRelativePath)
        } else {
            disabled.insert(targetRelativePath)
        }
        UserDefaults.standard.set(Array(disabled).sorted(), forKey: disabledTargetsDefaultsKey)
        if let workspaceURL, let synced = try? sync(workspaceURL: workspaceURL) {
            return synced
        }
        return inspectStatus(workspaceURL: workspaceURL)
    }

    static func syncIfConfigured() {
        guard let workspaceURL = WorkspaceConfiguration.load()?.workspaceURL else { return }
        _ = try? sync(workspaceURL: workspaceURL)
    }

    @discardableResult
    static func sync(workspaceURL: URL) throws -> [IntegrationLinkStatus] {
        // A translocated download has a temporary mount path. Links become permanent after moving the app.
        guard !workspaceURL.pathComponents.contains("AppTranslocation") else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let specs = discoverSpecs(home: home, fileManager: fm)
        let disabled = disabledTargetPaths()

        for spec in specs {
            guard isHostPresent(spec, home: home, fileManager: fm) else { continue }
            let sourceURL = workspaceURL.appending(path: spec.sourceKind.workspaceRelativePath)
            let sourcePath = sourceURL.path(percentEncoded: false)
            let targetURL = home.appending(path: spec.targetRelativePath)
            let targetPath = targetURL.path(percentEncoded: false)
            let isEnabled = !spec.isAgentClient || !disabled.contains(spec.targetRelativePath)

            if !isEnabled {
                if let currentDest = try? fm.destinationOfSymbolicLink(atPath: targetPath) {
                    let resolvedCurrent = URL(
                        filePath: currentDest,
                        relativeTo: targetURL.deletingLastPathComponent()
                    ).standardizedFileURL.path
                    if resolvedCurrent == sourceURL.standardizedFileURL.path {
                        try? fm.removeItem(at: targetURL)
                    }
                }
                continue
            }

            guard fm.fileExists(atPath: sourcePath) else { continue }

            if let currentDest = try? fm.destinationOfSymbolicLink(atPath: targetPath) {
                let resolvedCurrent = URL(
                    filePath: currentDest,
                    relativeTo: targetURL.deletingLastPathComponent()
                ).standardizedFileURL.path
                let leafExists = isLeafReachable(spec, targetURL: targetURL, fileManager: fm)
                if resolvedCurrent == sourceURL.standardizedFileURL.path, leafExists {
                    continue
                }
                guard isContextsSource(resolvedCurrent, kind: spec.sourceKind, fileManager: fm) else {
                    continue
                }
                try fm.removeItem(at: targetURL)
            } else if (try? fm.attributesOfItem(atPath: targetPath)) != nil || fm.fileExists(atPath: targetPath) {
                // Never overwrite user-created regular files or directories.
                continue
            }

            try fm.createDirectory(at: targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: targetURL, withDestinationURL: sourceURL)
        }

        return inspectStatus(workspaceURL: workspaceURL)
    }

    static func inspectStatus(workspaceURL: URL?) -> [IntegrationLinkStatus] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let specs = discoverSpecs(home: home, fileManager: fm)
        let disabled = disabledTargetPaths()

        return specs.map { spec in
            let hostPresent = isHostPresent(spec, home: home, fileManager: fm)
            let isEnabled = !spec.isAgentClient || !disabled.contains(spec.targetRelativePath)
            let targetURL = home.appending(path: spec.targetRelativePath)
            let targetPath = targetURL.path(percentEncoded: false)
            let leafExists = isLeafReachable(spec, targetURL: targetURL, fileManager: fm)

            let linked: Bool
            if !isEnabled || !leafExists {
                linked = false
            } else if let workspaceURL {
                let currentDest = try? fm.destinationOfSymbolicLink(atPath: targetPath)
                linked = currentDest.map {
                    URL(filePath: $0, relativeTo: targetURL.deletingLastPathComponent()).standardizedFileURL.path
                } == workspaceURL.appending(path: spec.sourceKind.workspaceRelativePath).standardizedFileURL.path
            } else {
                linked = true
            }

            return IntegrationLinkStatus(
                id: spec.targetRelativePath,
                clientName: spec.clientName,
                displayPath: spec.displayPath,
                detectedMarker: spec.detectedMarker,
                isAgentClient: spec.isAgentClient,
                enabled: isEnabled,
                hostPresent: hostPresent,
                linked: linked
            )
        }
    }

    private static func discoverSpecs(home: URL, fileManager fm: FileManager) -> [TargetSpec] {
        var discovered: [TargetSpec] = [
            TargetSpec(
                clientName: "ctxs CLI",
                displayPath: "~/.local/bin/ctxs",
                hostRootRelativePath: nil,
                targetRelativePath: ".local/bin/ctxs",
                detectedMarker: nil,
                isAgentClient: false,
                sourceKind: .cliExecutable,
                expectedLeafRelativePath: ""
            ),
        ]

        var seenTargets: Set<String> = [".local/bin/ctxs"]
        var agentCandidates: [TargetSpec] = []

        if let topEntries = try? fm.contentsOfDirectory(
            at: home,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        ) {
            for entry in topEntries {
                let dirName = entry.lastPathComponent
                guard dirName.hasPrefix("."),
                      dirName != ".",
                      dirName != "..",
                      !ignoredDotDirs.contains(dirName),
                      (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                else {
                    continue
                }

                // Depth 1 candidate (~/.codex, ~/.claude, ~/.gemini, ~/.agents, ...)
                if let spec = evaluateAgentDirectory(
                    at: entry,
                    topDirName: dirName,
                    relativeRoot: dirName,
                    fileManager: fm
                ) {
                    agentCandidates.append(spec)
                }

                // Depth 2 candidate (~/<dot>/agent, e.g. ~/.pi/agent)
                let nestedAgentDir = entry.appending(path: "agent", directoryHint: .isDirectory)
                var nestedIsDir: ObjCBool = false
                if fm.fileExists(atPath: nestedAgentDir.path(percentEncoded: false), isDirectory: &nestedIsDir),
                   nestedIsDir.boolValue,
                   let nestedSpec = evaluateAgentDirectory(
                       at: nestedAgentDir,
                       topDirName: dirName,
                       relativeRoot: "\(dirName)/agent",
                       fileManager: fm
                   ) {
                    agentCandidates.append(nestedSpec)
                }
            }
        }

        // Order: well-known named clients first (excluding generic .agents which acts as fallback), then others alphabetically.
        let ordered = agentCandidates.sorted { a, b in
            let aPriority = clientSortPriority(for: a.clientName)
            let bPriority = clientSortPriority(for: b.clientName)
            if aPriority != bPriority { return aPriority < bPriority }
            return a.clientName.localizedCaseInsensitiveCompare(b.clientName) == .orderedAscending
        }

        for spec in ordered {
            if seenTargets.insert(spec.targetRelativePath).inserted {
                discovered.append(spec)
            }
        }

        return discovered
    }

    private static func evaluateAgentDirectory(
        at url: URL,
        topDirName: String,
        relativeRoot: String,
        fileManager fm: FileManager
    ) -> TargetSpec? {
        let marker = detectAgentMarkdownMarker(in: url, fileManager: fm)
        let isKnownRoot = knownUniversalAgentRoots.contains(topDirName) || knownClientRoots.contains(relativeRoot)

        // Standard client directories may be initialized before an instruction file is present.
        // Unknown directories still need an instruction file to distinguish them from tools with `skills/`.
        guard marker != nil || isKnownRoot else {
            return nil
        }

        // Antigravity stores GEMINI.md + antigravity/ in ~/.gemini and reads shared skills from ~/.agents/skills.
        if relativeRoot == ".gemini" {
            let hasAntigravity = isDirectory(url.appending(path: "antigravity"))
                || isDirectory(url.appending(path: "antigravity-cli"))
            let hasOwnGeminiSkills = isDirectory(url.appending(path: "skills"))
            if hasAntigravity && !hasOwnGeminiSkills {
                return TargetSpec(
                    clientName: "Antigravity",
                    displayPath: "~/.agents/skills/contexts",
                    hostRootRelativePath: ".gemini",
                    targetRelativePath: ".agents/skills/contexts",
                    detectedMarker: marker ?? "GEMINI.md",
                    isAgentClient: true,
                    sourceKind: .skillDirectory,
                    expectedLeafRelativePath: "SKILL.md"
                )
            }
        }

        let targetRel = "\(relativeRoot)/skills/contexts"
        return TargetSpec(
            clientName: displayName(for: relativeRoot, topDirName: topDirName),
            displayPath: "~/\(targetRel)",
            hostRootRelativePath: relativeRoot,
            targetRelativePath: targetRel,
            detectedMarker: marker,
            isAgentClient: true,
            sourceKind: .skillDirectory,
            expectedLeafRelativePath: "SKILL.md"
        )
    }

    private static func detectAgentMarkdownMarker(in dirURL: URL, fileManager fm: FileManager) -> String? {
        guard let children = try? fm.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: []
        ) else {
            return nil
        }

        var matched: [String] = []
        for child in children {
            let name = child.lastPathComponent
            let lower = name.lowercased()
            guard lower.hasSuffix(".md") else { continue }
            if agentMarkdownMarkers.contains(lower)
                || lower.hasSuffix("agent.md")
                || lower.hasSuffix("agents.md") {
                matched.append(name)
            }
        }
        return matched.sorted().first
    }

    private static func displayName(for relativeRoot: String, topDirName: String) -> String {
        switch topDirName.lowercased() {
        case ".codex": return "Codex"
        case ".claude": return "Claude Code"
        case ".pi": return "Pi"
        case ".gemini": return "Gemini CLI"
        case ".agents": return "通用 Agent"
        case ".cursor": return "Cursor"
        case ".windsurf": return "Windsurf"
        case ".opencode": return "OpenCode"
        case ".cline": return "Cline"
        case ".roo": return "Roo Code"
        default:
            let raw = String(relativeRoot.split(separator: "/").first ?? Substring(topDirName))
            let cleaned = raw.drop(while: { $0 == "." })
                .replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: "_", with: " ")
            return cleaned.isEmpty ? topDirName : cleaned.localizedCapitalized
        }
    }

    private static func clientSortPriority(for name: String) -> Int {
        switch name {
        case "Codex": 0
        case "Claude Code": 1
        case "Antigravity": 2
        case "Pi": 3
        case "Cursor": 4
        case "Windsurf": 5
        case "OpenCode": 6
        case "Gemini CLI": 7
        case "通用 Agent": 99
        default: 20
        }
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDir) && isDir.boolValue
    }

    private static func isHostPresent(_ spec: TargetSpec, home: URL, fileManager: FileManager) -> Bool {
        guard let rel = spec.hostRootRelativePath else { return true }
        var isDir: ObjCBool = false
        let path = home.appending(path: rel).path(percentEncoded: false)
        return fileManager.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    private static func isLeafReachable(_ spec: TargetSpec, targetURL: URL, fileManager: FileManager) -> Bool {
        let checkURL = spec.expectedLeafRelativePath.isEmpty
            ? targetURL
            : targetURL.appending(path: spec.expectedLeafRelativePath)
        let checkPath = checkURL.path(percentEncoded: false)
        if spec.sourceKind == .cliExecutable {
            return fileManager.isExecutableFile(atPath: checkPath)
        }
        return fileManager.fileExists(atPath: checkPath)
    }

    private static func isContextsSource(_ path: String, kind: SourceKind, fileManager: FileManager) -> Bool {
        let suffix = "/" + kind.workspaceRelativePath
        guard path.hasSuffix(suffix), path.count > suffix.count else { return false }
        let rootPath = String(path.dropLast(suffix.count))
        if rootPath.hasSuffix(".app/Contents/Resources/Workspace") {
            return true
        }
        // Older builds linked directly into a source checkout.
        return fileManager.fileExists(atPath: rootPath + "/scripts/contexts_bridge.py")
            && fileManager.fileExists(atPath: rootPath + "/contexts_core/__init__.py")
    }
}
