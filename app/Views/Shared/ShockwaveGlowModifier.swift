import AppKit
import Metal
import SwiftUI

private enum MetalAvailability {
    static let hasDevice = MTLCreateSystemDefaultDevice() != nil
}

/// Attaches the GPU Metal Distortion Waves overlay (ported from libraries.dev/waves)
/// to a container view. Falls back automatically to a gentle dissolve when
/// `Reduce Motion` is enabled or when no system Metal GPU device is available.
struct ShockwaveGlowModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(ShockwavePreset.enabledAppStorageKey) private var shockwaveEnabled = true

    let event: ShockwaveEvent?
    let cornerRadius: CGFloat
    let clipsToCorners: Bool
    let surfaceBackgroundColor: NSColor

    private var activePreset: ShockwavePreset {
        event?.presetOverride ?? .white
    }

    private var usesMetalOverlay: Bool {
        !reduceMotion && MetalAvailability.hasDevice
    }

    func body(content: Content) -> some View {
        content.overlay {
            if shockwaveEnabled && activePreset.isEnabled {
                if usesMetalOverlay {
                    ShockwaveMetalOverlay(
                        event: event,
                        preset: activePreset,
                        colorScheme: colorScheme,
                        cornerRadius: cornerRadius,
                        clipsToCorners: clipsToCorners,
                        surfaceBackgroundColor: surfaceBackgroundColor
                    )
                    .allowsHitTesting(false)
                } else {
                    ShockwaveReduceMotionOverlay(
                        event: event,
                        preset: activePreset,
                        colorScheme: colorScheme,
                        cornerRadius: cornerRadius,
                        clipsToCorners: clipsToCorners
                    )
                    .allowsHitTesting(false)
                }
            }
        }
    }
}

private struct ShockwaveReduceMotionOverlay: View {
    let event: ShockwaveEvent?
    let preset: ShockwavePreset
    let colorScheme: ColorScheme
    let cornerRadius: CGFloat
    let clipsToCorners: Bool

    @State private var glowOpacity: Double = 0
    @State private var glowTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { proxy in
            let colors = preset.swiftUIColors(for: colorScheme)
            let origin = event?.normalizedOrigin ?? CGPoint(x: 0.5, y: 0.5)
            let center = UnitPoint(
                x: min(max(origin.x, 0.05), 0.95),
                y: min(max(origin.y, 0.05), 0.95)
            )
            let radius = max(proxy.size.width, proxy.size.height) * 0.75

            RadialGradient(
                colors: [
                    colors[0].opacity(0.24),
                    colors[1].opacity(0.18),
                    colors[2].opacity(0.10),
                    .clear,
                ],
                center: center,
                startRadius: 0,
                endRadius: radius
            )
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [colors[0].opacity(0.45), colors[1].opacity(0.35), colors[3].opacity(0.45)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.5
                    )
            }
            .clipShape(.rect(cornerRadius: clipsToCorners ? cornerRadius : 0, style: .continuous))
            .opacity(glowOpacity)
        }
        .onChange(of: event?.id) { _, nextId in
            guard nextId != nil, preset.isEnabled else { return }
            if let event {
                ShockwaveSoundPlayer.shared.play(for: event)
            }
            triggerDissolve()
        }
        .onDisappear {
            glowTask?.cancel()
        }
    }

    private func triggerDissolve() {
        glowTask?.cancel()
        let peakOpacity = event?.intensity == .subtle ? 0.55 : 0.88
        withAnimation(.easeIn(duration: 0.14)) {
            glowOpacity = peakOpacity
        }
        glowTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.36)) {
                glowOpacity = 0
            }
        }
    }
}

extension View {
    func shockwaveGlow(
        event: ShockwaveEvent?,
        cornerRadius: CGFloat = 10,
        clipsToCorners: Bool = false,
        surfaceBackgroundColor: NSColor = .windowBackgroundColor
    ) -> some View {
        modifier(
            ShockwaveGlowModifier(
                event: event,
                cornerRadius: cornerRadius,
                clipsToCorners: clipsToCorners,
                surfaceBackgroundColor: surfaceBackgroundColor
            )
        )
    }
}
