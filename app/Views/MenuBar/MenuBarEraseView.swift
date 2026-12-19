import AppKit
import SwiftUI

struct MenuBarEraseView: View {
    @Environment(\.locale) private var locale
    let material: UnifiedMaterial
    let store: ContextsStore
    @Bindable var state: MenuBarState
    let containerSize: CGSize
    let onTriggerEraseWave: (CGPoint) -> Void
    var onIdealHeightChange: ((CGFloat) -> Void)? = nil
    let onCancel: () -> Void
    var onErased: (() -> Void)? = nil
    let onDone: () -> Void

    @State private var preview: PrivateErasePreview?
    @State private var loading = true
    @State private var removeMapMatches = true
    @State private var extraKeyword = ""
    @State private var showExtraFilter = false
    @State private var erasing = false
    @State private var result: PrivateEraseResult?
    @State private var buttonOrigin = CGPoint(x: 0.65, y: 0.85)
    @State private var scrollContentHeight: CGFloat = 350

    private var extraTerms: [String] {
        extraKeyword
            .split(whereSeparator: { $0 == "," || $0 == "，" || $0.isWhitespace })
            .map(String.init)
            .filter { $0.count >= 2 }
    }

    @ViewBuilder
    var body: some View {
        if let result {
            erasedSummary(result)
        } else {
            let overflows = scrollContentHeight > 492
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    if loading {
                        HStack(spacing: 8) {
                            SparkleLoadingView(size: 14)
                            Text(locale.text("正在梳理受影响的记录…"))
                                .font(.callout)
                                .foregroundStyle(.primary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 24)
                    } else if let preview {
                        eraseConfirmation(preview)
                    } else {
                        Text(locale.text("未找到该资料的局部记录。"))
                            .font(.callout)
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 52)
                .padding(.bottom, 10)
                .nativeScrollEdgeFeather(
                    enabled: overflows,
                    topClearHeight: 48,
                    topFeather: 32,
                    bottomClearHeight: 0,
                    bottomFeather: 30
                )
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
                    guard !loading else { return }
                    let total = h
                    DispatchQueue.main.async {
                        if h > 60 && abs(scrollContentHeight - total) >= 1.5 {
                            scrollContentHeight = total
                            onIdealHeightChange?(total)
                        }
                    }
                }
            }
            .scrollDisabled(!overflows)
            .scrollIndicators(.never)
            .task(id: material.canonicalKey) {
                await reloadPreview()
            }
        }
    }

    private func eraseConfirmation(_ preview: PrivateErasePreview) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(locale.text("从 Contexts 中移除"))
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(locale.text("仅清除索引、关联与记忆并屏蔽重扫，电脑原文件不受影响。"))
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4)

            Divider()
                .opacity(0.28)
                .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 7) {
                statRow(label: locale.text("已关联项目"), value: "\(preview.linkedTaskCount)")
                statRow(label: locale.text("关联判断与备注"), value: "\(preview.affectedMemoryCount)")
                statRow(label: locale.text("修改记录"), value: "\(preview.revisionCount)")
            }
            .padding(.horizontal, 4)

            if !preview.mapMatches.isEmpty {
                Divider()
                    .opacity(0.28)
                    .padding(.horizontal, 4)

                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        removeMapMatches.toggle()
                    } label: {
                        HStack(spacing: 8) {
                            ZStack {
                                if removeMapMatches {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 18, height: 18)
                                        .background(Color.accentColor.opacity(0.82), in: .circle)
                                        .glassEffect(.regular.tint(.accentColor.opacity(0.35)).interactive(), in: .circle)
                                } else {
                                    Circle()
                                        .strokeBorder(Color.primary.opacity(0.30), lineWidth: 1.2)
                                        .frame(width: 18, height: 18)
                                        .glassEffect(.regular.interactive(), in: .circle)
                                }
                            }
                            .frame(width: 18, height: 18)

                            Text(String(format: locale.text("同时清理项目摘要中的 %lld 条相关条目"), preview.mapMatches.count))
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(NoFlashButtonStyle())

                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Color.primary.opacity(0.22))
                            .frame(width: 2)

                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(preview.mapMatches.prefix(4)) { match in
                                Text(verbatim: "L\(match.lineNumber): \(match.text)")
                                    .font(.footnote.monospaced())
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                            }
                        }
                    }
                    .padding(.leading, 26)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 4)
            }

            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showExtraFilter.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(showExtraFilter ? 90 : 0))
                        Text(locale.text("按关键词补充清理（可选）"))
                            .font(.footnote.weight(.medium))
                        Spacer()
                    }
                    .foregroundStyle(.primary)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 4)
                    .contentShape(.rect)
                }
                .buttonStyle(NoFlashButtonStyle())

                if showExtraFilter {
                    HStack(spacing: 6) {
                        TextField(
                            "",
                            text: $extraKeyword,
                            prompt: Text(locale.text("如：旧版PRD、拉美五国")).foregroundStyle(.secondary)
                        )
                        .foregroundStyle(.primary)
                        .menuBarGlassField()
                        Button {
                            Task { await reloadPreview() }
                        } label: {
                            Text(locale.text("复查"))
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .glassEffect(.regular.interactive(), in: .capsule)
                                .contentShape(.capsule)
                        }
                        .buttonStyle(NoFlashButtonStyle())
                    }
                }
            }

            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        MenuBarState.resignTextFocus()
                        onCancel()
                    } label: {
                        Text(locale.text("取消"))
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.primary)
                            .menuBarGlassCapsule()
                    }
                    .buttonStyle(NoFlashButtonStyle())

                    HoldToDeleteButton(
                        title: locale.text("按住确认移除"),
                        holdingTitle: locale.text("继续按住…"),
                        disabled: erasing
                    ) {
                        executeErase()
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("detailPopover")) } action: { rect in
                        let next = CGPoint(
                            x: containerSize.width > 1 ? min(max(rect.midX / containerSize.width, 0.08), 0.92) : 0.65,
                            y: containerSize.height > 1 ? min(max(rect.midY / containerSize.height, 0.08), 0.92) : 0.85
                        )
                        DispatchQueue.main.async {
                            if abs(buttonOrigin.x - next.x) >= 0.005 || abs(buttonOrigin.y - next.y) >= 0.005 {
                                buttonOrigin = next
                            }
                        }
                    }
                }
            }
            .padding(.top, 2)
        }
    }

    private func erasedSummary(_ result: PrivateEraseResult) -> some View {
        let hasOriginalFile = result.existsOnDisk && !result.originalPath.isEmpty && material.kind != "paste"

        return VStack(spacing: 16) {
            VStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(Color.primary.opacity(0.10))
                        .frame(width: 54, height: 54)
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(.primary)
                }

                Text(locale.text("已从 Contexts 中移除"))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)

                Text(locale.text(hasOriginalFile ? "已加入屏蔽名单，原文件仍安全保留在磁盘" : "已清除关联记录并加入屏蔽名单"))
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 4)
            }

            VStack(spacing: 8) {
                statRow(label: locale.text("已清记录"), value: "\(result.removedCount)")
                Divider().opacity(0.22)
                statRow(label: locale.text("已清记忆"), value: "\(result.removedMemories)")
                Divider().opacity(0.22)
                statRow(label: locale.text("已清摘要"), value: "\(result.removedMapLines)")
            }
            .padding(.horizontal, 4)

            if hasOriginalFile {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: result.originalPath)])
                } label: {
                    Label(locale.text("在访达中显示"), systemImage: AppSymbols.folder)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .menuBarGlassCapsule()
                }
                .buttonStyle(NoFlashButtonStyle())
            }
        }
        .padding(.top, 56)
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { h in
            guard h > 80 else { return }
            DispatchQueue.main.async {
                onIdealHeightChange?(h)
            }
        }
    }

    private func statRow(label: String, value: String) -> some View {
        HStack {
            Text(verbatim: label)
                .font(.footnote)
                .foregroundStyle(.primary)
            Spacer()
            Text(verbatim: value)
                .font(.footnote.monospacedDigit().weight(.semibold))
                .foregroundStyle(.primary)
        }
    }

    private func reloadPreview() async {
        loading = true
        defer { loading = false }
        preview = await store.previewPrivateErase(
            canonicalKey: material.canonicalKey,
            itemId: material.primaryItem.id,
            extraTerms: extraTerms
        )
    }

    private func executeErase() {
        MenuBarState.resignTextFocus()
        erasing = true
        let session = state.toastSession
        onTriggerEraseWave(buttonOrigin)
        let startedAt = ContinuousClock.now

        Task {
            defer { erasing = false }
            if let res = await store.eraseMaterial(
                canonicalKey: material.canonicalKey,
                itemId: material.primaryItem.id,
                removeMapMatches: removeMapMatches,
                extraTerms: extraTerms
            ) {
                let elapsed = ContinuousClock.now - startedAt
                let minWaveDuration = Duration.milliseconds(650)
                if elapsed < minWaveDuration {
                    try? await Task.sleep(for: minWaveDuration - elapsed)
                }
                withAnimation(.easeInOut(duration: 0.28)) {
                    result = res
                }
                onErased?()
            } else if state.toastSession == session {
                state.showToast(String(format: locale.text("%@失败"), locale.text("移除")), isError: true)
            }
        }
    }
}
