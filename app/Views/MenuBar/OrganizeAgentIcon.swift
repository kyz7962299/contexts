import SwiftUI

/// The provider can be a template PDF, so animate the icon view, not just SF Symbols.
struct OrganizeAgentIcon: View {
    let provider: String?
    let highlighted: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var played = false

    var body: some View {
        let stationary = reduceMotion
        Group {
            if let provider {
                ProviderBrandIcon(provider: provider, size: 14)
            } else {
                Image(systemName: "sparkles")
            }
        }
        .accessibilityHidden(true)
        .keyframeAnimator(initialValue: CGFloat.zero, trigger: played) { icon, height in
            icon.offset(y: stationary ? 0 : height)
        } keyframes: { _ in
            CubicKeyframe(-5, duration: 0.15)
            CubicKeyframe(0, duration: 0.14)
            CubicKeyframe(-3, duration: 0.12)
            CubicKeyframe(0, duration: 0.13)
        }
        .task {
            guard highlighted, !reduceMotion, !played else { return }
            // Let the popover finish opening before drawing attention to the action.
            do {
                try await Task.sleep(for: .milliseconds(280))
                played = true
            } catch { return }
        }
    }
}
