import CoreGraphics
import Foundation

/// 畸变光波的前锋几何形态（对齐 Libraries.dev DistortionWaves 的 vertical / horizontal / center）。
enum DistortionWaveKind: String, Equatable, Sendable {
    case vertical
    case horizontal
    case center
}

/// 每次触发时轻量生成的随机造波参数（仅几个相位与微调系数，零额外渲染开销）。
struct DistortionWaveVariation: Equatable, Sendable {
    /// 波前推进倾角微偏（弧度，模拟水流自然斜掠）
    let leanAngle: Double
    /// 源点沿发射边的轻微随机偏移（-1...1 的比例）
    let lateralJitter: Double
    /// 波前弯曲起伏幅度倍率
    let swellScale: Double
    /// 透镜折射隆起幅度倍率
    let amplitudeScale: Double
    /// 推进速度微调倍率
    let travelScale: Double
    /// 波峰弯曲空间频率与双相位
    let bendFreq: Float
    let bendPhase1: Float
    let bendPhase2: Float
    /// 尾迹厚薄呼吸相位
    let lobePhase: Float
    /// 色环起始旋转偏移与流动方向（+1 或 -1）
    let colorOffset: Float
    let colorDirection: Float
    /// 边缘光斑与流光随机种子及方向
    let rimSalt: Double
    let shimmerDirection: Float
    /// 漂浮微粒散射随机种子
    let particleSalt: Double

    static func random() -> DistortionWaveVariation {
        let twoPi = Float.pi * 2.0
        return DistortionWaveVariation(
            leanAngle: Double.random(in: -0.15...0.15),
            lateralJitter: Double.random(in: -0.18...0.18),
            swellScale: Double.random(in: 0.76...1.28),
            amplitudeScale: Double.random(in: 0.88...1.14),
            travelScale: Double.random(in: 0.91...1.09),
            bendFreq: Float.random(in: 0.74...1.36),
            bendPhase1: Float.random(in: 0..<twoPi),
            bendPhase2: Float.random(in: 0..<twoPi),
            lobePhase: Float.random(in: 0..<twoPi),
            colorOffset: Float.random(in: 0..<1.0),
            colorDirection: Bool.random() ? 1.0 : -1.0,
            rimSalt: Double.random(in: 0..<500.0),
            shimmerDirection: Bool.random() ? 1.0 : -1.0,
            particleSalt: Double.random(in: 0..<1000.0)
        )
    }
}

/// 畸变光波的触发强度，区分为外部 Agent 写入抵达（完整弧波）与用户本地拖放/粘贴（轻触环波）。
enum ShockwaveIntensity: Equatable, Sendable {
    case full
    case subtle

    var defaultWaveKind: DistortionWaveKind {
        switch self {
        case .full: .vertical
        case .subtle: .center
        }
    }

    var duration: TimeInterval {
        switch self {
        case .full: 3.10
        case .subtle: 1.95
        }
    }
}

/// 单次 Distortion Wave 发射事件。
struct ShockwaveEvent: Equatable, Identifiable, Sendable {
    let id: UUID
    let normalizedOrigin: CGPoint
    let intensity: ShockwaveIntensity
    let waveKind: DistortionWaveKind?
    let presetOverride: ShockwavePreset?
    let variation: DistortionWaveVariation

    var resolvedWaveKind: DistortionWaveKind {
        waveKind ?? intensity.defaultWaveKind
    }

    init(
        id: UUID = UUID(),
        normalizedOrigin: CGPoint = CGPoint(x: 0.5, y: 0.93),
        intensity: ShockwaveIntensity = .full,
        waveKind: DistortionWaveKind? = nil,
        presetOverride: ShockwavePreset? = nil,
        variation: DistortionWaveVariation = .random()
    ) {
        self.id = id
        self.normalizedOrigin = normalizedOrigin
        self.intensity = intensity
        self.waveKind = waveKind
        self.presetOverride = presetOverride
        self.variation = variation
    }
}
