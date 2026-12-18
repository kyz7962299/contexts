import SwiftUI

struct OrganizeModelSettings: View {
    @Environment(\.locale) private var locale
    let options: OrganizeModelOptions
    let executable: URL?
    @AppStorage private var model: String
    @AppStorage private var effort: String
    @State private var models: [OrganizeModelOptions.Model] = []
    @State private var loading = false
    @State private var loadFailed = false
    @FocusState private var editing: Bool

    init(options: OrganizeModelOptions, executable: URL?) {
        self.options = options
        self.executable = executable
        _model = AppStorage(wrappedValue: "", options.modelKey)
        _effort = AppStorage(wrappedValue: "", options.effortKey)
    }

    private var levels: [String] {
        options.levels(for: model, catalog: models)
    }

    private func effortName(_ level: String) -> String {
        let names = ["none": "关闭", "off": "关闭", "minimal": "最低", "low": "低",
                     "medium": "中", "high": "高", "xhigh": "极高", "max": "最大"]
        return names[level].map { locale.text($0) } ?? level.capitalized
    }

    private func selectModel(_ id: String) {
        editing = false
        model = id
        if !options.levels(for: id, catalog: models).contains(effort) { effort = "" }
    }

    private func fetchModels(_ executable: URL) {
        loading = true
        loadFailed = false
        Task {
            let list = await OrganizeModelOptions.antigravityModels(executable: executable)
            if !list.isEmpty { models = list }
            loadFailed = list.isEmpty
            loading = false
        }
    }

    var body: some View {
        LabeledContent(locale.text("整理模型")) {
            HStack(spacing: 6) {
                TextField("", text: $model, prompt: Text(locale.text("跟随客户端")))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .textFieldStyle(.plain)
                    .focused($editing)
                    .accessibilityLabel(locale.text("自定义模型 ID"))
                    .onSubmit { selectModel(model.trimmingCharacters(in: .whitespacesAndNewlines)) }
                if loading {
                    ProgressView().controlSize(.small)
                } else {
                    Menu {
                        Button(locale.text("跟随客户端")) { selectModel("") }
                        ForEach(models) { item in
                            Button {
                                selectModel(item.id)
                            } label: {
                                if model == item.id {
                                    Label(item.title ?? item.id, systemImage: "checkmark")
                                } else {
                                    Text(verbatim: item.title ?? item.id)
                                }
                            }
                        }
                        Divider()
                        Button(locale.text("自定义模型 ID")) { editing = true }
                        if options.client == .antigravity, let executable {
                            Button(locale.text("获取可用模型")) { fetchModels(executable) }
                        }
                    } label: {
                        Image(systemName: "chevron.up.chevron.down")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.borderless)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel(locale.text("选择整理模型"))
                }
            }
            .frame(maxWidth: 285)
        }
        .task {
            let options = options
            models = await Task.detached(priority: .userInitiated) { options.localModels() }.value
        }
        .onChange(of: editing) { _, active in
            if !active { selectModel(model.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        if loadFailed {
            Text(locale.text("无法获取模型列表，可直接填写模型 ID。"))
                .font(.caption)
        }
        if !levels.isEmpty {
            Picker(locale.text("思考力度"), selection: Binding(
                get: { levels.contains(effort) ? effort : "" },
                set: { effort = $0 }
            )) {
                Text(locale.text("跟随客户端")).tag("")
                ForEach(levels, id: \.self) { level in
                    Text(verbatim: effortName(level)).tag(level)
                }
            }
        }
    }
}
