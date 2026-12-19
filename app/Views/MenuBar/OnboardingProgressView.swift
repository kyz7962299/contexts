import SwiftUI

struct OnboardingProgressView: View {
    @Environment(\.locale) private var locale
    let batch: OnboardingBatch
    let retry: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            if let failure = batch.failures.first {
                Text(String(format: locale.text("已完成 %lld/%lld，%lld 个项目未完成"), batch.completed, batch.total, batch.failures.count))
                    .font(.headline)
                projectName
                Text(failure.description(in: locale))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button(locale.text("稍后处理"), action: dismiss)
                    Button(locale.text("重试未完成项目"), action: retry)
                        .buttonStyle(.glassProminent)
                }
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        projectName
                        Spacer(minLength: 0)
                        if batch.total > 1 {
                            Text(String(format: locale.text("已接入 %lld/%lld"), batch.completed, batch.total))
                                .font(.callout.monospacedDigit())
                                .fixedSize()
                        }
                    }

                    VStack(spacing: 8) {
                        HStack {
                            Text(batch.event.stage.label(in: locale))
                            Spacer()
                            if let done = batch.event.done {
                                if let total = batch.event.total {
                                    Text(verbatim: "\(done) / \(total)")
                                } else {
                                    Text(String(format: locale.text("已检查 %lld 项"), done))
                                }
                            }
                        }
                        .font(.callout.monospacedDigit())
                        ProgressView(value: batch.event.fraction)
                            .progressViewStyle(ImportStepBar())
                            .accessibilityLabel(batch.event.stage.label(in: locale))
                    }

                    TimelineView(.periodic(from: batch.started, by: 1)) { tick in
                        HStack {
                            let elapsed = Locale.formatDuration(tick.date.timeIntervalSince(batch.started))
                            Text(String(format: locale.text("已用 %@"), elapsed))
                            Spacer()
                            if let seconds = batch.estimatedStageSeconds(at: tick.date) {
                                let remaining = Locale.formatDuration(Double(seconds))
                                Text(String(format: locale.text("这一步约剩 %@"), remaining))
                            }
                        }
                        .font(.callout.monospacedDigit())
                    }

                    Text(locale.text("可以收起面板，接入会在后台继续。"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, minHeight: 240)
    }

    private var projectName: some View {
        Text(verbatim: batch.title.isEmpty ? locale.text("正在接入项目") : batch.title)
            .font(.headline)
            .lineLimit(1)
            .truncationMode(.middle)
    }
}

private struct ImportStepBar: ProgressViewStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        GeometryReader { geometry in
            Capsule()
                .fill(.primary.opacity(0.1))
                .overlay(alignment: .leading) {
                    let width = geometry.size.width
                    if let fraction = configuration.fractionCompleted {
                        let filled = width * fraction
                        Capsule()
                            .fill(.tint)
                            .frame(width: filled)
                            .overlay(alignment: .leading) {
                                if !reduceMotion && fraction > 0 && fraction < 1 {
                                    pulse(across: filled, color: .white.opacity(0.55))
                                }
                            }
                            .clipShape(Capsule())
                    } else if reduceMotion {
                        Capsule().fill(.tint).frame(width: width / 4).offset(x: width * 0.375)
                    } else {
                        // Without a total, show activity without a filled prefix.
                        pulse(across: width, color: .accentColor)
                            .frame(width: width, alignment: .leading)
                            .clipShape(Capsule())
                    }
                }
        }
        .frame(height: 6)
    }

    private func pulse(across width: CGFloat, color: Color) -> some View {
        let span = min(152, max(36, width * 0.6))
        return LinearGradient(
            colors: [color.opacity(0), color.opacity(0.32), color, color.opacity(0.32), color.opacity(0)],
            startPoint: .leading, endPoint: .trailing
        )
        .frame(width: span)
        .keyframeAnimator(initialValue: CGFloat.zero, repeating: true) { light, phase in
            light.offset(x: (width + span) * phase - span)
        } keyframes: { _ in
            MoveKeyframe(0)
            LinearKeyframe(1, duration: 1.8, timingCurve: .easeInOut)
        }
        .accessibilityHidden(true)
    }
}
