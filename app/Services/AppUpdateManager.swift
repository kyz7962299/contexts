import AppKit
import Foundation
import Observation
import Security
import os

struct AppReleaseInfo: Equatable, Sendable {
    let tagName: String
    let version: String
    let releaseNotes: String
    let htmlURL: URL
    let assetURL: URL?
    let assetName: String?
    let publishedAt: Date?
    let isSimulated: Bool
}

enum AppUpdateBannerState: Equatable, Sendable {
    case available(version: String, hasAsset: Bool)
    case downloading(version: String, progress: Double)
    case readyToInstall(version: String)
}

enum AppUpdateState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(checkedAt: Date)
    case available(AppReleaseInfo)
    case downloading(AppReleaseInfo, progress: Double)
    case readyToInstall(AppReleaseInfo, localFileURL: URL)
    case failed(message: String)
}

private struct GitHubReleasePayload: Decodable, Sendable {
    struct Asset: Decodable, Sendable {
        let name: String
        let browser_download_url: String
    }

    let tag_name: String
    let body: String?
    let html_url: String
    let published_at: String?
    let assets: [Asset]?
}

private final class UpdateDownloadRunner: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private struct LockedState: Sendable {
        var continuation: CheckedContinuation<URL, Error>?
        var lastProgress: Double = -1
        var lastReportedAt: ContinuousClock.Instant = .now
    }

    private let destinationURL: URL
    private let onProgress: @Sendable (Double) -> Void
    private let lock: OSAllocatedUnfairLock<LockedState>
    private let sessionLock = OSAllocatedUnfairLock<URLSession?>(initialState: nil)

    init(destinationURL: URL, onProgress: @escaping @Sendable (Double) -> Void) {
        self.destinationURL = destinationURL
        self.onProgress = onProgress
        self.lock = OSAllocatedUnfairLock(initialState: LockedState())
        super.init()
    }

    func download(from url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            lock.withLock { state in
                state.continuation = continuation
            }
            let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
            sessionLock.withLock { $0 = session }
            let task = session.downloadTask(with: url)
            task.resume()
        }
    }

    func urlSession(
        _: URLSession,
        downloadTask _: URLSessionDownloadTask,
        didWriteData _: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let ratio = min(max(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0.0), 1.0)
        let shouldEmit = lock.withLock { state -> Bool in
            let now = ContinuousClock.now
            let elapsedEnough = (now - state.lastReportedAt) >= .milliseconds(90)
            guard ratio >= 0.999 || state.lastProgress < 0 || (ratio - state.lastProgress) >= 0.02 || elapsedEnough else {
                return false
            }
            state.lastProgress = ratio
            state.lastReportedAt = now
            return true
        }
        if shouldEmit {
            onProgress(ratio)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let response = downloadTask.response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            finish(with: .failure(URLError(.badServerResponse)), session: session)
            return
        }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: destinationURL.path(percentEncoded: false)) {
                try fm.removeItem(at: destinationURL)
            }
            try fm.moveItem(at: location, to: destinationURL)
            finish(with: .success(destinationURL), session: session)
        } catch {
            finish(with: .failure(error), session: session)
        }
    }

    func urlSession(_ session: URLSession, task _: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(with: .failure(error), session: session)
        }
    }

    private func finish(with result: Result<URL, Error>, session: URLSession) {
        let cont = lock.withLock { state -> CheckedContinuation<URL, Error>? in
            let c = state.continuation
            state.continuation = nil
            return c
        }
        sessionLock.withLock { $0 = nil }
        session.finishTasksAndInvalidate()
        cont?.resume(with: result)
    }
}

@MainActor @Observable
final class AppUpdateManager {
    private static let autoCheckKey = "contexts.update.autoCheck"
    private static let autoDownloadKey = "contexts.update.autoDownload"
    private static let lastCheckedKey = "contexts.update.lastCheckedAt"
    private static let githubRepoOverrideKey = "contexts.update.githubRepo"
    private static let defaultGitHubRepo = "kyz7962299/contexts"
    private static let checkIntervalSeconds: TimeInterval = 6 * 3600

    var automaticallyChecksForUpdates: Bool {
        didSet {
            UserDefaults.standard.set(automaticallyChecksForUpdates, forKey: Self.autoCheckKey)
        }
    }

    var automaticallyDownloadsUpdates: Bool {
        didSet {
            UserDefaults.standard.set(automaticallyDownloadsUpdates, forKey: Self.autoDownloadKey)
        }
    }

    private(set) var lastUpdateCheckDate: Date? {
        didSet {
            if let lastUpdateCheckDate {
                UserDefaults.standard.set(lastUpdateCheckDate.timeIntervalSince1970, forKey: Self.lastCheckedKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.lastCheckedKey)
            }
        }
    }

    private(set) var state: AppUpdateState = .idle {
        didSet {
            notifyBannerIfChanged(previous: bannerState(for: oldValue, dismissedTag: bannerDismissedForTag))
        }
    }

    private(set) var bannerDismissedForTag: String? = nil {
        didSet {
            if oldValue != bannerDismissedForTag {
                onBannerStateChange?(bannerState)
            }
        }
    }

    @ObservationIgnored var onBannerStateChange: ((AppUpdateBannerState?) -> Void)?
    @ObservationIgnored var onTransientToast: ((String) -> Void)?
    @ObservationIgnored private var schedulerTask: Task<Void, Never>?
    @ObservationIgnored private var activeCheckTask: Task<AppUpdateState, Never>?
    @ObservationIgnored private var downloadTask: Task<Void, Never>?
    @ObservationIgnored private var installTask: Task<Void, Never>?
    @ObservationIgnored private var simulatedTask: Task<Void, Never>?

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.autoCheckKey) == nil {
            self.automaticallyChecksForUpdates = true
        } else {
            self.automaticallyChecksForUpdates = defaults.bool(forKey: Self.autoCheckKey)
        }
        self.automaticallyDownloadsUpdates = defaults.bool(forKey: Self.autoDownloadKey)
        let ts = defaults.double(forKey: Self.lastCheckedKey)
        self.lastUpdateCheckDate = ts > 0 ? Date(timeIntervalSince1970: ts) : nil
    }

    var currentShortVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "0.1.0"
    }

    var currentBuildVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "1"
    }

    var githubRepo: String {
        if let override = UserDefaults.standard.string(forKey: Self.githubRepoOverrideKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            return override
        }
        if let plistRepo = (Bundle.main.object(forInfoDictionaryKey: "ContextsGitHubRepo") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !plistRepo.isEmpty {
            return plistRepo
        }
        return Self.defaultGitHubRepo
    }

    var activeLocale: Locale {
        let raw = UserDefaults.standard.string(forKey: "appLanguage") ?? AppLanguage.system.rawValue
        return (AppLanguage(rawValue: raw) ?? .system).resolvedLocale
    }

    var bannerState: AppUpdateBannerState? {
        bannerState(for: state, dismissedTag: bannerDismissedForTag)
    }

    private func bannerState(for state: AppUpdateState, dismissedTag: String?) -> AppUpdateBannerState? {
        switch state {
        case .available(let release):
            guard dismissedTag != release.tagName else { return nil }
            return .available(version: release.version, hasAsset: release.assetURL != nil)
        case .downloading(let release, let progress):
            return .downloading(version: release.version, progress: progress)
        case .readyToInstall(let release, _):
            guard dismissedTag != release.tagName else { return nil }
            return .readyToInstall(version: release.version)
        case .idle, .checking, .upToDate, .failed:
            return nil
        }
    }

    private func notifyBannerIfChanged(previous: AppUpdateBannerState?) {
        let next = bannerState
        if previous != next {
            onBannerStateChange?(next)
        }
    }

    func startAutomaticCheckScheduler() {
        guard schedulerTask == nil else { return }
        schedulerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(12))
            while !Task.isCancelled {
                guard let self else { break }
                if self.automaticallyChecksForUpdates {
                    let due: Bool
                    if let last = self.lastUpdateCheckDate {
                        due = Date().timeIntervalSince(last) >= Self.checkIntervalSeconds
                    } else {
                        due = true
                    }
                    if due {
                        _ = await self.checkForUpdates(userInitiated: false)
                    }
                }
                try? await Task.sleep(for: .seconds(Self.checkIntervalSeconds))
            }
        }
    }

    @discardableResult
    func checkForUpdates(userInitiated: Bool) async -> AppUpdateState {
        if let activeCheckTask {
            return await activeCheckTask.value
        }

        switch state {
        case .downloading, .readyToInstall:
            if userInitiated, let release = currentRelease {
                bannerDismissedForTag = nil
                onBannerStateChange?(bannerState)
                _ = release
            }
            return state
        case .idle, .checking, .upToDate, .available, .failed:
            break
        }

        let repo = githubRepo
        let shortVersion = currentShortVersion
        if userInitiated {
            state = .checking
        }

        let task = Task { @MainActor [weak self] () -> AppUpdateState in
            guard let self else { return .idle }
            defer { self.activeCheckTask = nil }

            guard let apiURL = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else {
                let next: AppUpdateState = userInitiated ? .failed(message: "检查更新失败，请检查网络") : .idle
                self.state = next
                return next
            }

            var req = URLRequest(url: apiURL)
            req.timeoutInterval = 12
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("Contexts/\(shortVersion)", forHTTPHeaderField: "User-Agent")

            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                guard let http = response as? HTTPURLResponse else {
                    let next: AppUpdateState = userInitiated ? .failed(message: "检查更新失败，请检查网络") : .idle
                    self.state = next
                    return next
                }

                if http.statusCode == 404 {
                    self.lastUpdateCheckDate = Date()
                    let next: AppUpdateState = userInitiated ? .failed(message: "尚未发布可用版本") : .idle
                    self.state = next
                    return next
                }

                guard (200..<300).contains(http.statusCode) else {
                    let next: AppUpdateState = userInitiated ? .failed(message: "检查更新失败，请检查网络") : .idle
                    self.state = next
                    return next
                }

                let payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
                let now = Date()
                self.lastUpdateCheckDate = now
                let remoteVer = Self.normalizedVersionLabel(payload.tag_name)
                guard Self.isNewerVersion(remoteVer, than: shortVersion) else {
                    self.state = .upToDate(checkedAt: now)
                    return self.state
                }

                let selected = Self.selectAsset(from: payload.assets ?? [])
                let htmlURL = URL(string: payload.html_url) ?? URL(string: "https://github.com/\(repo)/releases")!
                let assetURL = selected.flatMap { URL(string: $0.browser_download_url) }
                let publishedDate = payload.published_at.flatMap { Self.isoDate(from: $0) }
                let release = AppReleaseInfo(
                    tagName: payload.tag_name,
                    version: remoteVer,
                    releaseNotes: (payload.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                    htmlURL: htmlURL,
                    assetURL: assetURL,
                    assetName: selected?.name,
                    publishedAt: publishedDate,
                    isSimulated: false
                )

                self.bannerDismissedForTag = nil
                self.state = .available(release)
                if !userInitiated && self.automaticallyDownloadsUpdates && release.assetURL != nil {
                    self.downloadUpdate(release)
                }
                return self.state
            } catch {
                let next: AppUpdateState = userInitiated ? .failed(message: "检查更新失败，请检查网络") : .idle
                self.state = next
                return next
            }
        }

        activeCheckTask = task
        return await task.value
    }

    func performPrimaryBannerAction() {
        switch state {
        case .available(let release):
            if release.isSimulated {
                runSimulatedDownload(for: release)
            } else if release.assetURL != nil {
                downloadUpdate(release)
            } else {
                NSWorkspace.shared.open(release.htmlURL)
            }
        case .readyToInstall(let release, let localURL):
            if release.isSimulated {
                simulatedTask?.cancel()
                simulatedTask = nil
                state = .idle
                onTransientToast?(activeLocale.text("更新提示演示完成"))
            } else {
                installDownloadedUpdate(release: release, localURL: localURL)
            }
        case .idle, .checking, .upToDate, .downloading, .failed:
            break
        }
    }

    func downloadUpdate(_ release: AppReleaseInfo) {
        guard let assetURL = release.assetURL else {
            NSWorkspace.shared.open(release.htmlURL)
            return
        }
        downloadTask?.cancel()
        state = .downloading(release, progress: 0.0)

        let bundleId = Bundle.main.bundleIdentifier ?? "local.contexts.app"
        let cacheBase = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(filePath: NSTemporaryDirectory(), directoryHint: .isDirectory)
        let rawName = release.assetName ?? assetURL.lastPathComponent
        let cleanName = rawName.isEmpty ? "Contexts-\(release.version).zip" : rawName
        let destURL = cacheBase
            .appending(path: bundleId, directoryHint: .isDirectory)
            .appending(path: "Updates", directoryHint: .isDirectory)
            .appending(path: cleanName, directoryHint: .notDirectory)

        downloadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let runner = UpdateDownloadRunner(destinationURL: destURL) { [weak self] ratio in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if case .downloading(let current, _) = self.state, current.tagName == release.tagName {
                        self.state = .downloading(current, progress: ratio)
                    }
                }
            }

            do {
                let downloadedURL = try await runner.download(from: assetURL)
                guard !Task.isCancelled else { return }
                self.bannerDismissedForTag = nil
                self.state = .readyToInstall(release, localFileURL: downloadedURL)
            } catch {
                guard !Task.isCancelled else { return }
                self.state = .available(release)
                self.onTransientToast?(self.activeLocale.text("下载更新失败，请重试"))
            }
        }
    }

    func installDownloadedUpdate(release: AppReleaseInfo, localURL: URL) {
        guard installTask == nil else { return }
        let loc = activeLocale
        let ext = localURL.pathExtension.lowercased()
        let bundleURL = Bundle.main.bundleURL.standardizedFileURL
        let bundlePath = bundleURL.path(percentEncoded: false)
        let parentWritable = FileManager.default.isWritableFile(atPath: bundleURL.deletingLastPathComponent().path(percentEncoded: false))
        let canReplaceInPlace = ext == "zip"
            && bundleURL.pathExtension == "app"
            && parentWritable
            && !bundlePath.hasPrefix("/Volumes/")
            && !bundlePath.contains("/AppTranslocation/")

        guard canReplaceInPlace else {
            NSWorkspace.shared.activateFileViewerSelecting([localURL])
            onTransientToast?(loc.text("已在访达中打开安装包"))
            return
        }

        let currentPID = ProcessInfo.processInfo.processIdentifier
        let currentVersion = currentShortVersion
        installTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.installTask = nil }
            do {
                let prepared = try await Task.detached(priority: .utility) {
                    try Self.extractAndPrepareUpdate(
                        zipURL: localURL,
                        installedAppURL: bundleURL,
                        currentVersion: currentVersion
                    )
                }.value
                do {
                    try Self.spawnSelfReplaceScript(
                        targetPID: currentPID,
                        extractedAppURL: prepared.appURL,
                        destinationAppURL: bundleURL,
                        stagingDirURL: prepared.stagingDirURL
                    )
                } catch {
                    try? FileManager.default.removeItem(at: prepared.stagingDirURL)
                    throw error
                }
                NSApp.terminate(nil)
            } catch {
                NSWorkspace.shared.activateFileViewerSelecting([localURL])
                self.onTransientToast?(loc.text("安装更新失败，已在访达中打开安装包"))
            }
        }
    }

    func dismissBanner() {
        if let release = currentRelease {
            bannerDismissedForTag = release.tagName
        }
    }

    func openReleaseNotes() {
        if let release = currentRelease {
            NSWorkspace.shared.open(release.htmlURL)
        } else if let fallback = URL(string: "https://github.com/\(githubRepo)/releases") {
            NSWorkspace.shared.open(fallback)
        }
    }

    func triggerSimulatedUpdate(version: String = "0.2.0") {
        simulatedTask?.cancel()
        simulatedTask = nil
        downloadTask?.cancel()
        downloadTask = nil
        let repo = githubRepo
        let simulated = AppReleaseInfo(
            tagName: "v\(version)-preview",
            version: version,
            releaseNotes: "Preview update banner.",
            htmlURL: URL(string: "https://github.com/\(repo)/releases")!,
            assetURL: URL(string: "https://github.com/\(repo)/releases/latest"),
            assetName: "Contexts-\(version).zip",
            publishedAt: Date(),
            isSimulated: true
        )
        bannerDismissedForTag = nil
        state = .available(simulated)
    }

    private var currentRelease: AppReleaseInfo? {
        switch state {
        case .available(let r), .downloading(let r, _), .readyToInstall(let r, _):
            return r
        case .idle, .checking, .upToDate, .failed:
            return nil
        }
    }

    private func runSimulatedDownload(for release: AppReleaseInfo) {
        simulatedTask?.cancel()
        bannerDismissedForTag = nil
        state = .downloading(release, progress: 0.08)
        simulatedTask = Task { @MainActor [weak self] in
            let steps: [Double] = [0.24, 0.48, 0.72, 0.94, 1.0]
            for progress in steps {
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled, let self else { return }
                self.state = .downloading(release, progress: progress)
            }
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled, let self else { return }
            self.state = .readyToInstall(release, localFileURL: Bundle.main.bundleURL)
        }
    }

    private nonisolated static func extractAndPrepareUpdate(
        zipURL: URL,
        installedAppURL: URL,
        currentVersion: String
    ) throws -> (appURL: URL, stagingDirURL: URL) {
        let fm = FileManager.default
        guard let expectedBundleID = Bundle(url: installedAppURL)?.bundleIdentifier else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let trustedRequirement = try updateSigningRequirement(for: installedAppURL)
        let stagingDir = try fm.url(
            for: .itemReplacementDirectory,
            in: .userDomainMask,
            appropriateFor: installedAppURL,
            create: true
        )
        var prepared = false
        defer {
            if !prepared { try? fm.removeItem(at: stagingDir) }
        }

        let ditto = Process()
        ditto.executableURL = URL(filePath: "/usr/bin/ditto")
        ditto.arguments = ["-xk", zipURL.path(percentEncoded: false), stagingDir.path(percentEncoded: false)]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let topEntries = try fm.contentsOfDirectory(at: stagingDir, includingPropertiesForKeys: nil)
        var candidateApps = topEntries.filter { $0.pathExtension.lowercased() == "app" }
        if candidateApps.isEmpty {
            for dir in topEntries where dir.lastPathComponent != "__MACOSX" {
                if let sub = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                    candidateApps.append(contentsOf: sub.filter { $0.pathExtension.lowercased() == "app" })
                }
            }
        }
        let stagingPath = stagingDir.resolvingSymlinksInPath().path
        let matching = candidateApps.filter { url in
            guard url.resolvingSymlinksInPath().path.hasPrefix(stagingPath + "/"),
                  (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
                  let candidate = Bundle(url: url),
                  candidate.bundleIdentifier == expectedBundleID,
                  let version = candidate.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                  let executable = candidate.executableURL,
                  fm.isExecutableFile(atPath: executable.path) else { return false }
            return isNewerVersion(version, than: currentVersion)
        }
        guard matching.count == 1, let appURL = matching.first else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let candidate = try staticCode(at: appURL)
        let validationFlags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidity(candidate, validationFlags, trustedRequirement) == errSecSuccess else {
            throw CocoaError(.fileReadNoPermission)
        }
        prepared = true

        return (appURL, stagingDir)
    }

    private nonisolated static func staticCode(at url: URL) throws -> SecStaticCode {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return code
    }

    private nonisolated static func updateSigningRequirement(for appURL: URL) throws -> SecRequirement {
        let code = try staticCode(at: appURL)
        var developerID: SecRequirement?
        let developerIDRule = "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        var identity: SecRequirement?
        guard SecRequirementCreateWithString(developerIDRule as CFString, [], &developerID) == errSecSuccess,
              let developerID,
              SecStaticCodeCheckValidity(code, [], developerID) == errSecSuccess,
              SecCodeCopyDesignatedRequirement(code, [], &identity) == errSecSuccess,
              let identity else {
            throw CocoaError(.fileReadNoPermission)
        }
        return identity
    }

    private nonisolated static func spawnSelfReplaceScript(
        targetPID: Int32,
        extractedAppURL: URL,
        destinationAppURL: URL,
        stagingDirURL: URL
    ) throws {
        let scriptURL = stagingDirURL.appending(path: "relaunch.sh", directoryHint: .notDirectory)
        let script = """
        #!/bin/sh
        set -e
        PID="$1"
        SRC="$2"
        DST="$3"
        STAGE="$4"
        BACKUP="$DST.prev.$$"
        trap '/bin/rm -rf "$STAGE"' EXIT
        ATTEMPTS=0
        while kill -0 "$PID" 2>/dev/null; do
          ATTEMPTS=$((ATTEMPTS + 1))
          if [ "$ATTEMPTS" -gt 100 ]; then
            exit 1
          fi
          sleep 0.2
        done
        /bin/mv "$DST" "$BACKUP"
        if /bin/mv "$SRC" "$DST"; then
          if /usr/bin/open -n "$DST"; then
            /bin/rm -rf "$BACKUP"
          else
            /bin/mv "$DST" "$SRC"
            /bin/mv "$BACKUP" "$DST"
            exit 1
          fi
        else
          /bin/mv "$BACKUP" "$DST"
          exit 1
        fi
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        let proc = Process()
        proc.executableURL = URL(filePath: "/bin/sh")
        proc.arguments = [
            scriptURL.path(percentEncoded: false),
            String(targetPID),
            extractedAppURL.path(percentEncoded: false),
            destinationAppURL.path(percentEncoded: false),
            stagingDirURL.path(percentEncoded: false),
        ]
        try proc.run()
    }

    private static func selectAsset(from assets: [GitHubReleasePayload.Asset]) -> GitHubReleasePayload.Asset? {
        let ignoredSuffixes = [".sha256", ".sha512", ".sig", ".asc", ".txt", ".json", ".yml", ".yaml", ".blockmap"]
        let valid = assets.filter { asset in
            let lower = asset.name.lowercased()
            return !ignoredSuffixes.contains(where: { lower.hasSuffix($0) })
        }
        let macHints = ["arm64", "macos", "osx", "darwin", "universal", "contexts"]
        let zips = valid.filter { $0.name.lowercased().hasSuffix(".zip") }
        if let preferredZip = zips.first(where: { a in macHints.contains(where: { a.name.lowercased().contains($0) }) }) {
            return preferredZip
        }
        if let firstZip = zips.first {
            return firstZip
        }
        let dmgs = valid.filter { $0.name.lowercased().hasSuffix(".dmg") }
        if let preferredDmg = dmgs.first(where: { a in macHints.contains(where: { a.name.lowercased().contains($0) }) }) {
            return preferredDmg
        }
        return dmgs.first
    }

    nonisolated static func normalizedVersionLabel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    private nonisolated static func parseVersion(_ raw: String) -> (core: [Int], prerelease: [String]?) {
        let cleaned = normalizedVersionLabel(raw)
        let pieces = cleaned.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: true)
        let coreRaw = String(pieces.first ?? "")
        let coreNums = coreRaw.split(separator: ".").map { part -> Int in
            let digits = part.prefix(while: \.isNumber)
            return Int(digits) ?? 0
        }
        let preParts = pieces.count > 1
            ? String(pieces[1]).split(separator: ".").map(String.init)
            : nil
        return (coreNums.isEmpty ? [0] : coreNums, preParts)
    }

    nonisolated static func isNewerVersion(_ remoteRaw: String, than currentRaw: String) -> Bool {
        let remote = parseVersion(remoteRaw)
        let current = parseVersion(currentRaw)
        let maxLen = max(remote.core.count, current.core.count)
        for idx in 0..<maxLen {
            let r = idx < remote.core.count ? remote.core[idx] : 0
            let c = idx < current.core.count ? current.core[idx] : 0
            if r != c {
                return r > c
            }
        }
        switch (remote.prerelease, current.prerelease) {
        case (nil, _?):
            return true
        case (_?, nil):
            return false
        case (nil, nil):
            return false
        case (let rPre?, let cPre?):
            let len = max(rPre.count, cPre.count)
            for idx in 0..<len {
                let rPart = idx < rPre.count ? rPre[idx] : ""
                let cPart = idx < cPre.count ? cPre[idx] : ""
                if rPart == cPart { continue }
                if let rn = Int(rPart), let cn = Int(cPart) {
                    return rn > cn
                }
                return rPart.compare(cPart, options: [.numeric, .caseInsensitive]) == .orderedDescending
            }
            return false
        }
    }

    private static func isoDate(from raw: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = formatter.date(from: raw) { return d }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: raw)
    }
}
