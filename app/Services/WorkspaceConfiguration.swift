import Foundation

struct WorkspaceConfiguration: Sendable {
    let workspaceURL: URL
    let pythonURL: URL
    let dataHome: String?

    var bridgeURL: URL {
        workspaceURL.appending(path: "scripts/contexts_bridge.py")
    }

    static func load() -> Self? {
        guard let bundleResources = Bundle.main.resourceURL,
              let url = Bundle.main.url(forResource: "workspace", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode(RawConfig.self, from: data)
        else {
            return nil
        }
        let cleanedHome = raw.dataHome?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self(
            workspaceURL: bundleResources.appending(path: "Workspace", directoryHint: .isDirectory),
            pythonURL: bundleResources.appending(path: "python/bin/python3", directoryHint: .notDirectory),
            dataHome: (cleanedHome?.isEmpty == false) ? cleanedHome : nil
        )
    }

    private struct RawConfig: Decodable {
        let dataHome: String?

        enum CodingKeys: String, CodingKey {
            case dataHome = "data_home"
        }
    }
}
