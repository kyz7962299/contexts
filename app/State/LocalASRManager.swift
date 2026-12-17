import Foundation
import Observation

@MainActor @Observable
final class LocalASRManager {
    static let shared = LocalASRManager()

    private(set) var runtimeReady = false
    private(set) var installedModelIDs: Set<String> = []
    private(set) var isDownloading = false
    private(set) var activeModelID: String?
    private(set) var progress: Double = 0
    private(set) var downloadedBytes: Int64 = 0
    private(set) var totalBytes: Int64 = 0
    private(set) var errorMessage: String?

    @ObservationIgnored private var downloadTask: Task<Void, Never>?

    let rootURL: URL = {
        if let env = ProcessInfo.processInfo.environment["CONTEXTS_ASR_DIR"], !env.isEmpty {
            return URL(filePath: env, directoryHint: .isDirectory)
        }
        return URL.applicationSupportDirectory
            .appending(path: "Contexts/ASR", directoryHint: .isDirectory)
    }()

    private init() {
        refresh()
    }

    var runtimeDirectory: URL { rootURL.appending(path: "Runtime", directoryHint: .isDirectory) }

    func modelDirectory(for id: String) -> URL {
        rootURL.appending(path: "Models/\(id)", directoryHint: .isDirectory)
    }

    func refresh() {
        runtimeReady = Self.findRuntimeBinary(in: runtimeDirectory) != nil
        var found: Set<String> = []
        for spec in LocalASRModelSpec.catalog where Self.hasModelFiles(in: modelDirectory(for: spec.id)) {
            found.insert(spec.id)
        }
        installedModelIDs = found
    }

    func isModelReady(_ id: String) -> Bool {
        runtimeReady && installedModelIDs.contains(id)
    }

    func download(_ spec: LocalASRModelSpec, onSuccess: (@MainActor () -> Void)? = nil) {
        guard downloadTask == nil else { return }
        refresh()
        errorMessage = nil
        let needsRuntime = !runtimeReady
        let needsModel = !installedModelIDs.contains(spec.id)
        guard needsRuntime || needsModel else {
            onSuccess?()
            return
        }

        let total = (needsRuntime ? LocalASRModelSpec.runtimeBytes : 0) + (needsModel ? spec.bytes : 0)
        totalBytes = total
        downloadedBytes = 0
        progress = 0
        activeModelID = spec.id
        isDownloading = true

        downloadTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isDownloading = false
                self.activeModelID = nil
                self.downloadTask = nil
            }
            do {
                try FileManager.default.createDirectory(at: self.rootURL, withIntermediateDirectories: true)
                var baseCompleted: Int64 = 0

                if needsRuntime {
                    try await self.downloadAndUnpack(
                        url: LocalASRModelSpec.runtimeURL,
                        filename: LocalASRModelSpec.runtimeArchiveName,
                        expectedBytes: LocalASRModelSpec.runtimeBytes,
                        destinationDir: self.runtimeDirectory,
                        baseCompleted: baseCompleted,
                        totalOverall: total
                    )
                    baseCompleted += LocalASRModelSpec.runtimeBytes
                }

                if needsModel {
                    try await self.downloadAndUnpack(
                        url: spec.downloadURL,
                        filename: spec.archiveName,
                        expectedBytes: spec.bytes,
                        destinationDir: self.modelDirectory(for: spec.id),
                        baseCompleted: baseCompleted,
                        totalOverall: total
                    )
                }

                self.progress = 1.0
                self.downloadedBytes = total
                self.refresh()
                onSuccess?()
            } catch {
                if !Task.isCancelled {
                    self.errorMessage = error.localizedDescription
                }
                self.refresh()
            }
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
    }

    func deleteModel(_ spec: LocalASRModelSpec) {
        if activeModelID == spec.id { cancelDownload() }
        try? FileManager.default.removeItem(at: modelDirectory(for: spec.id))
        refresh()
    }

    func deleteRuntime() {
        cancelDownload()
        try? FileManager.default.removeItem(at: runtimeDirectory)
        refresh()
    }

    private func downloadAndUnpack(
        url: URL,
        filename: String,
        expectedBytes: Int64,
        destinationDir: URL,
        baseCompleted: Int64,
        totalOverall: Int64
    ) async throws {
        let staging = rootURL.appending(path: ".staging-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }

        let archivePath = staging.appending(path: filename)
        try await fetchFile(url: url, to: archivePath, expectedBytes: expectedBytes) { [weak self] received in
            guard let self else { return }
            let combined = baseCompleted + received
            self.downloadedBytes = combined
            self.progress = totalOverall > 0 ? min(1.0, Double(combined) / Double(totalOverall)) : 0
        }

        let unpackDir = staging.appending(path: "unpacked", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: unpackDir, withIntermediateDirectories: true)

        try await Self.extractTarBz2(archive: archivePath, into: unpackDir)

        let payloadDir = Self.singleChildDirectoryIfPresent(in: unpackDir) ?? unpackDir
        let parent = destinationDir.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: destinationDir.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: destinationDir)
        }
        try FileManager.default.moveItem(at: payloadDir, to: destinationDir)
    }

    private func fetchFile(
        url: URL,
        to destination: URL,
        expectedBytes: Int64,
        onProgress: @escaping @MainActor (Int64) -> Void
    ) async throws {
        let (tempURL, _) = try await Task.detached(priority: .userInitiated) {
            let delegate = StreamingDownloadDelegate { received in
                Task { @MainActor in
                    onProgress(received)
                }
            }
            let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            return try await delegate.download(url: url, using: session)
        }.value

        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: tempURL, to: destination)
        let attrs = try FileManager.default.attributesOfItem(atPath: destination.path(percentEncoded: false))
        let actual = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        if expectedBytes > 0 && actual < expectedBytes / 2 {
            throw URLError(.cannotDecodeRawData)
        }
    }

    private nonisolated static func extractTarBz2(archive: URL, into directory: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            let tar = Process()
            tar.executableURL = URL(filePath: "/usr/bin/tar")
            tar.arguments = [
                "-xjf", archive.path(percentEncoded: false),
                "-C", directory.path(percentEncoded: false),
                "--no-same-owner", "--no-same-permissions",
            ]
            tar.environment = ["COPYFILE_DISABLE": "1", "PATH": "/usr/bin:/bin"]
            tar.standardOutput = FileHandle.nullDevice
            tar.standardError = FileHandle.nullDevice
            try tar.run()
            tar.waitUntilExit()
            if tar.terminationStatus != 0 {
                throw CocoaError(.fileReadCorruptFile)
            }
        }.value
    }

    private static func singleChildDirectoryIfPresent(in dir: URL) -> URL? {
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        if children.count == 1,
           (try? children[0].resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            return children[0]
        }
        return nil
    }

    private static func findRuntimeBinary(in dir: URL) -> URL? {
        let direct = dir.appending(path: "bin/sherpa-onnx-offline")
        if FileManager.default.isExecutableFile(atPath: direct.path(percentEncoded: false)) {
            return direct
        }
        guard let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else {
            return nil
        }
        for case let fileURL as URL in enumerator where fileURL.lastPathComponent == "sherpa-onnx-offline" {
            if FileManager.default.isExecutableFile(atPath: fileURL.path(percentEncoded: false)) {
                return fileURL
            }
        }
        return nil
    }

    private static func hasModelFiles(in dir: URL) -> Bool {
        guard let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else {
            return false
        }
        var hasOnnx = false
        var hasTokens = false
        for case let fileURL as URL in enumerator {
            if fileURL.pathExtension == "onnx" { hasOnnx = true }
            if fileURL.lastPathComponent.hasSuffix("tokens.txt") { hasTokens = true }
            if hasOnnx && hasTokens { return true }
        }
        return false
    }
}

private final class StreamingDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let onBytes: @Sendable (Int64) -> Void
    private var continuation: CheckedContinuation<(URL, URLResponse), Error>?
    private var lastReported: Int64 = 0

    init(onBytes: @escaping @Sendable (Int64) -> Void) {
        self.onBytes = onBytes
    }

    func download(url: URL, using session: URLSession) async throws -> (URL, URLResponse) {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let task = session.downloadTask(with: url)
            task.resume()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesWritten - lastReported >= 256_000 || totalBytesWritten == totalBytesExpectedToWrite {
            lastReported = totalBytesWritten
            onBytes(totalBytesWritten)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let tempCopy = FileManager.default.temporaryDirectory.appending(path: "ctx-dl-\(UUID().uuidString)")
        do {
            try FileManager.default.moveItem(at: location, to: tempCopy)
            let response = downloadTask.response ?? URLResponse()
            continuation?.resume(returning: (tempCopy, response))
        } catch {
            continuation?.resume(throwing: error)
        }
        continuation = nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let continuation else { return }
        self.continuation = nil
        continuation.resume(throwing: error)
    }
}
