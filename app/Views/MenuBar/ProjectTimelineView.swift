import SwiftUI

struct ProjectTimelineView: View {
    let milestones: [ProjectMapPresentation.Milestone]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(milestones) { entry in
                let isLatest = entry.id == milestones.last?.id
                VStack(alignment: .leading, spacing: 4) {
                    if let title = entry.title {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(verbatim: title)
                                .font(.callout.weight(.semibold))
                            Spacer(minLength: 0)
                            if let date = entry.date { dateLabel(date) }
                        }
                    } else if let date = entry.date {
                        dateLabel(date)
                    }
                    Text(verbatim: entry.detail)
                        .font(.callout)
                        .foregroundStyle(entry.title == nil ? .primary : .secondary)
                        .lineSpacing(2.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 21)
                .padding(.bottom, isLatest ? 0 : 16)
                .background(alignment: .topLeading) {
                    marker(first: entry.id == milestones.first?.id, latest: isLatest)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func dateLabel(_ date: String) -> some View {
        Text(verbatim: date)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .fixedSize()
    }

    private func marker(first: Bool, latest: Bool) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(.quaternary)
                .frame(width: 1, height: 4)
                .opacity(first ? 0 : 1)
            Circle()
                .fill(latest ? Color.accentColor : Color.secondary)
                .frame(width: 7, height: 7)
                .background {
                    if latest {
                        Circle().fill(Color.accentColor.opacity(0.14)).padding(-3)
                    }
                }
            if !latest {
                Rectangle().fill(.quaternary)
                    .frame(width: 1)
            }
        }
        .frame(width: 13)
        .accessibilityHidden(true)
    }
}
