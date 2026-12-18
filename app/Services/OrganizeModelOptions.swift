import Foundation

/// Local preferences for Contexts invocations, independent of each CLI's own settings.
struct OrganizeModelOptions: Sendable {
    struct Model: Identifiable, Sendable {
        let id: String
        var title: String? = nil
        var efforts: [String]? = nil
    }

    let client: OrganizeAgentChoice

    var modelKey: String { "contexts.organize.\(client.rawValue).model" }
    var effortKey: String { "contexts.organize.\(client.rawValue).effort" }

    var effortLevels: [String] {
        switch client {
        case .codex: ["low", "medium", "high", "xhigh"]
        case .antigravity: ["none", "low", "medium", "high", "xhigh", "max"]
        case .claude: ["low", "medium", "high", "xhigh", "max"]
        case .pi: ["off", "minimal", "low", "medium", "high", "xhigh", "max"]
        default: []
        }
    }

    func levels(for model: String, catalog: [Model]) -> [String] {
        // Antigravity IDs ending in an effort already select that variant.
        if client == .antigravity, effortLevels.contains(where: { model.hasSuffix("-" + $0) }) { return [] }
        return catalog.first(where: { $0.id == model })?.efforts ?? effortLevels
    }

    func arguments(defaults: UserDefaults = .standard) -> [String] {
        guard !effortLevels.isEmpty else { return [] }
        let model = (defaults.string(forKey: modelKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var args = model.isEmpty ? [] : ["--model", model]
        guard let effort = defaults.string(forKey: effortKey), !effort.isEmpty else { return args }
        // A model catalog can change between editing settings and running a scheduled job.
        let catalog = client == .codex && !model.isEmpty ? localModels() : []
        guard levels(for: model, catalog: catalog).contains(effort) else { return args }
        switch client {
        case .codex: args += ["-c", "model_reasoning_effort=\"\(effort)\""]
        case .pi: args += ["--thinking", effort]
        case .antigravity, .claude: args += ["--effort", effort]
        default: break
        }
        return args
    }

    func localModels() -> [Model] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        func directory(_ key: String, fallback: String) -> URL {
            guard let path = ProcessInfo.processInfo.environment[key], !path.isEmpty else {
                return home.appending(path: fallback)
            }
            return URL(filePath: path, directoryHint: .isDirectory)
        }
        func json(_ url: URL) -> [String: Any] {
            guard let data = try? Data(contentsOf: url),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
            return object
        }

        switch client {
        case .codex:
            let dir = directory("CODEX_HOME", fallback: ".codex")
            let entries = json(dir.appending(path: "models_cache.json"))["models"] as? [[String: Any]] ?? []
            return entries.compactMap { entry in
                guard entry["visibility"] as? String == "list", let id = entry["slug"] as? String else { return nil }
                let levels = entry["supported_reasoning_levels"] as? [[String: Any]]
                return Model(id: id, efforts: levels?.compactMap { $0["effort"] as? String })
            }
        case .claude:
            return ["sonnet", "opus", "fable"].map { Model(id: $0, title: $0.capitalized) }
        case .pi:
            let dir = directory("PI_CODING_AGENT_DIR", fallback: ".pi/agent")
            let enabled = json(dir.appending(path: "settings.json"))["enabledModels"] as? [String] ?? []
            return enabled.filter { !$0.contains("*") }.map { Model(id: $0) }
        case .antigravity:
            let settings = json(home.appending(path: ".gemini/antigravity-cli/settings.json"))
            guard let model = settings["model"] as? String, !model.isEmpty else { return [] }
            return [Model(id: model)]
        default: return []
        }
    }

    // Only run this network-backed catalog query on explicit user request.
    static func antigravityModels(executable: URL) async -> [Model] {
        await Task.detached(priority: .utility) {
            let process = Process()
            let output = Pipe()
            process.executableURL = executable
            process.arguments = ["--log-file", "/dev/null", "models"]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return [] }
            let timeout = Task {
                try await Task.sleep(for: .seconds(15))
                if process.isRunning { process.terminate() }
            }
            defer { timeout.cancel() }
            let data = AgentOrganizeDispatcher.drain(output, process: process)
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return [] }
            return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap { line in
                let fields = line.split(separator: "\t")
                guard fields.count == 2 else { return nil }
                return Model(id: String(fields[0]), title: String(fields[1]))
            }
        }.value
    }
}
