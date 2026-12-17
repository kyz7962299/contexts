import SwiftUI

struct ItemKindBadge: View {
    let item: ContextItem

    var body: some View {
        Group {
            if item.kind == "session" {
                ProviderBrandIcon(provider: item.format, size: 15)
                    .foregroundStyle(.secondary)
            } else {
                Image(systemName: symbolName)
                    .font(.system(size: 13, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .frame(width: 15, height: 15)
            }
        }
        .accessibilityHidden(true)
    }

    private var symbolName: String {
        switch item.kind {
        case "folder": AppSymbols.folder
        case "audio": AppSymbols.audio
        case "paste": item.pasteKind == "image" ? AppSymbols.pasteImage : AppSymbols.pasteText
        default:
            switch item.format.lowercased() {
            case "pdf": AppSymbols.pdf
            case "docx": AppSymbols.docx
            case "csv", "xlsx": AppSymbols.spreadsheet
            case "md": AppSymbols.markdown
            default: AppSymbols.plainText
            }
        }
    }
}
