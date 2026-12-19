import AppKit
import QuartzCore
import SwiftUI

extension Color {
    static var contextsOutdatedYellow: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            if match == .darkAqua {
                return NSColor(srgbRed: 1.0, green: 0.84, blue: 0.16, alpha: 1.0)
            }
            return NSColor(srgbRed: 0.84, green: 0.60, blue: 0.0, alpha: 1.0)
        })
    }

    static var contextsActionBlue: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            if match == .darkAqua {
                return NSColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 1.0)
            }
            return NSColor(srgbRed: 0.00, green: 0.48, blue: 1.0, alpha: 1.0)
        })
    }

    static var contextsAccentText: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            if match == .darkAqua {
                return NSColor(srgbRed: 0.46, green: 0.78, blue: 1.0, alpha: 1.0)
            }
            return NSColor(srgbRed: 0.0, green: 0.40, blue: 0.90, alpha: 1.0)
        })
    }

    static var contextsCoeditedBg: Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            if match == .darkAqua {
                return NSColor(srgbRed: 0.36, green: 0.72, blue: 1.0, alpha: 0.24)
            }
            return NSColor(srgbRed: 0.0, green: 0.46, blue: 1.0, alpha: 0.14)
        })
    }
}

struct SparkleLoadingView: View {
    var size: CGFloat = 14

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var sheenPhase: CGFloat = -0.8
    @State private var isBouncing = false

    private let darkAuraStops: [Gradient.Stop] = [
        .init(color: Color(.sRGB, red: 0.22, green: 0.56, blue: 1.00), location: 0.00),
        .init(color: Color(.sRGB, red: 0.58, green: 0.82, blue: 1.00), location: 0.32),
        .init(color: Color(.sRGB, red: 0.96, green: 0.98, blue: 1.00), location: 0.54),
        .init(color: Color(.sRGB, red: 0.46, green: 0.68, blue: 1.00), location: 0.78),
        .init(color: Color(.sRGB, red: 0.54, green: 0.52, blue: 0.92), location: 1.00),
    ]

    private let lightAuraStops: [Gradient.Stop] = [
        .init(color: Color(.sRGB, red: 0.00, green: 0.36, blue: 0.88), location: 0.00),
        .init(color: Color(.sRGB, red: 0.08, green: 0.50, blue: 0.98), location: 0.30),
        .init(color: Color(.sRGB, red: 0.38, green: 0.68, blue: 1.00), location: 0.52),
        .init(color: Color(.sRGB, red: 0.16, green: 0.40, blue: 0.92), location: 0.76),
        .init(color: Color(.sRGB, red: 0.32, green: 0.28, blue: 0.80), location: 1.00),
    ]

    var body: some View {
        let stops = colorScheme == .dark ? darkAuraStops : lightAuraStops
        let glyph = Image(systemName: "sparkles")
            .font(.system(size: size, weight: .semibold))
            .symbolEffect(.bounce.byLayer, options: .repeating.speed(0.9), value: isBouncing)

        ZStack {
            LinearGradient(stops: stops, startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay {
                    if !reduceMotion {
                        LinearGradient(
                            colors: [.clear, .white.opacity(colorScheme == .dark ? 0.82 : 0.62), .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .scaleEffect(x: 1.5, y: 1.5)
                        .offset(x: sheenPhase * size * 2.2, y: sheenPhase * size * 1.3)
                    }
                }
                .mask {
                    glyph
                }
        }
        .frame(width: ceil(size * 1.4), height: ceil(size * 1.4), alignment: .center)
        .accessibilityLabel("Loading")
        .onAppear {
            guard !reduceMotion else { return }
            isBouncing = true
            withAnimation(.easeInOut(duration: 1.35).repeatForever(autoreverses: true)) {
                sheenPhase = 0.8
            }
        }
    }
}

struct NoFlashButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.80 : 1.0)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
    }
}

private struct MenuBarCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let isHovered: Bool
    let isSelected: Bool
    let isInteractive: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let fill = isSelected ? Color.primary.opacity(0.10) : (isHovered ? Color.primary.opacity(0.035) : Color.clear)
        let glass: Glass = if isSelected {
            .regular.tint(.accentColor.opacity(0.32)).interactive()
        } else if isInteractive {
            .regular.interactive()
        } else {
            .regular
        }

        content
            .background(fill, in: shape)
            .glassEffect(glass, in: shape)
    }
}

private struct MenuBarGlassCapsuleModifier: ViewModifier {
    let tint: Color?

    func body(content: Content) -> some View {
        let glass: Glass = if let tint {
            .regular.tint(tint.opacity(0.24)).interactive()
        } else {
            .regular.interactive()
        }
        content
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(minHeight: 32)
            .background(tint?.opacity(0.08) ?? .clear, in: .capsule)
            .glassEffect(glass, in: .capsule)
            .contentShape(.capsule)
    }
}

private struct MenuBarProminentGlassCapsuleModifier: ViewModifier {
    let tint: Color

    func body(content: Content) -> some View {
        content
            .foregroundStyle(.white)
            .glassEffect(.regular.tint(tint).interactive(), in: .capsule)
            .contentShape(.capsule)
    }
}

private struct MenuBarGlassFieldModifier: ViewModifier {
    let capsule: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        let base = content
            .textFieldStyle(.plain)
            .foregroundStyle(.primary)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)

        if capsule {
            base.glassEffect(.regular, in: .capsule)
        } else {
            base.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

private struct MenuBarGlassEditorModifier: ViewModifier {
    let minHeight: CGFloat
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .scrollContentBackground(.hidden)
            .scrollIndicators(.never)
            .foregroundStyle(.primary)
            .padding(8)
            .frame(minHeight: minHeight)
            .glassEffect(.regular, in: shape)
    }
}

struct MenuBarHairlineDivider: View {
    var opacity: Double = 0.14

    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(opacity))
            .frame(height: 0.5)
    }
}

private struct ScrollEdgeFeatherProbeView: NSViewRepresentable {
    let enabled: Bool
    let topClearHeight: CGFloat
    let topFeather: CGFloat
    let bottomClearHeight: CGFloat
    let bottomFeather: CGFloat

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> ProbeNSView {
        let view = ProbeNSView(frame: .zero)
        view.wantsLayer = true
        view.onAttach = { [weak coordinator = context.coordinator, weak view] in
            guard let coordinator, let view else { return }
            coordinator.attachIfNeeded(from: view)
        }
        return view
    }

    func updateNSView(_ nsView: ProbeNSView, context: Context) {
        nsView.onAttach = { [weak coordinator = context.coordinator, weak nsView] in
            guard let coordinator, let nsView else { return }
            coordinator.attachIfNeeded(from: nsView)
        }
        context.coordinator.configure(
            probeView: nsView,
            enabled: enabled,
            topClearHeight: topClearHeight,
            topFeather: topFeather,
            bottomClearHeight: bottomClearHeight,
            bottomFeather: bottomFeather
        )
    }

    static func dismantleNSView(_ nsView: ProbeNSView, coordinator: Coordinator) {
        nsView.onAttach = nil
        coordinator.teardown()
    }

    final class ProbeNSView: NSView {
        var onAttach: (() -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onAttach?()
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            onAttach?()
        }
    }

    @MainActor
    final class Coordinator {
        private weak var scrollView: NSScrollView?
        private weak var observedDocView: NSView?
        private var boundsObserver: NSObjectProtocol?
        private var svFrameObserver: NSObjectProtocol?
        private var docFrameObserver: NSObjectProtocol?
        private var gradientLayer: CAGradientLayer?

        private var enabled = true
        private var topClearHeight: CGFloat = 0
        private var topFeather: CGFloat = 34
        private var bottomClearHeight: CGFloat = 0
        private var bottomFeather: CGFloat = 32
        private var scheduledDeferredUpdate = false

        private static func softEase(_ t: Double) -> Double {
            let x = min(max(t, 0.0), 1.0)
            return 0.5 - 0.5 * cos(.pi * x)
        }

        private static func softRamp(_ t: Double) -> Double {
            let x = min(max(t, 0.0), 1.0)
            let cosine = 0.5 - 0.5 * cos(.pi * x)
            return pow(cosine, 1.45)
        }

        func configure(
            probeView: NSView,
            enabled: Bool,
            topClearHeight: CGFloat,
            topFeather: CGFloat,
            bottomClearHeight: CGFloat,
            bottomFeather: CGFloat
        ) {
            self.enabled = enabled
            self.topClearHeight = topClearHeight
            self.topFeather = topFeather
            self.bottomClearHeight = bottomClearHeight
            self.bottomFeather = bottomFeather
            attachIfNeeded(from: probeView)
            scheduleDeferredMaskUpdate()
        }

        func attachIfNeeded(from probeView: NSView) {
            guard let sv = probeView.enclosingScrollView else { return }
            let docView = sv.documentView
            if scrollView === sv && observedDocView === docView && boundsObserver != nil {
                scheduleDeferredMaskUpdate()
                return
            }

            clearMask()
            removeObservers()
            scrollView = sv
            observedDocView = docView

            sv.postsFrameChangedNotifications = true
            sv.contentView.postsBoundsChangedNotifications = true
            docView?.postsFrameChangedNotifications = true

            boundsObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: sv.contentView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.scheduleDeferredMaskUpdate()
                }
            }

            svFrameObserver = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification,
                object: sv,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.scheduleDeferredMaskUpdate()
                }
            }

            if let docView {
                docFrameObserver = NotificationCenter.default.addObserver(
                    forName: NSView.frameDidChangeNotification,
                    object: docView,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.scheduleDeferredMaskUpdate()
                    }
                }
            }

            scheduleDeferredMaskUpdate()
        }

        private func scheduleDeferredMaskUpdate() {
            guard !scheduledDeferredUpdate else { return }
            scheduledDeferredUpdate = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduledDeferredUpdate = false
                self.updateMask()
            }
        }

        func teardown() {
            removeObservers()
            clearMask()
            gradientLayer = nil
            scrollView = nil
            observedDocView = nil
        }

        private func removeObservers() {
            if let boundsObserver {
                NotificationCenter.default.removeObserver(boundsObserver)
                self.boundsObserver = nil
            }
            if let svFrameObserver {
                NotificationCenter.default.removeObserver(svFrameObserver)
                self.svFrameObserver = nil
            }
            if let docFrameObserver {
                NotificationCenter.default.removeObserver(docFrameObserver)
                self.docFrameObserver = nil
            }
        }

        private func clearMask() {
            guard let sv = scrollView, let hostLayer = sv.layer, hostLayer.mask === gradientLayer else {
                return
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            hostLayer.mask = nil
            CATransaction.commit()
        }

        private func updateMask() {
            guard enabled, let sv = scrollView, sv.window != nil else {
                clearMask()
                return
            }

            let clipView = sv.contentView
            let clipBounds = clipView.bounds
            let docHeight = sv.documentView?.frame.height ?? clipBounds.height
            let scrolledFromTop: CGFloat
            let remainingBelow: CGFloat

            if clipView.isFlipped {
                let minY = -sv.contentInsets.top
                scrolledFromTop = max(0, clipBounds.minY - minY)
                remainingBelow = max(0, (docHeight + sv.contentInsets.bottom) - clipBounds.maxY)
            } else {
                let minY = -sv.contentInsets.bottom
                let topOffset = max(0, docHeight - clipBounds.height - minY)
                scrolledFromTop = max(0, topOffset - clipBounds.origin.y)
                remainingBelow = max(0, clipBounds.origin.y - minY)
            }

            guard scrolledFromTop > 0.5 || remainingBelow > 0.5 else {
                clearMask()
                return
            }

            // SwiftUI owns the scroll view and can replace it during layout.
            // Apply the mask only when AppKit has already supplied a layer.
            guard let hostLayer = sv.layer else { return }
            let hostBounds = hostLayer.bounds
            let h = hostBounds.height
            guard h > 8, hostBounds.width > 8 else {
                clearMask()
                return
            }

            let topStrength = topFeather > 0 ? Self.softEase(Double(scrolledFromTop) / 26.0) : 0.0
            let bottomStrength = bottomFeather > 0 ? Self.softEase(Double(remainingBelow) / 28.0) : 0.0

            guard topStrength > 0.004 || bottomStrength > 0.004 else {
                clearMask()
                return
            }

            // Pull the clear boundary back into the header/footer zone so faded scrolling content
            // subtly overlaps behind crisp chrome while intruding less into readable content.
            var topClearSpan: CGFloat = 0
            var topRampSpan: CGFloat = 0
            if topStrength > 0.004 {
                if topClearHeight > 0.5 {
                    let overlap = min(topClearHeight * 0.56, 24)
                    topClearSpan = max(0, topClearHeight - overlap)
                    topRampSpan = max(topFeather + 6, 38)
                } else {
                    topClearSpan = 0
                    topRampSpan = max(topFeather - 2, 22)
                }
            }

            var bottomClearSpan: CGFloat = 0
            var bottomRampSpan: CGFloat = 0
            if bottomStrength > 0.004 {
                if bottomClearHeight > 0.5 {
                    let overlap = min(bottomClearHeight * 0.48, 16)
                    bottomClearSpan = max(0, bottomClearHeight - overlap)
                    bottomRampSpan = max(bottomFeather - 2, 30)
                } else {
                    bottomClearSpan = 0
                    bottomRampSpan = max(bottomFeather - 7, 20)
                }
            }

            // Prevent top and bottom ramps from crossing on compact popovers.
            let totalVerticalZone = (topClearSpan + topRampSpan) + (bottomClearSpan + bottomRampSpan)
            if totalVerticalZone > h - 4 {
                let scale = (h - 4) / max(totalVerticalZone, 1)
                topClearSpan *= scale
                topRampSpan *= scale
                bottomClearSpan *= scale
                bottomRampSpan *= scale
            }

            let gl = gradientLayer ?? {
                let layer = CAGradientLayer()
                layer.needsDisplayOnBoundsChange = false
                gradientLayer = layer
                return layer
            }()

            var colors: [CGColor] = []
            var locations: [NSNumber] = []
            let solidCG = CGColor(gray: 0, alpha: 1)
            let steps = 24

            if topStrength > 0.004 && (topClearSpan > 0.5 || topRampSpan > 0.5) {
                let topEdgeAlpha = max(0.0, 1.0 - topStrength)
                let topEdgeCG = CGColor(gray: 0, alpha: topEdgeAlpha)
                colors.append(topEdgeCG)
                locations.append(0.0)
                if topClearSpan > 0.5 {
                    let clearLoc = Double(min(topClearSpan / h, 0.96))
                    colors.append(topEdgeCG)
                    locations.append(NSNumber(value: clearLoc))
                }
                let startY = topClearSpan
                let spanY = max(topRampSpan, 0.5)
                for idx in 1...steps {
                    let t = Double(idx) / Double(steps)
                    let baseAlpha = Self.softRamp(t)
                    let alpha = 1.0 - topStrength * (1.0 - baseAlpha)
                    let loc = Double(min((startY + spanY * CGFloat(t)) / h, 0.98))
                    colors.append(CGColor(gray: 0, alpha: alpha))
                    locations.append(NSNumber(value: loc))
                }
            } else {
                colors.append(solidCG)
                locations.append(0.0)
            }

            if bottomStrength > 0.004 && (bottomClearSpan > 0.5 || bottomRampSpan > 0.5) {
                let topLimitY = topStrength > 0.004 ? (topClearSpan + topRampSpan) : 0
                let rampStart = max(h - bottomClearSpan - bottomRampSpan, topLimitY + 1)
                let clearStart = max(rampStart, h - bottomClearSpan)
                let span = max(clearStart - rampStart, 0.5)
                let bottomEdgeAlpha = max(0.0, 1.0 - bottomStrength)
                let bottomEdgeCG = CGColor(gray: 0, alpha: bottomEdgeAlpha)

                for idx in 0..<steps {
                    let t = Double(idx) / Double(steps)
                    let baseAlpha = 1.0 - Self.softRamp(t)
                    let alpha = 1.0 - bottomStrength * (1.0 - baseAlpha)
                    let loc = Double(min(max((rampStart + span * CGFloat(t)) / h, 0.02), 0.999))
                    colors.append(CGColor(gray: 0, alpha: alpha))
                    locations.append(NSNumber(value: loc))
                }
                if bottomClearSpan > 0.5 {
                    let clearLoc = Double(min(max(clearStart / h, 0.02), 0.999))
                    colors.append(bottomEdgeCG)
                    locations.append(NSNumber(value: clearLoc))
                }
                colors.append(bottomEdgeCG)
                locations.append(1.0)
            } else {
                colors.append(solidCG)
                locations.append(1.0)
            }

            let flipped = hostLayer.isGeometryFlipped
            let scale = sv.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            gl.frame = hostBounds
            gl.contentsScale = scale
            // Keep mask layer unflipped so hostLayer.isGeometryFlipped does not double-flip vertically.
            gl.isGeometryFlipped = false
            gl.startPoint = CGPoint(x: 0.5, y: flipped ? 0.0 : 1.0)
            gl.endPoint = CGPoint(x: 0.5, y: flipped ? 1.0 : 0.0)
            gl.colors = colors
            gl.locations = locations
            if hostLayer.mask !== gl {
                hostLayer.mask = gl
            }
            CATransaction.commit()
        }
    }
}

private struct NativeScrollEdgeFeatherModifier: ViewModifier {
    let enabled: Bool
    let topClearHeight: CGFloat
    let topFeather: CGFloat
    let bottomClearHeight: CGFloat
    let bottomFeather: CGFloat

    func body(content: Content) -> some View {
        content.background(alignment: .topLeading) {
            ScrollEdgeFeatherProbeView(
                enabled: enabled,
                topClearHeight: topClearHeight,
                topFeather: topFeather,
                bottomClearHeight: bottomClearHeight,
                bottomFeather: bottomFeather
            )
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
        }
    }
}

private struct HorizontalScrollEdgeFadeMaskModifier: ViewModifier {
    let leadingFade: CGFloat
    let trailingFade: CGFloat

    private var leadingStops: [Gradient.Stop] {
        [
            .init(color: .clear, location: 0.0),
            .init(color: .black.opacity(0.28), location: 0.35),
            .init(color: .black.opacity(0.75), location: 0.72),
            .init(color: .black, location: 1.0),
        ]
    }

    private var trailingStops: [Gradient.Stop] {
        [
            .init(color: .black, location: 0.0),
            .init(color: .black.opacity(0.75), location: 0.28),
            .init(color: .black.opacity(0.28), location: 0.65),
            .init(color: .clear, location: 1.0),
        ]
    }

    func body(content: Content) -> some View {
        if leadingFade <= 0 && trailingFade <= 0 {
            content
        } else {
            content.mask {
                HStack(spacing: 0) {
                    if leadingFade > 0 {
                        LinearGradient(stops: leadingStops, startPoint: .leading, endPoint: .trailing)
                            .frame(width: leadingFade)
                    }
                    Color.black
                    if trailingFade > 0 {
                        LinearGradient(stops: trailingStops, startPoint: .leading, endPoint: .trailing)
                            .frame(width: trailingFade)
                    }
                }
            }
        }
    }
}

/// Renders single-line text left-aligned at rest, and smoothly scrolls horizontally on hover when overflowing.
struct MarqueeText: View {
    let text: String
    var font: Font = .callout
    var foreground: Color = .primary
    var speed: CGFloat = 28
    var isActive: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var containerWidth: CGFloat = 0
    @State private var textWidth: CGFloat = 0
    @State private var offsetX: CGFloat = 0

    private let gap: CGFloat = 24

    private var overflows: Bool {
        containerWidth > 1 && textWidth > containerWidth + 1.5
    }

    private var shouldScroll: Bool {
        isActive && overflows && !reduceMotion
    }

    var body: some View {
        Group {
            if shouldScroll {
                Color.clear
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 18)
                    .overlay(alignment: .leading) {
                        HStack(spacing: gap) {
                            Text(verbatim: text)
                                .font(font)
                                .foregroundStyle(foreground)
                                .fixedSize(horizontal: true, vertical: false)
                            Text(verbatim: text)
                                .font(font)
                                .foregroundStyle(foreground)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .offset(x: offsetX)
                    }
                    .clipped()
                    .horizontalScrollEdgeMask(
                        leadingFade: offsetX < -1 ? 10 : 0,
                        trailingFade: 14
                    )
            } else {
                Text(verbatim: text)
                    .font(font)
                    .foregroundStyle(foreground)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 18, alignment: .leading)
                    .horizontalScrollEdgeMask(
                        leadingFade: 0,
                        trailingFade: overflows ? 12 : 0
                    )
            }
        }
        .background(alignment: .leading) {
            Text(verbatim: text)
                .font(font)
                .fixedSize(horizontal: true, vertical: false)
                .hidden()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { next in
                    DispatchQueue.main.async {
                        if abs(textWidth - next) >= 0.5 {
                            textWidth = next
                        }
                    }
                }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { next in
            DispatchQueue.main.async {
                if abs(containerWidth - next) >= 0.5 {
                    containerWidth = next
                }
            }
        }
        .task(id: "\(isActive)#\(text)#\(Int(containerWidth))#\(Int(textWidth))#\(reduceMotion)") {
            offsetX = 0
            guard shouldScroll else { return }
            let travel = textWidth + gap
            let duration = Double(travel / max(speed, 12))
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(240))
                guard !Task.isCancelled else { break }
                withAnimation(.linear(duration: duration)) {
                    offsetX = -travel
                }
                try? await Task.sleep(for: .milliseconds(Int(duration * 1000) + 180))
                guard !Task.isCancelled else { break }
                offsetX = 0
            }
        }
    }
}

struct LiquidGlassCircleIconLabel: View {
    let systemImage: String
    var fontSize: CGFloat = 14
    var weight: Font.Weight = .medium
    var foreground: Color = .primary
    var tintColor: Color? = nil
    var diameter: CGFloat = 32
    var isLoading: Bool = false

    private static func opticalOffset(for symbol: String) -> CGSize {
        switch symbol {
        case "chevron.left":
            CGSize(width: -0.75, height: 0)
        case "arrow.clockwise":
            CGSize(width: 0, height: -0.75)
        case "star", "star.fill":
            CGSize(width: 0, height: -0.5)
        case "magnifyingglass":
            CGSize(width: 0.25, height: 0.25)
        case "line.3.horizontal.decrease":
            CGSize(width: 0, height: 0.5)
        default:
            .zero
        }
    }

    var body: some View {
        let glass: Glass = if let tintColor {
            .regular.tint(tintColor).interactive()
        } else {
            .regular.interactive()
        }
        let resolvedForeground: Color = tintColor != nil ? .white : foreground
        let off = Self.opticalOffset(for: systemImage)

        ZStack {
            if isLoading {
                SparkleLoadingView(size: max(12, fontSize))
            } else {
                Image(systemName: systemImage)
                    .font(.system(size: fontSize, weight: weight))
                    .foregroundStyle(resolvedForeground)
                    .offset(off)
            }
        }
        .frame(width: diameter, height: diameter, alignment: .center)
        .glassEffect(glass, in: .circle)
        .contentShape(.circle)
    }
}

struct LiquidGlassCircleIconButton: View {
    let systemImage: String
    var fontSize: CGFloat = 14
    var weight: Font.Weight = .medium
    var foreground: Color = .primary
    var tintColor: Color? = nil
    var diameter: CGFloat = 32
    var isLoading: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            LiquidGlassCircleIconLabel(
                systemImage: systemImage,
                fontSize: fontSize,
                weight: weight,
                foreground: foreground,
                tintColor: tintColor,
                diameter: diameter,
                isLoading: isLoading
            )
        }
        .buttonStyle(NoFlashButtonStyle())
    }
}

struct SortMenuOption<Mode: Hashable & Sendable>: Identifiable {
    let value: Mode
    let title: String
    var id: Mode { value }
}

@MainActor
private final class SortMenuAnchorRef {
    weak var view: NSView?
}

@MainActor
private final class SortMenuRunner: NSObject {
    var onSelectTag: ((Int) -> Void)?

    @objc func selectMenuItem(_ sender: NSMenuItem) {
        onSelectTag?(sender.tag)
    }
}

private final class FlippedSortAnchorView: NSView {
    override var isFlipped: Bool { true }
}

private struct SortMenuAnchorRepresentable: NSViewRepresentable {
    let anchorRef: SortMenuAnchorRef

    func makeNSView(context: Context) -> NSView {
        let view = FlippedSortAnchorView(frame: .zero)
        view.wantsLayer = true
        anchorRef.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        anchorRef.view = nsView
    }
}

struct LiquidGlassSortMenuButton<Mode: Hashable & Sendable>: View {
    @Binding var selection: Mode
    let options: [SortMenuOption<Mode>]
    var helpText: String = ""

    @State private var anchorRef = SortMenuAnchorRef()
    @State private var runner = SortMenuRunner()

    var body: some View {
        LiquidGlassCircleIconButton(
            systemImage: AppSymbols.filter,
            fontSize: 13.5,
            weight: .medium
        ) {
            presentMenu()
        }
        .help(helpText)
        .background {
            SortMenuAnchorRepresentable(anchorRef: anchorRef)
                .allowsHitTesting(false)
        }
    }

    private func presentMenu() {
        guard let anchorView = anchorRef.view else { return }
        MenuBarState.resignTextFocus()
        let menu = NSMenu()
        menu.autoenablesItems = false
        var selectedItem: NSMenuItem?

        runner.onSelectTag = { idx in
            guard options.indices.contains(idx) else { return }
            let next = options[idx].value
            if selection != next {
                withAnimation(.easeInOut(duration: 0.18)) {
                    selection = next
                }
            }
        }

        for (idx, opt) in options.enumerated() {
            let item = NSMenuItem(
                title: opt.title,
                action: #selector(SortMenuRunner.selectMenuItem(_:)),
                keyEquivalent: ""
            )
            item.target = runner
            item.tag = idx
            item.state = (opt.value == selection) ? .on : .off
            if item.state == .on {
                selectedItem = item
            }
            menu.addItem(item)
        }

        menu.popUp(
            positioning: selectedItem,
            at: NSPoint(x: 0, y: anchorView.bounds.height + 6),
            in: anchorView
        )
    }
}

struct SecondaryPopoverAnchorTracker: NSViewRepresentable {
    let state: MenuBarState
    var pinTopOnResize: Bool = false

    func makeCoordinator() -> Coordinator {
        Coordinator(state: state)
    }

    func makeNSView(context: Context) -> NSView {
        let view = TrackingView()
        view.wantsLayer = true
        view.coordinator = context.coordinator
        context.coordinator.updateHostView(view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.updateHostView(nsView)
    }

    @MainActor
    final class TrackingView: NSView {
        weak var coordinator: Coordinator?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            coordinator?.handleWindowMove(view: self, window: window)
        }
    }

    @MainActor
    final class Coordinator {
        let state: MenuBarState

        init(state: MenuBarState) {
            self.state = state
        }

        func updateHostView(_ view: NSView) {
            guard state.activeSecondaryAnchorView !== view,
                  let win = view.window,
                  win.isVisible else {
                return
            }
            DispatchQueue.main.async { [weak self, weak view, weak win] in
                guard let self, let view, let win, win.isVisible else { return }
                if self.state.activeSecondaryAnchorView !== view {
                    self.state.activeSecondaryAnchorView = view
                }
            }
        }

        func handleWindowMove(view: NSView, window: NSWindow?) {
            guard let window else {
                DispatchQueue.main.async { [weak self, weak view] in
                    guard let self, let view else { return }
                    if self.state.activeSecondaryAnchorView === view {
                        self.state.activeSecondaryAnchorView = nil
                    }
                }
                return
            }

            DispatchQueue.main.async { [weak self, weak view, weak window] in
                guard let self, let view, let window, view.window === window, window.isVisible else { return }
                self.state.activeSecondaryAnchorView = view
            }
        }
    }
}

@MainActor
private final class RowSwipeScrollDispatcher {
    static let shared = RowSwipeScrollDispatcher()

    private struct Entry {
        weak var coordinator: RowSwipeScrollCoordinator?
    }

    private var entries: [Entry] = []
    private var monitor: Any?
    private weak var activeCoordinator: RowSwipeScrollCoordinator?

    func register(_ coordinator: RowSwipeScrollCoordinator) {
        entries.removeAll { $0.coordinator == nil || $0.coordinator === coordinator }
        entries.append(Entry(coordinator: coordinator))
        if monitor == nil {
            installMonitor()
        }
    }

    func unregister(_ coordinator: RowSwipeScrollCoordinator) {
        entries.removeAll { $0.coordinator == nil || $0.coordinator === coordinator }
        if activeCoordinator === coordinator {
            activeCoordinator = nil
        }
        if entries.isEmpty, let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func installMonitor() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let windowNumber = event.windowNumber
            let location = event.locationInWindow
            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            let isPrecise = event.hasPreciseScrollingDeltas
            let phaseRaw = event.phase.rawValue
            let momentumRaw = event.momentumPhase.rawValue

            let shouldConsume = MainActor.assumeIsolated {
                guard let self else { return false }
                return self.dispatchScroll(
                    windowNumber: windowNumber,
                    locationInWindow: location,
                    dx: dx,
                    dy: dy,
                    isPrecise: isPrecise,
                    phaseRaw: phaseRaw,
                    momentumRaw: momentumRaw
                )
            }
            return shouldConsume ? nil : event
        }
    }

    private func dispatchScroll(
        windowNumber: Int,
        locationInWindow: NSPoint,
        dx: CGFloat,
        dy: CGFloat,
        isPrecise: Bool,
        phaseRaw: UInt,
        momentumRaw: UInt
    ) -> Bool {
        if let active = activeCoordinator {
            let handled = active.handleScroll(
                windowNumber: windowNumber,
                locationInWindow: locationInWindow,
                dx: dx,
                dy: dy,
                isPrecise: isPrecise,
                phaseRaw: phaseRaw,
                momentumRaw: momentumRaw
            )
            let phase = NSEvent.Phase(rawValue: phaseRaw)
            let momentumPhase = NSEvent.Phase(rawValue: momentumRaw)
            if phase.contains(.ended) || phase.contains(.cancelled)
                || momentumPhase.contains(.ended) || momentumPhase.contains(.cancelled)
                || !active.isTrackingGesture {
                activeCoordinator = nil
            }
            if handled { return true }
        }

        entries.removeAll { $0.coordinator == nil }
        for entry in entries {
            guard let coordinator = entry.coordinator,
                  coordinator.contains(locationInWindow: locationInWindow, windowNumber: windowNumber)
            else {
                continue
            }
            let handled = coordinator.handleScroll(
                windowNumber: windowNumber,
                locationInWindow: locationInWindow,
                dx: dx,
                dy: dy,
                isPrecise: isPrecise,
                phaseRaw: phaseRaw,
                momentumRaw: momentumRaw
            )
            if coordinator.isTrackingGesture {
                activeCoordinator = coordinator
            }
            if handled { return true }
        }
        return false
    }
}

@MainActor
final class RowSwipeScrollCoordinator {
    private enum AxisLock {
        case undecided
        case horizontal
        case vertical
    }

    weak var hostView: NSView?
    var onDeltaX: ((CGFloat) -> Void)?
    var onGestureEnd: ((CGFloat) -> Void)?

    private var axis: AxisLock = .undecided
    private var swallowMomentum = false
    private var lastDx: CGFloat = 0

    var isTrackingGesture: Bool {
        axis == .horizontal || swallowMomentum
    }

    func install() {
        RowSwipeScrollDispatcher.shared.register(self)
    }

    func uninstall() {
        RowSwipeScrollDispatcher.shared.unregister(self)
    }

    fileprivate func contains(locationInWindow: NSPoint, windowNumber: Int) -> Bool {
        guard let hostView,
              let win = hostView.window,
              win.windowNumber == windowNumber,
              win.isVisible
        else {
            return false
        }
        let localPt = hostView.convert(locationInWindow, from: nil)
        return hostView.bounds.contains(localPt)
    }

    fileprivate func handleScroll(
        windowNumber: Int,
        locationInWindow: NSPoint,
        dx: CGFloat,
        dy: CGFloat,
        isPrecise: Bool,
        phaseRaw: UInt,
        momentumRaw: UInt
    ) -> Bool {
        guard isPrecise,
              let hostView,
              let win = hostView.window,
              win.windowNumber == windowNumber,
              win.isVisible
        else {
            return false
        }

        let localPt = hostView.convert(locationInWindow, from: nil)
        let inside = hostView.bounds.contains(localPt)

        let phase = NSEvent.Phase(rawValue: phaseRaw)
        let momentumPhase = NSEvent.Phase(rawValue: momentumRaw)

        if momentumPhase != [] {
            if swallowMomentum {
                if momentumPhase.contains(.ended) || momentumPhase.contains(.cancelled) {
                    swallowMomentum = false
                }
                return true
            }
            return false
        }

        if phase.contains(.mayBegin) || phase.contains(.began) {
            swallowMomentum = false
            axis = .undecided
            lastDx = 0
        }

        if phase.contains(.ended) || phase.contains(.cancelled) {
            if axis == .horizontal {
                swallowMomentum = true
                axis = .undecided
                let endDx = lastDx
                lastDx = 0
                onGestureEnd?(endDx)
                return true
            }
            axis = .undecided
            return false
        }

        if axis == .undecided {
            guard inside else { return false }
            if abs(dx) < 1.2 && abs(dy) < 1.2 {
                return false
            }
            if abs(dx) > abs(dy) * 1.25 {
                axis = .horizontal
            } else {
                axis = .vertical
                return false
            }
        }

        if axis == .vertical {
            return false
        }

        lastDx = dx
        onDeltaX?(dx)
        return true
    }
}

struct RowSwipeOverlayRepresentable: NSViewRepresentable {
    let coordinator: RowSwipeScrollCoordinator

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        coordinator.hostView = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        coordinator.hostView = nsView
    }
}

struct SwipeableUnlinkedWorkspaceRow: View {
    @Environment(\.locale) private var locale
    let workspace: DiscoveredWorkspace
    let isHovered: Bool
    let isBusy: Bool
    let isDisabled: Bool
    var isMultiSelect: Bool = false
    var isChecked: Bool = false
    @Binding var openSwipeRowId: String?
    let onHoverChanged: (Bool) -> Void
    let onConnect: () -> Void
    let onIgnore: () -> Void

    @State private var liveDragDelta: CGFloat = 0
    @State private var localHovered: Bool = false
    @State private var swipeCoordinator = RowSwipeScrollCoordinator()

    private var rowKey: String {
        workspace.workspacePath
    }

    private var baseOffset: CGFloat {
        (!isMultiSelect && openSwipeRowId == rowKey) ? -44 : 0
    }

    private var displayedOffset: CGFloat {
        isMultiSelect ? 0 : min(max(baseOffset + liveDragDelta, -52), 0)
    }

    private var revealProgress: CGFloat {
        min(1, max(0, (-displayedOffset - 4) / 34))
    }

    var body: some View {
        ZStack(alignment: .leading) {
            Button {
                guard !isDisabled else { return }
                onConnect()
            } label: {
                ZStack {
                    if isChecked {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.white)
                    } else {
                        Circle()
                            .strokeBorder(Color.primary.opacity(0.28), lineWidth: 1.2)
                    }
                }
                .frame(width: 22, height: 22)
                .glassEffect(
                    isChecked ? .regular.tint(Color.contextsActionBlue).interactive() : .clear.interactive(),
                    in: .circle
                )
                .contentShape(.circle)
            }
            .buttonStyle(NoFlashButtonStyle())
            .allowsHitTesting(!isDisabled)
            .frame(width: 24, height: 24)
            .padding(.leading, 2)
            .scaleEffect(isMultiSelect ? 1.0 : 0.65)
            .opacity(isMultiSelect ? 1.0 : 0.0)
            .allowsHitTesting(isMultiSelect)

            ZStack {
                HStack {
                    Spacer()
                    if !isMultiSelect && displayedOffset < -2 {
                        LiquidGlassCircleIconButton(
                            systemImage: "xmark",
                            fontSize: 12.5,
                            weight: .semibold,
                            foreground: .primary,
                            tintColor: nil,
                            diameter: 32
                        ) {
                            closeSwipe()
                            onIgnore()
                        }
                        .offset(x: (1 - revealProgress) * 14)
                        .scaleEffect(0.80 + 0.20 * revealProgress)
                        .opacity(Double(revealProgress))
                        .help(locale.text("不再识别此目录"))
                    }
                }
                .padding(.horizontal, 4)

                Button {
                    guard !isDisabled else { return }
                    if !isMultiSelect, let currentOpen = openSwipeRowId {
                        let wasSelf = currentOpen == rowKey
                        closeSwipe()
                        if !wasSelf {
                            onConnect()
                        }
                    } else {
                        onConnect()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: AppSymbols.folder)
                            .font(.callout)
                            .foregroundStyle(.primary)
                            .frame(width: 18)

                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(verbatim: workspace.title)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(verbatim: isBusy
                                ? locale.text("正在扫描工作区并建立索引…")
                                : (workspace.workspacePath as NSString).abbreviatingWithTildeInPath)
                                .font(isBusy ? .caption : .caption.monospaced())
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.trailing, (isMultiSelect && !isBusy) ? 0 : 46)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .overlay(alignment: .trailing) {
                        Group {
                            if isBusy {
                                SparkleLoadingView(size: 14)
                                    .frame(width: 38, height: 24, alignment: .center)
                            } else {
                                Image(systemName: "plus")
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 38, height: 24)
                                    .menuBarProminentGlassCapsule(tint: .contextsActionBlue)
                                    .accessibilityLabel(locale.text("新接入"))
                                    .opacity(isMultiSelect ? 0.0 : 1.0)
                                    .scaleEffect(isMultiSelect ? 0.78 : 1.0)
                                    .allowsHitTesting(!isMultiSelect)
                            }
                        }
                        .padding(.trailing, 10)
                    }
                    .menuBarCard(cornerRadius: 10, isHovered: isHovered || localHovered, isInteractive: true)
                    .contentShape(.rect(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(NoFlashButtonStyle())
                .allowsHitTesting(!isDisabled)
                .offset(x: displayedOffset)
                .highPriorityGesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            guard !isMultiSelect,
                                  abs(value.translation.width) > abs(value.translation.height) * 1.2 else { return }
                            if openSwipeRowId != nil && openSwipeRowId != rowKey {
                                openSwipeRowId = nil
                            }
                            liveDragDelta = min(value.translation.width, 0)
                        }
                        .onEnded { value in
                            guard !isMultiSelect else { return }
                            let finalOffset = min(max(baseOffset + value.translation.width, -52), 0)
                            finalizeSwipe(offset: finalOffset)
                        }
                )
                .contextMenu {
                    Button {
                        closeSwipe()
                        onIgnore()
                    } label: {
                        Label(locale.text("不再识别此目录"), systemImage: "xmark.circle")
                    }
                }
            }
            .background {
                RowSwipeOverlayRepresentable(coordinator: swipeCoordinator)
                    .allowsHitTesting(false)
            }
            .padding(.leading, isMultiSelect ? 32 : 0)
        }
        .animation(.spring(response: 0.30, dampingFraction: 0.84), value: isMultiSelect)
        .onChange(of: isMultiSelect) { _, next in
            if next {
                liveDragDelta = 0
                if openSwipeRowId == rowKey {
                    openSwipeRowId = nil
                }
            }
        }
        .onHover { inside in
            localHovered = inside
            onHoverChanged(inside)
        }
        .onAppear {
            swipeCoordinator.onDeltaX = { dx in
                guard !isMultiSelect else { return }
                if openSwipeRowId != nil && openSwipeRowId != rowKey {
                    openSwipeRowId = nil
                }
                let next = min(max(baseOffset + liveDragDelta + dx, -52), 0)
                liveDragDelta = next - baseOffset
            }
            swipeCoordinator.onGestureEnd = { _ in
                guard !isMultiSelect else { return }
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
            if offset <= -20 {
                openSwipeRowId = rowKey
            } else if openSwipeRowId == rowKey {
                openSwipeRowId = nil
            }
        }
    }

    private func closeSwipe() {
        withAnimation(.spring(duration: 0.22, bounce: 0.08)) {
            liveDragDelta = 0
            if openSwipeRowId == rowKey {
                openSwipeRowId = nil
            }
        }
    }
}

extension View {
    func menuBarCard(
        cornerRadius: CGFloat = 12,
        isHovered: Bool = false,
        isSelected: Bool = false,
        isInteractive: Bool = false
    ) -> some View {
        modifier(MenuBarCardModifier(
            cornerRadius: cornerRadius,
            isHovered: isHovered,
            isSelected: isSelected,
            isInteractive: isInteractive
        ))
    }

    func menuBarGlassCapsule(tint: Color? = nil) -> some View {
        modifier(MenuBarGlassCapsuleModifier(tint: tint))
    }

    func menuBarProminentGlassCapsule(tint: Color = .contextsActionBlue) -> some View {
        modifier(MenuBarProminentGlassCapsuleModifier(tint: tint))
    }

    func menuBarGlassField(capsule: Bool = false) -> some View {
        modifier(MenuBarGlassFieldModifier(capsule: capsule))
    }

    func menuBarGlassEditor(minHeight: CGFloat = 76, cornerRadius: CGFloat = 10) -> some View {
        modifier(MenuBarGlassEditorModifier(minHeight: minHeight, cornerRadius: cornerRadius))
    }

    func nativeScrollEdgeFeather(
        enabled: Bool = true,
        topClearHeight: CGFloat = 0,
        topFeather: CGFloat = 34,
        bottomClearHeight: CGFloat = 0,
        bottomFeather: CGFloat = 32
    ) -> some View {
        modifier(
            NativeScrollEdgeFeatherModifier(
                enabled: enabled,
                topClearHeight: topClearHeight,
                topFeather: topFeather,
                bottomClearHeight: bottomClearHeight,
                bottomFeather: bottomFeather
            )
        )
    }

    func horizontalScrollEdgeMask(leadingFade: CGFloat = 10, trailingFade: CGFloat = 20) -> some View {
        modifier(HorizontalScrollEdgeFadeMaskModifier(leadingFade: leadingFade, trailingFade: trailingFade))
    }
}

struct AgentOrganizePickerMenu: View {
    @Environment(\.locale) private var locale
    let taskId: String
    let store: ContextsStore
    let availableCLIs: [DetectedAgentCLI]
    var diameter: CGFloat = 28
    var iconSize: CGFloat = 9
    var disabled: Bool = false

    var body: some View {
        let _ = store.organizePreferenceVersion
        let chosen = store.preferredOrganizeAgent(forTaskId: taskId)
        let autoResolved = AgentOrganizeDispatcher.resolvedTarget(forChoice: .auto, available: availableCLIs)

        Menu {
            Button {
                store.setPreferredOrganizeAgent(.auto, forTaskId: taskId)
            } label: {
                HStack {
                    let suffix = autoResolved.map { " (\($0.clientName))" } ?? ""
                    Text(verbatim: locale.text("自动选择") + suffix)
                    if chosen == .auto {
                        Image(systemName: "checkmark")
                    }
                }
            }
            Divider()
            ForEach(OrganizeAgentChoice.selectableChoices(available: availableCLIs, selected: chosen)) { choice in
                let cli = availableCLIs.first { $0.choice == choice }
                let statusKey = cli?.readiness.labelKey ?? AgentCLIReadiness.notInstalled.labelKey
                Button {
                    store.setPreferredOrganizeAgent(choice, forTaskId: taskId)
                } label: {
                    HStack {
                        Text(verbatim: "\(choice.clientDisplayName) · \(locale.text(statusKey))")
                        if chosen == choice {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: diameter, height: diameter)
                .glassEffect(.regular.interactive(), in: .circle)
                .contentShape(.circle)
        }
        .menuStyle(.button)
        .buttonStyle(NoFlashButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(disabled)
        .help(locale.text("选择执行整理的 Agent"))
    }
}

@MainActor
enum AgentOrganizeActionRunner {
    static func trigger(
        for task: ContextTask,
        store: ContextsStore,
        state: MenuBarState,
        locale: Locale
    ) {
        guard !store.organizingTaskIds.contains(task.id), !task.workspacePath.isEmpty else { return }
        let chosen = store.preferredOrganizeAgent(forTaskId: task.id)
        let session = state.toastSession
        func copyPrompt(_ text: String) -> Bool {
            guard !text.isEmpty else { return false }
            NSPasteboard.general.clearContents()
            return NSPasteboard.general.setString(text, forType: .string)
        }
        Task { @MainActor in
            let result = await store.organizeWorkspaceWithAgent(
                task: task,
                preferred: chosen,
                shockwaveOrigin: state.healthTileShockwaveOrigin,
                locale: locale
            )
            switch result {
            case .succeeded(let clientName):
                guard session == state.toastSession, state.selectedTaskId == task.id else { return }
                if let outcome = store.lastOrganizeOutcomeByTaskId[task.id] {
                    if state.activePopover == .workspaceHealth { return }
                    state.showToast("\(clientName) · \(outcome.summaryText(locale: locale))", duration: 5.0)
                } else {
                    state.showToast(String(format: locale.text("已完成 %@ 整理"), clientName), duration: 4.2)
                }
            case .unavailable(let prompt):
                guard copyPrompt(prompt) else {
                    state.showToast(locale.text("复制提示词失败，请重试"), isError: true)
                    return
                }
                state.showToast(locale.text("未检测到可调用的本机 Agent CLI，已复制整理提示词"), duration: 4.8, isError: true)
            case .failed(let clientName, let kind, _, let prompt):
                guard copyPrompt(prompt) else {
                    state.showToast(locale.text("复制提示词失败，请重试"), isError: true)
                    return
                }
                switch kind {
                case .notAuthenticated:
                    state.showToast(String(format: locale.text("%@ 未登录或凭证已失效，已复制整理提示词"), clientName), duration: 4.8, isError: true)
                case .timedOut:
                    state.showToast(String(format: locale.text("%@ 整理超时，已复制整理提示词"), clientName), duration: 4.5, isError: true)
                case .permissionDenied:
                    state.showToast(String(format: locale.text("%@ 操作被拒绝，已复制整理提示词"), clientName), duration: 4.8, isError: true)
                case .unconfirmed:
                    state.showToast(String(format: locale.text("未确认 %@ 整理结果，已复制提示词"), clientName), duration: 4.8, isError: true)
                case .other:
                    state.showToast(String(format: locale.text("%@ 整理未完成，已复制整理提示词"), clientName), duration: 4.5, isError: true)
                }
            }
        }
    }
}
