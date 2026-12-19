enum AppIconPlacement: String, CaseIterable, Sendable {
    static let preferenceKey = "contexts.appIconPlacement"

    case menuBar
    case dock

    var showsMenuBarIcon: Bool { self == .menuBar }
    var showsDockIcon: Bool { self == .dock }
}
