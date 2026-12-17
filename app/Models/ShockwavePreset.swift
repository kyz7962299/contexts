import SwiftUI
import simd

/// 单个 sRGB 255 色值及其预计算的 OKLab 坐标（对齐 Libraries.dev DistortionWavesKit）。
struct DistortionWaveColor: Equatable, Sendable {
    let r: Double
    let g: Double
    let b: Double
    let oklab: SIMD4<Float>

    init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = r
        self.g = g
        self.b = b
        self.oklab = Self.toOKLab(r: r, g: g, b: b)
    }

    private static func toOKLab(r: Double, g: Double, b: Double) -> SIMD4<Float> {
        func linear(_ v: Double) -> Double {
            let x = v / 255.0
            return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        let lr = linear(r)
        let lg = linear(g)
        let lb = linear(b)
        let l = cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
        let m = cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
        let s = cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
        return SIMD4<Float>(
            Float(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s),
            Float(1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s),
            Float(0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s),
            0.0
        )
    }

    var swiftUIColor: Color {
        Color(red: r / 255.0, green: g / 255.0, blue: b / 255.0)
    }
}

/// Distortion Waves 的 7 段流动色环 + 前后缘色散包络（OKLab 空间插值）。
struct DistortionWavePalette: Equatable, Sendable {
    let stops: [DistortionWaveColor]
    let ahead: DistortionWaveColor
    let behind: DistortionWaveColor
    let dotTint: SIMD4<Float>
    let chromaScale: Float

    static let colorfulDark = DistortionWavePalette(
        stops: [
            DistortionWaveColor(255, 201, 21),
            DistortionWaveColor(126, 196, 255),
            DistortionWaveColor(180, 40, 230),
            DistortionWaveColor(235, 100, 160),
            DistortionWaveColor(255, 176, 122),
            DistortionWaveColor(154, 160, 255),
            DistortionWaveColor(127, 217, 238),
        ],
        ahead: DistortionWaveColor(255, 122, 182),
        behind: DistortionWaveColor(90, 190, 255),
        dotTint: SIMD4<Float>(1.0, 1.0, 1.0, 1.0),
        chromaScale: 1.22
    )

    static let colorfulLight = DistortionWavePalette(
        stops: colorfulDark.stops,
        ahead: colorfulDark.ahead,
        behind: colorfulDark.behind,
        dotTint: SIMD4<Float>(0.52, 0.56, 0.96, 1.0),
        chromaScale: 1.24
    )

    static let blueDark = DistortionWavePalette(
        stops: [
            DistortionWaveColor(40, 120, 255),
            DistortionWaveColor(90, 200, 255),
            DistortionWaveColor(20, 80, 200),
            DistortionWaveColor(120, 230, 240),
            DistortionWaveColor(60, 150, 255),
            DistortionWaveColor(150, 180, 255),
            DistortionWaveColor(0, 180, 220),
        ],
        ahead: DistortionWaveColor(150, 230, 255),
        behind: DistortionWaveColor(30, 70, 220),
        dotTint: SIMD4<Float>(1.0, 1.0, 1.0, 1.0),
        chromaScale: 1.20
    )

    static let blueLight = DistortionWavePalette(
        stops: blueDark.stops,
        ahead: blueDark.ahead,
        behind: blueDark.behind,
        dotTint: SIMD4<Float>(0.22, 0.54, 0.98, 1.0),
        chromaScale: 1.22
    )

    static let greenDark = DistortionWavePalette(
        stops: [
            DistortionWaveColor(46, 214, 132),
            DistortionWaveColor(96, 236, 172),
            DistortionWaveColor(28, 184, 114),
            DistortionWaveColor(138, 245, 198),
            DistortionWaveColor(62, 208, 142),
            DistortionWaveColor(112, 238, 152),
            DistortionWaveColor(34, 196, 126),
        ],
        ahead: DistortionWaveColor(156, 248, 208),
        behind: DistortionWaveColor(24, 166, 98),
        dotTint: SIMD4<Float>(0.88, 1.0, 0.93, 1.0),
        chromaScale: 1.12
    )

    static let greenLight = DistortionWavePalette(
        stops: [
            DistortionWaveColor(26, 176, 96),
            DistortionWaveColor(52, 204, 126),
            DistortionWaveColor(18, 154, 82),
            DistortionWaveColor(84, 218, 154),
            DistortionWaveColor(36, 186, 108),
            DistortionWaveColor(66, 210, 118),
            DistortionWaveColor(22, 164, 92),
        ],
        ahead: DistortionWaveColor(102, 226, 166),
        behind: DistortionWaveColor(16, 140, 74),
        dotTint: SIMD4<Float>(0.16, 0.72, 0.40, 1.0),
        chromaScale: 1.10
    )

    /// 克制的柔白微光（参考新版 Siri：浅黄、浅蓝、浅白柔和过渡，不拉高饱和度）。
    static let whiteDark = DistortionWavePalette(
        stops: [
            DistortionWaveColor(250, 248, 242),
            DistortionWaveColor(253, 237, 194),
            DistortionWaveColor(206, 230, 255),
            DistortionWaveColor(246, 250, 255),
            DistortionWaveColor(250, 231, 184),
            DistortionWaveColor(194, 222, 252),
            DistortionWaveColor(252, 252, 250),
        ],
        ahead: DistortionWaveColor(255, 240, 198),
        behind: DistortionWaveColor(192, 223, 255),
        dotTint: SIMD4<Float>(0.98, 0.98, 1.0, 1.0),
        chromaScale: 0.96
    )

    static let whiteLight = DistortionWavePalette(
        stops: [
            DistortionWaveColor(228, 234, 244),
            DistortionWaveColor(246, 220, 158),
            DistortionWaveColor(172, 208, 250),
            DistortionWaveColor(238, 242, 248),
            DistortionWaveColor(242, 214, 150),
            DistortionWaveColor(162, 200, 246),
            DistortionWaveColor(232, 236, 245),
        ],
        ahead: DistortionWaveColor(248, 224, 164),
        behind: DistortionWaveColor(160, 200, 248),
        dotTint: SIMD4<Float>(0.55, 0.68, 0.88, 1.0),
        chromaScale: 0.98
    )

    static let yellowDark = DistortionWavePalette(
        stops: [
            DistortionWaveColor(255, 206, 78),
            DistortionWaveColor(255, 226, 134),
            DistortionWaveColor(245, 176, 46),
            DistortionWaveColor(255, 238, 170),
            DistortionWaveColor(250, 194, 68),
            DistortionWaveColor(255, 214, 112),
            DistortionWaveColor(240, 168, 42),
        ],
        ahead: DistortionWaveColor(255, 234, 152),
        behind: DistortionWaveColor(230, 154, 34),
        dotTint: SIMD4<Float>(1.0, 0.94, 0.74, 1.0),
        chromaScale: 1.08
    )

    static let yellowLight = DistortionWavePalette(
        stops: [
            DistortionWaveColor(236, 172, 24),
            DistortionWaveColor(248, 200, 74),
            DistortionWaveColor(218, 146, 18),
            DistortionWaveColor(250, 214, 108),
            DistortionWaveColor(232, 166, 32),
            DistortionWaveColor(244, 190, 62),
            DistortionWaveColor(212, 138, 16),
        ],
        ahead: DistortionWaveColor(250, 210, 96),
        behind: DistortionWaveColor(204, 128, 14),
        dotTint: SIMD4<Float>(0.86, 0.62, 0.14, 1.0),
        chromaScale: 1.06
    )

    static let redDark = DistortionWavePalette(
        stops: [
            DistortionWaveColor(238, 142, 152),
            DistortionWaveColor(246, 168, 156),
            DistortionWaveColor(218, 118, 134),
            DistortionWaveColor(242, 152, 170),
            DistortionWaveColor(230, 132, 140),
            DistortionWaveColor(248, 180, 166),
            DistortionWaveColor(226, 126, 144),
        ],
        ahead: DistortionWaveColor(248, 174, 168),
        behind: DistortionWaveColor(206, 110, 128),
        dotTint: SIMD4<Float>(0.96, 0.78, 0.80, 0.90),
        chromaScale: 0.82
    )

    static let redLight = DistortionWavePalette(
        stops: [
            DistortionWaveColor(244, 178, 184),
            DistortionWaveColor(248, 198, 186),
            DistortionWaveColor(232, 152, 166),
            DistortionWaveColor(246, 186, 198),
            DistortionWaveColor(238, 166, 170),
            DistortionWaveColor(250, 208, 196),
            DistortionWaveColor(236, 158, 174),
        ],
        ahead: DistortionWaveColor(250, 196, 192),
        behind: DistortionWaveColor(224, 146, 160),
        dotTint: SIMD4<Float>(0.82, 0.48, 0.52, 0.85),
        chromaScale: 0.78
    )
}

/// 物理畸变光波（Distortion Waves）的语义配色预设：新增用蓝色、保存用绿色、收藏用黄色、删除用红色、普通同步用白色。
enum ShockwavePreset: String, CaseIterable, Identifiable, Sendable {
    case colorful
    case blue
    case green
    case yellow
    case white
    case red
    case off

    static let appStorageKey = "shockwavePreset"
    static let enabledAppStorageKey = "shockwaveEnabled"
    static let defaultValue: ShockwavePreset = .white

    var id: String { rawValue }

    /// 兼容旧版存储键值。
    static func resolve(rawValue: String) -> ShockwavePreset {
        if let exact = ShockwavePreset(rawValue: rawValue) {
            return exact
        }
        switch rawValue {
        case "ocean", "liquidBlue":
            return .blue
        case "emerald", "mint":
            return .green
        case "gold", "amber":
            return .yellow
        case "mono", "frost":
            return .white
        case "crimson", "destructive":
            return .red
        default:
            return .white
        }
    }

    var titleKey: String {
        switch self {
        case .colorful: "彩色"
        case .blue: "蓝色"
        case .green: "绿色"
        case .yellow: "黄色"
        case .white: "白色"
        case .red: "红色"
        case .off: "关闭"
        }
    }

    var isEnabled: Bool { self != .off }

    func palette(isDark: Bool) -> DistortionWavePalette {
        switch self {
        case .colorful, .off:
            isDark ? .colorfulDark : .colorfulLight
        case .blue:
            isDark ? .blueDark : .blueLight
        case .green:
            isDark ? .greenDark : .greenLight
        case .yellow:
            isDark ? .yellowDark : .yellowLight
        case .white:
            isDark ? .whiteDark : .whiteLight
        case .red:
            isDark ? .redDark : .redLight
        }
    }

    func swiftUIColors(for colorScheme: ColorScheme) -> [Color] {
        let p = palette(isDark: colorScheme == .dark)
        return [
            p.ahead.swiftUIColor,
            p.stops[1].swiftUIColor,
            p.stops[2].swiftUIColor,
            p.behind.swiftUIColor,
        ]
    }
}
