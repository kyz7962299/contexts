import Foundation

enum BridgeError: LocalizedError, Sendable {
    case missingConfiguration
    case launchFailed(String)
    case invalidResponse(String)
    case serverError(String)

    var errorDescription: String? {
        switch self {
        case .missingConfiguration:
            "Missing workspace configuration in app bundle."
        case .launchFailed(let message):
            message
        case .invalidResponse(let message):
            message
        case .serverError(let message):
            message
        }
    }
}

struct BridgeClient: Sendable {
    private let config: WorkspaceConfiguration

    init(config: WorkspaceConfiguration? = WorkspaceConfiguration.load()) throws {
        guard let config else {
            throw BridgeError.missingConfiguration
        }
        self.config = config
    }

    typealias ProgressHandler = @MainActor @Sendable (OnboardingEvent) -> Void

    func run<T: Decodable & Sendable>(
        _ arguments: [String], stdin: String? = nil, as type: T.Type,
        progress: ProgressHandler? = nil
    ) async throws -> T {
        let data = try await executeRaw(arguments: arguments, stdin: stdin, progress: progress)
        let decoder = JSONDecoder()
        if let envelope = try? decoder.decode(ErrorEnvelope.self, from: data), envelope.ok == false {
            throw BridgeError.serverError(envelope.error ?? "Unknown bridge error")
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            let preview = String(data: data.prefix(300), encoding: .utf8) ?? "<binary>"
            throw BridgeError.invalidResponse("Failed to decode \(T.self): \(error.localizedDescription) — \(preview)")
        }
    }

    private func executeRaw(arguments: [String], stdin: String?, progress: ProgressHandler?) async throws -> Data {
        let config = self.config
        return try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = config.pythonURL
            var fullArgs = ["-IB", config.bridgeURL.path(percentEncoded: false)]
            if let customHome = ProcessInfo.processInfo.environment["CONTEXTS_HOME"], !customHome.isEmpty {
                fullArgs.append(contentsOf: ["--home", customHome])
            } else if let bundleHome = config.dataHome, !bundleHome.isEmpty {
                fullArgs.append(contentsOf: ["--home", bundleHome])
            }
            fullArgs.append(contentsOf: arguments)
            process.arguments = fullArgs
            process.currentDirectoryURL = config.workspaceURL

            var env = ProcessInfo.processInfo.environment
            if let pdfHelper = Bundle.main.bundleURL
                .appending(path: "Contents/Helpers/contexts-pdf")
                .path(percentEncoded: false) as String? {
                env["CONTEXTS_PDF_BIN"] = pdfHelper
            }
            process.environment = env

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe

            async let outRead = Task.detached(priority: .userInitiated) {
                outPipe.fileHandleForReading.readDataToEndOfFile()
            }.value
            async let errRead = Task.detached(priority: .userInitiated) {
                let handle = errPipe.fileHandleForReading
                guard let progress else { return handle.readDataToEndOfFile() }
                let decoder = JSONDecoder()
                var diagnostics = Data()
                do {
                    for try await line in handle.bytes.lines {
                        if let event = try? decoder.decode(OnboardingEvent.self, from: Data(line.utf8)) {
                            await progress(event)
                        } else {
                            diagnostics.append(contentsOf: line.utf8)
                        }
                    }
                } catch {
                    diagnostics.append(contentsOf: error.localizedDescription.utf8)
                }
                return diagnostics
            }.value

            if let stdin {
                let inPipe = Pipe()
                process.standardInput = inPipe
                try process.run()
                if let inputData = stdin.data(using: .utf8) {
                    inPipe.fileHandleForWriting.write(inputData)
                }
                try? inPipe.fileHandleForWriting.close()
            } else {
                process.standardInput = FileHandle.nullDevice
                try process.run()
            }

            let (outData, errData) = await (outRead, errRead)
            process.waitUntilExit()

            if outData.isEmpty {
                let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                throw BridgeError.launchFailed(errText.isEmpty ? "Bridge exited with status \(process.terminationStatus)" : errText)
            }
            return outData
        }.value
    }

    private struct ErrorEnvelope: Decodable {
        let ok: Bool
        let error: String?
    }
}
