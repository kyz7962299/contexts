import CryptoKit
import Foundation
import Security

enum UpdateInstaller {
    enum Failure: Error { case invalidPackage, install }

    // Verify again on the private staged copy before mounting. The cache can
    // change between automatic download and the user's restart action.
    static func verifyImage(_ image: URL, release: AppReleaseInfo) throws {
        let prefix = "<!-- contexts-ed25519:"
        let lines = release.releaseNotes.split(whereSeparator: \.isNewline).filter { $0.hasPrefix(prefix) }
        guard lines.count == 1, let line = lines.first, line.hasSuffix(" -->"),
              let signature = Data(base64Encoded: String(line.dropFirst(prefix.count).dropLast(4))),
              let encoded = Bundle.main.object(forInfoDictionaryKey: "ContextsUpdatePublicKey") as? String,
              let bytes = Data(base64Encoded: encoded),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: bytes),
              key.isValidSignature(signature, for: try Data(contentsOf: image)) else {
            throw Failure.invalidPackage
        }
    }

    static func canReplace(_ app: URL, with file: URL) -> Bool {
        let path = app.resolvingSymlinksInPath().path
        guard app.pathExtension == "app", !path.hasPrefix("/Volumes/"),
              !path.contains("/AppTranslocation/"),
              FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) else { return false }
        return file.pathExtension.lowercased() == "dmg" || (try? updateSigningRequirement(for: app)) != nil
    }

    static func prepare(file: URL, release: AppReleaseInfo, installed: URL, currentVersion: String) throws -> (appURL: URL, stagingDirURL: URL) {
        let fm = FileManager.default
        guard let installedBundle = Bundle(url: installed), let id = installedBundle.bundleIdentifier,
              let build = installedBundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              let currentBuild = Int(build),
              AppUpdateManager.isNewerVersion(release.version, than: currentVersion) else {
            throw Failure.invalidPackage
        }
        let stage = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                               appropriateFor: installed, create: true)
        var prepared = false
        defer { if !prepared { try? fm.removeItem(at: stage) } }
        let app: URL
        let requirement: SecRequirement?
        if file.pathExtension.lowercased() == "dmg" {
            let image = stage.appendingPathComponent("Update.dmg")
            try fm.copyItem(at: file, to: image)
            try verifyImage(image, release: release)
            // Developer ID installations must also match their original identity.
            let code = try staticCode(at: installed)
            var info: CFDictionary?
            guard SecCodeCopySigningInformation(code, [], &info) == errSecSuccess,
                  let flags = (info as? [String: Any])?[kSecCodeInfoFlags as String] as? UInt32 else {
                throw Failure.invalidPackage
            }
            requirement = !SecCodeSignatureFlags(rawValue: flags).contains(.adhoc) ? try updateSigningRequirement(for: installed) : nil
            app = try copyFromImage(image, to: stage)
        } else {
            guard file.pathExtension.lowercased() == "zip" else { throw Failure.invalidPackage }
            requirement = try updateSigningRequirement(for: installed)
            try run("/usr/bin/ditto", ["-xk", file.path, stage.path])
            let entries = try fm.contentsOfDirectory(at: stage, includingPropertiesForKeys: nil)
            var apps = entries.filter { $0.pathExtension.lowercased() == "app" }
            if apps.isEmpty {
                for dir in entries where dir.lastPathComponent != "__MACOSX" {
                    let children = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
                    apps += children.filter { $0.pathExtension.lowercased() == "app" }
                }
            }
            guard apps.count == 1, let first = apps.first else { throw Failure.invalidPackage }
            app = first
        }
        guard app.resolvingSymlinksInPath().path.hasPrefix(stage.resolvingSymlinksInPath().path + "/"),
              try app.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
              let candidate = Bundle(url: app), candidate.bundleIdentifier == id,
              candidate.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == release.version,
              let number = candidate.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              let candidateBuild = Int(number), candidateBuild > currentBuild,
              let binary = candidate.executableURL, fm.isExecutableFile(atPath: binary.path) else {
            throw Failure.invalidPackage
        }
        let validation = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidity(try staticCode(at: app), validation, requirement) == errSecSuccess else {
            throw Failure.invalidPackage
        }
        prepared = true
        return (app, stage)
    }

    private static func run(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure.install }
    }

    private static func copyFromImage(_ image: URL, to stage: URL) throws -> URL {
        let fm = FileManager.default
        let mount = stage.appendingPathComponent("Volume")
        try fm.createDirectory(at: mount, withIntermediateDirectories: false)
        try run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen", "-quiet",
                                    "-mountpoint", mount.path, image.path])
        defer {
            do { try run("/usr/bin/hdiutil", ["detach", "-quiet", mount.path]) }
            catch { try? run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", mount.path]) }
        }
        let app = stage.appendingPathComponent("Contexts.app")
        try fm.copyItem(at: mount.appendingPathComponent("Contexts.app"), to: app)
        return app
    }

    private static func staticCode(at url: URL) throws -> SecStaticCode {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else {
            throw Failure.invalidPackage
        }
        return code
    }

    private static func updateSigningRequirement(for appURL: URL) throws -> SecRequirement {
        let code = try staticCode(at: appURL)
        var developerID: SecRequirement?
        let developerIDRule = "anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        var identity: SecRequirement?
        guard SecRequirementCreateWithString(developerIDRule as CFString, [], &developerID) == errSecSuccess,
              let developerID,
              SecStaticCodeCheckValidity(code, [], developerID) == errSecSuccess,
              SecCodeCopyDesignatedRequirement(code, [], &identity) == errSecSuccess,
              let identity else {
            throw Failure.invalidPackage
        }
        return identity
    }
}
