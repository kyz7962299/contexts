import Foundation

enum OrganizeAgentChoice: String, CaseIterable, Identifiable, Sendable {
    case auto
    case antigravity
    case claude
    case codex
    case pi
    case codebuddy
    case opencode
    case goose
    case gemini
    case aider
    case dsh
    case kiro
    case copilot
    case droid
    case qwen
    case amp

    static let defaultsKey = "contexts.organizeAgentChoice"
    static let perTaskDefaultsKey = "contexts.organizeAgentByTaskId"

    /// Core 4 clients always shown in pickers for quick status visibility.
    static let coreChoices: [OrganizeAgentChoice] = [.antigravity, .codex, .pi, .claude]

    /// Priority order for auto-selection: prefer native no-session / archived / exact-cleanup CLIs first.
    static let allExecutableChoices: [OrganizeAgentChoice] = [
        .antigravity,
        .codex,
        .pi,
        .claude,
        .codebuddy,
        .opencode,
        .goose,
        .gemini,
        .aider,
        .dsh,
        .kiro,
        .copilot,
        .droid,
        .qwen,
        .amp,
    ]

    /// Returns core 4 plus any additional supported CLI that is installed locally or currently selected.
    static func selectableChoices(
        available: [DetectedAgentCLI],
        selected: OrganizeAgentChoice
    ) -> [OrganizeAgentChoice] {
        let installedSet = Set(available.map(\.choice))
        var result = coreChoices
        for choice in allExecutableChoices where !result.contains(choice) {
            if installedSet.contains(choice) || choice == selected {
                result.append(choice)
            }
        }
        return result
    }

    var id: String { rawValue }

    var providerIconKey: String? {
        switch self {
        case .auto: nil
        case .antigravity: "antigravity"
        case .claude: "claude"
        case .codex: "codex"
        case .pi: "pi"
        case .opencode: "opencode"
        case .gemini: "gemini"
        case .dsh: "deepseek"
        case .qwen: "qwen"
        case .codebuddy, .goose, .aider, .kiro, .copilot, .droid, .amp: nil
        }
    }

    var binaryName: String? {
        switch self {
        case .auto: nil
        case .antigravity: "agy"
        case .claude: "claude"
        case .codex: "codex"
        case .pi: "pi"
        case .codebuddy: "codebuddy"
        case .opencode: "opencode"
        case .goose: "goose"
        case .gemini: "gemini"
        case .aider: "aider"
        case .dsh: "dsh"
        case .kiro: "kiro-cli"
        case .copilot: "copilot"
        case .droid: "droid"
        case .qwen: "qwen"
        case .amp: "amp"
        }
    }

    var clientDisplayName: String {
        switch self {
        case .auto: "自动选择"
        case .antigravity: "Antigravity"
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .pi: "Pi"
        case .codebuddy: "WorkBuddy / CodeBuddy"
        case .opencode: "OpenCode"
        case .goose: "Goose"
        case .gemini: "Gemini CLI"
        case .aider: "Aider"
        case .dsh: "DeepSeek Harness"
        case .kiro: "Kiro CLI"
        case .copilot: "GitHub Copilot"
        case .droid: "Factory Droid"
        case .qwen: "Qwen Code"
        case .amp: "Amp"
        }
    }

    func matchesClientName(_ rawName: String) -> Bool {
        let lower = rawName.lowercased()
        return switch self {
        case .auto: true
        case .antigravity: lower.contains("antigravity")
        case .claude: lower.contains("claude")
        case .codex: lower.contains("codex")
        case .pi: lower == "pi" || lower.hasPrefix("pi ")
        case .codebuddy: lower.contains("codebuddy") || lower.contains("workbuddy")
        case .opencode: lower.contains("opencode")
        case .goose: lower.contains("goose")
        case .gemini: lower.contains("gemini") && !lower.contains("antigravity")
        case .aider: lower.contains("aider")
        case .dsh: lower == "dsh" || lower.contains("deepseek")
        case .kiro: lower.contains("kiro")
        case .copilot: lower.contains("copilot")
        case .droid: lower.contains("droid") || lower.contains("factory")
        case .qwen: lower.contains("qwen")
        case .amp: lower == "amp" || lower.hasPrefix("amp ")
        }
    }
}

enum AgentCLIReadiness: String, Sendable, Equatable {
    case ready
    case needsAuth
    case notInstalled

    var labelKey: String {
        switch self {
        case .ready: "已就绪"
        case .needsAuth: "凭证异常"
        case .notInstalled: "未安装"
        }
    }
}

struct DetectedAgentCLI: Sendable, Equatable {
    let choice: OrganizeAgentChoice
    let executableURL: URL
    let clientName: String
    let readiness: AgentCLIReadiness
    let statusDetail: String?

    var isReady: Bool {
        readiness == .ready
    }
}

private final class OrganizeReadinessCache: @unchecked Sendable {
    static let shared = OrganizeReadinessCache()
    private let lock = NSLock()
    private var authFailuresByChoice: [OrganizeAgentChoice: String] = [:]

    func failureReason(for choice: OrganizeAgentChoice) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return authFailuresByChoice[choice]
    }

    func markAuthFailed(_ choice: OrganizeAgentChoice, reason: String) {
        lock.lock()
        authFailuresByChoice[choice] = reason
        lock.unlock()
    }

    func clearFailure(for choice: OrganizeAgentChoice) {
        lock.lock()
        authFailuresByChoice.removeValue(forKey: choice)
        lock.unlock()
    }

    func clearAll() {
        lock.lock()
        authFailuresByChoice.removeAll()
        lock.unlock()
    }
}

enum OrganizeFailureKind: Sendable {
    case notAuthenticated
    case timedOut
    case other
}

enum OrganizeDispatchResult: Sendable {
    case succeeded(clientName: String)
    case unavailable(prompt: String)
    case failed(clientName: String, kind: OrganizeFailureKind, reason: String, prompt: String)
}

private final class AtomicFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = false

    func set() {
        lock.lock()
        _value = true
        lock.unlock()
    }

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _value
    }
}

private final class UncheckedProcessBox: @unchecked Sendable {
    let process: Process

    init(_ process: Process) {
        self.process = process
    }
}

enum AgentOrganizeDispatcher: Sendable {
    static var currentPreference: OrganizeAgentChoice {
        let raw = UserDefaults.standard.string(forKey: OrganizeAgentChoice.defaultsKey) ?? ""
        return OrganizeAgentChoice(rawValue: raw) ?? .auto
    }

    static func preferredChoice(forTaskId taskId: String) -> OrganizeAgentChoice {
        guard !taskId.isEmpty,
              let dict = UserDefaults.standard.dictionary(forKey: OrganizeAgentChoice.perTaskDefaultsKey) as? [String: String],
              let raw = dict[taskId],
              let parsed = OrganizeAgentChoice(rawValue: raw)
        else {
            return currentPreference
        }
        return parsed
    }

    static func setPreferredChoice(_ choice: OrganizeAgentChoice, forTaskId taskId: String) {
        guard !taskId.isEmpty else { return }
        var dict = (UserDefaults.standard.dictionary(forKey: OrganizeAgentChoice.perTaskDefaultsKey) as? [String: String]) ?? [:]
        dict[taskId] = choice.rawValue
        UserDefaults.standard.set(dict, forKey: OrganizeAgentChoice.perTaskDefaultsKey)
    }

    static func resolvedTarget(
        forChoice choice: OrganizeAgentChoice,
        available: [DetectedAgentCLI]? = nil
    ) -> DetectedAgentCLI? {
        let clis = available ?? detectAvailableCLIs()
        if choice == .auto {
            return clis.first(where: \.isReady) ?? clis.first
        }
        return clis.first(where: { $0.choice == choice }) ?? resolveExecutableFallback(for: choice)
    }

    static func resolvedTarget(
        forTaskId taskId: String,
        available: [DetectedAgentCLI]? = nil
    ) -> DetectedAgentCLI? {
        resolvedTarget(forChoice: preferredChoice(forTaskId: taskId), available: available)
    }

    static func organizePrompt(workspacePath: String, locale: Locale = .current) -> String {
        String(
            format: locale.text("请先运行 ctxs show --cwd \"%@\" 并查看 .contexts/INDEX.md，按「分工不重样、结论先行」整理项目地图写入 PROJECT_MAP.md 并通过 ctxs collect 同步：\n1. map_summary 第 1 行只写一句核心目标（做什么、交付什么；严禁堆砌文件数量、结论复述或下一步）；如有关键约束或阻塞，换行附 1-2 句短说明，否则留空；\n2. add_memories 只保留 3-5 条最关键的取舍、红线与已定判断（结论前置、禁加「研究判断：」等前缀、不要与 map_summary 重复）；\n3. PROJECT_MAP.md 仅保留四段：## 项目目标、## 关键判断与取舍、## 项目历程（3-5 条简短里程碑）、## 下一步（1-3 条 `- ` 列表项，勿带 `1.` 序号）。"),
            workspacePath
        )
    }

    static func clearReadinessFailures() {
        OrganizeReadinessCache.shared.clearAll()
    }

    static func detectAvailableCLIs(fileManager fm: FileManager = .default) -> [DetectedAgentCLI] {
        let searchDirs = cliSearchDirectories(fileManager: fm)
        let clientStatuses = AgentIntegrationInstaller
            .inspectStatus(workspaceURL: WorkspaceConfiguration.load()?.workspaceURL)
            .filter(\.isAgentClient)

        let priorityOrder = OrganizeAgentChoice.allExecutableChoices
        var detected: [DetectedAgentCLI] = []

        for choice in priorityOrder {
            guard let bin = choice.binaryName else { continue }
            let explicitlyDisabled = !clientStatuses.isEmpty
                && clientStatuses.contains { choice.matchesClientName($0.clientName) && !$0.enabled }
            guard !explicitlyDisabled,
                  let exeURL = resolveExecutable(named: bin, in: searchDirs, fileManager: fm)
            else {
                continue
            }
            let (readiness, detail) = evaluateLocalReadiness(for: choice, fileManager: fm)
            detected.append(
                DetectedAgentCLI(
                    choice: choice,
                    executableURL: exeURL,
                    clientName: choice.clientDisplayName,
                    readiness: readiness,
                    statusDetail: detail
                )
            )
        }
        return detected
    }

    static func runOrganize(
        workspacePath: String,
        contextsHome: String?,
        preferred: OrganizeAgentChoice = currentPreference,
        locale: Locale = .current,
        onActiveClientChange: (@Sendable (String) -> Void)? = nil
    ) async -> OrganizeDispatchResult {
        let cleanWorkspace = workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = organizePrompt(workspacePath: cleanWorkspace, locale: locale)
        guard !cleanWorkspace.isEmpty else {
            return .unavailable(prompt: prompt)
        }

        let available = detectAvailableCLIs()
        let searchDirs = cliSearchDirectories(fileManager: .default)
        let resolvedHome = contextsHome?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let candidates: [DetectedAgentCLI]
        if preferred == .auto {
            let readyOnes = available.filter(\.isReady)
            candidates = readyOnes.isEmpty ? available : readyOnes
        } else if let specific = resolvedTarget(forChoice: preferred, available: available) {
            candidates = [specific]
        } else {
            candidates = []
        }

        guard !candidates.isEmpty else {
            return .unavailable(prompt: prompt)
        }

        var lastFailure: OrganizeDispatchResult?
        for (idx, target) in candidates.enumerated() {
            if idx > 0 {
                onActiveClientChange?(target.clientName)
            }
            let singleResult = await executeSingleCLI(
                target: target,
                prompt: prompt,
                workspacePath: cleanWorkspace,
                contextsHome: resolvedHome,
                searchDirs: searchDirs
            )
            switch singleResult {
            case .succeeded:
                OrganizeReadinessCache.shared.clearFailure(for: target.choice)
                return singleResult
            case .unavailable:
                continue
            case .failed(_, let kind, let reason, _):
                if kind == .notAuthenticated {
                    OrganizeReadinessCache.shared.markAuthFailed(target.choice, reason: reason)
                }
                lastFailure = singleResult
                if preferred == .auto, idx + 1 < candidates.count, kind != .timedOut {
                    continue
                }
                return singleResult
            }
        }
        return lastFailure ?? .unavailable(prompt: prompt)
    }

    private static func executeSingleCLI(
        target: DetectedAgentCLI,
        prompt: String,
        workspacePath cleanWorkspace: String,
        contextsHome resolvedHome: String,
        searchDirs: [URL]
    ) async -> OrganizeDispatchResult {
        let ephemeralSessionId = target.choice == .claude ? UUID().uuidString.lowercased() : nil
        let preRunAntigravityIds = target.choice == .antigravity
            ? snapshotAntigravityCLIConversationIds()
            : Set<String>()
        let args = cliArguments(
            for: target.choice,
            prompt: prompt,
            workspacePath: cleanWorkspace,
            contextsHome: resolvedHome,
            ephemeralSessionId: ephemeralSessionId
        )

        return await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = target.executableURL
            process.arguments = args
            process.currentDirectoryURL = URL(filePath: cleanWorkspace, directoryHint: .isDirectory)

            var env = ProcessInfo.processInfo.environment
            let existingPath = env["PATH"] ?? ""
            let mergedDirs = searchDirs.map { $0.path(percentEncoded: false) } + (existingPath.isEmpty ? [] : [existingPath])
            env["PATH"] = mergedDirs.joined(separator: ":")
            if !resolvedHome.isEmpty {
                env["CONTEXTS_HOME"] = resolvedHome
            }
            process.environment = env

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = outPipe
            process.standardError = errPipe

            let box = UncheckedProcessBox(process)
            let watchdogQueue = DispatchQueue(label: "local.contexts.agent.organize.watchdog")
            let timedOutFlag = AtomicFlag()

            let forceKillWork = DispatchWorkItem {
                if box.process.isRunning {
                    kill(box.process.processIdentifier, SIGKILL)
                }
            }
            let timeoutWork = DispatchWorkItem {
                if box.process.isRunning {
                    timedOutFlag.set()
                    box.process.terminate()
                    watchdogQueue.asyncAfter(deadline: .now() + 2, execute: forceKillWork)
                }
            }

            async let readOut = Task.detached(priority: .userInitiated) {
                outPipe.fileHandleForReading.readDataToEndOfFile()
            }.value
            async let readErr = Task.detached(priority: .userInitiated) {
                errPipe.fileHandleForReading.readDataToEndOfFile()
            }.value

            do {
                try process.run()
            } catch {
                try? outPipe.fileHandleForReading.close()
                try? errPipe.fileHandleForReading.close()
                _ = await (readOut, readErr)
                return OrganizeDispatchResult.failed(
                    clientName: target.clientName,
                    kind: .other,
                    reason: error.localizedDescription,
                    prompt: prompt
                )
            }

            watchdogQueue.asyncAfter(deadline: .now() + 180, execute: timeoutWork)

            let (outData, errData) = await (readOut, readErr)
            process.waitUntilExit()
            timeoutWork.cancel()
            forceKillWork.cancel()

            let outStr = String(data: outData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            // Prevent one-shot organize runs from polluting /resume session lists.
            if let sessionId = ephemeralSessionId {
                cleanupClaudeEphemeralSession(sessionId: sessionId)
            }
            if target.choice == .antigravity {
                cleanupAntigravityOrganizeSessions(
                    existingIds: preRunAntigravityIds,
                    workspacePath: cleanWorkspace
                )
            }
            if target.choice == .gemini {
                cleanupGeminiCLISession(
                    executableURL: target.executableURL,
                    stdout: outStr,
                    workspacePath: cleanWorkspace,
                    environment: env
                )
            }

            let errStr = String(data: errData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let combined = [errStr, outStr].filter { !$0.isEmpty }.joined(separator: "\n")

            if !timedOutFlag.isSet && process.terminationStatus == 0 {
                return OrganizeDispatchResult.succeeded(clientName: target.clientName)
            }

            let failureKind = classifyFailure(output: combined, timedOut: timedOutFlag.isSet)
            let reason = combined.isEmpty ? "exit \(process.terminationStatus)" : combined
            return OrganizeDispatchResult.failed(
                clientName: target.clientName,
                kind: failureKind,
                reason: reason,
                prompt: prompt
            )
        }.value
    }

    private static func evaluateLocalReadiness(
        for choice: OrganizeAgentChoice,
        fileManager fm: FileManager = .default
    ) -> (AgentCLIReadiness, String?) {
        if let cachedFailure = OrganizeReadinessCache.shared.failureReason(for: choice) {
            return (.needsAuth, cachedFailure)
        }
        let home = fm.homeDirectoryForCurrentUser
        switch choice {
        case .codex:
            let codexHomeRaw = ProcessInfo.processInfo.environment["CODEX_HOME"] ?? ""
            let codexDir = codexHomeRaw.isEmpty
                ? home.appending(path: ".codex", directoryHint: .isDirectory)
                : URL(filePath: codexHomeRaw, directoryHint: .isDirectory)
            let authFile = codexDir.appending(path: "auth.json")
            if !hasNonEmptyFile(at: authFile, fileManager: fm)
                && (ProcessInfo.processInfo.environment["OPENAI_API_KEY"] ?? "").isEmpty {
                return (.needsAuth, "Codex login required")
            }
            return (.ready, nil)
        case .pi:
            let piDir = home.appending(path: ".pi/agent", directoryHint: .isDirectory)
            let hasAuth = hasNonEmptyFile(at: piDir.appending(path: "auth.json"), fileManager: fm)
            let hasModels = hasNonEmptyFile(at: piDir.appending(path: "models.json"), fileManager: fm)
            if !hasAuth && !hasModels {
                return (.needsAuth, "Pi credentials not configured")
            }
            return (.ready, nil)
        case .antigravity, .claude, .codebuddy, .opencode, .goose, .gemini, .aider, .dsh, .kiro, .copilot, .droid, .qwen, .amp, .auto:
            return (.ready, nil)
        }
    }

    private static func hasNonEmptyFile(at url: URL, fileManager fm: FileManager) -> Bool {
        let path = url.path(percentEncoded: false)
        guard fm.fileExists(atPath: path),
              let attrs = try? fm.attributesOfItem(atPath: path),
              let size = (attrs[.size] as? NSNumber)?.intValue
        else {
            return false
        }
        return size > 2
    }

    private static func classifyFailure(output: String, timedOut: Bool) -> OrganizeFailureKind {
        let lower = output.lowercased()
        let authMarkers = [
            "not logged in",
            "failed to authenticate",
            "/login",
            "invalid api key",
            "api key",
            "unauthorized",
            "authentication",
            "sign in",
            "oauth",
            "credential",
            "token expired",
            "expired",
            "401",
            "403",
            "forbidden",
            "subscription",
            "does not have access",
            "billing",
            "quota",
            "setup-token",
            "login required",
        ]
        if authMarkers.contains(where: { lower.contains($0) }) {
            return .notAuthenticated
        }
        return timedOut ? .timedOut : .other
    }

    private static func resolveExecutableFallback(for choice: OrganizeAgentChoice) -> DetectedAgentCLI? {
        guard let bin = choice.binaryName else { return nil }
        let dirs = cliSearchDirectories(fileManager: .default)
        guard let url = resolveExecutable(named: bin, in: dirs, fileManager: .default) else { return nil }
        let (readiness, detail) = evaluateLocalReadiness(for: choice, fileManager: .default)
        return DetectedAgentCLI(
            choice: choice,
            executableURL: url,
            clientName: choice.clientDisplayName,
            readiness: readiness,
            statusDetail: detail
        )
    }

    private static func cliArguments(
        for choice: OrganizeAgentChoice,
        prompt: String,
        workspacePath: String,
        contextsHome: String,
        ephemeralSessionId: String? = nil
    ) -> [String] {
        switch choice {
        case .antigravity:
            return ["-p", prompt, "--mode", "auto", "--dangerously-skip-permissions", "--print-timeout", "180s"]
        case .claude:
            var args = ["-p", prompt, "--permission-mode", "acceptEdits", "--no-session-persistence"]
            if let sessionId = ephemeralSessionId, !sessionId.isEmpty {
                args.append(contentsOf: ["--session-id", sessionId])
            }
            return args
        case .codex:
            var args = ["exec", "-s", "workspace-write", "--skip-git-repo-check", "--ephemeral", "-C", workspacePath]
            if !contextsHome.isEmpty {
                args.append(contentsOf: ["--add-dir", contextsHome])
            }
            args.append(prompt)
            return args
        case .pi:
            return ["-p", "--no-session", prompt]
        case .codebuddy:
            return ["-p", prompt, "--no-session-persistence", "-y"]
        case .opencode:
            return ["run", "--archived", "--auto", prompt]
        case .goose:
            return ["run", "--no-session", "--text", prompt]
        case .gemini:
            return ["-p", prompt, "-y", "--output-format", "json"]
        case .aider:
            return ["--message", prompt, "--no-restore-chat-history", "--chat-history-file", "/dev/null", "--yes"]
        case .dsh:
            return ["--profile", "headless", prompt]
        case .kiro:
            return ["chat", "--no-interactive", "--trust-all-tools", prompt]
        case .copilot:
            return ["-p", prompt, "--allow-all-tools"]
        case .droid:
            return ["exec", "--auto", "low", prompt]
        case .qwen:
            return ["-p", prompt, "-y"]
        case .amp:
            return ["-x", prompt]
        case .auto:
            return ["-p", prompt]
        }
    }

    /// Belt-and-suspenders cleanup for Claude Code builds where `--no-session-persistence`
    /// still writes an orphan `<sessionId>.jsonl` stub (e.g., `ai-title` only) into `~/.claude/projects/*/`.
    private static func cleanupClaudeEphemeralSession(sessionId: String, fileManager fm: FileManager = .default) {
        guard !sessionId.isEmpty else { return }
        let projectsDir = fm.homeDirectoryForCurrentUser
            .appending(path: ".claude/projects", directoryHint: .isDirectory)
        guard let projectDirs = try? fm.contentsOfDirectory(
            at: projectsDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        for dir in projectDirs {
            let jsonlFile = dir.appending(path: "\(sessionId).jsonl", directoryHint: .notDirectory)
            if fm.fileExists(atPath: jsonlFile.path(percentEncoded: false)) {
                try? fm.removeItem(at: jsonlFile)
            }
            let subDir = dir.appending(path: sessionId, directoryHint: .isDirectory)
            if fm.fileExists(atPath: subDir.path(percentEncoded: false)) {
                try? fm.removeItem(at: subDir)
            }
        }
    }

    private static func snapshotAntigravityCLIConversationIds(fileManager fm: FileManager = .default) -> Set<String> {
        let brainDir = fm.homeDirectoryForCurrentUser
            .appending(path: ".gemini/antigravity-cli/brain", directoryHint: .isDirectory)
        guard let entries = try? fm.contentsOfDirectory(
            at: brainDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return Set(entries.map(\.lastPathComponent))
    }

    /// Antigravity CLI (`agy`) has no `--ephemeral` / `--no-session` flag yet.
    /// Remove only newly created `antigravity-cli` conversation folders whose transcript matches this organize run.
    private static func cleanupAntigravityOrganizeSessions(
        existingIds: Set<String>,
        workspacePath: String,
        fileManager fm: FileManager = .default
    ) {
        let root = fm.homeDirectoryForCurrentUser
            .appending(path: ".gemini/antigravity-cli", directoryHint: .isDirectory)
        let brainDir = root.appending(path: "brain", directoryHint: .isDirectory)
        let convDir = root.appending(path: "conversations", directoryHint: .isDirectory)
        guard let entries = try? fm.contentsOfDirectory(
            at: brainDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        for entry in entries {
            let convId = entry.lastPathComponent
            guard !existingIds.contains(convId) else { continue }
            let transcriptURL = entry
                .appending(path: ".system_generated/logs/transcript_full.jsonl", directoryHint: .notDirectory)
            guard let data = try? Data(contentsOf: transcriptURL),
                  let text = String(data: data.prefix(65_536), encoding: .utf8)
            else {
                continue
            }
            let isOurOrganizeRun = text.contains("PROJECT_MAP.md")
                && (text.contains("ctxs collect") || text.contains("ctx collect"))
                && text.contains(workspacePath)
            guard isOurOrganizeRun else { continue }
            try? fm.removeItem(at: entry)
            let pbFile = convDir.appending(path: "\(convId).pb", directoryHint: .notDirectory)
            if fm.fileExists(atPath: pbFile.path(percentEncoded: false)) {
                try? fm.removeItem(at: pbFile)
            }
        }
    }

    /// Gemini CLI (`gemini`) has no `--no-session` flag yet, so we run with `--output-format json`,
    /// extract the exact `session_id` returned by this run, and delete only that session via `--delete-session`.
    private static func cleanupGeminiCLISession(
        executableURL: URL,
        stdout: String,
        workspacePath: String,
        environment: [String: String]
    ) {
        guard let sessionId = extractGeminiSessionId(from: stdout), !sessionId.isEmpty else { return }
        let proc = Process()
        proc.executableURL = executableURL
        proc.arguments = ["--delete-session", sessionId]
        proc.currentDirectoryURL = URL(filePath: workspacePath, directoryHint: .isDirectory)
        proc.environment = environment
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            let deadline = Date().addingTimeInterval(15)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if proc.isRunning {
                proc.terminate()
            }
        } catch {
            // Best-effort cleanup; ignore errors so the main organize result is unaffected.
        }
    }

    private static func extractGeminiSessionId(from stdout: String) -> String? {
        let trimmed = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var candidates: [String] = [trimmed]
        if let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}"), start < end {
            candidates.append(String(trimmed[start...end]))
        }
        for candidate in candidates {
            guard let data = candidate.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                continue
            }
            if let sid = (obj["session_id"] as? String) ?? (obj["sessionId"] as? String),
               !sid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return sid.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    private static func cliSearchDirectories(fileManager fm: FileManager) -> [URL] {
        let home = fm.homeDirectoryForCurrentUser
        var dirs: [URL] = [
            home.appending(path: ".local/bin", directoryHint: .isDirectory),
            URL(filePath: "/opt/homebrew/bin", directoryHint: .isDirectory),
            URL(filePath: "/usr/local/bin", directoryHint: .isDirectory),
            home.appending(path: ".opencode/bin", directoryHint: .isDirectory),
            home.appending(path: ".cargo/bin", directoryHint: .isDirectory),
            home.appending(path: ".npm-global/bin", directoryHint: .isDirectory),
            home.appending(path: ".volta/bin", directoryHint: .isDirectory),
            home.appending(path: ".bun/bin", directoryHint: .isDirectory),
            home.appending(path: ".local/share/mise/shims", directoryHint: .isDirectory),
            home.appending(path: ".asdf/shims", directoryHint: .isDirectory),
            URL(filePath: "/usr/bin", directoryHint: .isDirectory),
            URL(filePath: "/bin", directoryHint: .isDirectory),
        ]

        let nvmVersions = home.appending(path: ".nvm/versions/node", directoryHint: .isDirectory)
        if let nodes = try? fm.contentsOfDirectory(at: nvmVersions, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for nodeDir in nodes.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                dirs.append(nodeDir.appending(path: "bin", directoryHint: .isDirectory))
            }
        }

        if let pathEnv = ProcessInfo.processInfo.environment["PATH"], !pathEnv.isEmpty {
            for component in pathEnv.split(separator: ":") {
                dirs.append(URL(filePath: String(component), directoryHint: .isDirectory))
            }
        }

        var seen: Set<String> = []
        return dirs.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    private static func resolveExecutable(named name: String, in dirs: [URL], fileManager fm: FileManager) -> URL? {
        for dir in dirs {
            let candidate = dir.appending(path: name, directoryHint: .notDirectory)
            let path = candidate.path(percentEncoded: false)
            if fm.isExecutableFile(atPath: path) {
                return candidate
            }
        }
        return nil
    }
}
