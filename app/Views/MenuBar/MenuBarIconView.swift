import SwiftUI

struct Logo2OuterSilhouetteShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 110.856
        let sy = rect.height / 110.999
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }

        var path = Path()
        path.move(to: pt(25.8605, 97.8256))
        path.addLine(to: pt(36.4593, 97.8256))
        path.addCurve(to: pt(38.8912, 98.8129), control1: pt(37.4466, 97.8256), control2: pt(38.1636, 98.0854))
        path.addLine(to: pt(46.435, 106.284))
        path.addCurve(to: pt(64.4211, 106.284), control1: pt(52.5972, 112.498), control2: pt(58.2589, 112.446))
        path.addLine(to: pt(71.9649, 98.8129))
        path.addCurve(to: pt(74.4486, 97.8256), control1: pt(72.6925, 98.0854), control2: pt(73.4095, 97.8256))
        path.addLine(to: pt(84.9956, 97.8256))
        path.addCurve(to: pt(97.7541, 85.0154), control1: pt(93.6892, 97.8256), control2: pt(97.7541, 93.8019))
        path.addLine(to: pt(97.7541, 74.4683))
        path.addCurve(to: pt(98.7931, 71.9742), control1: pt(97.7541, 73.4705), control2: pt(98.0761, 72.7535))
        path.addLine(to: pt(106.223, 64.4926))
        path.addCurve(to: pt(106.223, 46.4443), control1: pt(112.426, 58.3199), control2: pt(112.375, 52.617))
        path.addLine(to: pt(98.7931, 38.9627))
        path.addCurve(to: pt(97.7541, 36.4685), control1: pt(98.0761, 38.1834), control2: pt(97.7541, 37.4664))
        path.addLine(to: pt(97.7541, 25.9214))
        path.addCurve(to: pt(84.9956, 13.1113), control1: pt(97.7541, 17.1867), control2: pt(93.7409, 13.1113))
        path.addLine(to: pt(74.4486, 13.1113))
        path.addCurve(to: pt(71.9649, 12.1239), control1: pt(73.4095, 13.1113), control2: pt(72.6925, 12.8515))
        path.addLine(to: pt(64.4211, 4.65291))
        path.addCurve(to: pt(46.4245, 4.65291), control1: pt(58.2484, -1.57155), control2: pt(52.5972, -1.53035))
        path.addLine(to: pt(38.8912, 12.1239))
        path.addCurve(to: pt(36.4593, 13.1113), control1: pt(38.1742, 12.8409), control2: pt(37.4466, 13.1113))
        path.addLine(to: pt(25.8605, 13.1113))
        path.addCurve(to: pt(13.102, 25.9214), control1: pt(17.1152, 13.1113), control2: pt(13.102, 17.1349))
        path.addLine(to: pt(13.102, 36.4685))
        path.addCurve(to: pt(12.1147, 38.9627), control1: pt(13.102, 37.4664), control2: pt(12.8317, 38.1834))
        path.addLine(to: pt(4.63313, 46.4443))
        path.addCurve(to: pt(4.63313, 64.4926), control1: pt(-1.57023, 52.617), control2: pt(-1.51847, 58.3199))
        path.addLine(to: pt(12.1147, 71.9742))
        path.addCurve(to: pt(13.102, 74.4683), control1: pt(12.8317, 72.7535), control2: pt(13.102, 73.4705))
        path.addLine(to: pt(13.102, 85.0154))
        path.addCurve(to: pt(25.8605, 97.8256), control1: pt(13.102, 93.7501), control2: pt(17.1152, 97.8256))
        path.closeSubpath()
        return path
    }
}

struct Logo2SealShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 110.856
        let sy = rect.height / 110.999
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }

        var path = Path()
        // Outer scalloped seal contour (SVG image.svg subpath 1)
        path.move(to: pt(25.8605, 97.8256))
        path.addLine(to: pt(36.4593, 97.8256))
        path.addCurve(to: pt(38.8912, 98.8129), control1: pt(37.4466, 97.8256), control2: pt(38.1636, 98.0854))
        path.addLine(to: pt(46.435, 106.284))
        path.addCurve(to: pt(64.4211, 106.284), control1: pt(52.5972, 112.498), control2: pt(58.2589, 112.446))
        path.addLine(to: pt(71.9649, 98.8129))
        path.addCurve(to: pt(74.4486, 97.8256), control1: pt(72.6925, 98.0854), control2: pt(73.4095, 97.8256))
        path.addLine(to: pt(84.9956, 97.8256))
        path.addCurve(to: pt(97.7541, 85.0154), control1: pt(93.6892, 97.8256), control2: pt(97.7541, 93.8019))
        path.addLine(to: pt(97.7541, 74.4683))
        path.addCurve(to: pt(98.7931, 71.9742), control1: pt(97.7541, 73.4705), control2: pt(98.0761, 72.7535))
        path.addLine(to: pt(106.223, 64.4926))
        path.addCurve(to: pt(106.223, 46.4443), control1: pt(112.426, 58.3199), control2: pt(112.375, 52.617))
        path.addLine(to: pt(98.7931, 38.9627))
        path.addCurve(to: pt(97.7541, 36.4685), control1: pt(98.0761, 38.1834), control2: pt(97.7541, 37.4664))
        path.addLine(to: pt(97.7541, 25.9214))
        path.addCurve(to: pt(84.9956, 13.1113), control1: pt(97.7541, 17.1867), control2: pt(93.7409, 13.1113))
        path.addLine(to: pt(74.4486, 13.1113))
        path.addCurve(to: pt(71.9649, 12.1239), control1: pt(73.4095, 13.1113), control2: pt(72.6925, 12.8515))
        path.addLine(to: pt(64.4211, 4.65291))
        path.addCurve(to: pt(46.4245, 4.65291), control1: pt(58.2484, -1.57155), control2: pt(52.5972, -1.53035))
        path.addLine(to: pt(38.8912, 12.1239))
        path.addCurve(to: pt(36.4593, 13.1113), control1: pt(38.1742, 12.8409), control2: pt(37.4466, 13.1113))
        path.addLine(to: pt(25.8605, 13.1113))
        path.addCurve(to: pt(13.102, 25.9214), control1: pt(17.1152, 13.1113), control2: pt(13.102, 17.1349))
        path.addLine(to: pt(13.102, 36.4685))
        path.addCurve(to: pt(12.1147, 38.9627), control1: pt(13.102, 37.4664), control2: pt(12.8317, 38.1834))
        path.addLine(to: pt(4.63313, 46.4443))
        path.addCurve(to: pt(4.63313, 64.4926), control1: pt(-1.57023, 52.617), control2: pt(-1.51847, 58.3199))
        path.addLine(to: pt(12.1147, 71.9742))
        path.addCurve(to: pt(13.102, 74.4683), control1: pt(12.8317, 72.7535), control2: pt(13.102, 73.4705))
        path.addLine(to: pt(13.102, 85.0154))
        path.addCurve(to: pt(25.8605, 97.8256), control1: pt(13.102, 93.7501), control2: pt(17.1152, 97.8256))
        path.closeSubpath()

        // Inner hollow cutout (SVG image.svg subpath 2)
        path.move(to: pt(25.8605, 90.0239))
        path.addCurve(to: pt(20.852, 85.0154), control1: pt(21.5393, 90.0239), control2: pt(20.852, 89.3883))
        path.addLine(to: pt(20.852, 71.9083))
        path.addCurve(to: pt(19.3471, 68.1931), control1: pt(20.852, 70.4035), control2: pt(20.3746, 69.2619))
        path.addLine(to: pt(10.0934, 59.0323))
        path.addCurve(to: pt(10.0934, 51.9045), control1: pt(7.02889, 55.8749), control2: pt(7.02889, 55.0619))
        path.addLine(to: pt(19.3471, 42.7437))
        path.addCurve(to: pt(20.852, 39.0285), control1: pt(20.3746, 41.675), control2: pt(20.852, 40.5334))
        path.addLine(to: pt(20.852, 25.9214))
        path.addCurve(to: pt(25.8605, 20.913), control1: pt(20.852, 21.4863), control2: pt(21.477, 20.913))
        path.addLine(to: pt(39.0088, 20.913))
        path.addCurve(to: pt(42.6827, 19.3563), control1: pt(40.5136, 20.913), control2: pt(41.6552, 20.4874))
        path.addLine(to: pt(51.8847, 10.1026))
        path.addCurve(to: pt(58.9714, 10.1026), control1: pt(54.9904, 7.04867), control2: pt(55.8657, 7.04867))
        path.addLine(to: pt(68.1734, 19.3563))
        path.addCurve(to: pt(71.8473, 20.913), control1: pt(69.2526, 20.4874), control2: pt(70.3942, 20.913))
        path.addLine(to: pt(84.9956, 20.913))
        path.addCurve(to: pt(90.0147, 25.9214), control1: pt(89.3168, 20.913), control2: pt(90.0147, 21.5486))
        path.addLine(to: pt(90.0147, 39.0285))
        path.addCurve(to: pt(91.5607, 42.7437), control1: pt(90.0147, 40.5334), control2: pt(90.492, 41.675))
        path.addLine(to: pt(100.773, 51.9045))
        path.addCurve(to: pt(100.773, 59.0323), control1: pt(103.879, 55.0619), control2: pt(103.879, 55.8749))
        path.addLine(to: pt(91.5607, 68.1931))
        path.addCurve(to: pt(90.0147, 71.9083), control1: pt(90.492, 69.2619), control2: pt(90.0147, 70.4035))
        path.addLine(to: pt(90.0147, 85.0154))
        path.addCurve(to: pt(84.9956, 90.0239), control1: pt(90.0147, 89.3883), control2: pt(89.3168, 90.0239))
        path.addLine(to: pt(71.8473, 90.0239))
        path.addCurve(to: pt(68.1734, 91.5805), control1: pt(70.3942, 90.0239), control2: pt(69.2526, 90.4495))
        path.addLine(to: pt(58.9714, 100.834))
        path.addCurve(to: pt(51.8847, 100.834), control1: pt(55.8657, 103.888), control2: pt(54.9904, 103.888))
        path.addLine(to: pt(42.6827, 91.5805))
        path.addCurve(to: pt(39.0088, 90.0239), control1: pt(41.6552, 90.4495), control2: pt(40.5136, 90.0239))
        path.closeSubpath()

        return path
    }
}

struct Logo2QuoteShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 107.46
        let sy = rect.height / 67.6901
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }

        var path = Path()
        // Left closing quote (Image 9.svg)
        path.move(to: pt(0, 23.504))
        path.addCurve(to: pt(22.0011, 46.8632), control1: pt(0, 36.5015), control2: pt(9.64467, 46.8632))
        path.addCurve(to: pt(37.3783, 40.0745), control1: pt(27.8281, 46.8632), control2: pt(33.3667, 44.5464))
        path.addLine(to: pt(38.7279, 40.0745))
        path.addCurve(to: pt(16.6273, 60.1843), control1: pt(35.8764, 49.3177), control2: pt(27.2879, 57.0279))
        path.addCurve(to: pt(13.3081, 61.6756), control1: pt(15.0928, 60.6712), control2: pt(13.91, 61.0958))
        path.addCurve(to: pt(12.1012, 64.1859), control1: pt(12.4559, 62.3178), control2: pt(12.1012, 63.1267))
        path.addCurve(to: pt(15.8757, 67.6901), control1: pt(12.1012, 66.2907), control2: pt(13.5945, 67.6901))
        path.addCurve(to: pt(20.7364, 66.7248), control1: pt(17.4755, 67.6901), control2: pt(18.5884, 67.4198))
        path.addCurve(to: pt(38.1943, 55.7497), control1: pt(27.4357, 64.4934), control2: pt(33.5109, 60.6516))
        path.addCurve(to: pt(48.7831, 28.9541), control1: pt(44.766, 48.9183), control2: pt(48.7831, 39.7509))
        path.addCurve(to: pt(23.5663, 0.0517536), control1: pt(48.7831, 10.6099), control2: pt(37.1974, 0.0517536))
        path.addCurve(to: pt(0, 23.504), control1: pt(10.1326, 0.0517536), control2: pt(0, 10.3089))
        path.closeSubpath()

        // Right closing quote (Image 9.svg)
        path.move(to: pt(58.6147, 23.504))
        path.addCurve(to: pt(80.6052, 46.8632), control1: pt(58.6147, 36.5015), control2: pt(68.2594, 46.8632))
        path.addCurve(to: pt(95.993, 40.0745), control1: pt(86.4428, 46.8632), control2: pt(91.9296, 44.5464))
        path.addLine(to: pt(97.2908, 40.0745))
        path.addCurve(to: pt(75.2315, 60.1843), control1: pt(94.5323, 49.3177), control2: pt(85.8921, 57.0279))
        path.addCurve(to: pt(71.9228, 61.6756), control1: pt(73.697, 60.6712), control2: pt(72.5765, 61.0958))
        path.addCurve(to: pt(70.6536, 64.1859), control1: pt(71.1329, 62.3178), control2: pt(70.6536, 63.1267))
        path.addCurve(to: pt(74.5527, 67.6901), control1: pt(70.6536, 66.2907), control2: pt(72.261, 67.6901))
        path.addCurve(to: pt(79.3406, 66.7248), control1: pt(76.0796, 67.6901), control2: pt(77.2031, 67.4198))
        path.addCurve(to: pt(96.7984, 55.7497), control1: pt(86.0398, 64.4934), control2: pt(92.1256, 60.6516))
        path.addCurve(to: pt(107.46, 28.9541), control1: pt(103.37, 48.9183), control2: pt(107.46, 39.7509))
        path.addCurve(to: pt(82.2327, 0.0517536), control1: pt(107.46, 10.6099), control2: pt(95.8016, 0.0517536))
        path.addCurve(to: pt(58.6147, 23.504), control1: pt(68.7885, 0.0517536), control2: pt(58.6147, 10.3089))
        path.closeSubpath()

        return path
    }
}

/// Unified glyph baked from `app/Assets/logo2.icon/icon.json` (`SVG image.svg` scale 7.53 + centered `Image 9.svg` scale 3.63 -> `app/Resources/BrandMarks/logo2-mark.svg`).
struct Logo2BakedMarkShape: Shape {
    private static let sealCanvasW: CGFloat = 110.856 * 7.53
    private static let sealCanvasH: CGFloat = 110.999 * 7.53
    private static let quoteWidthRatio: CGFloat = (107.46 * 3.63) / sealCanvasW
    private static let quoteHeightRatio: CGFloat = (67.6901 * 3.63) / sealCanvasH

    func path(in rect: CGRect) -> Path {
        var path = Logo2SealShape().path(in: rect)
        let qW = rect.width * Self.quoteWidthRatio
        let qH = rect.height * Self.quoteHeightRatio
        let quoteRect = CGRect(
            x: rect.midX - qW * 0.5,
            y: rect.midY - qH * 0.5,
            width: qW,
            height: qH
        )
        path.addPath(Logo2QuoteShape().path(in: quoteRect))
        return path
    }
}

/// Floating Liquid Glass Contexts emblem rendered directly from the baked `logo2` vector mark without any square backdrop.
struct ContextsGlassBrandIcon: View {
    var size: CGFloat = 28

    var body: some View {
        Logo2BakedMarkShape()
            .fill(.primary, style: FillStyle(eoFill: true))
            .frame(width: size, height: size)
            .glassEffect(.regular, in: Logo2OuterSilhouetteShape())
            .contentShape(Logo2OuterSilhouetteShape())
    }
}

/// Pixel-exact vector rendering of `logo2.icon`:
/// on agent activity, the outer seal shrinks to a tiny dot (without rotating) while the inner quotes bounce up to full icon size, then both return.
struct MenuBarIconView: View {
    let store: ContextsStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPulsing = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            Logo2SealShape()
                .fill(.primary, style: FillStyle(eoFill: true))
                .frame(width: 16.5, height: 16.5)
                .scaleEffect(isPulsing ? 0.09 : 1.0)
                .opacity(isPulsing ? 0.55 : 1.0)
                .animation(
                    reduceMotion
                        ? .easeInOut(duration: 0.16)
                        : (isPulsing ? .easeInOut(duration: 0.30) : .spring(duration: 0.42, bounce: 0.24)),
                    value: isPulsing
                )

            Logo2QuoteShape()
                .fill(.primary)
                .frame(width: 7.71, height: 4.85)
                .scaleEffect(isPulsing ? 2.08 : 1.0)
                .offset(x: isPulsing ? 0 : 0.35, y: isPulsing ? 0 : 0.35)
                .animation(
                    reduceMotion
                        ? .easeInOut(duration: 0.16)
                        : (isPulsing ? .spring(duration: 0.44, bounce: 0.44) : .spring(duration: 0.42, bounce: 0.24)),
                    value: isPulsing
                )
        }
        .foregroundStyle(.primary)
        .frame(width: 22, height: 22)
        .onChange(of: store.activityPulseToken &+ store.backgroundWaveToken) { _, _ in
            triggerPulse()
        }
        .onDisappear {
            resetTask?.cancel()
            resetTask = nil
        }
    }

    private func triggerPulse() {
        resetTask?.cancel()
        if reduceMotion {
            isPulsing = true
            resetTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                isPulsing = false
            }
            return
        }

        isPulsing = true
        resetTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(780))
            guard !Task.isCancelled else { return }
            isPulsing = false
        }
    }
}
