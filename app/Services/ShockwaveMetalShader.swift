import CoreGraphics
import Foundation
import simd

// MARK: - Cubic-Bezier Easing (Ported from Libraries.dev DistortionWavesKit)

struct DistortionWaveEasing: Equatable, Sendable {
    let x1: Double
    let y1: Double
    let x2: Double
    let y2: Double

    init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }

    func value(at x: Double) -> Double {
        guard x > 0 else { return 0 }
        guard x < 1 else { return 1 }
        var low = 0.0
        var high = 1.0
        for _ in 0..<24 {
            let mid = (low + high) * 0.5
            if Self.bezier(mid, x1, x2) < x {
                low = mid
            } else {
                high = mid
            }
        }
        return Self.bezier((low + high) * 0.5, y1, y2)
    }

    private static func bezier(_ s: Double, _ a: Double, _ b: Double) -> Double {
        let r = 1.0 - s
        return 3.0 * r * r * s * a + 3.0 * r * s * s * b + s * s * s
    }

    static let frontDefault = DistortionWaveEasing(0.22, 1.0, 0.36, 1.0)
    static let rimDefault = DistortionWaveEasing(0.42, 0.0, 0.58, 1.0)
}

// MARK: - Tuned Wave Configuration

struct DistortionWaveConfig: Sendable {
    static let nearBlurPt: Double = 7.0
    static let coverZonePt: Double = 60.0
    private static let phoneArea: Double = 393.0 * 852.0

    var kind: DistortionWaveKind
    var anticipation: Double
    var travel: Double
    var launchGap: Double
    var linger: Double
    var rimFade: Double
    var pull: Double
    var inhale: Double
    var gatherGlow: Double
    var gatherDots: Double
    var amplitude: Double
    var lensWidth: Double
    var aberration: Double
    var swell: Double
    var blur: Double
    var blurAhead: Double
    var blurBehind: Double
    var lead: Double
    var tail: Double
    var strength: Double
    var rimWidth: Double
    var rimUnevenness: Double
    var rimStrength: Double
    var rimSoftness: Double
    var cornerRadius: Double
    var rimPulse: Double
    var hairlineWidth: Double
    var hairlineOpacity: Double
    var hairlineWhite: Double
    var hairlineLinger: Double
    var hairlineFade: Double
    var particleCount: Int
    var particleSize: Double
    var particleReach: Double
    var particleFlight: Double
    var particleGap: Double
    var particleLife: Double
    var particleSpread: Double

    var duration: Double {
        anticipation + max(
            travel * 0.6,
            max(linger + rimFade, max(linger + hairlineLinger + hairlineFade, particleLife))
        )
    }

    static func scaleFactor(for viewSize: CGSize) -> Double {
        let area = max(Double(viewSize.width * viewSize.height), 1.0)
        return min(max((area / phoneArea).squareRoot(), 0.28), 2.2)
    }

    static func make(
        intensity: ShockwaveIntensity,
        kind: DistortionWaveKind,
        variation: DistortionWaveVariation,
        viewSize: CGSize,
        viewCornerRadius: CGFloat
    ) -> (config: DistortionWaveConfig, virtualSize: CGSize, scale: Double) {
        let k = scaleFactor(for: viewSize)
        let vw = max(Double(viewSize.width) / k, 1.0)
        let vh = max(Double(viewSize.height) / k, 1.0)
        let thin = max(k.squareRoot(), 0.55)

        var cfg: DistortionWaveConfig
        switch intensity {
        case .full:
            cfg = DistortionWaveConfig(
                kind: kind,
                anticipation: 0.36,
                travel: 2.28 * variation.travelScale,
                launchGap: 0.0,
                linger: -0.35,
                rimFade: 2.65,
                pull: 24.0 * variation.amplitudeScale,
                inhale: 56.0,
                gatherGlow: 0.36,
                gatherDots: 1.0,
                amplitude: 34.0 * variation.amplitudeScale,
                lensWidth: 150.0,
                aberration: 0.78,
                swell: 22.0 * variation.swellScale,
                blur: 18.0,
                blurAhead: 90.0,
                blurBehind: 240.0,
                lead: 130.0,
                tail: 300.0,
                strength: 0.90,
                rimWidth: 14.0,
                rimUnevenness: 1.0,
                rimStrength: 0.82,
                rimSoftness: 343.0,
                cornerRadius: Double(max(viewCornerRadius, 0)) / k,
                rimPulse: 0.6,
                hairlineWidth: 1.5 / thin,
                hairlineOpacity: 0.9,
                hairlineWhite: 0.95,
                hairlineLinger: 0.42,
                hairlineFade: 2.65,
                particleCount: 64,
                particleSize: 1.8 / thin,
                particleReach: 150.0,
                particleFlight: 30.0,
                particleGap: 24.0,
                particleLife: 2.19,
                particleSpread: 1.0
            )
        case .subtle:
            cfg = DistortionWaveConfig(
                kind: kind,
                anticipation: 0.10,
                travel: 2.10 * variation.travelScale,
                launchGap: 0.0,
                linger: -0.35,
                rimFade: 1.75,
                pull: 10.5 * variation.amplitudeScale,
                inhale: 28.0,
                gatherGlow: 0.22,
                gatherDots: 0.65,
                amplitude: 18.5 * variation.amplitudeScale,
                lensWidth: 92.0,
                aberration: 0.42,
                swell: 13.2 * variation.swellScale,
                blur: 11.0,
                blurAhead: 56.0,
                blurBehind: 148.0,
                lead: 82.0,
                tail: 185.0,
                strength: 0.62,
                rimWidth: 12.0,
                rimUnevenness: 1.0,
                rimStrength: 0.62,
                rimSoftness: 210.0,
                cornerRadius: Double(max(viewCornerRadius, 0)) / k,
                rimPulse: 0.6,
                hairlineWidth: 1.4 / thin,
                hairlineOpacity: 0.84,
                hairlineWhite: 0.92,
                hairlineLinger: 0.35,
                hairlineFade: 1.85,
                particleCount: 52,
                particleSize: 1.7 / thin,
                particleReach: 88.0,
                particleFlight: 18.0,
                particleGap: 12.0,
                particleLife: 1.70,
                particleSpread: 0.72
            )
        }

        if kind == .center && intensity == .full {
            cfg.amplitude = 22.0 * variation.amplitudeScale
            cfg.lensWidth = 96.0
            cfg.swell = 14.0 * variation.swellScale
            cfg.blur = 12.0
            cfg.blurAhead = 58.0
            cfg.blurBehind = 152.0
            cfg.lead = 86.0
            cfg.tail = 192.0
            cfg.rimSoftness = 215.0
            cfg.particleCount = 76
            cfg.particleSpread = 0.70
        }

        return (cfg, CGSize(width: vw, height: vh), k)
    }

    func sourceRect(
        normalizedOrigin: CGPoint,
        variation: DistortionWaveVariation,
        virtualSize: CGSize
    ) -> CGRect {
        let vw = Double(virtualSize.width)
        let vh = Double(virtualSize.height)
        let nx = min(max(Double(normalizedOrigin.x), 0.02), 0.98)
        let ny = min(max(Double(normalizedOrigin.y), 0.02), 0.98)

        switch kind {
        case .vertical:
            let len = min(max(vw * 0.46, 110.0), 345.0)
            let h = min(max(vh * 0.11, 24.0), 56.0)
            let halfLen = min(len * 0.5, vw * 0.5)
            let jitteredX = (nx + variation.lateralJitter) * vw
            let cx = min(max(jitteredX, halfLen), max(vw - halfLen, halfLen))
            let cy = ny * vh
            return CGRect(x: cx - len * 0.5, y: cy - h * 0.5, width: len, height: h)
        case .horizontal:
            let len = min(max(vh * 0.54, 34.0), 240.0)
            let w = min(max(vw * 0.10, 22.0), 42.0)
            let halfLen = min(len * 0.5, vh * 0.5)
            let cx = nx * vw
            let jitteredY = (ny + variation.lateralJitter * 0.65) * vh
            let cy = min(max(jitteredY, halfLen), max(vh - halfLen, halfLen))
            return CGRect(x: cx - w * 0.5, y: cy - len * 0.5, width: w, height: len)
        case .center:
            let d = 12.0
            return CGRect(x: nx * vw - d * 0.5, y: ny * vh - d * 0.5, width: d, height: d)
        }
    }
}

// MARK: - WaveFront Timeline & Rim Lumps & Particles

struct DistortionWaveFront: Sendable {
    var ox: Double
    var oy: Double
    var tilt: Double
    var spine: Double
    var radius: Double
    var moved: Double
    var squash: Double
    var time: Double
    var energy: Double
    var swell: Double
    var width: Double
    var height: Double
    var gravity: Double
    var glow: Double
    var clearRadius: Double
    var hairClearRadius: Double
    var rim: Double
    var sparkle: Double
    var flying: Double
    var launched: Bool
    var ring: Bool
    var sideways: Bool
    var hold: Double

    private static let arcSquash = 1.4
    private static let release = 0.22
    private static let gatheredGlowCap = 0.5
    private static let overshoot = 100.0
    private static let settleStart = 0.2
    private static let settleEnd = 0.55

    static func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(max((x - a) / (b - a), 0.0), 1.0)
        return t * t * (3.0 - 2.0 * t)
    }

    init(
        progress: Double,
        source: CGRect,
        virtualSize: CGSize,
        config: DistortionWaveConfig,
        leanAngle: Double
    ) {
        let dur = config.duration
        let t = min(max(progress, 0.0), 1.0) * dur
        let sinceLaunch = t - config.anticipation
        let gathered = Self.smooth(0.0, max(config.anticipation, 0.001), t)
        let x = min(max(sinceLaunch / max(config.travel, 0.01), 0.0), 1.0)
        let moved = DistortionWaveEasing.frontDefault.value(at: x)

        let ring = config.kind == .center
        let sideways = config.kind == .horizontal
        let fullSquash = ring ? 1.0 : Self.arcSquash
        let midX = Double(source.midX)
        let midY = Double(source.midY)
        let startRadius = Double(min(source.width, source.height)) * 0.5
        let length = Double(sideways ? source.height : source.width)
        let startSpine = ring ? 0.0 : max(0.0, length * 0.5 - startRadius)

        let w = Double(virtualSize.width)
        let h = Double(virtualSize.height)

        let baseTurn: Double
        if ring {
            baseTurn = 0.0
        } else if sideways {
            baseTurn = midX <= w * 0.5 ? (.pi * 0.5) : (-.pi * 0.5)
        } else {
            baseTurn = midY >= h * 0.5 ? 0.0 : .pi
        }

        let effectiveLean = ring ? 0.0 : leanAngle
        let fullTilt = baseTurn + effectiveLean
        let facing = Self.smooth(0.0, 0.12, moved)
        let opening = Self.smooth(0.0, 0.45, moved)
        let cs = cos(fullTilt)
        let sn = sin(fullTilt)

        var reach = 0.0
        let corners = [
            (0.0, 0.0),
            (w, 0.0),
            (0.0, h),
            (w, h),
        ]
        for (cx, cy) in corners {
            let dx = cx - midX
            let dy = cy - midY
            let dist = hypot((cs * dx + sn * dy) * fullSquash, -sn * dx + cs * dy)
            reach = max(reach, dist)
        }

        let crossed = reach + (config.swell + DistortionWaveConfig.coverZonePt) * fullSquash
        let settling = 1.0 - Self.smooth(Self.settleStart, Self.settleEnd, x)
        let launchRadius = startRadius + max(config.launchGap, 0.0)

        self.ox = midX
        self.oy = midY
        self.tilt = baseTurn + effectiveLean * facing
        self.spine = startSpine * (1.0 - opening)
        self.radius = sinceLaunch < 0.0
            ? launchRadius + config.inhale * (1.0 - gathered)
            : launchRadius + (crossed + Self.overshoot - launchRadius) * moved
        self.moved = moved
        self.squash = 1.0 + (fullSquash - 1.0) * Self.smooth(0.0, 0.5, moved)
        self.time = t
        self.energy = Self.smooth(0.0, 0.05, x) * settling
        self.swell = config.swell * Self.smooth(0.0, 0.3, moved)
        self.width = w
        self.height = h
        self.gravity = config.pull * gathered * (1.0 - Self.smooth(0.0, Self.release, sinceLaunch))

        let gatheredGlow = min(Self.gatheredGlowCap * max(config.gatherGlow, 0.0), 1.0)
        self.glow = sinceLaunch < 0.0
            ? gatheredGlow * gathered
            : (gatheredGlow + (1.0 - gatheredGlow) * Self.smooth(0.0, 0.07, x)) * settling

        let clearStart = startRadius - config.rimSoftness
        let clearEnd = reach + (config.rimSoftness + config.swell) * fullSquash
        self.clearRadius = clearStart + (clearEnd - clearStart)
            * DistortionWaveEasing.rimDefault.value(at: (sinceLaunch - config.linger) / max(config.rimFade, 0.01))
        self.hairClearRadius = clearStart + (clearEnd - clearStart)
            * DistortionWaveEasing.rimDefault.value(
                at: (sinceLaunch - config.linger - config.hairlineLinger) / max(config.hairlineFade, 0.01)
            )
        self.rim = config.rimStrength * Self.smooth(0.0, 0.1, x) * (1.0 - Self.smooth(0.9, 1.0, t / max(dur, 0.01)))
        self.sparkle = Self.smooth(0.0, max(config.anticipation, 0.001) * 0.35, t)
        self.flying = max(sinceLaunch, 0.0)
        self.launched = sinceLaunch > 0.0
        self.ring = ring
        self.sideways = sideways
        self.hold = 0.0
    }
}

enum DistortionWaveRim {
    static let lumpCount = 7

    static func lumps(
        time: Double,
        virtualSize: CGSize,
        cornerRadius: Double,
        pulse: Double,
        salt: Double
    ) -> [SIMD4<Float>] {
        let ex = max(Double(virtualSize.width) * 0.5 - cornerRadius, 0.0)
        let ey = max(Double(virtualSize.height) * 0.5 - cornerRadius, 0.0)
        let perimeter = 4.0 * (ex + ey + 0.5 * .pi * cornerRadius)
        let n = Double(lumpCount)
        var result: [SIMD4<Float>] = []
        result.reserveCapacity(lumpCount)
        for i in 0..<lumpCount {
            let fi = Double(i)
            let a = hash(fi, 12.9898, 1.3 + salt * 0.173)
            let b = hash(fi, 78.233, 4.1 + salt * 0.291)
            let c = hash(fi, 39.425, 2.7 + salt * 0.419)
            let startShift = hash(0.0, 51.13, salt) * perimeter
            let centre = startShift + perimeter * (fi + 0.45 * a) / n + time * (-26.0 + 52.0 * b) * (1.0 + 2.0 * pulse)
            let length = max(perimeter / n * (0.18 + 0.28 * c), 1.0)
            let breath = (0.25 + 0.3 * pulse) * sin(time * (1.1 + 1.2 * a) * (1.0 + pulse) + fi * 2.4 + salt)
            let depth = (0.2 + 2.6 * b) * (1.0 + breath)
            result.append(SIMD4<Float>(Float(centre), Float(length), Float(depth), 0.0))
        }
        return result
    }

    private static func hash(_ i: Double, _ a: Double, _ b: Double) -> Double {
        let v = sin(i * a + b) * 43758.5453
        return v - v.rounded(.down)
    }
}

struct DistortionWaveParticle: Sendable {
    let index: Double
    let column: Double
    let heading: Double
    let pace: Double
    let drift: Double
    let sway: Double
    let swayRate: Double
    let twinkleRate: Double
    let phase: Double
    let life: Double
    let size: Double
    let brightness: Double
    let hop: Double
    let hopOffset: Double
    let salt: Double

    private static let fan = 0.22
    private static let bow = 0.30

    static func makeList(config: DistortionWaveConfig, salt: Double) -> [DistortionWaveParticle] {
        var list: [DistortionWaveParticle] = []
        list.reserveCapacity(config.particleCount)
        for k in 0..<config.particleCount {
            let i = Double(k + 1)
            func scatter(_ step: Double, _ offset: Double) -> Double {
                let raw = i * step + salt * offset
                return raw - raw.rounded(.down)
            }
            let small = scatter(0.5497004779, 0.31)
            list.append(
                DistortionWaveParticle(
                    index: i,
                    column: (scatter(0.7548776662, 0.13) * 2.0 - 1.0) * 0.92,
                    heading: scatter(0.7548776662, 0.19) * 2.0 * .pi,
                    pace: 0.35 + 0.72 * scatter(0.8191725134, 0.23).squareRoot(),
                    drift: 15.0 + 50.0 * scatter(0.6710436067, 0.29),
                    sway: 3.0 + 11.0 * scatter(0.4142135624, 0.37),
                    swayRate: 2.5 + 3.5 * scatter(0.7320508076, 0.41),
                    twinkleRate: 8.0 + 12.0 * scatter(0.2360679775, 0.43),
                    phase: scatter(0.6180339887, 0.47) * 2.0 * .pi,
                    life: config.particleLife * (0.4 + 0.6 * scatter(0.6457513111, 0.53)),
                    size: config.particleSize * (0.55 + 0.45 * small * small),
                    brightness: 0.3 + 0.7 * scatter(0.6055512755, 0.59),
                    hop: 0.16 + 0.14 * scatter(0.1231056256, 0.61),
                    hopOffset: scatter(0.4721359550, 0.67),
                    salt: salt
                )
            )
        }
        return list
    }

    func evaluate(
        on front: DistortionWaveFront,
        source: CGRect,
        config: DistortionWaveConfig
    ) -> SIMD4<Float>? {
        let twinkle = 0.5 + 0.5 * sin(front.time * twinkleRate + phase)
        let glint = brightness * (0.7 + 0.3 * twinkle)
        let spread = min(max(config.particleSpread, 0.0), 1.0)
        let midX = Double(source.midX)
        let midY = Double(source.midY)

        if !front.launched {
            let hops = front.time / hop + hopOffset
            let count = hops.rounded(.down)
            let along = hops - count
            let hopping = DistortionWaveFront.smooth(0.0, 0.25, along)
                * (1.0 - DistortionWaveFront.smooth(0.55, 1.0, along))
            let ending = 1.0 - DistortionWaveFront.smooth(config.anticipation * 0.75, config.anticipation, front.time)
            let alpha = front.sparkle * hopping * ending * glint * config.gatherDots
            guard alpha > 0.002 else { return nil }

            if front.ring {
                let angle = Self.hash(index, count, 1.0 + salt) * 2.0 * .pi
                let nearest = Double(min(source.width, source.height)) * 0.5 + config.particleGap + config.particleFlight
                let away = nearest + max(config.particleReach - nearest, 0.0) * Self.hash(index, count, 2.0 + salt)
                let dist = away - config.particleFlight * along * along
                return SIMD4<Float>(
                    Float(midX + cos(angle) * dist),
                    Float(midY + sin(angle) * dist),
                    Float(size),
                    Float(min(alpha, 1.0))
                )
            }

            let half = Double(front.sideways ? source.height : source.width) * 0.5
            let face = Double(front.sideways ? source.width : source.height) * 0.5
            let xOff = (Self.hash(index, count, 1.0 + salt) * 2.0 - 1.0) * (half + 24.0)
            let nearest = config.particleGap + config.particleFlight
            let away = nearest + max(config.particleReach - nearest, 0.0) * Self.hash(index, count, 2.0 + salt)
            let corner = Double(min(source.width, source.height)) * 0.5
            let far = face + away
            let landing = min(max(xOff, -half + corner), half - corner)

            let cs = cos(front.tilt)
            let sn = sin(front.tilt)
            let startX = midX + cs * xOff + sn * far
            let startY = midY + sn * xOff - cs * far
            let targetX = midX + cs * landing + sn * face
            let targetY = midY + sn * landing - cs * face
            let dx = targetX - startX
            let dy = targetY - startY
            let len = max(hypot(dx, dy), 1.0)
            let travelled = config.particleFlight * along * along
            return SIMD4<Float>(
                Float(startX + (dx / len) * travelled),
                Float(startY + (dy / len) * travelled),
                Float(size),
                Float(min(alpha, 1.0))
            )
        }

        let burning = 1.0 - DistortionWaveFront.smooth(life * 0.55, life, front.flying)
        let alpha = burning * glint
        guard alpha > 0.002 else { return nil }

        let swaying = sway * sin(swayRate * front.flying + phase) * min(front.flying / 0.25, 1.0)
        if front.ring {
            let edge = Double(min(source.width, source.height)) * 0.5
            let dist = edge + ((front.radius - edge) * pace + drift * front.flying) * spread
            let dx = cos(heading)
            let dy = sin(heading)
            return SIMD4<Float>(
                Float(front.ox + dx * dist - dy * swaying),
                Float(front.oy + dy * dist + dx * swaying),
                Float(size),
                Float(min(alpha, 1.0))
            )
        }

        let start = Double(min(source.width, source.height)) * 0.5
        let widening = 1.0 + Self.fan * front.moved * pace * spread
        let xx = (column * Double(front.sideways ? source.height : source.width) * 0.5) * widening + swaying
        let hh = (start + (front.radius - start) * pace * spread) * (1.0 - Self.bow * column * column)
            + drift * front.flying * spread
        let cs = cos(front.tilt)
        let sn = sin(front.tilt)
        return SIMD4<Float>(
            Float(front.ox + cs * xx + sn * hh),
            Float(front.oy + sn * xx - cs * hh),
            Float(size),
            Float(min(alpha, 1.0))
        )
    }

    private static func hash(_ i: Double, _ n: Double, _ salt: Double) -> Double {
        let v = sin(i * 12.9898 + n * 78.233 + salt * 37.719) * 43758.5453
        return v - v.rounded(.down)
    }
}

// MARK: - 16-Byte Aligned Metal Uniform Structs

struct DistortionBlurUniforms: Sendable {
    /// (stepX, stepY, sigmaOrLod, 0)
    var params: SIMD4<Float>
}

struct DistortionDotUniforms: Sendable {
    /// (sizePtX, sizePtY, pxPerPt, 0)
    var meta: SIMD4<Float>
    /// (r, g, b, 1)
    var color: SIMD4<Float>
}

struct DistortionWaveUniforms: Sendable {
    /// (sizePtX, sizePtY, drawablePxX, drawablePxY)
    var sizeAndPx: SIMD4<Float>
    /// (ox, oy, spine, radius)
    var front0: SIMD4<Float>
    /// (squash, time, energy, swell)
    var front1: SIMD4<Float>
    /// (gravity, glow, clearRadius, rim)
    var front2: SIMD4<Float>
    /// (tilt, ringFlag, hold, hairClearRadius)
    var front3: SIMD4<Float>
    /// (amplitude, lensWidth, aberration, lensEnabledFlag)
    var lensParams: SIMD4<Float>
    /// (blur, blurAhead, blurBehind, nearBlur)
    var blurParams: SIMD4<Float>
    /// (lead, tail, strength, isDarkFlag)
    var bandParams: SIMD4<Float>
    /// (rimWidth, rimSoftness, cornerRadius, rimUnevenness)
    var rimParams0: SIMD4<Float>
    /// (rimPulse, hairlineWidth, hairlineOpacity, hairlineWhite)
    var rimParams1: SIMD4<Float>
    /// (paletteCount, chromaScale, clipsToCornersFlag, 0)
    var paletteMeta: SIMD4<Float>
    /// (bendFreq, bendPhase1, bendPhase2, lobePhase)
    var waveSeed0: SIMD4<Float>
    /// (colorOffset, colorDirection, shimmerDirection, rimPhaseOffset)
    var waveSeed1: SIMD4<Float>
    var pal0: SIMD4<Float>
    var pal1: SIMD4<Float>
    var pal2: SIMD4<Float>
    var pal3: SIMD4<Float>
    var pal4: SIMD4<Float>
    var pal5: SIMD4<Float>
    var pal6: SIMD4<Float>
    var fringeAhead: SIMD4<Float>
    var fringeBehind: SIMD4<Float>
    var lump0: SIMD4<Float>
    var lump1: SIMD4<Float>
    var lump2: SIMD4<Float>
    var lump3: SIMD4<Float>
    var lump4: SIMD4<Float>
    var lump5: SIMD4<Float>
    var lump6: SIMD4<Float>
}

// MARK: - Runtime Metal Shaders (Ported from Libraries.dev DistortionWaves)

enum ShockwaveMetalShader {
    static let source: String = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexOut {
        float4 position [[position]];
        float2 uv;
    };

    struct DistortionBlurUniforms {
        float4 params; // stepX, stepY, sigmaOrLod, unused
    };

    struct DistortionDotUniforms {
        float4 meta;  // sizePtX, sizePtY, pxPerPt, unused
        float4 color; // r, g, b, a
    };

    struct DistortionWaveUniforms {
        float4 sizeAndPx;
        float4 front0;
        float4 front1;
        float4 front2;
        float4 front3;
        float4 lensParams;
        float4 blurParams;
        float4 bandParams;
        float4 rimParams0;
        float4 rimParams1;
        float4 paletteMeta;
        float4 waveSeed0;
        float4 waveSeed1;
        float4 pal0;
        float4 pal1;
        float4 pal2;
        float4 pal3;
        float4 pal4;
        float4 pal5;
        float4 pal6;
        float4 fringeAhead;
        float4 fringeBehind;
        float4 lump0;
        float4 lump1;
        float4 lump2;
        float4 lump3;
        float4 lump4;
        float4 lump5;
        float4 lump6;
    };

    vertex VertexOut shockwaveVertex(uint vid [[vertex_id]]) {
        float2 pos[3] = {
            float2(-1.0, -1.0),
            float2( 3.0, -1.0),
            float2(-1.0,  3.0)
        };
        float2 p = pos[vid];
        VertexOut out;
        out.position = float4(p, 0.0, 1.0);
        out.uv = float2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
        return out;
    }

    fragment float4 waveCopyMipFragment(
        VertexOut in [[stage_in]],
        texture2d<float> srcTex [[texture(0)]],
        constant DistortionBlurUniforms& u [[buffer(0)]]
    ) {
        constexpr sampler mipSampler(
            coord::normalized,
            address::clamp_to_edge,
            filter::linear,
            mip_filter::linear
        );
        return srcTex.sample(mipSampler, in.uv, level(max(u.params.z, 0.0)));
    }

    fragment float4 waveBlurFragment(
        VertexOut in [[stage_in]],
        texture2d<float> srcTex [[texture(0)]],
        constant DistortionBlurUniforms& u [[buffer(0)]]
    ) {
        constexpr sampler linearSampler(
            coord::normalized,
            address::clamp_to_edge,
            filter::linear
        );
        float sigma = max(u.params.z, 0.01);
        int radius = min(int(ceil(sigma * 3.0)), 48);
        float2 stepUV = u.params.xy;
        float invTwoSigmaSq = 0.5 / (sigma * sigma);

        float4 acc = float4(0.0);
        float wsum = 0.0;
        for (int i = -radius; i <= radius; ++i) {
            float fi = float(i);
            float w = exp(-fi * fi * invTwoSigmaSq);
            acc += srcTex.sample(linearSampler, in.uv + stepUV * fi, level(0.0)) * w;
            wsum += w;
        }
        return acc / max(wsum, 1e-5);
    }

    struct WaveField {
        float d;
        float2 n;
        float2 q;
        float2 raw;
        float g;
    };

    static inline float sq(float x) {
        return x * x;
    }

    static inline float heldAt(float2 p, float2 origin, float hold) {
        if (hold <= 0.0) return 1.0;
        return smoothstep(hold * 0.9, hold * 1.8, length(p - origin));
    }

    static inline WaveField fieldAt(float2 p, constant DistortionWaveUniforms& u) {
        float2 origin = u.front0.xy;
        float spine = u.front0.z;
        float radius = u.front0.w;
        float squash = u.front1.x;
        float time = u.front1.y;
        float swell = u.front1.w;
        float tilt = u.front3.x;
        bool isRing = u.front3.y > 0.5;

        float bendFreq = u.waveSeed0.x;
        float bendPhase1 = u.waveSeed0.y;
        float bendPhase2 = u.waveSeed0.z;

        float2 raw = p - origin;
        float cs = cos(tilt);
        float sn = sin(tilt);
        float2 q = float2(cs * raw.x + sn * raw.y, -sn * raw.x + cs * raw.y);

        float mx = q.x * squash;
        float2 v = float2(max(abs(mx) - spine, 0.0), q.y);
        float l = max(length(v), 1e-3);
        float2 grad = float2(v.x * sign(q.x) * squash, v.y) / l;
        float g = max(length(grad), 1e-3);

        float bend;
        if (isRing) {
            float a = atan2(q.y, q.x);
            bend = 0.62 * sin(2.0 * a + time * 1.1 + bendPhase1)
                 + 0.38 * sin(3.0 * a - time * 1.5 + bendPhase2);
        } else {
            float s = mx * 0.0058 * bendFreq;
            bend = 0.62 * sin(s + time * 1.1 + bendPhase1)
                 + 0.38 * sin(s * 2.1 - time * 1.5 + bendPhase2);
        }

        float2 n = grad / g;
        WaveField out;
        out.d = (l - radius) / g + swell * bend;
        out.n = float2(cs * n.x - sn * n.y, sn * n.x + cs * n.y);
        out.q = q;
        out.raw = raw;
        out.g = g;
        return out;
    }

    static inline float4 sampleProgressiveBlur(
        texture2d<float> sharpTex,
        texture2d<float> nearTex,
        texture2d<float> farTex,
        float2 s,
        float2 sizePt,
        float tn,
        float tf
    ) {
        constexpr sampler linearSampler(
            coord::normalized,
            address::clamp_to_edge,
            filter::linear
        );
        float2 uv = clamp(s, float2(0.5), max(sizePt - 0.5, float2(0.5))) / sizePt;
        float4 col = sharpTex.sample(linearSampler, uv, level(0.0));
        if (tn > 0.0) {
            col = mix(col, nearTex.sample(linearSampler, uv, level(0.0)), tn);
        }
        if (tf > 0.0) {
            col = mix(col, farTex.sample(linearSampler, uv, level(0.0)), tf);
        }
        return col;
    }

    constant float3 kSpectrum[5] = {
        float3(0.571, 0.000, 0.000),
        float3(0.343, 0.206, 0.000),
        float3(0.086, 0.588, 0.086),
        float3(0.000, 0.206, 0.343),
        float3(0.000, 0.000, 0.571)
    };

    static inline float4 sampleLensed(
        texture2d<float> sharpTex,
        texture2d<float> nearTex,
        texture2d<float> farTex,
        float2 s,
        float2 split,
        float2 sizePt,
        float tn,
        float tf
    ) {
        if (dot(split, split) < 0.0625) {
            return sampleProgressiveBlur(sharpTex, nearTex, farTex, s, sizePt, tn, tf);
        }
        float3 outRGB = float3(0.0);
        float outA = 0.0;
        for (int i = 0; i < 5; ++i) {
            float along = float(i) * 0.5 - 1.0;
            float4 c = sampleProgressiveBlur(sharpTex, nearTex, farTex, s + split * along, sizePt, tn, tf);
            outRGB += c.rgb * kSpectrum[i];
            outA += c.a * 0.2;
        }
        return float4(outRGB, outA);
    }

    static inline float continuousRectSDF(float2 p, float2 halfSize, float radius) {
        float a = min(radius * 1.528665, min(halfSize.x, halfSize.y));
        float2 q = abs(p) - (halfSize - a);
        if (a <= 1e-3 || q.x <= 0.0 || q.y <= 0.0) {
            return max(abs(p.x) - halfSize.x, abs(p.y) - halfSize.y);
        }
        const float n = 3.26;
        float2 u = max(q / a, float2(1e-5));
        float norm = pow(pow(u.x, n) + pow(u.y, n), 1.0 / n);
        float2 gg = pow(max(u / max(norm, 1e-4), float2(1e-5)), float2(n - 1.0));
        return (norm - 1.0) * a / max(length(gg), 1e-3);
    }

    static inline float2 perimeterAt(float2 p, float2 halfSize, float r) {
        float ex = max(halfSize.x - r, 0.0);
        float ey = max(halfSize.y - r, 0.0);
        float arc = 0.5 * M_PI_F * r;
        float P = max(4.0 * (ex + ey + arc), 1.0);
        float ax = abs(p.x);
        float ay = abs(p.y);
        if (r > 1e-3 && ax > ex && ay > ey) {
            float2 v = p - float2(copysign(ex, p.x), copysign(ey, p.y));
            float a;
            float base;
            if (p.x >= 0.0 && p.y < 0.0) { a = atan2(v.x, -v.y);  base = ex; }
            else if (p.x >= 0.0)         { a = atan2(v.y, v.x);   base = ex + arc + 2.0 * ey; }
            else if (p.y >= 0.0)         { a = atan2(-v.x, v.y);  base = 3.0 * ex + 2.0 * arc + 2.0 * ey; }
            else                         { a = atan2(-v.y, -v.x); base = 3.0 * ex + 3.0 * arc + 4.0 * ey; }
            return float2(base + r * clamp(a, 0.0, 0.5 * M_PI_F), P);
        }
        bool sideHit = ax > ex ? true : (ay > ey ? false : (halfSize.x - ax) < (halfSize.y - ay));
        if (sideHit) {
            return float2(p.x >= 0.0 ? ex + arc + (p.y + ey) : 3.0 * ex + 3.0 * arc + 2.0 * ey + (ey - p.y), P);
        }
        return float2(p.y < 0.0 ? (p.x >= 0.0 ? p.x : P + p.x) : ex + 2.0 * arc + 2.0 * ey + (ex - p.x), P);
    }

    static inline float rimThickness(float s, float P, thread const float3 lumps[7]) {
        float t = 0.08;
        for (int i = 0; i < 7; ++i) {
            float ds = s - lumps[i].x;
            ds -= P * rint(ds / P);
            t += lumps[i].z * exp(-sq(ds / max(lumps[i].y, 1e-3)));
        }
        return t / 1.0498;
    }

    static inline float dither(float2 fragCoord) {
        return fract(52.9829189 * fract(dot(fragCoord, float2(0.06711056, 0.00583715)))) - 0.5;
    }

    static inline float3 paletteAt(thread const float3 pal[7], int count, float u) {
        float x = fract(u) * float(count);
        int i = clamp(int(x), 0, count - 1);
        int j = (i + 1) % count;
        float m = fract(x);
        m = m * m * (3.0 - 2.0 * m);
        return mix(pal[i], pal[j], m);
    }

    static inline float3 oklabToSRGB(float3 c) {
        float l = c.x + 0.3963377774 * c.y + 0.2158037573 * c.z;
        float m = c.x - 0.1055613458 * c.y - 0.0638541728 * c.z;
        float s = c.x - 0.0894841775 * c.y - 1.2914855480 * c.z;
        l = l * l * l;
        m = m * m * m;
        s = s * s * s;
        float3 lin = clamp(float3(
            4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
           -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
           -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        ), 0.0, 1.0);
        return mix(
            12.92 * lin,
            1.055 * pow(max(lin, float3(0.0)), float3(1.0 / 2.4)) - 0.055,
            step(float3(0.0031308), lin)
        );
    }

    fragment float4 waveMainFragment(
        VertexOut in [[stage_in]],
        texture2d<float> sharpTex [[texture(0)]],
        texture2d<float> nearTex [[texture(1)]],
        texture2d<float> farTex [[texture(2)]],
        constant DistortionWaveUniforms& u [[buffer(0)]]
    ) {
        float2 sizePt = max(u.sizeAndPx.xy, float2(1.0));
        float2 p = in.uv * sizePt;

        float cornerRadius = max(u.rimParams0.z, 0.0);
        bool clipsToCorners = u.paletteMeta.z > 0.5;
        float2 halfSize = sizePt * 0.5;
        float2 c = p - halfSize;
        float sdf = continuousRectSDF(c, halfSize, cornerRadius);
        float pxPerPt = max(u.sizeAndPx.z / sizePt.x, 1.0);
        float containerMask = (clipsToCorners && cornerRadius > 0.0)
            ? clamp(0.5 - sdf * pxPerPt, 0.0, 1.0)
            : 1.0;
        if (containerMask <= 0.001) {
            return float4(0.0);
        }

        WaveField w = fieldAt(p, u);
        float energy = u.front1.z;
        float gravity = u.front2.x;
        float held = heldAt(p, u.front0.xy, u.front3.z);

        // ─── 1. Swell, Gravity & 5-Sample Spectral Chromatic Aberration (waveLens) ───
        float2 s = p;
        float2 split = float2(0.0);
        if (u.lensParams.w > 0.5) {
            float lensWidth = max(u.lensParams.y, 1.0);
            float uu = w.d / (lensWidth * (w.d > 0.0 ? 0.85 : 1.5));
            float lift = exp(-uu * uu);
            float r = max(length(w.raw), 1.0);
            float2 swollen = w.n * (energy * u.lensParams.x * lift * held);
            float2 inward = w.raw / r;
            s = p - swollen + inward * (gravity * exp(-r / 900.0) * held);
            split = (swollen - inward * (gravity * exp(-r / 240.0) * held)) * u.lensParams.z;
        }

        // ─── 2. Progressive Blur across Sharp -> Near -> Far (waveBlurMask) ───
        float blurMax = u.blurParams.x;
        float blurAhead = max(u.blurParams.y, 1.0);
        float blurBehind = max(u.blurParams.z, 1.0);
        float nearBlur = max(u.blurParams.w, 1e-3);
        float bu = w.d / (w.d > 0.0 ? blurAhead : blurBehind);
        float blurRadius = energy * blurMax * exp(-bu * bu) * held;

        float tn = clamp(blurRadius / nearBlur, 0.0, 1.0);
        tn = tn * tn * (3.0 - 2.0 * tn);
        float tf = clamp((blurRadius - nearBlur) / max(blurMax - nearBlur, 1e-3), 0.0, 1.0);
        tf = tf * tf * (3.0 - 2.0 * tf);

        // Ownership reaches 1.0 before displacement exceeds 0.35pt (~0.5px), so stationary live text never ghosts through.
        float movedMask = max(smoothstep(0.02, 0.35, length(s - p)), smoothstep(0.02, 0.35, length(split)));
        float own = max(movedMask, smoothstep(0.0, 0.5, blurRadius));

        float4 base = float4(0.0);
        if (own > 0.0) {
            base = sampleLensed(sharpTex, nearTex, farTex, s, split, sizePt, tn, tf) * own;
        }

        // ─── 3. Flowing OKLab Wave Band, Breathing Edge Rim & Glass Hairline (waveBand) ───
        float d = w.d;
        float time = u.front1.y;
        float glow = u.front2.y;
        float clearRadius = u.front2.z;
        float rim = u.front2.w;
        bool isRing = u.front3.y > 0.5;
        float hairClearRadius = u.front3.w;

        float lead = max(u.bandParams.x, 1.0);
        float tail = max(u.bandParams.y, 1.0);
        float strength = u.bandParams.z;
        bool isDark = u.bandParams.w > 0.5;

        float rimWidth = max(u.rimParams0.x, 0.5);
        float rimSoftness = max(u.rimParams0.y, 1.0);
        float unevenness = u.rimParams0.w;
        float pulse = u.rimParams1.x;
        float hairW = u.rimParams1.y;
        float hairO = u.rimParams1.z;
        float hairWhite = u.rimParams1.w;

        float lobePhase = u.waveSeed0.w;
        float colorOffset = u.waveSeed1.x;
        float colorDir = u.waveSeed1.y;
        float shimmerDir = u.waveSeed1.z;

        float inset = max(-sdf, 0.0);
        bool nearEdge = rim > 0.0 && sdf <= 0.75 && inset < max(rimWidth * 2.2 * (1.0 + 1.9 * unevenness), hairW * 0.5 + 0.75);

        float ditherVal = dither(in.position.xy);
        if (glow <= 0.0 && !nearEdge) {
            if (base.a <= 0.0005) return float4(0.0);
            float3 ditheredBase = clamp(base.rgb + (ditherVal / 255.0) * base.a, 0.0, base.a);
            return float4(ditheredBase * containerMask, base.a * containerMask);
        }

        float turn = atan2(w.q.y, w.q.x);
        float along = w.q.x * 0.0068;
        float lobes = isRing
            ? 0.5 + 0.5 * sin(2.0 * turn + time * 1.4 + lobePhase) * cos(turn - time * 0.7 + 1.2 + lobePhase * 0.5)
            : 0.5 + 0.5 * sin(along * 1.3 + time * 1.4 + lobePhase) * cos(along * 0.6 - time * 0.7 + 1.2 + lobePhase * 0.5);

        float bandA = 0.0;
        if (glow > 0.0 && d < lead) {
            if (d >= 0.0) {
                float k = 1.0 - d / lead;
                bandA = k * k * k * (k * (k * 6.0 - 15.0) + 10.0);
            } else {
                bandA = pow(max(1.0 - clamp(-d / (tail * mix(0.6, 1.3, lobes)), 0.0, 1.0), 0.0), 2.3);
            }
            bandA *= glow * strength * mix(0.6, 1.0, exp(-inset / 140.0)) * held;
        }

        float3 lumps[7] = {
            u.lump0.xyz, u.lump1.xyz, u.lump2.xyz, u.lump3.xyz,
            u.lump4.xyz, u.lump5.xyz, u.lump6.xyz
        };

        float aroundA = atan2(c.y / sizePt.y, c.x / sizePt.x);
        float rimA = 0.0;
        float hairA = 0.0;
        float shimmer = 0.5;
        if (nearEdge) {
            float2 edge = perimeterAt(c, halfSize, cornerRadius);
            float thickness = 1.0;
            if (unevenness > 0.0) {
                thickness = max(1.0 + (rimThickness(edge.x, edge.y, lumps) - 1.0) * unevenness, 0.04);
            }
            float hk = inset / (rimWidth * thickness);
            float hug = exp(-hk * hk);
            float reached = 1.0 - smoothstep(-lead * 0.7, lead * 0.5, d);
            float kept = smoothstep(-rimSoftness, rimSoftness, d + (u.front0.w - clearRadius) / w.g);
            shimmer = 0.5 + 0.5 * sin(time * 3.4 - shimmerDir * (edge.x / edge.y) * 4.0 * M_PI_F + lobePhase);
            rimA = hug * reached * kept * rim * mix(1.0, 0.7 + 0.3 * shimmer, pulse);

            if (hairW > 0.0) {
                float line = 1.0 - smoothstep(hairW * 0.5, hairW * 0.5 + 0.75, inset);
                float hairKept = smoothstep(-rimSoftness, rimSoftness, d + (u.front0.w - hairClearRadius) / w.g);
                hairA = line * reached * hairKept * rim * hairO
                    * mix(0.5, 1.0, smoothstep(0.1, 1.5, thickness))
                    * mix(1.0, 0.55 + 0.45 * shimmer, pulse);
            }
        }

        float a = 1.0 - (1.0 - bandA) * (1.0 - rimA);
        float total = 1.0 - (1.0 - a) * (1.0 - hairA);
        if (total <= 0.0005) {
            if (base.a <= 0.0005) return float4(0.0);
            float3 ditheredBase = clamp(base.rgb + (ditherVal / 255.0) * base.a, 0.0, base.a);
            return float4(ditheredBase * containerMask, base.a * containerMask);
        }

        float3 pal[7] = {
            u.pal0.xyz, u.pal1.xyz, u.pal2.xyz, u.pal3.xyz,
            u.pal4.xyz, u.pal5.xyz, u.pal6.xyz
        };
        int palCount = clamp(int(u.paletteMeta.x), 1, 7);
        float chromaScale = max(u.paletteMeta.y, 0.5);

        float spatialFlow = (isRing ? turn / (2.0 * M_PI_F) : along * 0.2) * colorDir;
        float flow = colorOffset
            + spatialFlow
            + time * 0.13 * colorDir
            + d * 0.0015
            + (isRing ? 0.0 : 0.05 * sin(w.q.y * 0.009 + time));

        float3 lab = paletteAt(pal, palCount, flow);
        lab = mix(lab, u.fringeAhead.xyz, 0.5 * exp(-sq((d - 30.0) / 50.0)));
        lab = mix(lab, u.fringeBehind.xyz, 0.5 * exp(-sq((d + 84.0) / 72.0)));
        lab.yz *= chromaScale;

        float crestWhiteMix = (isDark ? 0.70 : 0.44) * exp(-sq((d + 8.0) / 26.0));
        lab = mix(lab, float3(isDark ? 0.99 : 0.96, 0.0, 0.0), crestWhiteMix);

        float rimFlow = colorOffset
            + (aroundA / (2.0 * M_PI_F)) * colorDir
            + time * (0.12 + 0.25 * pulse) * colorDir
            + inset * 0.0012;
        float3 rimLab = paletteAt(pal, palCount, rimFlow);
        rimLab.yz *= mix(1.0, chromaScale, 0.75);
        lab = mix(lab, rimLab, rimA / (rimA + bandA + 1e-4));

        float3 rgb = oklabToSRGB(lab);
        if (hairA > 0.0) {
            float whiteAmount = (isDark ? hairWhite : hairWhite * 0.72) * (0.5 + 0.5 * shimmer);
            float3 hairColor = mix(oklabToSRGB(rimLab), float3(1.0), whiteAmount);
            rgb = (rgb * a * (1.0 - hairA) + hairColor * hairA) / total;
        }

        float noise = ditherVal * (2.0 / 255.0);
        float over = clamp(total + noise, 0.0, 1.0);
        float3 outRGB = base.rgb * (1.0 - over) + clamp(rgb + noise, 0.0, 1.0) * over;
        float outA = base.a * (1.0 - over) + over;
        return float4(outRGB * containerMask, outA * containerMask);
    }

    // ─── 4. Anti-Aliased Twinkling Spark Particles (WaveParticles) ───

    struct DotVertexOut {
        float4 position [[position]];
        float2 localPx;
        float edgeRadiusPx;
        float alpha;
    };

    vertex DotVertexOut waveDotVertex(
        uint vid [[vertex_id]],
        constant float4* dots [[buffer(0)]],
        constant DistortionDotUniforms& u [[buffer(1)]]
    ) {
        const float2 corners[6] = {
            float2(-1.0, -1.0),
            float2( 1.0, -1.0),
            float2(-1.0,  1.0),
            float2(-1.0,  1.0),
            float2( 1.0, -1.0),
            float2( 1.0,  1.0)
        };
        uint iid = vid / 6;
        float2 corner = corners[vid % 6];
        float4 dotData = dots[iid]; // xPt, yPt, sizePt, alpha

        float2 sizePt = max(u.meta.xy, float2(1.0));
        float pxPerPt = max(u.meta.z, 0.5);
        float edgeRadiusPx = dotData.z * pxPerPt * 0.5;
        float halfSpanPx = ceil(edgeRadiusPx) + 1.5;
        float halfSpanPt = halfSpanPx / pxPerPt;

        float2 posPt = dotData.xy + corner * halfSpanPt;
        float2 clip = float2(posPt.x / sizePt.x * 2.0 - 1.0, 1.0 - posPt.y / sizePt.y * 2.0);

        DotVertexOut out;
        out.position = float4(clip, 0.0, 1.0);
        out.localPx = corner * halfSpanPx;
        out.edgeRadiusPx = edgeRadiusPx;
        out.alpha = dotData.w;
        return out;
    }

    fragment float4 waveDotFragment(
        DotVertexOut in [[stage_in]],
        constant DistortionDotUniforms& u [[buffer(0)]]
    ) {
        float r = length(in.localPx);
        float cov = clamp(in.edgeRadiusPx - r + 0.5, 0.0, 1.0);
        float a = clamp(in.alpha * cov, 0.0, 1.0);
        return float4(u.color.rgb * a, a);
    }
    """
}
