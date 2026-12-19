import AppKit
import SwiftUI

private struct LiquidGlassSegmentedOption<Value: Hashable & Sendable>: Identifiable {
    let value: Value
    let title: String
    var systemImage: String? = nil
    var tintColor: Color? = nil
    var id: Value { value }
}

private struct LiquidGlassSegmentedControl<Value: Hashable & Sendable>: View {
    @Binding var selection: Value
    let options: [LiquidGlassSegmentedOption<Value>]
    @Namespace private var glassNamespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = selection == option.value
                Button {
                    guard selection != option.value else { return }
                    MenuBarState.resignTextFocus()
                    withAnimation(.spring(duration: 0.28, bounce: 0.12)) {
                        selection = option.value
                    }
                } label: {
                    HStack(spacing: 4) {
                        if let systemImage = option.systemImage {
                            if isSelected {
                                Image(systemName: systemImage)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(option.tintColor ?? Color.primary)
                            } else {
                                Image(systemName: systemImage)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(verbatim: option.title)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.84)
                    }
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity)
                    .frame(height: 28)
                    .contentShape(.capsule)
                }
                .buttonStyle(NoFlashButtonStyle())
            }
        }
        .padding(3)
        .background {
            GlassEffectContainer(spacing: 2) {
                HStack(spacing: 2) {
                    ForEach(options) { option in
                        Group {
                            if selection == option.value {
                                Capsule(style: .continuous)
                                    .fill(Color.clear)
                                    .glassEffect(.regular, in: .capsule)
                                    .matchedGeometryEffect(id: "selectedPill", in: glassNamespace)
                            } else {
                                Color.clear
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                    }
                }
                .padding(3)
            }
            .allowsHitTesting(false)
        }
        .background(Color.primary.opacity(0.06), in: .capsule)
        .frame(height: 34)
    }
}

private struct LinkedProjectsChecklist: View {
    let tasks: [ContextTask]
    @Binding var selectedTaskIds: Set<String>

    @State private var hoveredTaskId: String?

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 12), count: 2), spacing: 5) {
            ForEach(tasks) { task in
                projectRow(task: task)
            }
        }
        .padding(.vertical, 2)
    }

    private func projectRow(task: ContextTask) -> some View {
        let checked = selectedTaskIds.contains(task.id)
        let hovered = hoveredTaskId == task.id

        return Button {
            if checked {
                selectedTaskIds.remove(task.id)
            } else {
                selectedTaskIds.insert(task.id)
            }
        } label: {
            HStack(spacing: 7) {
                ZStack {
                    if checked {
                        Circle()
                            .fill(Color.contextsActionBlue.opacity(0.88))
                            .glassEffect(.regular.tint(Color.contextsActionBlue.opacity(0.38)), in: .circle)
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.white)
                    } else {
                        Circle()
                            .strokeBorder(Color.primary.opacity(0.30), lineWidth: 1.2)
                            .glassEffect(.clear, in: .circle)
                    }
                }
                .frame(width: 18, height: 18)

                MarqueeText(
                    text: task.title,
                    font: .callout,
                    foreground: .primary,
                    speed: 28,
                    isActive: hovered
                )
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 28)
            .background(
                Color.primary.opacity(hovered ? 0.06 : 0),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .contentShape(.rect)
        }
        .buttonStyle(NoFlashButtonStyle())
        .onHover { inside in
            hoveredTaskId = inside ? task.id : (hoveredTaskId == task.id ? nil : hoveredTaskId)
        }
    }
}

private struct PopoverPushContainer<Root: View, Detail: View>: View {
    let showingDetail: Bool
    @ViewBuilder let root: () -> Root
    @ViewBuilder let detail: () -> Detail

    var body: some View {
        ZStack(alignment: .top) {
            if showingDetail {
                detail()
                    .transition(.asymmetric(
                        insertion: .move(edge: .trailing).combined(with: .opacity),
                        removal: .move(edge: .trailing).combined(with: .opacity)
                    ))
                    .zIndex(1)
            } else {
                root()
                    .transition(.asymmetric(
                        insertion: .move(edge: .leading).combined(with: .opacity),
                        removal: .move(edge: .leading).combined(with: .opacity)
                    ))
                    .zIndex(0)
            }
        }
        .clipped()
        .animation(.easeInOut(duration: 0.22), value: showingDetail)
    }
}

private func extractMeaningfulExcerpt(
    rawText: String,
    fallbackPreview: String,
    isVerbatimSource: Bool
) -> String {
    let source = rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallbackPreview : rawText
    let rawLines = source.split(whereSeparator: \.isNewline).map {
        $0.trimmingCharacters(in: .whitespacesAndNewlines)
    }.filter { !$0.isEmpty }

    guard !rawLines.isEmpty else { return "" }

    if isVerbatimSource {
        let kept = Array(rawLines.prefix(6)).joined(separator: "\n")
        return String(kept.prefix(280))
    }

    let noisePrefixes = ["import ", "package ", "#!", "---", "===", "```"]
    let cleaned = rawLines.compactMap { line -> String? in
        var s = line
        while s.hasPrefix("#") {
            s.removeFirst()
            s = s.trimmingCharacters(in: .whitespaces)
        }
        if s.hasPrefix("> ") {
            s = String(s.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        guard !s.isEmpty else { return nil }
        for prefix in noisePrefixes where s.hasPrefix(prefix) || s == prefix.trimmingCharacters(in: .whitespaces) {
            return nil
        }
        if s.hasPrefix("//") && s.dropFirst(2).trimmingCharacters(in: .whitespaces).count < 6 {
            return nil
        }
        return s
    }

    let linesToUse = cleaned.isEmpty ? [] : Array(cleaned.prefix(5))
    let joined = linesToUse.joined(separator: "\n")
    return String(joined.prefix(280))
}

struct MaterialDetailPopoverView: View {
    private enum ActionButtonFeedback: Equatable {
        case idle
        case saving
        case confirmed
    }

    @Environment(\.locale) private var locale
    let material: UnifiedMaterial
    let store: ContextsStore
    @Bindable var state: MenuBarState
    var onIdealHeightChange: ((CGFloat) -> Void)? = nil
    var onBack: (() -> Void)? = nil

    @State private var selectedTaskIds: Set<String>
    @State private var status: String
    @State private var note: String
    @State private var excerptText: String = ""
    @State private var saveFeedback: ActionButtonFeedback = .idle
    @State private var saveFeedbackTask: Task<Void, Never>?
    @State private var showRemoveFlow = false
    @State private var eraseCompleted = false

    @State private var detailSize = CGSize(width: 368, height: 430)
    @State private var contentHeight: CGFloat = 430
    @State private var eraseHeight: CGFloat = 350
    @State private var headerHeight: CGFloat = 48
    @State private var starOrigin = CGPoint(x: 0.92, y: 0.06)
    @State private var saveOrigin = CGPoint(x: 0.84, y: 0.72)
    @State private var localShockwave: ShockwaveEvent?
    @State private var shockwaveResetTask: Task<Void, Never>?

    init(
        material: UnifiedMaterial,
        store: ContextsStore,
        state: MenuBarState,
        onIdealHeightChange: ((CGFloat) -> Void)? = nil,
        onBack: (() -> Void)? = nil
    ) {
        self.material = material
        self.store = store
        self.state = state
        self.onIdealHeightChange = onIdealHeightChange
        self.onBack = onBack
        _selectedTaskIds = State(initialValue: Set(material.linkedTaskIds))
        _status = State(initialValue: material.status)
        _note = State(initialValue: material.note)
        let verbatimSource = material.kind == "paste" || material.kind == "audio"
        _excerptText = State(
            initialValue: extractMeaningfulExcerpt(
                rawText: "",
                fallbackPreview: material.primaryItem.preview,
                isVerbatimSource: verbatimSource
            )
        )
    }

    private var activeTasks: [ContextTask] {
        store.snapshot?.tasks.filter { !$0.archived } ?? []
    }

    private var hasEdits: Bool {
        selectedTaskIds != Set(material.linkedTaskIds) || status != material.status || note != material.note
    }

    private var isVerbatimKind: Bool {
        material.kind == "paste" || material.kind == "audio"
    }

    private var activeHeight: CGFloat {
        min(max(ceil(showRemoveFlow ? eraseHeight : contentHeight), 260), 492)
    }

    var body: some View {
        PopoverPushContainer(showingDetail: showRemoveFlow) {
            detailScrollBody
        } detail: {
            ZStack(alignment: .top) {
                MenuBarEraseView(
                    material: material,
                    store: store,
                    state: state,
                    containerSize: detailSize,
                    onTriggerEraseWave: { origin in
                        triggerLocalWave(origin: origin, intensity: .full, preset: .white)
                    },
                    onIdealHeightChange: { h in
                        DispatchQueue.main.async {
                            if h > 80 && abs(eraseHeight - h) >= 1.5 {
                                eraseHeight = h
                            }
                        }
                    },
                    onCancel: {
                        MenuBarState.resignTextFocus()
                        withAnimation(.easeInOut(duration: 0.22)) {
                            eraseCompleted = false
                            showRemoveFlow = false
                        }
                    },
                    onErased: {
                        eraseCompleted = true
                    },
                    onDone: {
                        MenuBarState.resignTextFocus()
                        if let onBack {
                            onBack()
                        } else {
                            state.presentPopover(nil)
                        }
                    }
                )
                headerBar
            }
        }
        .frame(
            width: 368,
            height: onIdealHeightChange == nil ? activeHeight : nil,
            alignment: .top
        )
        .frame(maxHeight: onIdealHeightChange == nil ? activeHeight : .infinity, alignment: .top)
        .coordinateSpace(name: "detailPopover")
        .onGeometryChange(for: CGSize.self) { $0.size } action: { next in
            DispatchQueue.main.async {
                if abs(detailSize.width - next.width) >= 1 || abs(detailSize.height - next.height) >= 1 {
                    detailSize = next
                }
            }
        }
        .shockwaveGlow(
            event: localShockwave,
            cornerRadius: 20,
            clipsToCorners: true,
            surfaceBackgroundColor: .clear
        )
        .onAppear {
            DispatchQueue.main.async {
                onIdealHeightChange?(activeHeight)
            }
        }
        .onChange(of: activeHeight) { _, next in
            DispatchQueue.main.async {
                onIdealHeightChange?(next)
            }
        }
        .task(id: material.canonicalKey) {
            let payload = await store.readItem(scope: material.primaryScopeId, itemId: material.primaryItem.id)
            excerptText = extractMeaningfulExcerpt(
                rawText: payload?.verbatimText ?? "",
                fallbackPreview: material.primaryItem.preview,
                isVerbatimSource: isVerbatimKind
            )
        }
        .onDisappear {
            shockwaveResetTask?.cancel()
            shockwaveResetTask = nil
            saveFeedbackTask?.cancel()
            saveFeedbackTask = nil
        }
    }

    private var headerBar: some View {
        let showsBackButton = (showRemoveFlow && !eraseCompleted) || (!showRemoveFlow && onBack != nil)

        return GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                if showRemoveFlow && !eraseCompleted {
                    LiquidGlassCircleIconButton(
                        systemImage: "chevron.left",
                        fontSize: 13.5,
                        weight: .semibold
                    ) {
                        MenuBarState.resignTextFocus()
                        withAnimation(.easeInOut(duration: 0.22)) {
                            eraseCompleted = false
                            showRemoveFlow = false
                        }
                    }
                } else if !showRemoveFlow, let onBack {
                    LiquidGlassCircleIconButton(
                        systemImage: "chevron.left",
                        fontSize: 13.5,
                        weight: .semibold
                    ) {
                        MenuBarState.resignTextFocus()
                        onBack()
                    }
                }

                ItemKindBadge(item: material.primaryItem)

                Text(verbatim: material.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                ZStack(alignment: .trailing) {
                    if showRemoveFlow && eraseCompleted {
                        Button {
                            MenuBarState.resignTextFocus()
                            if let onBack {
                                onBack()
                            } else {
                                state.presentPopover(nil)
                            }
                        } label: {
                            Text(locale.text("完成"))
                                .font(.callout.weight(.semibold))
                                .padding(.horizontal, 12)
                                .frame(minWidth: 56, minHeight: 32, maxHeight: 32)
                                .menuBarProminentGlassCapsule(tint: .contextsActionBlue)
                        }
                        .buttonStyle(NoFlashButtonStyle())
                        .transition(.scale(scale: 0.88).combined(with: .opacity))
                    } else if !showRemoveFlow {
                        if hasEdits || saveFeedback != .idle {
                            let saveTint: Color = saveFeedback == .confirmed ? .green : .contextsActionBlue
                            Button {
                                saveChanges()
                            } label: {
                                Group {
                                    switch saveFeedback {
                                    case .idle:
                                        Text(locale.text("保存"))
                                    case .saving:
                                        SparkleLoadingView(size: 13)
                                    case .confirmed:
                                        Image(systemName: "checkmark")
                                            .font(.callout.weight(.bold))
                                    }
                                }
                                .font(.callout.weight(.semibold))
                                .padding(.horizontal, 12)
                                .frame(minWidth: 60, minHeight: 32, maxHeight: 32)
                                .menuBarProminentGlassCapsule(tint: saveTint)
                            }
                            .buttonStyle(NoFlashButtonStyle())
                            .allowsHitTesting(saveFeedback == .idle)
                            .accessibilityLabel(Text(locale.text(saveFeedback == .confirmed ? "已保存，原件未改动" : "保存")))
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("detailPopover")) } action: { rect in
                                let next = normalizedPoint(from: rect)
                                DispatchQueue.main.async {
                                    if abs(saveOrigin.x - next.x) >= 0.005 || abs(saveOrigin.y - next.y) >= 0.005 {
                                        saveOrigin = next
                                    }
                                }
                            }
                            .transition(.scale(scale: 0.88).combined(with: .opacity))
                        } else {
                            LiquidGlassCircleIconButton(
                                systemImage: material.starred ? AppSymbols.starredFill : AppSymbols.starred,
                                fontSize: 14.5,
                                weight: .medium,
                                foreground: material.starred ? Color.orange : .primary
                            ) {
                                MenuBarState.resignTextFocus()
                                let willStar = !material.starred
                                let seq = withAnimation(.spring(response: 0.22, dampingFraction: 0.72)) {
                                    store.setMaterialStarOptimistic(
                                        canonicalKey: material.canonicalKey,
                                        starred: willStar
                                    )
                                }
                                if willStar {
                                    triggerLocalWave(origin: starOrigin, intensity: .subtle, preset: .yellow)
                                }
                                Task {
                                    await store.toggleMaterialStar(
                                        canonicalKey: material.canonicalKey,
                                        itemId: material.primaryItem.id,
                                        starred: willStar,
                                        seq: seq
                                    )
                                }
                            }
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("detailPopover")) } action: { rect in
                                let next = normalizedPoint(from: rect)
                                DispatchQueue.main.async {
                                    if abs(starOrigin.x - next.x) >= 0.005 || abs(starOrigin.y - next.y) >= 0.005 {
                                        starOrigin = next
                                    }
                                }
                            }
                            .transition(.scale(scale: 0.88).combined(with: .opacity))
                        }
                    }
                }
                .frame(width: 68, height: 32, alignment: .trailing)
            }
        }
        .padding(.leading, showsBackButton ? 10 : 14)
        .padding(.trailing, 10)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
            DispatchQueue.main.async {
                if h > 30 && abs(headerHeight - h) >= 1.0 {
                    headerHeight = h
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: hasEdits || saveFeedback != .idle)
    }

    private var detailScrollBody: some View {
        let overflows = contentHeight > 492

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                // 1. Status segmented control first
                LiquidGlassSegmentedControl(
                    selection: $status,
                    options: [
                        LiquidGlassSegmentedOption(
                            value: "active",
                            title: locale.text("有效"),
                            systemImage: "checkmark.circle.fill",
                            tintColor: .green
                        ),
                        LiquidGlassSegmentedOption(
                            value: "superseded",
                            title: locale.text("过时"),
                            systemImage: "exclamationmark.triangle.fill",
                            tintColor: .contextsOutdatedYellow
                        ),
                        LiquidGlassSegmentedOption(
                            value: "incorrect",
                            title: locale.text("有误"),
                            systemImage: "xmark.octagon.fill",
                            tintColor: .red
                        ),
                    ]
                )

                // 2. Meaningful content / verbatim excerpt (flat editorial block)
                if !excerptText.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(locale.text(isVerbatimKind ? "原话摘录" : "内容摘录"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)

                        Text(verbatim: excerptText)
                            .font(.callout)
                            .foregroundStyle(.primary)
                            .lineSpacing(3.5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)

                    Divider()
                        .opacity(0.28)
                        .padding(.horizontal, 4)
                }

                // 3. Notes + Divider + two-column project checklist
                VStack(alignment: .leading, spacing: 10) {
                    Text(locale.text("备注"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 4)

                    TextEditor(text: $note)
                        .font(.body)
                        .menuBarGlassEditor(minHeight: 74)

                    Divider()
                        .opacity(0.32)
                        .padding(.horizontal, 4)

                    Text(locale.text("关联项目"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 4)

                    LinkedProjectsChecklist(
                        tasks: activeTasks,
                        selectedTaskIds: $selectedTaskIds
                    )
                }
                .padding(.vertical, 2)

                // 4. Revision history (flat editorial block)
                if !material.revisions.isEmpty {
                    Divider()
                        .opacity(0.28)
                        .padding(.horizontal, 4)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(locale.text("修改记录"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        ForEach(Array(material.revisions.prefix(3).enumerated()), id: \.offset) { _, rev in
                            revisionHistoryRow(rev)
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Divider()
                    .opacity(0.32)
                    .padding(.horizontal, 4)

                // 5. Bottom block: Path + 3 Liquid Glass capsule action buttons
                VStack(alignment: .leading, spacing: 9) {
                    if !material.primaryItem.path.isEmpty {
                        let tildePath = (material.primaryItem.path as NSString).abbreviatingWithTildeInPath
                        Text(verbatim: tildePath)
                            .font(.footnote.monospaced())
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .truncationMode(.head)
                            .textSelection(.enabled)
                            .padding(.horizontal, 4)
                    }

                    if !material.exists {
                        Text(locale.text("原件已从磁盘删除"))
                            .font(.callout)
                            .foregroundStyle(.red)
                            .padding(.horizontal, 4)
                    }

                    GlassEffectContainer(spacing: 8) {
                        HStack(spacing: 8) {
                            if !material.primaryItem.path.isEmpty, material.exists, material.kind != "paste" {
                                Button {
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: material.primaryItem.path)])
                                } label: {
                                    Label(locale.text("访达"), systemImage: AppSymbols.folder)
                                        .font(.callout.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .frame(maxWidth: .infinity)
                                        .menuBarGlassCapsule()
                                }
                                .buttonStyle(NoFlashButtonStyle())

                                Button {
                                    NSWorkspace.shared.open(URL(filePath: material.primaryItem.path))
                                } label: {
                                    Label(locale.text("打开"), systemImage: "arrow.up.forward.app")
                                        .font(.callout.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .frame(maxWidth: .infinity)
                                        .menuBarGlassCapsule()
                                }
                                .buttonStyle(NoFlashButtonStyle())
                            }

                            Button {
                                MenuBarState.resignTextFocus()
                                eraseHeight = contentHeight
                                withAnimation(.easeInOut(duration: 0.22)) {
                                    eraseCompleted = false
                                    showRemoveFlow = true
                                }
                            } label: {
                                Label(locale.text("移除"), systemImage: AppSymbols.erase)
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .frame(maxWidth: .infinity)
                                    .menuBarGlassCapsule()
                            }
                            .buttonStyle(NoFlashButtonStyle())
                        }
                    }
                }
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.top, 54)
            .padding(.bottom, 12)
            .nativeScrollEdgeFeather(
                enabled: overflows,
                topClearHeight: 48,
                topFeather: 32,
                bottomClearHeight: 0,
                bottomFeather: 30
            )
            .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
                let total = h
                DispatchQueue.main.async {
                    if h > 80 && abs(contentHeight - total) >= 1.5 {
                        contentHeight = total
                    }
                }
            }
        }
        .scrollIndicators(.never)
        .scrollDisabled(!overflows)
        .overlay(alignment: .top) {
            headerBar
        }
    }

    @ViewBuilder
    private func revisionHistoryRow(_ rev: MaterialRevision) -> some View {
        let timeLabel = ContextDateFormatter.relativeDateTime(for: rev.at, locale: locale)
        let statusSpec = revisionStatusSpec(for: rev.action)

        VStack(alignment: .leading, spacing: 2) {
            if let statusSpec, rev.action.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("状态改为") {
                HStack(spacing: 4) {
                    Text(verbatim: "\(timeLabel) · \(locale.text("状态改为"))")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                    Image(systemName: statusSpec.symbol)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(statusSpec.color)
                    Text(locale.text(statusSpec.labelKey))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(statusSpec.color)
                }
            } else {
                Text(verbatim: "\(timeLabel) · \(locale.localizeBackendAction(rev.action))")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
            }

            if !rev.note.isEmpty {
                Text(verbatim: rev.note)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
            }
        }
    }

    private func revisionStatusSpec(for action: String) -> (symbol: String, color: Color, labelKey: String)? {
        if action.contains("有效") {
            return ("checkmark.circle.fill", .green, "有效")
        }
        if action.contains("过时") {
            return ("exclamationmark.triangle.fill", .contextsOutdatedYellow, "过时")
        }
        if action.contains("有误") {
            return ("xmark.octagon.fill", .red, "有误")
        }
        return nil
    }

    private func normalizedPoint(from frame: CGRect) -> CGPoint {
        CGPoint(
            x: detailSize.width > 1 ? min(max(frame.midX / detailSize.width, 0.06), 0.94) : 0.5,
            y: detailSize.height > 1 ? min(max(frame.midY / detailSize.height, 0.06), 0.94) : 0.5
        )
    }

    private func triggerLocalWave(
        origin: CGPoint,
        intensity: ShockwaveIntensity = .subtle,
        preset: ShockwavePreset
    ) {
        let event = ShockwaveEvent(
            normalizedOrigin: origin,
            intensity: intensity,
            waveKind: .center,
            presetOverride: preset
        )
        localShockwave = event
        shockwaveResetTask?.cancel()
        shockwaveResetTask = Task { @MainActor in
            let delayMs = Int((intensity.duration + 0.25) * 1000)
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, localShockwave?.id == event.id else { return }
            localShockwave = nil
        }
    }

    private func saveChanges() {
        MenuBarState.resignTextFocus()
        saveFeedbackTask?.cancel()
        saveFeedback = .saving
        let session = state.toastSession
        let orderedIds = activeTasks.map(\.id).filter { selectedTaskIds.contains($0) }
        Task {
            let ok = await store.updateMaterial(
                canonicalKey: material.canonicalKey,
                scope: material.primaryScopeId,
                itemId: material.primaryItem.id,
                taskIds: orderedIds,
                status: status,
                note: note
            )
            if ok {
                withAnimation(.spring(duration: 0.22, bounce: 0.2)) {
                    saveFeedback = .confirmed
                }
                triggerLocalWave(origin: saveOrigin, intensity: .subtle, preset: .green)
                saveFeedbackTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(2000))
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.35)) {
                        saveFeedback = .idle
                    }
                }
            } else {
                saveFeedback = .idle
                if state.toastSession == session {
                    state.showToast(String(format: locale.text("%@失败"), locale.text("保存变更")), isError: true)
                }
            }
        }
    }
}

struct DecisionListPopoverView: View {
    @Environment(\.locale) private var locale
    let task: ContextTask
    let store: ContextsStore
    @Bindable var state: MenuBarState
    let resize: @MainActor (CGFloat) -> Void

    @State private var history = false
    @State private var selectedID: String?
    @State private var scrollID: String?

    static func listHeight(for task: ContextTask) -> CGFloat {
        let count = task.activeMemoryCount > 0 ? task.activeMemoryCount : task.memories.count
        return listHeight(count: count, hasTabs: task.activeMemoryCount > 0 && task.memories.count > count)
    }

    private static func listHeight(count: Int, hasTabs: Bool) -> CGFloat {
        min(432, max(154, CGFloat((hasTabs ? 100 : 58) + count * 56)))
    }

    var body: some View {
        let current = task.currentDecisions()
        let currentLabel = current.contains { $0.reviewReason != nil } ? "判断 %lld 条" : "现行 %lld 条"
        let previous = task.memories.filter { !$0.isActive }
        let showHistory = current.isEmpty || (history && !previous.isEmpty)
        let rows = showHistory ? previous : current
        let selected = rows.first { $0.id == selectedID }
        let hasTabs = !current.isEmpty && !previous.isEmpty
        let height = Self.listHeight(count: rows.count, hasTabs: hasTabs)

        PopoverPushContainer(showingDetail: selected != nil) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(locale.text("关键判断"))
                        .font(.headline)
                    Spacer()
                    if task.needsDecisionReview && !task.workspacePath.isEmpty {
                        Button(locale.text("精简判断")) { state.presentPopover(.workspaceHealth) }
                            .buttonStyle(.borderless)
                    }
                }
                if hasTabs {
                    LiquidGlassSegmentedControl(
                        selection: $history,
                        options: [
                            .init(value: false, title: String(format: locale.text(currentLabel), current.count)),
                            .init(value: true, title: String(format: locale.text("历史 %lld 条"), previous.count)),
                        ]
                    )
                    .onChange(of: history) { scrollID = nil }
                }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { memory in
                            row(memory)
                            if memory.id != rows.last?.id { Divider() }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollPosition(id: $scrollID, anchor: .top)
            }
            .padding(14)
            .onChange(of: height, initial: true) { _, next in resize(next) }
        } detail: {
            if let selected {
                DecisionMemoryPopoverView(
                    task: task, memory: selected,
                    anchorItem: selected.sourceAnchor.flatMap { anchor in task.items.first { $0.id == anchor.itemId } },
                    store: store, state: state, onIdealHeightChange: resize,
                    onBack: { selectedID = nil }
                )
                .id(selected.id)
            }
        }
        .frame(width: 368, alignment: .top)
    }

    private func row(_ memory: MemoryItem) -> some View {
        HStack(spacing: 8) {
            Button {
                selectedID = memory.id
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: memory.decisionTitle)
                        .font(.callout.weight(.medium))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        if !memory.isActive {
                            Text(locale.text(memory.isSuperseded ? "已替代" : "已归档"))
                        } else if memory.reviewReason != nil {
                            Text(locale.text("待复核")).fontWeight(.semibold)
                        }
                        Text(verbatim: ContextDateFormatter.relativeDateTime(for: memory.createdAt, locale: locale))
                    }
                    .font(.footnote.monospacedDigit())
                }
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 9)
                .contentShape(.rect)
            }
            .buttonStyle(NoFlashButtonStyle())

            if memory.isActive {
                let hint = locale.text(memory.pinned ? "取消置顶" : "置顶并保护此判断，整理时保留")
                Button {
                    Task {
                        await store.updateMemory(scope: task.id, memoryId: memory.id, payload: ["pinned": !memory.pinned])
                    }
                } label: {
                    Image(systemName: memory.pinned ? "pin.fill" : "pin")
                        .foregroundStyle(memory.pinned ? Color.contextsAccentText : .primary)
                        .frame(width: 28, height: 28)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .help(hint)
                .accessibilityLabel(Text(verbatim: hint))
            }
        }
    }
}

struct DecisionMemoryPopoverView: View {
    @Environment(\.locale) private var locale
    let task: ContextTask
    let memory: MemoryItem
    let anchorItem: ContextItem?
    let store: ContextsStore
    @Bindable var state: MenuBarState
    var onIdealHeightChange: ((CGFloat) -> Void)? = nil

    var onBack: (() -> Void)? = nil

    @State private var selectedMaterialKey: String?
    @State private var lastMaterial: UnifiedMaterial?
    @State private var rootHeight: CGFloat = 240
    @State private var detailHeight: CGFloat = 430
    @State private var headerHeight: CGFloat = 46
    @State private var bottomBarHeight: CGFloat = 50
    @State private var dismissing = false
    @State private var popoverSize = CGSize(width: 368, height: 240)
    @State private var dismissButtonOrigin = CGPoint(x: 0.84, y: 0.88)
    @State private var localShockwave: ShockwaveEvent?
    @State private var shockwaveResetTask: Task<Void, Never>?

    private var activeDetailMaterial: UnifiedMaterial? {
        guard let key = selectedMaterialKey else { return lastMaterial }
        return store.materialsByKey[key] ?? lastMaterial
    }

    private var activeHeight: CGFloat {
        selectedMaterialKey != nil ? detailHeight : min(max(ceil(rootHeight), 180), 420)
    }

    var body: some View {
        let overflows = rootHeight > 420

        PopoverPushContainer(showingDetail: selectedMaterialKey != nil) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 7) {
                        if memory.isActive, let message = memory.reviewMessage {
                            Label(locale.text(message), systemImage: "exclamationmark.circle")
                                .font(.callout.weight(.medium))
                        } else if memory.isActive, memory.sourceAnchor == nil {
                            Text(locale.text("未附原文")).font(.footnote)
                        }
                        let title = memory.decisionTitle
                        if title != memory.content.trimmingCharacters(in: .whitespacesAndNewlines) {
                            Text(verbatim: title)
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
                        }
                        Text(verbatim: memory.content)
                            .font(.body)
                            .lineSpacing(3.5)
                    }
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)

                    if let anchor = memory.sourceAnchor, !anchor.quote.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Divider()
                                .opacity(0.28)
                                .padding(.horizontal, 4)

                            VStack(alignment: .leading, spacing: 6) {
                                Text(locale.text("来源摘录"))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(verbatim: anchor.quote)
                                    .font(.callout)
                                    .foregroundStyle(.primary)
                                    .lineSpacing(3)
                                    .textSelection(.enabled)
                            }
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 48)
                .padding(.bottom, bottomBarHeight + 6)
                .nativeScrollEdgeFeather(
                    enabled: overflows,
                    topClearHeight: 44,
                    topFeather: 32,
                    bottomClearHeight: max(0, bottomBarHeight - 2),
                    bottomFeather: 28
                )
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
                    let total = h
                    DispatchQueue.main.async {
                        if h > 60 && abs(rootHeight - total) >= 1.5 {
                            rootHeight = total
                        }
                    }
                }
            }
            .scrollIndicators(.never)
            .scrollDisabled(!overflows)
            .overlay(alignment: .top) {
                decisionHeaderBar
            }
            .overlay(alignment: .bottom) {
                decisionBottomBar
            }
            .frame(width: 368)
            .frame(maxHeight: .infinity, alignment: .top)
        } detail: {
            if let mat = activeDetailMaterial {
                MaterialDetailPopoverView(
                    material: mat,
                    store: store,
                    state: state,
                    onIdealHeightChange: { h in
                        DispatchQueue.main.async {
                            if abs(detailHeight - h) >= 1.5 {
                                detailHeight = h
                            }
                        }
                    },
                    onBack: {
                        MenuBarState.resignTextFocus()
                        selectedMaterialKey = nil
                    }
                )
            }
        }
        .frame(
            width: 368,
            height: onIdealHeightChange == nil ? activeHeight : nil,
            alignment: .top
        )
        .frame(maxHeight: onIdealHeightChange == nil ? activeHeight : .infinity, alignment: .top)
        .coordinateSpace(name: "decisionPopover")
        .onGeometryChange(for: CGSize.self) { $0.size } action: { next in
            DispatchQueue.main.async {
                if abs(popoverSize.width - next.width) >= 1 || abs(popoverSize.height - next.height) >= 1 {
                    popoverSize = next
                }
            }
        }
        .shockwaveGlow(
            event: localShockwave,
            cornerRadius: 20,
            clipsToCorners: true,
            surfaceBackgroundColor: .clear
        )
        .onAppear {
            DispatchQueue.main.async {
                onIdealHeightChange?(activeHeight)
            }
        }
        .onDisappear {
            shockwaveResetTask?.cancel()
            shockwaveResetTask = nil
        }
        .onChange(of: activeHeight) { _, next in
            DispatchQueue.main.async {
                onIdealHeightChange?(next)
            }
        }
    }

    private var decisionHeaderBar: some View {
        HStack(spacing: 6) {
            if let onBack {
                LiquidGlassCircleIconButton(systemImage: "chevron.left", fontSize: 12, diameter: 26, action: onBack)
                    .accessibilityLabel(Text(locale.text("返回")))
            } else {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(.primary)
            }
            Text(locale.text(memory.isActive ? "关键判断" : (memory.isSuperseded ? "已替代" : "已归档")))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
            Spacer()
            if !memory.createdAt.isEmpty {
                Text(verbatim: ContextDateFormatter.relativeDateTime(for: memory.createdAt, locale: locale))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.primary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
            DispatchQueue.main.async {
                if h > 28 && abs(headerHeight - h) >= 1.0 {
                    headerHeight = h
                }
            }
        }
    }

    private var decisionBottomBar: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                if memory.sourceAnchor != nil,
                   let anchorItem,
                   let mat = store.materialsByKey[anchorItem.resolvedCanonicalKey] {
                    Button {
                        MenuBarState.resignTextFocus()
                        detailHeight = activeHeight
                        lastMaterial = mat
                        selectedMaterialKey = mat.canonicalKey
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.right.circle")
                                .font(.callout.weight(.medium))
                            Text(verbatim: anchorItem.title)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .foregroundStyle(.primary)
                        .menuBarGlassCapsule()
                    }
                    .buttonStyle(NoFlashButtonStyle())
                }

                Spacer(minLength: 8)

                if memory.isActive {
                    Button {
                        dismissDecision()
                    } label: {
                        HStack(spacing: 5) {
                            if dismissing {
                                SparkleLoadingView(size: 13)
                            } else {
                                Image(systemName: "hand.thumbsdown")
                                    .font(.callout.weight(.medium))
                            }
                            Text(locale.text("不采纳"))
                                .font(.callout.weight(.medium))
                        }
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: true, vertical: false)
                        .menuBarGlassCapsule()
                    }
                    .buttonStyle(NoFlashButtonStyle())
                    .disabled(dismissing)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("decisionPopover")) } action: { rect in
                        let next = normalizedPoint(from: rect)
                        DispatchQueue.main.async {
                            if abs(dismissButtonOrigin.x - next.x) >= 0.005 || abs(dismissButtonOrigin.y - next.y) >= 0.005 {
                                dismissButtonOrigin = next
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 12)
        }
        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
            DispatchQueue.main.async {
                if h > 30 && abs(bottomBarHeight - h) >= 1.0 {
                    bottomBarHeight = h
                }
            }
        }
    }

    private func normalizedPoint(from frame: CGRect) -> CGPoint {
        CGPoint(
            x: popoverSize.width > 1 ? min(max(frame.midX / popoverSize.width, 0.06), 0.94) : 0.84,
            y: popoverSize.height > 1 ? min(max(frame.midY / popoverSize.height, 0.06), 0.94) : 0.88
        )
    }

    private func triggerLocalWave(
        origin: CGPoint,
        intensity: ShockwaveIntensity = .subtle,
        preset: ShockwavePreset = .white
    ) {
        let event = ShockwaveEvent(
            normalizedOrigin: origin,
            intensity: intensity,
            waveKind: .center,
            presetOverride: preset
        )
        localShockwave = event
        shockwaveResetTask?.cancel()
        shockwaveResetTask = Task { @MainActor in
            let delayMs = Int((intensity.duration + 0.25) * 1000)
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, localShockwave?.id == event.id else { return }
            localShockwave = nil
        }
    }

    private func dismissDecision() {
        guard !dismissing else { return }
        dismissing = true
        let session = state.toastSession
        let target = state.activePopover
        MenuBarState.resignTextFocus()
        triggerLocalWave(origin: dismissButtonOrigin, intensity: .subtle, preset: .white)
        Task {
            defer { dismissing = false }
            let removed = await store.dismissMemory(scope: task.id, memoryId: memory.id)
            guard session == state.toastSession else { return }
            if !removed {
                state.showToast(locale.text("未能移除判断，请重试"), isError: true)
            } else if state.activePopover == target {
                state.presentPopover(nil)
            }
        }
    }
}

private struct MaterialListRowView: View {
    @Environment(\.locale) private var locale
    let material: UnifiedMaterial
    let currentFilter: MaterialCategoryFilter
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 9) {
                ItemKindBadge(item: material.primaryItem)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(verbatim: material.title)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if material.isCoedited {
                            Text(locale.text("共编"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Color.contextsActionBlue, in: .capsule)
                        }
                    }
                    HStack(spacing: 4) {
                        if !material.isCoedited && material.authorOrigin == "ai" && currentFilter == .all {
                            Image(systemName: "sparkles")
                                .font(.caption2)
                                .foregroundStyle(.primary)
                        }
                        Text(verbatim: material.folderLabel)
                            .font(.footnote)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer()
                if material.status != "active" {
                    let isError = material.status == "incorrect"
                    HStack(spacing: 3) {
                        Image(systemName: isError ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                            .font(.caption2.weight(.semibold))
                        Text(locale.text(material.statusDisplayKey))
                            .font(.footnote)
                    }
                    .foregroundStyle(isError ? Color.red : Color.contextsOutdatedYellow)
                }
                Image(systemName: "chevron.right")
                    .font(.footnote)
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .menuBarCard(cornerRadius: 10, isHovered: isHovered, isInteractive: true)
            .contentShape(.rect(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(NoFlashButtonStyle())
        .onHover { inside in
            isHovered = inside
        }
    }
}

struct MaterialsListPopoverView: View {
    @Environment(\.locale) private var locale
    let currentTask: ContextTask?
    let store: ContextsStore
    @Bindable var state: MenuBarState
    let focusSearch: Bool
    var onIdealHeightChange: ((CGFloat) -> Void)? = nil

    @FocusState private var searchFocused: Bool
    @State private var selectedMaterialKey: String?
    @State private var lastMaterial: UnifiedMaterial?
    @State private var measuredAllHeight: CGFloat? = nil
    @State private var filteredContentHeight: CGFloat = 0
    @State private var headerHeight: CGFloat = 130
    @State private var detailHeight: CGFloat = 430

    private var activeDetailMaterial: UnifiedMaterial? {
        guard let key = selectedMaterialKey else { return lastMaterial }
        return store.materialsByKey[key] ?? lastMaterial
    }

    // Search takes focus as the popover opens. Use the same viewport before
    // and after presentation, without animating intermediate row measurements.
    static func searchHeight(for task: ContextTask?) -> CGFloat {
        let rows = task?.nonSessionItems ?? []
        let header: CGFloat = rows.contains { $0.status == "incorrect" || $0.status == "superseded" } ? 148 : 130
        return min(468, header + max(166, 12 + CGFloat(rows.count) * 52))
    }

    private func resolvedRootHeight(scopedCount: Int) -> CGFloat {
        if focusSearch { return Self.searchHeight(for: currentTask) }
        let minHeight = ceil(headerHeight + (state.materialFilter == .ai ? 166 : 132))
        guard scopedCount > 0 else { return minHeight }
        let fallback = headerHeight + 16 + CGFloat(scopedCount) * 52
        return min(max(ceil(measuredAllHeight ?? fallback), minHeight), 468)
    }

    private var scopedMaterials: [UnifiedMaterial] {
        guard let currentTask else {
            return store.allMaterials
        }
        return store.allMaterials.filter { $0.linkedTaskIds.contains(currentTask.id) }
    }

    private var outdatedCount: Int {
        scopedMaterials.count { $0.status == "superseded" }
    }

    private var incorrectCount: Int {
        scopedMaterials.count { $0.status == "incorrect" }
    }

    private var hasStatusSummaryLine: Bool {
        outdatedCount > 0 || incorrectCount > 0
    }

    private var filtered: [UnifiedMaterial] {
        let query = state.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let ftsIds = Set(store.searchHits.map(\.itemId).filter { !$0.isEmpty })

        let matched = scopedMaterials.filter { mat in
            let categoryMatch: Bool = switch state.materialFilter {
            case .all: true
            case .starred: mat.starred
            case .human: mat.authorOrigin == "human" || mat.authorOrigin == "coedited"
            case .ai: mat.authorOrigin == "ai" || mat.authorOrigin == "coedited"
            }
            guard categoryMatch else { return false }

            guard !query.isEmpty else { return true }
            if mat.matches(query: query, kindFilter: "全部") {
                return true
            }
            return mat.itemIdsByScope.values.contains { ftsIds.contains($0) }
        }

        return matched.sorted { a, b in
            switch state.materialSortMode {
            case .recentActivity:
                if a.latestActivityAt != b.latestActivityAt { return a.latestActivityAt > b.latestActivityAt }
                return a.title.localizedStandardCompare(b.title) == .orderedAscending
            case .createdTime:
                if a.effectiveCreatedAt != b.effectiveCreatedAt { return a.effectiveCreatedAt > b.effectiveCreatedAt }
                return a.title.localizedStandardCompare(b.title) == .orderedAscending
            }
        }
    }

    var body: some View {
        let items = filtered
        let currentRootHeight = resolvedRootHeight(scopedCount: scopedMaterials.count)
        let activeHeight = selectedMaterialKey != nil ? detailHeight : currentRootHeight
        let overflows = !items.isEmpty && filteredContentHeight > currentRootHeight
        let isUnfilteredAll = state.materialFilter == .all && state.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let emptyAreaHeight = max(108, currentRootHeight - headerHeight - 16)

        PopoverPushContainer(showingDetail: selectedMaterialKey != nil) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    if items.isEmpty {
                        EmptyPlaceholderView(
                            systemImage: "questionmark.text.page",
                            title: locale.text("没有匹配资料"),
                            subtitle: state.materialFilter == .ai
                                ? locale.text("根据会话中的写入记录、文件时间和作者信息判断。接手的项目可能缺少早期记录，筛选结果可能不准确。")
                                : ""
                        )
                            .frame(maxWidth: .infinity, minHeight: emptyAreaHeight, maxHeight: emptyAreaHeight, alignment: .center)
                    } else {
                        LazyVStack(spacing: 4) {
                            ForEach(items) { mat in
                                MaterialListRowView(
                                    material: mat,
                                    currentFilter: state.materialFilter
                                ) {
                                    searchFocused = false
                                    MenuBarState.resignTextFocus()
                                    detailHeight = min(max(ceil(currentRootHeight), 260), 492)
                                    lastMaterial = mat
                                    selectedMaterialKey = mat.canonicalKey
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, headerHeight + 4)
                .padding(.bottom, 12)
                .nativeScrollEdgeFeather(
                    enabled: overflows,
                    topClearHeight: headerHeight,
                    topFeather: 32,
                    bottomClearHeight: 0,
                    bottomFeather: 30
                )
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
                    let total = h
                    DispatchQueue.main.async {
                        if h > headerHeight && abs(filteredContentHeight - total) >= 1.5 {
                            filteredContentHeight = total
                        }
                        if !focusSearch && isUnfilteredAll && !items.isEmpty && h > headerHeight + 20 {
                            if abs((measuredAllHeight ?? 0) - total) >= 1.5 {
                                measuredAllHeight = total
                            }
                        }
                    }
                }
            }
            .onChange(of: currentTask?.id) { _, _ in
                measuredAllHeight = nil
            }
            .onChange(of: scopedMaterials.count) { _, _ in
                if isUnfilteredAll {
                    measuredAllHeight = nil
                }
            }
            .scrollIndicators(.never)
            .scrollDisabled(!overflows)
            .overlay(alignment: .top) {
                listHeaderBar
            }
            .frame(width: 368)
            .frame(maxHeight: .infinity, alignment: .top)
            .onAppear {
                if focusSearch { searchFocused = true }
            }
        } detail: {
            if let mat = activeDetailMaterial {
                MaterialDetailPopoverView(
                    material: mat,
                    store: store,
                    state: state,
                    onIdealHeightChange: { h in
                        DispatchQueue.main.async {
                            if abs(detailHeight - h) >= 1.5 {
                                detailHeight = h
                            }
                        }
                    },
                    onBack: {
                        MenuBarState.resignTextFocus()
                        selectedMaterialKey = nil
                    }
                )
            }
        }
        .frame(
            width: 368,
            height: onIdealHeightChange == nil ? activeHeight : nil,
            alignment: .top
        )
        .frame(maxHeight: onIdealHeightChange == nil ? activeHeight : .infinity, alignment: .top)
        .onAppear {
            DispatchQueue.main.async {
                onIdealHeightChange?(activeHeight)
            }
        }
        .onChange(of: activeHeight) { _, next in
            DispatchQueue.main.async {
                onIdealHeightChange?(next)
            }
        }
    }

    private var listHeaderBar: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(locale.text("资料与检索"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)

                    if outdatedCount > 0 || incorrectCount > 0 {
                        HStack(spacing: 10) {
                            if outdatedCount > 0 {
                                HStack(spacing: 3.5) {
                                    Image(systemName: "exclamationmark.triangle")
                                        .font(.caption2.weight(.medium))
                                    Text(String(format: locale.text("%lld 份过时"), outdatedCount))
                                        .font(.footnote)
                                }
                            }
                            if incorrectCount > 0 {
                                HStack(spacing: 3.5) {
                                    Image(systemName: "xmark.octagon")
                                        .font(.caption2.weight(.medium))
                                    Text(String(format: locale.text("%lld 份有误"), incorrectCount))
                                        .font(.footnote)
                                }
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                }
                .padding(.leading, 4)

                Spacer(minLength: 4)

                LiquidGlassSortMenuButton(
                    selection: $state.materialSortMode,
                    options: MaterialSortMode.allCases.map {
                        SortMenuOption(value: $0, title: locale.text($0.rawValue))
                    },
                    helpText: locale.text("排序方式")
                )
            }

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.callout)
                    .foregroundStyle(.primary)
                TextField(
                    "",
                    text: $state.searchText,
                    prompt: Text(locale.text("搜索资料与原话…")).foregroundStyle(.secondary)
                )
                .foregroundStyle(.primary)
                .focused($searchFocused)
                .onChange(of: state.searchText) { _, next in
                    store.runSearch(query: next)
                }
            }
            .menuBarGlassField(capsule: true)

            LiquidGlassSegmentedControl(
                selection: $state.materialFilter,
                options: MaterialCategoryFilter.allCases.map {
                    LiquidGlassSegmentedOption(value: $0, title: locale.text($0.rawValue))
                }
            )
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
            DispatchQueue.main.async {
                if h > 80 && abs(headerHeight - h) >= 1.0 {
                    headerHeight = h
                }
            }
        }
    }
}

private struct NeighborSharedGroup: Identifiable {
    let task: ContextTask
    let materials: [UnifiedMaterial]
    var id: String { task.id }
}

struct SharedProjectsPopoverView: View {
    @Environment(\.locale) private var locale
    let currentTask: ContextTask?
    let store: ContextsStore
    @Bindable var state: MenuBarState
    var onIdealHeightChange: ((CGFloat) -> Void)? = nil

    @State private var selectedMaterialKey: String?
    @State private var lastMaterial: UnifiedMaterial?
    @State private var hoveredId: String?
    @State private var rootHeight: CGFloat = 210
    @State private var headerHeight: CGFloat = 50
    @State private var detailHeight: CGFloat = 430

    private var activeTasks: [ContextTask] {
        store.snapshot?.tasks.filter { !$0.archived } ?? []
    }

    private var activeDetailMaterial: UnifiedMaterial? {
        guard let key = selectedMaterialKey else { return lastMaterial }
        return store.materialsByKey[key] ?? lastMaterial
    }

    private var neighborGroups: [NeighborSharedGroup] {
        guard let currentTask else { return [] }
        let sharedWithCurrent = store.allMaterials.filter {
            $0.linkedTaskIds.contains(currentTask.id) && $0.linkedTaskIds.count > 1
        }
        let groups: [NeighborSharedGroup] = activeTasks.compactMap { neighbor in
            guard neighbor.id != currentTask.id else { return nil }
            let mats = sharedWithCurrent.filter { $0.linkedTaskIds.contains(neighbor.id) }
            guard !mats.isEmpty else { return nil }
            return NeighborSharedGroup(task: neighbor, materials: mats)
        }
        return groups.sorted { a, b in
            switch state.sharedProjectSortMode {
            case .sharedCount:
                if a.materials.count != b.materials.count { return a.materials.count > b.materials.count }
                return store.latestActivityTimestamp(for: a.task) > store.latestActivityTimestamp(for: b.task)
            case .recentActivity:
                let actA = store.latestActivityTimestamp(for: a.task)
                let actB = store.latestActivityTimestamp(for: b.task)
                if actA != actB { return actA > actB }
                return a.materials.count > b.materials.count
            }
        }
    }

    var body: some View {
        let groups = neighborGroups
        let rootTargetHeight: CGFloat = groups.isEmpty ? 210 : min(max(ceil(rootHeight), 210), 440)
        let activeHeight = selectedMaterialKey != nil ? detailHeight : rootTargetHeight
        let overflows = !groups.isEmpty && rootHeight > 440

        PopoverPushContainer(showingDetail: selectedMaterialKey != nil) {
            ScrollView(.vertical, showsIndicators: false) {
                Group {
                    if groups.isEmpty {
                        EmptyPlaceholderView(
                            systemImage: "point.3.connected.trianglepath.dotted",
                            title: locale.text("暂无共享项目"),
                            subtitle: locale.text("当同一份资料同时关联多个项目时，这里会自动建立连接。")
                        )
                        .frame(maxWidth: .infinity, minHeight: 142, alignment: .center)
                    } else {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(Array(groups.enumerated()), id: \.element.id) { idx, group in
                                VStack(alignment: .leading, spacing: 6) {
                                    if idx > 0 {
                                        Divider().opacity(0.30)
                                    }

                                    let headerHover = hoveredId == "proj:\(group.task.id)"
                                    Button {
                                        state.selectedTaskId = group.task.id
                                        state.presentPopover(nil)
                                    } label: {
                                        HStack(spacing: 7) {
                                            Image(systemName: AppSymbols.folderOpen)
                                                .font(.system(size: 13))
                                                .foregroundStyle(.primary)
                                            Text(verbatim: group.task.title)
                                                .font(.callout.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Spacer()
                                            Text(String(format: locale.text("共享 %lld 份"), group.materials.count))
                                                .font(.footnote)
                                                .foregroundStyle(.primary)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .background(
                                            Color.primary.opacity(headerHover ? 0.09 : 0.045),
                                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        )
                                        .contentShape(.rect)
                                    }
                                    .buttonStyle(NoFlashButtonStyle())
                                    .onHover { inside in
                                        hoveredId = inside ? "proj:\(group.task.id)" : (hoveredId == "proj:\(group.task.id)" ? nil : hoveredId)
                                    }

                                    VStack(spacing: 5) {
                                        ForEach(group.materials) { mat in
                                            let rowKey = "\(group.task.id):\(mat.canonicalKey)"
                                            let rowHover = hoveredId == "mat:\(rowKey)"
                                            Button {
                                                MenuBarState.resignTextFocus()
                                                detailHeight = min(max(ceil(rootTargetHeight), 260), 492)
                                                lastMaterial = mat
                                                selectedMaterialKey = mat.canonicalKey
                                            } label: {
                                                HStack(spacing: 8) {
                                                    ItemKindBadge(item: mat.primaryItem)
                                                    Text(verbatim: mat.title)
                                                        .font(.callout)
                                                        .foregroundStyle(.primary)
                                                        .lineLimit(1)
                                                    Spacer()
                                                    Image(systemName: "chevron.right")
                                                        .font(.footnote)
                                                        .foregroundStyle(.primary)
                                                }
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 8)
                                                .menuBarCard(cornerRadius: 10, isHovered: rowHover, isInteractive: true)
                                                .contentShape(.rect(cornerRadius: 10, style: .continuous))
                                            }
                                            .buttonStyle(NoFlashButtonStyle())
                                            .onHover { inside in
                                                hoveredId = inside ? "mat:\(rowKey)" : (hoveredId == "mat:\(rowKey)" ? nil : hoveredId)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 54)
                .padding(.bottom, 14)
                .nativeScrollEdgeFeather(
                    enabled: overflows,
                    topClearHeight: 50,
                    topFeather: 32,
                    bottomClearHeight: 0,
                    bottomFeather: 30
                )
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
                    guard !groups.isEmpty else { return }
                    let total = h
                    DispatchQueue.main.async {
                        if h > 60 && abs(rootHeight - total) >= 1.5 {
                            rootHeight = total
                        }
                    }
                }
            }
            .scrollIndicators(.never)
            .scrollDisabled(!overflows)
            .overlay(alignment: .top) {
                sharedHeaderBar
            }
            .frame(width: 368)
            .frame(maxHeight: .infinity, alignment: .top)
        } detail: {
            if let mat = activeDetailMaterial {
                MaterialDetailPopoverView(
                    material: mat,
                    store: store,
                    state: state,
                    onIdealHeightChange: { h in
                        DispatchQueue.main.async {
                            if abs(detailHeight - h) >= 1.5 {
                                detailHeight = h
                            }
                        }
                    },
                    onBack: {
                        MenuBarState.resignTextFocus()
                        selectedMaterialKey = nil
                    }
                )
            }
        }
        .frame(
            width: 368,
            height: onIdealHeightChange == nil ? activeHeight : nil,
            alignment: .top
        )
        .frame(maxHeight: onIdealHeightChange == nil ? activeHeight : .infinity, alignment: .top)
        .onAppear {
            DispatchQueue.main.async {
                onIdealHeightChange?(activeHeight)
            }
        }
        .onChange(of: activeHeight) { _, next in
            DispatchQueue.main.async {
                onIdealHeightChange?(next)
            }
        }
    }

    private var sharedHeaderBar: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(locale.text("关联项目"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
                .padding(.leading, 4)

            Spacer(minLength: 4)

            LiquidGlassSortMenuButton(
                selection: $state.sharedProjectSortMode,
                options: SharedProjectSortMode.allCases.map {
                    SortMenuOption(value: $0, title: locale.text($0.rawValue))
                },
                helpText: locale.text("排序方式")
            )
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
            DispatchQueue.main.async {
                if h > 30 && abs(headerHeight - h) >= 1.0 {
                    headerHeight = h
                }
            }
        }
    }
}

struct ProjectHistoryPopoverView: View {
    private enum ShiftKind {
        case goalMemory(MemoryItem, replacement: MemoryItem?)
        case planMaterial(ContextItem)
    }

    private struct DirectionShiftEntry: Identifiable {
        let id: String
        let kind: ShiftKind
        let at: String
        let title: String
        let detail: String
        let targetMaterial: UnifiedMaterial?
    }

    @Environment(\.locale) private var locale
    let task: ContextTask
    let store: ContextsStore
    @Bindable var state: MenuBarState
    var onIdealHeightChange: ((CGFloat) -> Void)? = nil

    @State private var selectedMaterialKey: String?
    @State private var lastMaterial: UnifiedMaterial?
    @State private var hoveredRowId: String?
    @State private var rootHeight: CGFloat = 210
    @State private var headerHeight: CGFloat = 46
    @State private var detailHeight: CGFloat = 430

    private var activeDetailMaterial: UnifiedMaterial? {
        guard let key = selectedMaterialKey else { return lastMaterial }
        return store.materialsByKey[key] ?? lastMaterial
    }

    private var currentDirectionLine: String? {
        let mapGoal = task.currentSummary
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        if let mapGoal { return mapGoal }
        return (task.workspaceMap?.background ?? "")
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    private var directionShifts: [DirectionShiftEntry] {
        var entries: [DirectionShiftEntry] = []

        // 1. Superseded goal/strategy memories -> show original direction vs new replacement
        for mem in task.memories where mem.isSuperseded {
            let replacement = task.memories.first { $0.id == mem.supersededById }
            let anchorItem = mem.sourceAnchor.flatMap { anc in task.items.first { $0.id == anc.itemId } }
            let mat = anchorItem.flatMap { store.materialsByKey[$0.resolvedCanonicalKey] }
            entries.append(
                DirectionShiftEntry(
                    id: "mem-shift:\(mem.id)",
                    kind: .goalMemory(mem, replacement: replacement),
                    at: mem.createdAt,
                    title: mem.content,
                    detail: replacement?.content ?? "",
                    targetMaterial: mat
                )
            )
        }

        // 2. Superseded plans/directions on project items
        for item in task.nonSessionItems where item.status == "superseded" {
            let latestRev = (item.revisions ?? []).first(where: { $0.status == "superseded" }) ?? item.revisions?.first
            let note = (item.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackDetail = (latestRev?.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            entries.append(
                DirectionShiftEntry(
                    id: "item-shift:\(item.id)",
                    kind: .planMaterial(item),
                    at: latestRev?.at ?? item.addedAt,
                    title: item.title,
                    detail: note.isEmpty ? fallbackDetail : note,
                    targetMaterial: store.materialsByKey[item.resolvedCanonicalKey]
                )
            )
        }

        return entries.sorted { $0.at > $1.at }
    }

    private var resolvedTimelineItems: [ProjectMapPresentation.Milestone] {
        let parsed = (task.workspaceMap?.resolvedMilestones ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !parsed.isEmpty {
            return parsed.enumerated().map { index, line in
                ProjectMapPresentation.Milestone(id: "parsed:\(index):\(line.prefix(24))", text: line)
            }
        }

        var raw: [(dateLabel: String?, text: String)] = []
        let startStamp = task.effectiveCreatedAt
        if !startStamp.isEmpty {
            raw.append((
                ContextDateFormatter.dayLabel(for: startStamp, locale: locale),
                locale.text("项目建立并接入工作区")
            ))
        }
        let activeMemories = task.memories.filter(\.isActive)
        if !activeMemories.isEmpty {
            let latestMem = activeMemories.map(\.createdAt).max() ?? task.updatedAt
            raw.append((
                ContextDateFormatter.dayLabel(for: latestMem, locale: locale),
                String(format: locale.text("沉淀 %lld 条关键判断"), activeMemories.count)
            ))
        }
        if let outcome = store.lastOrganizeOutcomeByTaskId[task.id] {
            raw.append((
                ContextDateFormatter.dayLabel(for: ISO8601DateFormatter().string(from: outcome.completedAt), locale: locale),
                String(format: locale.text("由 %@ 完成工作区整理"), outcome.agentName)
            ))
        } else {
            let syncStamp = task.lastCollectedAt.isEmpty ? task.updatedAt : task.lastCollectedAt
            if !syncStamp.isEmpty, !task.nonSessionItems.isEmpty {
                raw.append((
                    ContextDateFormatter.dayLabel(for: syncStamp, locale: locale),
                    String(format: locale.text("已索引 %lld 份工作区资料"), task.nonSessionItems.count)
                ))
            }
        }
        return raw.enumerated().map { index, item in
            ProjectMapPresentation.Milestone(id: "synth:\(index)", date: item.dateLabel, text: item.text)
        }
    }

    var body: some View {
        let shifts = directionShifts
        let steps = ProjectMapPresentation.steps(task.workspaceMap?.nextSteps ?? "")
        let milestones = resolvedTimelineItems
        let rootTargetHeight: CGFloat = min(max(ceil(rootHeight), 210), 440)
        let activeHeight = selectedMaterialKey != nil ? detailHeight : rootTargetHeight
        let overflows = rootHeight > 440

        PopoverPushContainer(showingDetail: selectedMaterialKey != nil) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. Goal Shifts (no redundant repetition of primary goal unless shifted)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Text(locale.text("目标变更"))
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.primary)
                            Spacer(minLength: 4)
                            if shifts.isEmpty {
                                Text(locale.text("无（沿初始目标推进）"))
                                    .font(.footnote)
                                    .foregroundStyle(.primary)
                            }
                        }
                        .padding(.horizontal, 4)

                        if !shifts.isEmpty {
                            VStack(spacing: 8) {
                                ForEach(Array(shifts.enumerated()), id: \.element.id) { idx, entry in
                                    if idx > 0 && entry.targetMaterial == nil && shifts[idx - 1].targetMaterial == nil {
                                        MenuBarHairlineDivider()
                                            .padding(.horizontal, 4)
                                    }
                                    directionShiftRow(entry, defaultDetailHeight: min(max(ceil(rootTargetHeight), 260), 492))
                                }
                            }
                        }
                    }

                    MenuBarHairlineDivider()
                        .padding(.horizontal, 4)

                    VStack(alignment: .leading, spacing: 12) {
                        Text(locale.text("项目历程"))
                            .font(.callout.weight(.semibold))
                        ProjectTimelineView(milestones: milestones)
                    }
                    .padding(.horizontal, 4)

                    MenuBarHairlineDivider()
                        .padding(.horizontal, 4)

                    VStack(alignment: .leading, spacing: 10) {
                        Text(locale.text("下一步"))
                            .font(.callout.weight(.semibold))

                        if steps.isEmpty {
                            Text(locale.text("暂未记录下一步动作"))
                                .font(.footnote)
                                .foregroundStyle(.primary)
                        } else {
                            ForEach(steps.enumerated(), id: \.offset) { index, step in
                                HStack(alignment: .firstTextBaseline, spacing: 7) {
                                    Group {
                                        if step.completed {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(Color.accentColor)
                                        } else {
                                            Text(verbatim: "\(index + 1).")
                                                .font(.footnote.monospacedDigit())
                                                .foregroundStyle(.primary)
                                        }
                                    }
                                    .frame(width: 14)
                                    Text(verbatim: step.text)
                                        .font(.callout)
                                        .foregroundStyle(.primary)
                                        .lineSpacing(2.5)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                }
                .padding(.horizontal, 10)
                .padding(.top, 48)
                .padding(.bottom, 14)
                .nativeScrollEdgeFeather(
                    enabled: overflows,
                    topClearHeight: 44,
                    topFeather: 32,
                    bottomClearHeight: 0,
                    bottomFeather: 30
                )
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
                    let total = h
                    DispatchQueue.main.async {
                        if h > 60 && abs(rootHeight - total) >= 1.5 {
                            rootHeight = total
                        }
                    }
                }
            }
            .scrollIndicators(.never)
            .scrollDisabled(!overflows)
            .overlay(alignment: .top) {
                headerBar
            }
            .frame(width: 368)
            .frame(maxHeight: .infinity, alignment: .top)
        } detail: {
            if let mat = activeDetailMaterial {
                MaterialDetailPopoverView(
                    material: mat,
                    store: store,
                    state: state,
                    onIdealHeightChange: { h in
                        DispatchQueue.main.async {
                            if abs(detailHeight - h) >= 1.5 {
                                detailHeight = h
                            }
                        }
                    },
                    onBack: {
                        MenuBarState.resignTextFocus()
                        selectedMaterialKey = nil
                    }
                )
            }
        }
        .frame(
            width: 368,
            height: onIdealHeightChange == nil ? activeHeight : nil,
            alignment: .top
        )
        .frame(maxHeight: onIdealHeightChange == nil ? activeHeight : .infinity, alignment: .top)
        .onAppear {
            DispatchQueue.main.async {
                onIdealHeightChange?(activeHeight)
            }
        }
        .onChange(of: activeHeight) { _, next in
            DispatchQueue.main.async {
                onIdealHeightChange?(next)
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Text(locale.text("目标变更与下一步"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
            Spacer(minLength: 4)
            Text(verbatim: task.title)
                .font(.footnote)
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
            DispatchQueue.main.async {
                if h > 28 && abs(headerHeight - h) >= 1.0 {
                    headerHeight = h
                }
            }
        }
    }

    @ViewBuilder
    private func directionShiftRow(_ entry: DirectionShiftEntry, defaultDetailHeight: CGFloat) -> some View {
        let isHovered = hoveredRowId == entry.id
        let resolvedAfter = entry.detail.isEmpty ? (currentDirectionLine ?? "") : entry.detail

        let rowContent = VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(locale.text("原目标"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.contextsOutdatedYellow)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.contextsOutdatedYellow.opacity(0.14), in: .capsule)

                Spacer()

                if !entry.at.isEmpty {
                    Text(verbatim: ContextDateFormatter.relativeDateTime(for: entry.at, locale: locale))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.primary)
                }
            }

            Text(verbatim: entry.title)
                .font(.callout.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            if !resolvedAfter.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(locale.text("当前目标"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.contextsAccentText)
                    Text(verbatim: resolvedAfter)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                }
            }

            if entry.targetMaterial != nil {
                HStack {
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote)
                        .foregroundStyle(.primary)
                }
            }
        }

        if let target = entry.targetMaterial {
            Button {
                MenuBarState.resignTextFocus()
                detailHeight = defaultDetailHeight
                lastMaterial = target
                selectedMaterialKey = target.canonicalKey
            } label: {
                rowContent
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .menuBarCard(cornerRadius: 11, isHovered: isHovered, isInteractive: true)
                    .contentShape(.rect)
            }
            .buttonStyle(NoFlashButtonStyle())
            .onHover { inside in
                hoveredRowId = inside ? entry.id : (hoveredRowId == entry.id ? nil : hoveredRowId)
            }
        } else {
            rowContent
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct RecentCollaborationPopoverView: View {
    @Environment(\.locale) private var locale
    let store: ContextsStore
    var onIdealHeightChange: ((CGFloat) -> Void)? = nil

    @State private var selectedClient: String? = nil
    @State private var contentHeight: CGFloat = 0

    static func initialHeight(for events: [ActivityEvent]) -> CGFloat {
        // Two compact rows fit the minimum. Five already fill the scroll viewport.
        let extraRows = max(0, CollaborationGroup.grouped(events).count - 2)
        return min(210 + CGFloat(extraRows) * 80, 420)
    }

    private func displayClientName(_ raw: String) -> String {
        let clean = ActivityEvent.clientKey(raw)
        switch clean {
        case "终端": return locale.text("终端")
        case "Desktop": return locale.text("桌面端")
        default: return clean
        }
    }

    private var availableClients: [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for ev in store.recentActivities {
            let label = displayClientName(ev.client)
            guard !seen.contains(label) else { continue }
            seen.insert(label)
            result.append(label)
        }
        return result
    }

    private var displayedActivities: [CollaborationGroup] {
        let filtered = store.recentActivities.filter { selectedClient == nil || displayClientName($0.client) == selectedClient }
        return Array(CollaborationGroup.grouped(filtered).prefix(15))
    }

    private func actionCounts(_ group: CollaborationGroup) -> String {
        let actions = group.events.map { plainActionLabel(for: $0.command) }
        var seen: Set<String> = []
        return actions.filter { seen.insert($0).inserted }.map { label in
            let count = actions.count { $0 == label }
            return count > 1 ? "\(label) ×\(count)" : label
        }.joined(separator: " · ")
    }

    private func plainActionLabel(for command: String) -> String {
        switch command {
        case "search": locale.text("查找资料")
        case "read": locale.text("查看原件")
        case "show", "ls", "handoff": locale.text("浏览项目")
        case "collect", "map-set", "memory-add", "memory-update": locale.text("更新整理")
        case "add", "paste", "link-session": locale.text("接入资料")
        case "item-tag": locale.text("更新状态")
        default: locale.text("同步上下文")
        }
    }

    private func summary(for group: CollaborationGroup) -> some View {
        let event = group.latest
        let multiple = group.events.count > 1
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(verbatim: displayClientName(event.client))
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                Text(verbatim: multiple
                     ? String(format: locale.text("%lld 次操作"), group.events.count)
                     : plainActionLabel(for: event.command))
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(.primary.opacity(0.07), in: .capsule)
                Spacer(minLength: 2)
                Text(verbatim: ContextDateFormatter.relativeDateTime(for: event.at, locale: locale))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }

            Text(verbatim: multiple ? actionCounts(group) : locale.localizeActivitySummary(event.summary))
                .font(.callout)
                .lineLimit(multiple ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 5) {
                Image(systemName: AppSymbols.folder)
                    .font(.caption)
                    .accessibilityHidden(true)
                Text(verbatim: group.projectTitle.isEmpty ? locale.text("全局") : group.projectTitle)
                    .font(.footnote)
                    .lineLimit(1)
            }
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func activityRow(_ group: CollaborationGroup) -> some View {
        if group.events.count > 1 {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(group.events) { event in
                        Text(verbatim: locale.localizeActivitySummary(event.summary))
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } label: {
                summary(for: group)
            }
            .disclosureGroupStyle(CollaborationDisclosureStyle())
        } else {
            summary(for: group)
        }
    }

    var body: some View {
        let items = displayedActivities
        let targetHeight: CGFloat = items.isEmpty ? 210 : min(max(ceil(contentHeight), 210), 420)
        let overflows = !items.isEmpty && contentHeight > 420
        let headerReserve: CGFloat = availableClients.isEmpty ? 42 : 48

        ScrollView(.vertical, showsIndicators: false) {
            Group {
                if items.isEmpty {
                    EmptyPlaceholderView(
                        systemImage: "sparkles",
                        title: locale.text("暂无外部协作动态"),
                        subtitle: locale.text("当你使用的 Agent 查找、读取或更新项目上下文时，会在这里留下一条简洁记录。")
                    )
                    .frame(maxWidth: .infinity, minHeight: max(120, 210 - headerReserve - 18), alignment: .center)
                } else {
                    // At most 15 groups. Measure their real heights even below the viewport.
                    VStack(alignment: .leading, spacing: 20) {
                        ForEach(items) { group in
                            activityRow(group)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 2)
                                .overlay(alignment: .top) {
                                    if group.id != items.first?.id {
                                        Divider().opacity(0.35).offset(y: -10)
                                    }
                                }
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, headerReserve + 4)
            .padding(.bottom, 14)
            .nativeScrollEdgeFeather(
                enabled: overflows,
                topClearHeight: headerReserve,
                topFeather: 32,
                bottomClearHeight: 0,
                bottomFeather: 30
            )
            .onGeometryChange(for: CGFloat.self) { geometry in
                // One point above the cap distinguishes scrolling from an exact fit.
                min(max(ceil(geometry.size.height), 210), 421)
            } action: { height in
                contentHeight = height
            }
        }
        .scrollIndicators(.never)
        .scrollDisabled(!overflows)
        .overlay(alignment: .top) {
            headerTitle
        }
        .frame(width: 350, height: onIdealHeightChange == nil ? targetHeight : nil)
        .frame(minHeight: 200, maxHeight: onIdealHeightChange == nil ? targetHeight : .infinity)
        .onChange(of: contentHeight) {
            guard let onIdealHeightChange else { return }
            DispatchQueue.main.async { onIdealHeightChange(targetHeight) }
        }
    }

    private var headerTitle: some View {
        HStack(spacing: 8) {
            Text(locale.text("最近协作动态"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
            Spacer()
            if !availableClients.isEmpty {
                Menu {
                    Button {
                        selectedClient = nil
                    } label: {
                        HStack {
                            Text(locale.text("全部 Agent 客户端"))
                            if selectedClient == nil {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                    Divider()
                    ForEach(availableClients, id: \.self) { client in
                        Button {
                            selectedClient = client
                        } label: {
                            HStack {
                                Text(verbatim: client)
                                if selectedClient == client {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(verbatim: selectedClient ?? locale.text("全部 Agent 客户端"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .contentShape(.capsule)
                }
                .menuStyle(.button)
                .buttonStyle(NoFlashButtonStyle())
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.top, availableClients.isEmpty ? 14 : 10)
        .padding(.bottom, 6)
    }
}

struct QuickAddPopoverView: View {
    @Environment(\.locale) private var locale
    let currentTask: ContextTask?
    let store: ContextsStore
    @Bindable var state: MenuBarState

    @State private var pasteText = ""
    @State private var busy = false
    @State private var committed = false
    @State private var droppedSuccess = false
    @State private var isDropTargeted = false
    @State private var popoverSize = CGSize(width: 332, height: 298)
    @State private var commitOrigin = CGPoint(x: 0.84, y: 0.09)
    @State private var localShockwave: ShockwaveEvent?
    @State private var shockwaveResetTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(locale.text("添加上下文"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                    if let currentTask {
                        Text(verbatim: currentTask.title)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                }
                .padding(.leading, 4)

                Spacer(minLength: 4)

                Button {
                    commitPaste()
                } label: {
                    Group {
                        if committed {
                            Image(systemName: "checkmark")
                                .font(.callout.weight(.bold))
                        } else {
                            Text(locale.text("存入原话"))
                        }
                    }
                    .font(.callout.weight(.semibold))
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 12)
                    .frame(minWidth: 74, minHeight: 32, maxHeight: 32)
                    .menuBarProminentGlassCapsule(tint: .contextsActionBlue)
                }
                .buttonStyle(NoFlashButtonStyle())
                .disabled(busy || committed || pasteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel(Text(locale.text(committed ? "已保存粘贴资料" : "存入原话")))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("quickAddPopover")) } action: { rect in
                    let next = normalizedPoint(from: rect)
                    DispatchQueue.main.async {
                        if abs(commitOrigin.x - next.x) >= 0.005 || abs(commitOrigin.y - next.y) >= 0.005 {
                            commitOrigin = next
                        }
                    }
                }
            }

            dropZoneBox

            Divider()
                .opacity(0.32)
                .padding(.horizontal, 4)

            Text(locale.text("或粘贴文本原话（不复制磁盘文件）"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 4)

            TextEditor(text: $pasteText)
                .font(.body)
                .menuBarGlassEditor(minHeight: 112, cornerRadius: 16)
        }
        .padding(10)
        .frame(width: 332, height: 298)
        .background {
            SecondaryPopoverAnchorTracker(state: state, pinTopOnResize: false)
                .allowsHitTesting(false)
        }
        .coordinateSpace(name: "quickAddPopover")
        .onGeometryChange(for: CGSize.self) { $0.size } action: { next in
            DispatchQueue.main.async {
                if abs(popoverSize.width - next.width) >= 1 || abs(popoverSize.height - next.height) >= 1 {
                    popoverSize = next
                }
            }
        }
        .shockwaveGlow(
            event: localShockwave,
            cornerRadius: 20,
            clipsToCorners: true,
            surfaceBackgroundColor: .clear
        )
        .dropDestination(for: URL.self) { urls, location in
            handleDroppedURLs(urls, at: location)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .onKeyPress(.escape) {
            MenuBarState.resignTextFocus()
            state.presentPopover(nil)
            return .handled
        }
        .onDisappear {
            shockwaveResetTask?.cancel()
            shockwaveResetTask = nil
        }
    }

    private var dropZoneBox: some View {
        let iconColor: Color = droppedSuccess
            ? Color.accentColor
            : .primary
        let fillColor: Color = droppedSuccess
            ? Color.accentColor.opacity(0.12)
            : Color.primary.opacity(isDropTargeted ? 0.14 : 0.05)
        let strokeColor: Color = droppedSuccess
            ? Color.accentColor.opacity(0.65)
            : Color.primary.opacity(isDropTargeted ? 0.75 : 0.28)

        return VStack(spacing: 5) {
            Image(systemName: droppedSuccess ? "checkmark.circle.fill" : AppSymbols.addFiles)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(iconColor)
            Text(
                locale.text(
                    droppedSuccess
                        ? "已添加到当前项目"
                        : (isDropTargeted ? "松开以添加到当前项目" : "将本地文件或目录拖到这里")
                )
            )
            .font(.callout.weight(.medium))
            .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 74)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(fillColor)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    strokeColor,
                    style: StrokeStyle(lineWidth: isDropTargeted ? 1.5 : 1.1, dash: isDropTargeted ? [] : [5, 4])
                )
        }
        .contentShape(.rect(cornerRadius: 14, style: .continuous))
    }

    private func handleDroppedURLs(_ urls: [URL], at location: CGPoint) -> Bool {
        guard !urls.isEmpty, !busy else { return false }
        NSApp.activate()
        MenuBarState.resignTextFocus()
        busy = true
        let scope = currentTask?.id ?? "global"
        let origin = normalizedPoint(fromPoint: location)
        let session = state.toastSession
        Task {
            defer { busy = false }
            let added = await store.addPaths(scope: scope, urls: urls)
            guard state.toastSession == session else { return }
            guard let added, !added.isEmpty else {
                state.showImportResult(added, locale: locale)
                return
            }
            withAnimation(.spring(duration: 0.22, bounce: 0.2)) {
                droppedSuccess = true
            }
            triggerLocalWave(origin: origin, intensity: .full, preset: .blue)
            if urls.count > 1 { state.showImportResult(added, locale: locale) }
            try? await Task.sleep(for: .milliseconds(1400))
            withAnimation(.easeOut(duration: 0.25)) {
                droppedSuccess = false
            }
        }
        return true
    }

    private func commitPaste() {
        MenuBarState.resignTextFocus()
        busy = true
        let scope = currentTask?.id ?? "global"
        let session = state.toastSession
        Task {
            defer { busy = false }
            if await store.pasteText(scope: scope, text: pasteText, title: "") != nil {
                withAnimation(.spring(duration: 0.22, bounce: 0.2)) {
                    committed = true
                }
                triggerLocalWave(origin: commitOrigin, intensity: .subtle, preset: .blue)
                try? await Task.sleep(for: .milliseconds(1050))
                guard state.toastSession == session, state.activePopover == .quickAdd else { return }
                state.presentPopover(nil)
            } else if state.toastSession == session {
                state.showToast(String(format: locale.text("%@失败"), locale.text("存入原话")), isError: true)
            }
        }
    }

    private func normalizedPoint(from frame: CGRect) -> CGPoint {
        normalizedPoint(fromPoint: CGPoint(x: frame.midX, y: frame.midY))
    }

    private func normalizedPoint(fromPoint point: CGPoint) -> CGPoint {
        CGPoint(
            x: popoverSize.width > 1 ? min(max(point.x / popoverSize.width, 0.06), 0.94) : 0.5,
            y: popoverSize.height > 1 ? min(max(point.y / popoverSize.height, 0.06), 0.94) : 0.3
        )
    }

    private func triggerLocalWave(
        origin: CGPoint,
        intensity: ShockwaveIntensity,
        preset: ShockwavePreset
    ) {
        let event = ShockwaveEvent(
            normalizedOrigin: origin,
            intensity: intensity,
            waveKind: .center,
            presetOverride: preset
        )
        localShockwave = event
        shockwaveResetTask?.cancel()
        shockwaveResetTask = Task { @MainActor in
            let delayMs = Int((intensity.duration + 0.25) * 1000)
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, localShockwave?.id == event.id else { return }
            localShockwave = nil
        }
    }
}

struct NewProjectPopoverView: View {
    @Environment(\.locale) private var locale
    let store: ContextsStore
    @Bindable var state: MenuBarState
    var panelWidth: CGFloat = 320
    var showRecentWorkspaces: Bool = true
    var suppressDefaultShockwave: Bool = false
    var onBack: (() -> Void)? = nil
    var onIdealHeightChange: ((CGFloat) -> Void)? = nil
    var onCreated: ((ContextTask) -> Void)? = nil

    @AppStorage(MenuBarState.localSessionScanAuthorizedKey) private var localSessionScanAuthorized = false

    @State private var workspacePath = ""
    @State private var outsideReleaseMonitor: Any?
    @State private var submitting = false
    @State private var committed = false
    @State private var errorHint: String? = nil
    @State private var isDropTargeted = false
    @State private var hoveredId: String? = nil
    @State private var openUnlinkedSwipeKey: String? = nil
    @State private var importingWorkspaceId: String? = nil
    @State private var isMultiSelect = false
    @State private var selectedWorkspacePaths: Set<String> = []
    @State private var headerHeight: CGFloat = 48
    @State private var measuredContentHeight: CGFloat = 152

    private var hasWorkspacePath: Bool {
        !workspacePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isImportingFolder: Bool {
        submitting && hasWorkspacePath && !(isMultiSelect && !selectedWorkspacePaths.isEmpty)
    }

    private var hasPendingSelection: Bool {
        hasWorkspacePath || (isMultiSelect && !selectedWorkspacePaths.isEmpty)
    }

    private var visibleUnlinkedWorkspaces: [DiscoveredWorkspace] {
        guard showRecentWorkspaces, localSessionScanAuthorized else { return [] }
        let existing = Set((store.snapshot?.tasks ?? []).compactMap { task -> String? in
            let p = task.workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
            return p.isEmpty ? nil : URL(filePath: p).standardizedFileURL.path
        })
        return store.discoveredWorkspaces.filter { ws in
            let clean = ws.workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, !state.isDiscoveredWorkspaceIgnored(clean) else { return false }
            let std = URL(filePath: clean).standardizedFileURL.path
            return !existing.contains(std) || store.failedImportPaths.contains(ws.workspacePath)
        }
    }

    private var compactHeight: CGFloat {
        errorHint != nil ? 166 : 142
    }

    private var frameHeight: CGFloat {
        showRecentWorkspaces ? min(max(ceil(measuredContentHeight), 152), 380) : compactHeight
    }

    var body: some View {
        Group {
            if showRecentWorkspaces {
                recentWorkspacesScrollBody
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    headerBarContent
                    dropAndStatusBlock
                }
                .padding(10)
                .frame(width: panelWidth, height: onIdealHeightChange == nil ? frameHeight : nil, alignment: .topLeading)
                .frame(maxHeight: onIdealHeightChange == nil ? frameHeight : .infinity, alignment: .topLeading)
            }
        }
        .onAppear {
            if showRecentWorkspaces {
                monitorOutsideRelease()
                let count = min(visibleUnlinkedWorkspaces.count, 20)
                if count > 0 {
                    let est: CGFloat = 198 + CGFloat(count) * 53
                    measuredContentHeight = min(max(est, 152), 380)
                } else {
                    measuredContentHeight = localSessionScanAuthorized ? 204 : 200
                }
            }
            DispatchQueue.main.async {
                onIdealHeightChange?(frameHeight)
            }
        }
        .onDisappear {
            if let outsideReleaseMonitor {
                NSEvent.removeMonitor(outsideReleaseMonitor)
                self.outsideReleaseMonitor = nil
            }
        }
        .onChange(of: frameHeight) { _, next in
            DispatchQueue.main.async {
                onIdealHeightChange?(next)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            acceptProjectDrop(urls)
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .onKeyPress(.escape) {
            MenuBarState.resignTextFocus()
            if let onBack {
                onBack()
            } else {
                state.presentPopover(nil)
            }
            return .handled
        }
    }

    private func monitorOutsideRelease() {
        // A Finder drag starts with an outside mouse-down. Only dismiss after
        // release, and never over the destination receiving the URL.
        guard state.isAddingProjectInDrawer, outsideReleaseMonitor == nil else { return }
        outsideReleaseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseUp, .rightMouseUp, .otherMouseUp]
        ) { [weak state = state] _ in
            state?.dismissProjectDrawerIfOutside(NSEvent.mouseLocation)
        }
    }

    private func acceptProjectDrop(_ urls: [URL]) -> Bool {
        guard !submitting, importingWorkspaceId == nil, let first = urls.first, first.isFileURL else { return false }
        let isFolder = (try? first.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? first.hasDirectoryPath
        NSApp.activate()
        MenuBarState.resignTextFocus()
        let folderURL = isFolder ? first : first.deletingLastPathComponent()
        workspacePath = folderURL.path
        errorHint = nil
        return true
    }

    private var recentWorkspacesScrollBody: some View {
        let extraWorkspaces = visibleUnlinkedWorkspaces
        let overflows = measuredContentHeight > 380

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                dropAndStatusBlock

                Divider()
                    .opacity(0.28)
                    .padding(.horizontal, 4)

                recentWorkspacesSection(extraWorkspaces)
                    .disabled(submitting)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.top, 52)
            .padding(.bottom, 12)
            .nativeScrollEdgeFeather(
                enabled: overflows,
                topClearHeight: 48,
                topFeather: 32,
                bottomClearHeight: 0,
                bottomFeather: 30
            )
            .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
                let total = h
                DispatchQueue.main.async {
                    if h > 60 && abs(measuredContentHeight - total) >= 1.5 {
                        measuredContentHeight = total
                    }
                }
            }
        }
        .scrollIndicators(.never)
        .scrollDisabled(!overflows)
        .overlay(alignment: .top) {
            headerBar
        }
        .frame(width: panelWidth, height: onIdealHeightChange == nil ? frameHeight : nil, alignment: .topLeading)
        .frame(maxHeight: onIdealHeightChange == nil ? frameHeight : .infinity, alignment: .topLeading)
        .task(id: localSessionScanAuthorized) {
            guard localSessionScanAuthorized else { return }
            await store.refreshDiscoveredWorkspaces()
        }
        .onChange(of: isMultiSelect) { _, next in
            if !next {
                selectedWorkspacePaths.removeAll()
            }
        }
    }

    private var headerBar: some View {
        headerBarContent
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 6)
            .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
                DispatchQueue.main.async {
                    if h > 30 && abs(headerHeight - h) >= 1.0 {
                        headerHeight = h
                    }
                }
            }
    }

    private var headerBarContent: some View {
        HStack(alignment: .center, spacing: 8) {
            if let onBack {
                LiquidGlassCircleIconButton(
                    systemImage: "chevron.left",
                    fontSize: 13.5,
                    weight: .semibold
                ) {
                    MenuBarState.resignTextFocus()
                    onBack()
                }
            }

            Text(locale.text("新接入项目"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
                .padding(.leading, onBack == nil ? 4 : 0)

            Spacer(minLength: 4)

            if submitting && !isImportingFolder {
                SparkleLoadingView(size: 15)
                    .frame(width: 32, height: 32, alignment: .center)
            } else if hasPendingSelection || committed {
                Button {
                    submitNewProjects()
                } label: {
                    Group {
                        if committed {
                            Image(systemName: "checkmark")
                                .font(.callout.weight(.bold))
                                .foregroundStyle(.white)
                        } else {
                            Text(locale.text("新接入"))
                        }
                    }
                    .font(.callout.weight(.semibold))
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 14)
                    .frame(minWidth: 60, minHeight: 32, maxHeight: 32)
                    .menuBarProminentGlassCapsule(tint: .contextsActionBlue)
                }
                .buttonStyle(NoFlashButtonStyle())
                .disabled(submitting || committed || importingWorkspaceId != nil)
            }
        }
        .frame(minHeight: 32)
    }

    @ViewBuilder
    private var dropAndStatusBlock: some View {
        folderDropZone
            .disabled(submitting || importingWorkspaceId != nil)

        if let errorHint {
            Text(verbatim: errorHint)
                .font(.footnote)
                .foregroundStyle(.red)
                .lineLimit(1)
                .padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    private func recentWorkspacesSection(_ extraWorkspaces: [DiscoveredWorkspace]) -> some View {
        if !localSessionScanAuthorized {
            Button {
                localSessionScanAuthorized = true
                Task { await store.refreshDiscoveredWorkspaces(force: true) }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 18)

                    Text(locale.text("授权扫描本机近期工作"))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.footnote)
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .menuBarCard(cornerRadius: 10, isHovered: hoveredId == "auth:scan", isInteractive: true)
                .contentShape(.rect(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(NoFlashButtonStyle())
            .onHover { inside in
                hoveredId = inside ? "auth:scan" : (hoveredId == "auth:scan" ? nil : hoveredId)
            }
        } else if store.isDiscoveringWorkspaces && extraWorkspaces.isEmpty {
            HStack(spacing: 8) {
                if !submitting && importingWorkspaceId == nil {
                    SparkleLoadingView(size: 13)
                }
                Text(locale.text("正在扫描本机近期工作…"))
                    .font(.footnote)
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
        } else if !extraWorkspaces.isEmpty {
            HStack(spacing: 8) {
                Text(locale.text("本机近期工作"))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                HStack(spacing: 5) {
                    Text(locale.text("多选"))
                        .font(.footnote)
                        .foregroundStyle(.primary)
                    Toggle("", isOn: $isMultiSelect)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                }
            }
            .padding(.horizontal, 4)

            LazyVStack(spacing: 5) {
                ForEach(extraWorkspaces.prefix(20)) { ws in
                    unlinkedWorkspaceRow(ws)
                }
            }
        } else {
            Text(locale.text("尚未扫到可接入的本机近期工作区"))
                .font(.footnote)
                .foregroundStyle(.primary)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
        }
    }

    private func unlinkedWorkspaceRow(_ ws: DiscoveredWorkspace) -> some View {
        let busy = importingWorkspaceId == ws.id

        return SwipeableUnlinkedWorkspaceRow(
            workspace: ws,
            isHovered: false,
            isBusy: busy,
            isDisabled: importingWorkspaceId != nil || submitting,
            isMultiSelect: isMultiSelect,
            isChecked: selectedWorkspacePaths.contains(ws.workspacePath),
            openSwipeRowId: $openUnlinkedSwipeKey,
            onHoverChanged: { _ in },
            onConnect: {
                if isMultiSelect {
                    if selectedWorkspacePaths.contains(ws.workspacePath) {
                        selectedWorkspacePaths.remove(ws.workspacePath)
                    } else {
                        selectedWorkspacePaths.insert(ws.workspacePath)
                    }
                    return
                }
                guard importingWorkspaceId == nil, !submitting else { return }
                importingWorkspaceId = ws.id
                let session = state.toastSession
                Task {
                    defer { importingWorkspaceId = nil }
                    if let created = await store.importDiscoveredWorkspace(
                        ws,
                        sessions: store.discoveredSessions,
                        shockwaveOrigin: suppressDefaultShockwave ? nil : CGPoint(x: 0.24, y: 0.08)
                    ) {
                        state.selectedTaskId = created.id
                        if let onCreated {
                            onCreated(created)
                        } else {
                            state.presentPopover(nil)
                        }
                    } else if state.toastSession == session {
                        state.showToast(locale.text("连接项目失败，请重试"), isError: true)
                    }
                }
            },
            onIgnore: {
                selectedWorkspacePaths.remove(ws.workspacePath)
                withAnimation(.easeInOut(duration: 0.2)) {
                    state.ignoreDiscoveredWorkspace(ws.workspacePath)
                }
            }
        )
    }

    private var folderDropZone: some View {
        let iconColor: Color = .primary
        let fillColor: Color = Color.primary.opacity(isDropTargeted ? 0.14 : 0.05)
        let strokeColor: Color = Color.primary.opacity(isDropTargeted ? 0.75 : 0.28)

        return Group {
            if workspacePath.isEmpty {
                VStack(spacing: 5) {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(iconColor)
                    Text(locale.text(isDropTargeted ? "松开以连接此目录" : "将项目目录拖到这里"))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .center)
            } else {
                let tilde = (workspacePath as NSString).abbreviatingWithTildeInPath
                HStack(spacing: 9) {
                    if isImportingFolder {
                        SparkleLoadingView(size: 14)
                    } else {
                        Image(systemName: AppSymbols.folderOpen)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(iconColor)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: URL(filePath: workspacePath).lastPathComponent)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(verbatim: isImportingFolder ? locale.text("正在扫描目录并建立索引…") : tilde)
                            .font(isImportingFolder ? .footnote : .footnote.monospaced())
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Button {
                        workspacePath = ""
                        errorHint = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.callout)
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(NoFlashButtonStyle())
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 80, maxHeight: 80, alignment: workspacePath.isEmpty ? .center : .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(fillColor)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    strokeColor,
                    style: StrokeStyle(lineWidth: isDropTargeted ? 1.5 : 1.1, dash: isDropTargeted ? [] : [5, 4])
                )
        }
        .contentShape(.rect(cornerRadius: 12, style: .continuous))
    }

    private func submitNewProjects() {
        MenuBarState.resignTextFocus()
        guard !submitting, !committed else { return }

        if isMultiSelect && !selectedWorkspacePaths.isEmpty {
            let chosen = visibleUnlinkedWorkspaces.filter { selectedWorkspacePaths.contains($0.workspacePath) }
            let extra = hasWorkspacePath ? workspacePath : nil
            guard !chosen.isEmpty || extra != nil else { return }
            submitting = true
            errorHint = nil
            Task {
                let created = await store.importDiscoveredWorkspaces(
                    chosen,
                    extraFolderPath: extra,
                    sessions: store.discoveredSessions,
                    shockwaveOrigin: suppressDefaultShockwave ? nil : CGPoint(x: 0.24, y: 0.08)
                )
                submitting = false
                let failed = store.failedImportPaths
                if !failed.isEmpty {
                    selectedWorkspacePaths.formIntersection(failed)
                    if !failed.contains(workspacePath) { workspacePath = "" }
                    errorHint = String(format: locale.text("已完成 %lld/%lld，%lld 个项目未完成"),
                                       created.count, created.count + failed.count, failed.count)
                    return
                }
                if let first = created.first {
                    withAnimation(.spring(duration: 0.20, bounce: 0.15)) {
                        committed = true
                    }
                    selectedWorkspacePaths.removeAll()
                    state.selectedTaskId = first.id
                    try? await Task.sleep(for: .milliseconds(160))
                    if let onCreated {
                        onCreated(first)
                    } else {
                        state.presentPopover(nil)
                    }
                } else {
                    errorHint = store.errorMessage ?? locale.text("接入项目失败，请重试")
                }
            }
            return
        }

        createProject()
    }

    private func createProject() {
        MenuBarState.resignTextFocus()
        let cleanPath = workspacePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !submitting, !committed, !cleanPath.isEmpty else { return }
        let derivedTitle = URL(filePath: cleanPath).lastPathComponent
        let title = derivedTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? cleanPath : derivedTitle
        submitting = true
        errorHint = nil
        Task {
            if let created = await store.createTask(
                title: title,
                workspacePath: cleanPath,
                shockwaveOrigin: suppressDefaultShockwave ? nil : CGPoint(x: 0.24, y: 0.08)
            ) {
                submitting = false
                withAnimation(.spring(duration: 0.20, bounce: 0.15)) {
                    committed = true
                }
                state.selectedTaskId = created.id
                try? await Task.sleep(for: .milliseconds(160))
                if let onCreated {
                    onCreated(created)
                } else {
                    state.presentPopover(nil)
                }
            } else {
                submitting = false
                errorHint = store.errorMessage ?? locale.text("接入项目失败，请重试")
            }
        }
    }
}

@MainActor
private struct SwipeableProjectRow: View {
    @Environment(\.locale) private var locale
    let task: ContextTask
    let isSelected: Bool
    let isHovered: Bool
    @Binding var openSwipeTaskId: String?
    @Binding var openSwipeOffset: CGFloat
    let onSelect: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void
    let onHoverChanged: (Bool) -> Void

    @State private var liveDragDelta: CGFloat = 0
    @State private var localHovered: Bool = false
    @State private var swipeCoordinator = RowSwipeScrollCoordinator()

    private var baseOffset: CGFloat {
        openSwipeTaskId == task.id ? openSwipeOffset : 0
    }

    private var displayedOffset: CGFloat {
        min(max(baseOffset + liveDragDelta, -56), 56)
    }

    private var leftRevealProgress: CGFloat {
        min(1, max(0, (displayedOffset - 4) / 38))
    }

    private var rightRevealProgress: CGFloat {
        min(1, max(0, (-displayedOffset - 4) / 38))
    }

    var body: some View {
        ZStack {
            HStack {
                if displayedOffset > 2 {
                    LiquidGlassCircleIconButton(
                        systemImage: task.isPinned ? "pin.slash.fill" : "pin.fill",
                        fontSize: 13.5,
                        weight: .semibold,
                        foreground: .white,
                        tintColor: .orange,
                        diameter: 34
                    ) {
                        closeSwipe()
                        onTogglePin()
                    }
                    .offset(x: -(1 - leftRevealProgress) * 14)
                    .scaleEffect(0.80 + 0.20 * leftRevealProgress)
                    .opacity(Double(leftRevealProgress))
                    .help(locale.text(task.isPinned ? "取消置顶" : "置顶项目"))
                }

                Spacer()

                if displayedOffset < -2 {
                    LiquidGlassCircleIconButton(
                        systemImage: "xmark",
                        fontSize: 12.5,
                        weight: .semibold,
                        foreground: .primary,
                        tintColor: nil,
                        diameter: 34
                    ) {
                        closeSwipe()
                        onDelete()
                    }
                    .offset(x: (1 - rightRevealProgress) * 14)
                    .scaleEffect(0.80 + 0.20 * rightRevealProgress)
                    .opacity(Double(rightRevealProgress))
                    .help(locale.text("删除项目"))
                }
            }
            .padding(.horizontal, 4)

            Button {
                if openSwipeTaskId != nil {
                    let wasDifferent = openSwipeTaskId != task.id
                    withAnimation(.spring(duration: 0.22, bounce: 0.08)) {
                        liveDragDelta = 0
                        openSwipeTaskId = nil
                        openSwipeOffset = 0
                    }
                    if wasDifferent {
                        onSelect()
                    }
                } else {
                    onSelect()
                }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: isSelected ? AppSymbols.folderOpen : AppSymbols.folder)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .frame(width: 18)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(verbatim: task.title)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if task.isPinned {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Color.orange)
                            }
                        }

                        let countPart = String(format: locale.text("%lld 份资料"), task.nonSessionItems.count)
                        Text(verbatim: countPart)
                            .font(.footnote)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.footnote)
                            .foregroundStyle(.primary)
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .menuBarCard(cornerRadius: 10, isHovered: isHovered || localHovered, isSelected: false, isInteractive: true)
                .contentShape(.rect(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(NoFlashButtonStyle())
            .offset(x: displayedOffset)
            .highPriorityGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { value in
                        guard abs(value.translation.width) > abs(value.translation.height) * 1.2 else { return }
                        if openSwipeTaskId != nil && openSwipeTaskId != task.id {
                            openSwipeTaskId = nil
                            openSwipeOffset = 0
                        }
                        liveDragDelta = value.translation.width
                    }
                    .onEnded { value in
                        let finalOffset = min(max(baseOffset + value.translation.width, -56), 56)
                        finalizeSwipe(offset: finalOffset)
                    }
            )
            .contextMenu {
                Button {
                    closeSwipe()
                    onTogglePin()
                } label: {
                    Label(locale.text(task.isPinned ? "取消置顶" : "置顶项目"), systemImage: task.isPinned ? "pin.slash" : "pin")
                }

                Button(locale.text("删除项目"), role: .destructive) {
                    closeSwipe()
                    onDelete()
                }
            }
        }
        .background {
            RowSwipeOverlayRepresentable(coordinator: swipeCoordinator)
                .allowsHitTesting(false)
        }
        .onHover { inside in
            localHovered = inside
            onHoverChanged(inside)
        }
        .onAppear {
            swipeCoordinator.onDeltaX = { dx in
                if openSwipeTaskId != nil && openSwipeTaskId != task.id {
                    openSwipeTaskId = nil
                    openSwipeOffset = 0
                }
                let next = min(max(baseOffset + liveDragDelta + dx, -56), 56)
                liveDragDelta = next - baseOffset
            }
            swipeCoordinator.onGestureEnd = { _ in
                finalizeSwipe(offset: displayedOffset)
            }
            swipeCoordinator.install()
        }
        .onDisappear {
            swipeCoordinator.uninstall()
        }
    }

    private func finalizeSwipe(offset: CGFloat) {
        withAnimation(.spring(duration: 0.24, bounce: 0.12)) {
            liveDragDelta = 0
            if offset >= 22 {
                openSwipeTaskId = task.id
                openSwipeOffset = 46
            } else if offset <= -22 {
                openSwipeTaskId = task.id
                openSwipeOffset = -46
            } else {
                if openSwipeTaskId == task.id {
                    openSwipeTaskId = nil
                    openSwipeOffset = 0
                }
            }
        }
    }

    private func closeSwipe() {
        withAnimation(.spring(duration: 0.22, bounce: 0.08)) {
            liveDragDelta = 0
            if openSwipeTaskId == task.id {
                openSwipeTaskId = nil
                openSwipeOffset = 0
            }
        }
    }
}

struct ProjectsListPopoverView: View {
    @Environment(\.locale) private var locale
    let store: ContextsStore
    @Bindable var state: MenuBarState
    var onIdealHeightChange: ((CGFloat) -> Void)? = nil

    @State private var contentHeight: CGFloat = 220
    @State private var headerHeight: CGFloat = 50
    @State private var newProjectHeight: CGFloat = 220
    @State private var openSwipeTaskId: String? = nil
    @State private var openSwipeOffset: CGFloat = 0

    private var displayedTasks: [ContextTask] {
        store.sortedActiveTasks(mode: state.projectSortMode)
    }

    private var activeHeight: CGFloat {
        if state.isAddingProjectInDrawer {
            return newProjectHeight
        }
        return min(max(ceil(contentHeight), 180), 340)
    }

    var body: some View {
        let tasks = displayedTasks
        let overflows = contentHeight > 340

        PopoverPushContainer(showingDetail: state.isAddingProjectInDrawer) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    if tasks.isEmpty {
                        EmptyPlaceholderView(
                            systemImage: AppSymbols.folder,
                            title: locale.text("暂无项目")
                        )
                        .frame(maxWidth: .infinity, minHeight: 112, alignment: .center)
                    } else {
                        LazyVStack(spacing: 5) {
                            ForEach(tasks) { task in
                                projectRow(task)
                            }
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
                .padding(.top, 54)
                .padding(.bottom, 14)
                .nativeScrollEdgeFeather(
                    enabled: overflows,
                    topClearHeight: 50,
                    topFeather: 32,
                    bottomClearHeight: 0,
                    bottomFeather: 30
                )
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
                    let total = h
                    DispatchQueue.main.async {
                        if h > 60 && abs(contentHeight - total) >= 1.5 {
                            contentHeight = total
                        }
                    }
                }
            }
            .scrollIndicators(.never)
            .scrollDisabled(!overflows)
            .overlay(alignment: .top) {
                drawerHeaderBar
            }
            .frame(width: 412)
            .frame(maxHeight: .infinity, alignment: .top)
        } detail: {
            NewProjectPopoverView(
                store: store,
                state: state,
                panelWidth: 412,
                showRecentWorkspaces: true,
                onBack: {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        state.isAddingProjectInDrawer = false
                    }
                },
                onIdealHeightChange: { h in
                    DispatchQueue.main.async {
                        if abs(newProjectHeight - h) >= 1.5 {
                            newProjectHeight = h
                        }
                    }
                },
                onCreated: { _ in
                    state.presentPopover(nil)
                }
            )
        }
        .frame(
            width: 412,
            height: onIdealHeightChange == nil ? activeHeight : nil,
            alignment: .top
        )
        .frame(maxHeight: onIdealHeightChange == nil ? activeHeight : .infinity, alignment: .top)
        .onAppear {
            DispatchQueue.main.async {
                onIdealHeightChange?(activeHeight)
            }
        }
        .onChange(of: activeHeight) { _, next in
            DispatchQueue.main.async {
                onIdealHeightChange?(next)
            }
        }
    }

    private var drawerHeaderBar: some View {
        HStack(alignment: .center, spacing: 8) {
            LiquidGlassSortMenuButton(
                selection: $state.projectSortMode,
                options: ProjectSortMode.allCases.map {
                    SortMenuOption(value: $0, title: locale.text($0.rawValue))
                },
                helpText: locale.text("项目排序")
            )

            Text(locale.text("全部项目"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)

            Spacer(minLength: 4)

            Button {
                MenuBarState.resignTextFocus()
                newProjectHeight = min(max(ceil(contentHeight), 180), 340)
                withAnimation(.easeInOut(duration: 0.22)) {
                    state.isAddingProjectInDrawer = true
                }
            } label: {
                Label(locale.text("新接入"), systemImage: "plus")
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .menuBarProminentGlassCapsule(tint: .contextsActionBlue)
            }
            .buttonStyle(NoFlashButtonStyle())
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
            DispatchQueue.main.async {
                if h > 30 && abs(headerHeight - h) >= 1.0 {
                    headerHeight = h
                }
            }
        }
    }

    private func projectRow(_ task: ContextTask) -> some View {
        let isSelected = task.id == state.selectedTaskId

        return SwipeableProjectRow(
            task: task,
            isSelected: isSelected,
            isHovered: false,
            openSwipeTaskId: $openSwipeTaskId,
            openSwipeOffset: $openSwipeOffset,
            onSelect: {
                MenuBarState.resignTextFocus()
                state.selectedTaskId = task.id
                state.presentPopover(nil)
            },
            onTogglePin: {
                let session = state.toastSession
                store.toggleTaskPin(taskId: task.id) { _, saved in
                    guard !saved, state.toastSession == session else { return }
                    state.showToast(locale.text("更改置顶状态失败"), isError: true)
                }
            },
            onDelete: {
                let session = state.toastSession
                Task {
                    let removed = await store.deleteTask(taskId: task.id)
                    guard !removed, state.toastSession == session else { return }
                    state.showToast(String(format: locale.text("%@失败"), locale.text("移除")), isError: true)
                }
            },
            onHoverChanged: { _ in }
        )
    }
}

struct GoalContextHoverPopoverView: View {
    @Environment(\.locale) private var locale
    let primaryGoal: String?
    let extraLines: [String]
    var onIdealHeightChange: ((CGFloat) -> Void)? = nil
    let onHoverChange: (Bool) -> Void

    @State private var contentHeight: CGFloat = 140

    private var maxHeight: CGFloat { 320 }

    private var activeHeight: CGFloat {
        min(max(ceil(contentHeight), 96), maxHeight)
    }

    var body: some View {
        let overflows = contentHeight > maxHeight

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "flag.pattern.checkered.2.crossed")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)

                    Text(locale.text("目标与上下文"))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                }

                if let primaryGoal, !primaryGoal.isEmpty {
                    Text(verbatim: primaryGoal)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineSpacing(3.5)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !extraLines.isEmpty {
                    if primaryGoal?.isEmpty == false {
                        Divider().opacity(0.32)
                    }

                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(Array(extraLines.enumerated()), id: \.offset) { _, line in
                            Text(verbatim: line)
                                .font(.callout)
                                .foregroundStyle(.primary)
                                .lineSpacing(3.5)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .nativeScrollEdgeFeather(
                enabled: overflows,
                topClearHeight: 0,
                topFeather: 26,
                bottomClearHeight: 0,
                bottomFeather: 26
            )
            .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
                DispatchQueue.main.async {
                    if h > 40 && abs(contentHeight - h) >= 1.5 {
                        contentHeight = h
                    }
                }
            }
        }
        .scrollIndicators(.never)
        .scrollDisabled(!overflows)
        .frame(
            width: 320,
            height: onIdealHeightChange == nil ? activeHeight : nil,
            alignment: .top
        )
        .frame(maxHeight: onIdealHeightChange == nil ? activeHeight : .infinity, alignment: .top)
        .onAppear {
            DispatchQueue.main.async {
                onIdealHeightChange?(activeHeight)
            }
        }
        .onChange(of: activeHeight) { _, next in
            DispatchQueue.main.async {
                onIdealHeightChange?(next)
            }
        }
        .onHover { onHoverChange($0) }
    }
}

struct WorkspaceHealthPopoverView: View {
    @Environment(\.locale) private var locale
    let task: ContextTask
    let store: ContextsStore
    @Bindable var state: MenuBarState
    var onIdealHeightChange: ((CGFloat) -> Void)? = nil

    @State private var contentHeight: CGFloat = 290
    @State private var headerHeight: CGFloat = 46
    @State private var availableCLIs: [DetectedAgentCLI] = []
    @State private var isHoveringOrganizeRow = false

    private var health: WorkspaceHealth {
        task.workspaceHealth ?? WorkspaceHealth(
            score: 0,
            grade: "poor",
            vaultPath: "",
            vaultReady: false,
            symlinkCount: 0,
            brokenSymlinkCount: 0,
            workspaceDocCount: 0,
            indexedDocCount: task.nonSessionItems.count,
            unindexedDocCount: 0,
            missingCount: task.missingCount,
            outdatedCount: task.nonSessionItems.count { $0.status == "superseded" },
            incorrectCount: task.nonSessionItems.count { $0.status == "incorrect" },
            hasProjectMap: !(task.workspaceMap?.projectMapPath.isEmpty ?? true),
            projectMapOversized: false,
            hasGoal: !task.currentSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            activeMemoryCount: task.activeMemoryCount,
            ctxCallCount: 0
        )
    }

    private var needsAgentOrganization: Bool {
        task.needsDecisionReview || task.needsInitialOrganization || !health.hasProjectMap || !health.hasGoal || health.projectMapOversized == true
    }

    private var activeHeight: CGFloat {
        min(max(ceil(contentHeight), 250), 440)
    }

    private var healthSummaryLine: String {
        if task.needsDecisionReview {
            return locale.text("现行判断超过 10 条。整理时会保留置顶判断，合并重复项，将阶段性细节归档。")
        }
        if health.projectMapOversized == true {
            return locale.text("项目地图超过 150 行。整理时会将详细历程与长期理念分开归档，并保留原文链接。")
        }
        if needsAgentOrganization {
            return locale.text("让 Agent 梳理项目目标和关键判断，补全项目地图。")
        }
        if health.vaultReady && health.unindexedDocCount == 0 && health.brokenSymlinkCount == 0 {
            return String(format: locale.text("已为 Agent 建立 %lld 条无损索引，原文件夹保持原样。"), health.symlinkCount)
        }
        return locale.text("当前工作区尚有未整理项，刷新索引即可同步最新文件。")
    }

    var body: some View {
        let overflows = contentHeight > 440

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(locale.text(health.gradeKey))
                            .font(.system(size: 26, weight: .bold, design: .rounded))
                            .foregroundStyle(health.gradeColor)
                        Text(verbatim: healthSummaryLine)
                            .font(.footnote)
                            .foregroundStyle(.primary)
                            .lineSpacing(2.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 4)

                    Text(verbatim: "\(health.score) / 100")
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 4)

                if needsAgentOrganization {
                    organizeControl
                    latestOrganizeResult
                }

                Divider().opacity(0.32).padding(.horizontal, 4)

                VStack(alignment: .leading, spacing: 10) {
                    diagnosticRow(
                        ok: health.vaultReady && health.brokenSymlinkCount == 0,
                        warning: health.vaultReady && health.brokenSymlinkCount > 0,
                        title: locale.text("Agent 索引库"),
                        detail: health.vaultReady
                            ? String(format: locale.text("已同步 %lld 条无损索引"), health.symlinkCount)
                            : locale.text("尚未建立，点击下方刷新即可生成")
                    )

                    diagnosticRow(
                        ok: health.workspaceDocCount > 0 ? (health.unindexedDocCount == 0 && health.missingCount == 0) : health.indexedDocCount > 0,
                        warning: health.unindexedDocCount > 0 || health.missingCount > 0,
                        title: locale.text("工作区资料覆盖"),
                        detail: coverageDetail
                    )

                    diagnosticRow(
                        ok: !needsAgentOrganization,
                        warning: health.hasProjectMap || health.hasGoal,
                        title: locale.text("项目地图与目标"),
                        detail: health.projectMapOversized == true
                            ? locale.text("项目地图过长，建议整理")
                            : locale.text((health.hasProjectMap && health.hasGoal) ? "已解析项目地图与目标" : "尚未建立项目地图，需由 Agent 整理生成")
                    )

                    diagnosticRow(
                        ok: health.resolvedCtxCallCount > 0,
                        warning: false,
                        title: locale.text("Agent 实际取用"),
                        detail: ctxCallDetail
                    )
                }
                .padding(.horizontal, 4)

                GlassEffectContainer(spacing: 8) {
                    VStack(spacing: 8) {
                        if !needsAgentOrganization {
                            latestOrganizeResult
                            organizeControl
                        }

                        HStack(spacing: 8) {
                            if !health.vaultPath.isEmpty || !task.workspacePath.isEmpty {
                                Button {
                                    revealVaultOrWorkspace()
                                } label: {
                                    Label {
                                        Text(locale.text("查看索引库"))
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.85)
                                    } icon: {
                                        Image(systemName: AppSymbols.folderOpen)
                                    }
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 12)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 32)
                                    .glassEffect(.regular.interactive(), in: .capsule)
                                    .contentShape(.capsule)
                                }
                                .buttonStyle(NoFlashButtonStyle())
                            }

                            Button {
                                triggerRefresh()
                            } label: {
                                HStack(spacing: 6) {
                                    if store.showsIndexProgress(for: task.id) {
                                        SparkleLoadingView(size: 13)
                                    } else {
                                        Image(systemName: "arrow.clockwise")
                                            .font(.callout.weight(.semibold))
                                    }
                                    Text(locale.text("刷新索引"))
                                        .font(.callout.weight(.semibold))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                }
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: .capsule)
                                .contentShape(.capsule)
                            }
                            .buttonStyle(NoFlashButtonStyle())
                            .disabled(store.isRefreshingWorkspace)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 48)
            .padding(.bottom, 14)
            .nativeScrollEdgeFeather(
                enabled: overflows,
                topClearHeight: 44,
                topFeather: 32,
                bottomClearHeight: 0,
                bottomFeather: 30
            )
            .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
                let total = h
                DispatchQueue.main.async {
                    if h > 80 && abs(contentHeight - total) >= 1.5 {
                        contentHeight = total
                    }
                }
            }
        }
        .scrollIndicators(.never)
        .scrollDisabled(!overflows)
        .overlay(alignment: .top) {
            headerBar
        }
        .frame(
            width: 348,
            height: onIdealHeightChange == nil ? activeHeight : nil,
            alignment: .top
        )
        .frame(maxHeight: onIdealHeightChange == nil ? activeHeight : .infinity, alignment: .top)
        .onAppear {
            availableCLIs = AgentOrganizeDispatcher.detectAvailableCLIs()
            DispatchQueue.main.async {
                onIdealHeightChange?(activeHeight)
            }
        }
        .onChange(of: activeHeight) { _, next in
            DispatchQueue.main.async {
                onIdealHeightChange?(next)
            }
        }
        .onDisappear {
            isHoveringOrganizeRow = false
        }
    }

    @ViewBuilder
    private var organizeControl: some View {
        if !task.workspacePath.isEmpty {
            let _ = store.organizePreferenceVersion
            let chosen = store.preferredOrganizeAgent(forTaskId: task.id)
            let resolved = AgentOrganizeDispatcher.resolvedTarget(forChoice: chosen, available: availableCLIs)
            let resolvedName = resolved?.clientName ?? chosen.clientDisplayName
            let runningAgent = store.organizingAgentByTaskId[task.id]
            let isOrganizing = runningAgent != nil || store.organizingTaskIds.contains(task.id)
            let showPicker = isHoveringOrganizeRow && !isOrganizing

            ZStack(alignment: .trailing) {
                Button {
                    triggerOrganize()
                } label: {
                    Label {
                        Text(
                            verbatim: isOrganizing
                                ? String(format: locale.text("%@ 正在整理…"), runningAgent ?? resolvedName)
                                : (resolved != nil
                                    ? String(format: locale.text("交由 %@ 整理"), resolvedName)
                                    : locale.text("交由 Agent 整理"))
                        )
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    } icon: {
                        if isOrganizing {
                            SparkleLoadingView(size: 13)
                        } else {
                            OrganizeAgentIcon(
                                provider: resolved?.choice.providerIconKey ?? chosen.providerIconKey,
                                highlighted: needsAgentOrganization
                            )
                        }
                    }
                    .font(.callout.weight(.semibold))
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity)
                    .frame(height: 34)
                    .modifier(RefreshButtonGlassStyle(isProminent: needsAgentOrganization))
                }
                .buttonStyle(NoFlashButtonStyle())
                .disabled(isOrganizing)
                .padding(.trailing, showPicker ? 42 : 0)

                if showPicker {
                    AgentOrganizePickerMenu(
                        taskId: task.id,
                        store: store,
                        availableCLIs: availableCLIs,
                        diameter: 34,
                        iconSize: 10,
                        disabled: isOrganizing
                    )
                    .transition(.scale(scale: 0.78).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .contentShape(.rect)
            .onHover { inside in
                withAnimation(.spring(duration: 0.22, bounce: 0.14)) {
                    isHoveringOrganizeRow = inside
                }
            }
            .animation(.spring(duration: 0.22, bounce: 0.14), value: showPicker)
        }
    }

    private struct RefreshButtonGlassStyle: ViewModifier {
        let isProminent: Bool

        @ViewBuilder
        func body(content: Content) -> some View {
            if isProminent {
                content.menuBarProminentGlassCapsule(tint: .contextsActionBlue)
            } else {
                content
                    .foregroundStyle(.primary)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .contentShape(.capsule)
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Text(locale.text("上下文整洁度"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary)
            Spacer(minLength: 4)
            Text(verbatim: task.title)
                .font(.footnote)
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
            DispatchQueue.main.async {
                if h > 28 && abs(headerHeight - h) >= 1.0 {
                    headerHeight = h
                }
            }
        }
    }

    private var coverageDetail: String {
        if health.workspaceDocCount > 0 {
            let base = String(format: locale.text("已索引 %lld / %lld 份工作区资料"), health.indexedDocCount, health.workspaceDocCount)
            if health.unindexedDocCount > 0 {
                return "\(base) · " + String(format: locale.text("仍有 %lld 份新文件待索引"), health.unindexedDocCount)
            }
            return base
        }
        return String(format: locale.text("未绑定本地目录，已记录 %lld 份资料"), health.indexedDocCount)
    }

    private var ctxCallDetail: String {
        let count = health.resolvedCtxCallCount
        if count > 0 {
            return String(format: locale.text("对话中 Agent 已自动查过 %lld 次本项目资料"), count)
        }
        return locale.text("还没用上；下次跟 Agent 聊这个项目时它会自动来取资料")
    }

    private func diagnosticRow(ok: Bool, warning: Bool, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: ok ? "checkmark.circle.fill" : (warning ? "exclamationmark.triangle.fill" : "circle.dashed"))
                .font(.callout)
                .foregroundStyle(ok ? Color.green : (warning ? Color.contextsOutdatedYellow : Color.primary))
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                Text(verbatim: detail)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var latestOrganizeResult: some View {
        if let outcome = store.lastOrganizeOutcomeByTaskId[task.id] {
            organizeOutcomeBlock(outcome)
                .padding(.horizontal, 4)
        }
    }

    private func organizeOutcomeBlock(_ outcome: WorkspaceOrganizeOutcome) -> some View {
        let timeLabel = ContextDateFormatter.relativeDateTime(
            for: outcome.completedAt.ISO8601Format(),
            locale: locale
        )
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                ProviderBrandIcon(provider: outcome.agentName, size: 12)
                    .foregroundStyle(.primary)
                Text(String(format: locale.text("最近由 %@ 整理"), outcome.agentName))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                Text(verbatim: timeLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.primary)
            }

            Text(
                verbatim: outcome.hasChanges
                    ? outcome.summaryText(locale: locale)
                    : locale.text("工作区已是最新，未发现新增变更")
            )
            .font(.footnote)
            .foregroundStyle(.primary)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func triggerOrganize() {
        AgentOrganizeActionRunner.trigger(for: task, store: store, state: state, locale: locale)
    }

    private func revealVaultOrWorkspace() {
        let fm = FileManager.default
        if !health.vaultPath.isEmpty, fm.fileExists(atPath: health.vaultPath) {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: health.vaultPath)
            return
        }
        if !task.workspacePath.isEmpty, fm.fileExists(atPath: task.workspacePath) {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: task.workspacePath)
        }
    }

    private func triggerRefresh() {
        let session = state.toastSession
        Task {
            let added = await store.refreshWorkspace(taskId: task.id, showWave: false)
            guard state.toastSession == session else { return }
            guard let added else {
                state.showToast(locale.text("刷新工作区失败，请重试"), isError: true)
                return
            }
            if added > 0 {
                state.showToast(String(format: locale.text("已补充 %lld 份工作区资料"), added))
            }
        }
    }
}
