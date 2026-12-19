import SwiftUI

struct AppIconPlacementPicker: View {
    @Environment(\.locale) private var locale
    @AppStorage(AppIconPlacement.preferenceKey) private var placement = AppIconPlacement.menuBar

    var body: some View {
        LabeledContent(locale.text("显示位置")) {
            HStack(spacing: 14) {
                ForEach(AppIconPlacement.allCases, id: \.self) { option in
                    Button {
                        placement = option
                    } label: {
                        VStack(spacing: 6) {
                            preview(option)
                            Text(title(option))
                                .font(.callout)
                                .foregroundStyle(Color.primary)
                                .fontWeight(placement == option ? .semibold : .regular)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(placement == option ? .isSelected : [])
                }
            }
            .padding(.vertical, 6)
        }
    }

    private func title(_ option: AppIconPlacement) -> String {
        switch option {
        case .menuBar: locale.text("菜单栏")
        case .dock: locale.text("程序坞")
        case .both: locale.text("两处")
        }
    }

    private func preview(_ option: AppIconPlacement) -> some View {
        let screen = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return VStack(spacing: 0) {
            HStack(spacing: 4) {
                Circle().frame(width: 4, height: 4)
                Capsule().frame(width: 16, height: 2)
                Spacer()
                if option.showsMenuBarIcon {
                    mark
                }
                Capsule().frame(width: 9, height: 3)
            }
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 6)
            .frame(height: 14)
            .background(.primary.opacity(0.08))

            Spacer()
            HStack(spacing: 3) {
                ForEach(0..<5) { i in
                    if i == 2 && option.showsDockIcon {
                        mark
                    } else {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(.tertiary)
                            .frame(width: 7, height: 7)
                    }
                }
            }
            .padding(.horizontal, 5)
            .frame(height: 14)
            .background(.primary.opacity(0.09), in: Capsule())
            .padding(.bottom, 5)
        }
        .frame(width: 96, height: 60)
        .background(Color.accentColor.opacity(0.07))
        .clipShape(screen)
        .overlay {
            let selected = placement == option
            screen.strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.16), lineWidth: selected ? 2 : 0.5)
        }
        .accessibilityHidden(true)
    }

    private var mark: some View {
        Logo2BakedMarkShape()
            .fill(Color.accentColor, style: FillStyle(eoFill: true))
            .frame(width: 10, height: 10)
    }
}
