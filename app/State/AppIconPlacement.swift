enum AppIconPlacement: String, CaseIterable, Sendable {
    static let preferenceKey = "contexts.appIconPlacement"

    case menuBar
    case dock
    case both

    var showsMenuBarIcon: Bool { self != .dock }
    var showsDockIcon: Bool { self != .menuBar }
}
