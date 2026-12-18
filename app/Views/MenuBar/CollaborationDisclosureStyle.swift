import SwiftUI

struct CollaborationDisclosureStyle: DisclosureGroupStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    // Keep the disclosure, surrounding rows and the popover on the same curve.
    static let duration = 0.26
    static let curve = UnitCurve.bezier(
        startControlPoint: UnitPoint(x: 0.22, y: 1),
        endControlPoint: UnitPoint(x: 0.36, y: 1)
    )

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .timingCurve(Self.curve, duration: Self.duration)) {
                    configuration.isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 10) {
                    configuration.label
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            .buttonStyle(NoFlashButtonStyle())
            .accessibilityValue(Text(locale.text(configuration.isExpanded ? "已展开" : "已收起")))

            if configuration.isExpanded {
                configuration.content
                    .padding(.leading, 14)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(.quaternary)
                            .frame(width: 2)
                            .padding(.leading, 3)
                    }
                    .padding(.top, 10)
                    .transition(.opacity)
            }
        }
        .clipped()
    }
}
