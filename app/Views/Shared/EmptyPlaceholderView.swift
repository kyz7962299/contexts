import SwiftUI

struct EmptyPlaceholderView: View {
    let systemImage: String
    let title: String
    var subtitle: String = ""

    var body: some View {
        VStack(alignment: .center, spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(.primary)
            Text(verbatim: title)
                .font(.headline)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
            if !subtitle.isEmpty {
                Text(verbatim: subtitle)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        }
    }
}
