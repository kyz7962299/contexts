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
                if !batch.title.isEmpty { projectName }
                Text(batch.event.stage.label(in: locale))
                    .font(.callout)
                ProgressView(value: Double(batch.completed), total: Double(batch.total))
                    .progressViewStyle(.linear)
                    .accessibilityLabel(locale.text("接入进度"))
                HStack {
                    Text(String(format: locale.text("已完成 %lld/%lld"), batch.completed, batch.total))
                    Spacer()
                    TimelineView(.periodic(from: batch.started, by: 1)) { tick in
                        Text(verbatim: Locale.formatDuration(tick.date.timeIntervalSince(batch.started)))
                            .monospacedDigit()
                            .accessibilityLabel(locale.text("已用时间"))
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 34)
        .frame(maxWidth: .infinity, minHeight: 240)
    }

    private var projectName: some View {
        Text(verbatim: batch.title)
            .font(.headline)
            .lineLimit(1)
            .truncationMode(.middle)
    }
}
