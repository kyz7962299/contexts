import AppKit
import SwiftUI

/// Tactile press-and-hold Liquid Glass capsule button with calm monochrome fill progress and white checkmark confirmation.
struct HoldToDeleteButton: View {
    let title: String
    let holdingTitle: String
    var holdDuration: Double = 0.85
    var disabled: Bool = false
    let action: () -> Void

    @State private var isPressing = false
    @State private var progress: Double = 0
    @State private var didTrigger = false
    @State private var showCheckmark = false
    @State private var holdTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            buttonLabel(foreground: showCheckmark ? Color.primary : Color.primary.opacity(0.88))

            GeometryReader { proxy in
                buttonLabel(foreground: Color(nsColor: .windowBackgroundColor))
                    .background(Color.primary, in: .capsule)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .mask(alignment: .leading) {
                        Rectangle()
                            .frame(width: max(0, proxy.size.width * progress), height: proxy.size.height)
                    }
            }
            .allowsHitTesting(false)
        }
        .background(Color.primary.opacity(showCheckmark ? 0.14 : 0.06), in: .capsule)
        .glassEffect(.regular.interactive(), in: .capsule)
        .overlay {
            Capsule()
                .strokeBorder(
                    Color.primary.opacity(showCheckmark ? 0.38 : (isPressing ? 0.42 : 0.18)),
                    lineWidth: 1
                )
        }
        .scaleEffect(isPressing ? 0.985 : 1.0)
        .opacity(disabled && !showCheckmark ? 0.48 : 1.0)
        .contentShape(.capsule)
        .highPriorityGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !disabled, !isPressing, !showCheckmark else { return }
                    beginHold()
                }
                .onEnded { _ in
                    cancelHold()
                }
        )
        .onDisappear {
            holdTask?.cancel()
            holdTask = nil
        }
    }

    @ViewBuilder
    private func buttonLabel(foreground: Color) -> some View {
        HStack(spacing: 6) {
            if showCheckmark {
                Image(systemName: "checkmark")
                    .font(.callout.weight(.bold))
                    .transition(.scale.combined(with: .opacity))
            } else {
                Image(systemName: AppSymbols.erase)
                    .font(.caption.weight(.semibold))
                Text(verbatim: isPressing ? holdingTitle : title)
                    .font(.callout.weight(.medium))
            }
        }
        .foregroundStyle(foreground)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func beginHold() {
        isPressing = true
        didTrigger = false
        progress = 0
        holdTask?.cancel()

        let start = Date()
        let duration = max(0.2, holdDuration)
        holdTask = Task { @MainActor in
            while !Task.isCancelled && isPressing {
                let elapsed = Date().timeIntervalSince(start)
                let nextProgress = min(max(elapsed / duration, 0), 1)
                progress = nextProgress
                if nextProgress >= 1.0 {
                    didTrigger = true
                    isPressing = false
                    withAnimation(.spring(duration: 0.25, bounce: 0.25)) {
                        showCheckmark = true
                        progress = 0
                    }
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                    action()
                    try? await Task.sleep(for: .milliseconds(1600))
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.25)) {
                        showCheckmark = false
                    }
                    didTrigger = false
                    break
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func cancelHold() {
        guard !didTrigger else { return }
        holdTask?.cancel()
        holdTask = nil
        isPressing = false
        withAnimation(.easeOut(duration: 0.18)) {
            progress = 0
        }
    }
}
