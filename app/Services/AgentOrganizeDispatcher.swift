import Foundation
import Synchronization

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
    case permissionDenied
    case unconfirmed
    case other

    var canTryAnotherClient: Bool {
        switch self {
        case .notAuthenticated, .other: true
        case .timedOut, .permissionDenied, .unconfirmed: false
        }
    }
}

enum OrganizeDispatchResult: Sendable {
    case succeeded(clientName: String)
    case unavailable(prompt: String)
    case failed(clientName: String, kind: OrganizeFailureKind, reason: String, prompt: String)
}

/// agy emits tool and model events on stdout. Other CLIs retain their fixed timeout.
final class OrganizeDeadline: Sendable {
    private let idle: Duration
    private let limit: ContinuousClock.Instant
    private let deadline: Mutex<ContinuousClock.Instant>

    init(start: ContinuousClock.Instant = .now, idle: Duration = .seconds(180), maximum: Duration = .seconds(900)) {
        self.idle = idle
        limit = start + maximum
        deadline = Mutex(start + idle)
    }

    var next: ContinuousClock.Instant { deadline.withLock { $0 } }

    func receivedProgress(at time: ContinuousClock.Instant = .now) {
        deadline.withLock { $0 = min(time + idle, limit) }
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
            format: locale.text("请在工作区 %@ 整理上下文。先用 ctxs show --cwd \"$PWD\" 读现状和 PROJECT_MAP.md。命令受限时只读 .contexts/INDEX.md。围绕当前目标，找出下一位 Agent 容易遗漏、会改变做法的依据。按需追到原话，核实更正、适用范围、授权与停止条件。建议和旧摘要不能代替用户决定。\n增量更新 PROJECT_MAP.md，保护手改内容，控制在 150 行内。保留关键取舍、里程碑和确有依据的下一步。超长细节先核实归档再精简。\n用 ctxs collect <任务 ID> 从标准输入提交 JSON。map_summary 首行只写目标。项目现行判断含置顶最多 10 条，无需凑数。保留置顶，按误判代价取舍。add_memories 每项用 title 写短结论，content 写理由，附 item_id、locator 和逐字 quote。更正用 supersedes_ids，重复或阶段性细节用顶层 archive_memory_ids。同批提交，核对结果。"),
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
        taskID: String? = nil,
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
                taskID: taskID,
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
                if preferred == .auto, idx + 1 < candidates.count, kind.canTryAnotherClient {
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
        taskID: String?,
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
            let bundledCLI = WorkspaceConfiguration.load()?.workspaceURL.appending(path: "bin")
            let mergedDirs = ([bundledCLI].compactMap { $0 } + searchDirs).map { $0.path(percentEncoded: false) } + (existingPath.isEmpty ? [] : [existingPath])
            env["PATH"] = mergedDirs.joined(separator: ":")
            if !resolvedHome.isEmpty {
                env["CONTEXTS_HOME"] = resolvedHome
            }
            let runID = UUID().uuidString
            env["CONTEXTS_ORGANIZE_RUN_ID"] = runID
            env["CONTEXTS_ORGANIZE_CLIENT"] = target.clientName
            process.environment = env

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = outPipe
            process.standardError = errPipe

            do {
                try process.run()
            } catch {
                return OrganizeDispatchResult.failed(
                    clientName: target.clientName,
                    kind: .other,
                    reason: error.localizedDescription,
                    prompt: prompt
                )
            }

            let deadline = OrganizeDeadline()
            let watchdog = Task.detached { () -> Bool in
                while !Task.isCancelled {
                    do {
                        try await Task.sleep(until: deadline.next, clock: .continuous)
                    } catch {
                        return false
                    }
                    guard process.isRunning else { return false }
                    if ContinuousClock.now < deadline.next { continue }
                    process.terminate()
                    try? await Task.sleep(for: .seconds(2))
                    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                    return true
                }
                return false
            }
            async let readOut = drain(outPipe, process: process, progress: target.choice == .antigravity ? deadline : nil)
            async let readErr = drain(errPipe, process: process)
            let (outData, errData) = await (readOut, readErr)
            process.waitUntilExit()
            watchdog.cancel()
            let timedOut = await watchdog.value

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

            let exitedCleanly = !timedOut && process.terminationStatus == 0
            if target.choice == .antigravity, !timedOut {
                let failure = antigravityFailure(outData)
                // A confirmed collect can explain a missing reply. Don't replay a write
                // through another client if the original process subsequently fails.
                if !exitedCleanly || failure != nil, collected(home: resolvedHome, taskID: taskID, runID: runID) {
                    if exitedCleanly { return .succeeded(clientName: target.clientName) }
                    return .failed(clientName: target.clientName, kind: .unconfirmed,
                                   reason: "Antigravity exited after collect", prompt: prompt)
                }
                if let failure, exitedCleanly || failure == .permissionDenied {
                    return .failed(clientName: target.clientName, kind: failure,
                                   reason: "Unconfirmed Antigravity result", prompt: prompt)
                }
            }
            if exitedCleanly {
                return OrganizeDispatchResult.succeeded(clientName: target.clientName)
            }

            let errStr = String(data: errData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let combined = [errStr, outStr].filter { !$0.isEmpty }.joined(separator: "\n")
            let failureKind = classifyFailure(output: combined, timedOut: timedOut)
            let reason = combined.isEmpty ? "exit \(process.terminationStatus)" : combined
            return OrganizeDispatchResult.failed(
                clientName: target.clientName,
                kind: failureKind,
                reason: reason,
                prompt: prompt
            )
        }.value
    }

    /// A zero exit and SUCCESS can accompany a denied tool and an empty response.
    /// Individual step errors are not terminal: the agent can recover and answer.
    private static func antigravityFailure(_ data: Data) -> OrganizeFailureKind? {
        guard let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = event["result"] as? [String: Any] else { return .unconfirmed }
        if let denied = result["denied_actions"] as? [Any], !denied.isEmpty {
            return .permissionDenied
        }
        guard result["status"] as? String == "SUCCESS",
              let answer = result["response"] as? String,
              !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .unconfirmed }
        return nil
    }

    private static func collected(home: String, taskID: String?, runID: String) -> Bool {
        guard !home.isEmpty, let taskID, !taskID.isEmpty else { return false }
        let log = URL(filePath: home, directoryHint: .isDirectory).appending(path: "activity.jsonl")
        guard let data = try? Data(contentsOf: log) else { return false }
        return data.split(separator: 10).reversed().contains { line in
            guard let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return false }
            return event["run_id"] as? String == runID && event["scope"] as? String == taskID
                && event["command"] as? String == "collect"
        }
    }

    /// A tool can inherit the CLI's pipe and keep it open after the CLI exits.
    /// Drain buffered output, but never wait for that tool to close the descriptor.
    static func drain(_ pipe: Pipe, process: Process, progress: OrganizeDeadline? = nil) -> Data {
        let handle = pipe.fileHandleForReading
        var descriptor = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
        var data = Data()
        var lastLine = Data()
        while true {
            let ready = poll(&descriptor, 1, 250)
            if ready < 0 && errno == EINTR { continue }
            if ready == 0 && process.isRunning { continue }
            guard ready > 0, descriptor.revents & Int16(POLLIN) != 0 else { break }
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            if let progress {
                progress.receivedProgress()
                // Keep the final record intact even when it spans multiple reads or exceeds 8 KiB.
                var rest = chunk[...]
                while let newline = rest.firstIndex(of: 10) {
                    data.append(rest[..<newline])
                    if !data.isEmpty { lastLine = data }
                    data = Data()
                    rest = rest[rest.index(after: newline)...]
                }
                data.append(rest)
            } else {
                data.append(chunk)
            }
        }
        return data.isEmpty ? lastLine : data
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
        if timedOut { return .timedOut }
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
        return .other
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
        let options = OrganizeModelOptions(client: choice).arguments()
        switch choice {
        case .antigravity:
            return options + ["-p", prompt, "--mode", "auto", "--dangerously-skip-permissions", "--output-format", "stream-json", "--print-timeout", "0s"]
        case .claude:
            var args = options + ["-p", prompt, "--permission-mode", "acceptEdits", "--no-session-persistence"]
            if let sessionId = ephemeralSessionId, !sessionId.isEmpty {
                args.append(contentsOf: ["--session-id", sessionId])
            }
            return args
        case .codex:
            var args = ["exec", "-s", "workspace-write", "--skip-git-repo-check", "--ephemeral", "-C", workspacePath]
            if !contextsHome.isEmpty {
                args.append(contentsOf: ["--add-dir", contextsHome])
            }
            args += options
            args.append(prompt)
            return args
        case .pi:
            return options + ["-p", "--no-session", prompt]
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
