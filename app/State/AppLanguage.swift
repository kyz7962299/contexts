import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case zhHans = "zh-Hans"
    case en

    var id: String { rawValue }

    var resolvedLocale: Locale {
        switch self {
        case .system:
            let preferred = Locale.preferredLanguages.first ?? "zh-Hans"
            return preferred.hasPrefix("zh") ? Locale(identifier: "zh-Hans") : Locale(identifier: "en")
        case .zhHans:
            return Locale(identifier: "zh-Hans")
        case .en:
            return Locale(identifier: "en")
        }
    }
}

private struct AppLocaleModifier: ViewModifier {
    @AppStorage("appLanguage") private var appLanguageRaw = AppLanguage.system.rawValue

    private var activeLocale: Locale {
        (AppLanguage(rawValue: appLanguageRaw) ?? .system).resolvedLocale
    }

    func body(content: Content) -> some View {
        content.environment(\.locale, activeLocale)
    }
}

extension View {
    func applyAppLocale() -> some View {
        modifier(AppLocaleModifier())
    }
}
