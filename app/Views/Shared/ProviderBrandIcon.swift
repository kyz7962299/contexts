import AppKit
import SwiftUI

@MainActor
private enum ProviderIconCache {
    private static var images: [String: NSImage] = [:]

    static func templateImage(named assetName: String) -> NSImage? {
        if let cached = images[assetName] {
            return cached
        }
        guard let url = Bundle.main.url(forResource: assetName, withExtension: "pdf", subdirectory: "ProviderIcons"),
              let image = NSImage(contentsOf: url) else {
            return nil
        }
        image.isTemplate = true
        images[assetName] = image
        return image
    }
}

struct ProviderBrandIcon: View {
    let provider: String
    var size: CGFloat = 14

    private var normalized: String {
        provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var bundledAssetName: String? {
        switch normalized {
        case "codex", "openai": "openai"
        case "claude", "claude code", "anthropic": "claude"
        case "antigravity": "antigravity"
        case "gemini", "gemini cli", "google": "gemini"
        case "pi": "pi"
        case "cursor": "cursor"
        case "windsurf": "windsurf"
        case "cline": "cline"
        case "opencode": "opencode"
        case "deepseek", "deepseek harness", "dsh": "deepseek"
        case "ollama": "ollama"
        case "qwen", "qwen code": "qwen"
        default: nil
        }
    }

    var body: some View {
        Group {
            if let assetName = bundledAssetName,
               let nsImage = ProviderIconCache.templateImage(named: assetName) {
                Image(nsImage: nsImage)
                    .renderingMode(.template)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: fallbackSymbol)
                    .font(.system(size: size * 0.86, weight: .medium))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var fallbackSymbol: String {
        switch normalized {
        case "antigravity": AppSymbols.antigravity
        case "pi": AppSymbols.pi
        case "openai_compatible": "network"
        default: "sparkles"
        }
    }

    static func displayName(for provider: String) -> String {
        switch provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "codex": "Codex"
        case "antigravity": "Antigravity"
        case "pi": "Pi"
        case "claude": "Claude Code"
        case "gemini": "Gemini"
        case "openai_compatible": "OpenAI API"
        default: provider.capitalized
        }
    }
}
