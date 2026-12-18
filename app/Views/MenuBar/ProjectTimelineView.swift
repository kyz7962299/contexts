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
                                .font(.body.weight(.semibold))
                            Spacer(minLength: 0)
                            if let date = entry.date { dateLabel(date) }
                        }
                    } else if let date = entry.date {
                        dateLabel(date)
                    }
                    if !entry.detail.isEmpty {
                        Text(verbatim: entry.detail)
                            .font(.callout)
                            .lineSpacing(2.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .foregroundStyle(.primary)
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
            .font(.footnote.monospacedDigit())
            .foregroundStyle(Color.contextsAccentText)
            .fixedSize()
    }

    private func marker(first: Bool, latest: Bool) -> some View {
        let tint = Color.contextsAccentText
        let line = Rectangle().fill(tint.opacity(0.5)).frame(width: 1)
        return VStack(spacing: 0) {
            line
                .frame(height: 4)
                .opacity(first ? 0 : 1)
            Circle()
                .fill(latest ? tint : .clear)
                .overlay { Circle().strokeBorder(tint, lineWidth: 1.5) }
                .frame(width: 7, height: 7)
                .background {
                    if latest {
                        Circle().fill(tint.opacity(0.16)).padding(-3)
                    }
                }
            if !latest {
                line
            }
        }
        .frame(width: 13)
        .accessibilityHidden(true)
    }
}
