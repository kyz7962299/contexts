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
                        Capsule()
                            .fill(.tint)
                            .frame(width: width * fraction)
                    } else {
                        // Scanning has no known total. A moving segment conveys activity only.
                        Capsule()
                            .fill(.tint)
                            .frame(width: width / 4)
                            .phaseAnimator(reduceMotion ? [0.5] : [0.0, 1.0]) { bar, phase in
                                bar.offset(x: width * 0.75 * phase)
                            } animation: { _ in .easeInOut(duration: 1.25) }
                    }
                }
        }
        .frame(height: 6)
    }
}
