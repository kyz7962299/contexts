import AppKit
import Metal
import MetalKit
import QuartzCore
import SwiftUI

/// SwiftUI overlay backed by a GPU Metal Distortion Wave renderer (`MTKView`, ported from
/// libraries.dev/waves) that clicks through completely (`hitTest == nil`) and only runs
/// while a wave is active.
struct ShockwaveMetalOverlay: NSViewRepresentable {
    let event: ShockwaveEvent?
    let preset: ShockwavePreset
    let colorScheme: ColorScheme
    let cornerRadius: CGFloat
    let clipsToCorners: Bool
    let surfaceBackgroundColor: NSColor

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> MTKView {
        let view = PassThroughMTKView(frame: .zero, device: ShockwaveMetalRuntime.shared.device)
        view.wantsLayer = true
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColorMake(0, 0, 0, 0)
        view.framebufferOnly = true
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.isHidden = true
        view.ensureTransparentLayer()
        applyCornerMask(to: view)
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        applyCornerMask(to: nsView)
        guard let event, preset.isEnabled else { return }
        guard context.coordinator.lastEventId != event.id else { return }
        context.coordinator.trigger(
            event: event,
            preset: preset,
            isDark: colorScheme == .dark,
            cornerRadius: cornerRadius,
            clipsToCorners: clipsToCorners,
            surfaceBackgroundColor: surfaceBackgroundColor,
            in: nsView
        )
    }

    private func applyCornerMask(to view: MTKView) {
        guard let layer = view.layer else { return }
        if clipsToCorners && cornerRadius > 0 {
            layer.cornerRadius = cornerRadius
            layer.cornerCurve = .continuous
            layer.masksToBounds = true
        } else {
            layer.cornerRadius = 0
            layer.masksToBounds = false
        }
    }

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate {
        private(set) var lastEventId: UUID?
        private var activeEvent: ShockwaveEvent?
        private var activePreset: ShockwavePreset = .colorful
        private var activeConfig: DistortionWaveConfig?
        private var virtualSize: CGSize = CGSize(width: 1, height: 1)
        private var sourceRect: CGRect = .zero
        private var particles: [DistortionWaveParticle] = []
        private var dotBuffer: [SIMD4<Float>] = []
        private var isDark = false
        private var cornerRadius: CGFloat = 12
        private var clipsToCorners = false
        private var startTime: CFTimeInterval = 0

        private var sharpTexture: MTLTexture?
        private var nearBlurTexture: MTLTexture?
        private var farBlurTexture: MTLTexture?

        func trigger(
            event: ShockwaveEvent,
            preset: ShockwavePreset,
            isDark: Bool,
            cornerRadius: CGFloat,
            clipsToCorners: Bool,
            surfaceBackgroundColor: NSColor,
            in view: MTKView
        ) {
            lastEventId = event.id
            let runtime = ShockwaveMetalRuntime.shared
            guard runtime.prepare(),
                  let device = runtime.device,
                  let commandQueue = runtime.commandQueue,
                  let sharp = captureSnapshotTexture(
                      of: view,
                      device: device,
                      surfaceBackgroundColor: surfaceBackgroundColor
                  )
            else {
                stopIfNeeded(in: view)
                return
            }

            let viewSize = CGSize(
                width: max(view.bounds.width, 1),
                height: max(view.bounds.height, 1)
            )
            let (cfg, vSize, _) = DistortionWaveConfig.make(
                intensity: event.intensity,
                kind: event.resolvedWaveKind,
                variation: event.variation,
                viewSize: viewSize,
                viewCornerRadius: cornerRadius
            )

            guard let (nearTex, farTex) = buildBlurredCopies(
                from: sharp,
                virtualWidth: Double(vSize.width),
                farBlurPt: max(cfg.blur, DistortionWaveConfig.nearBlurPt),
                device: device,
                commandQueue: commandQueue,
                runtime: runtime
            ) else {
                stopIfNeeded(in: view)
                return
            }

            activeEvent = event
            activePreset = preset
            activeConfig = cfg
            virtualSize = vSize
            sourceRect = cfg.sourceRect(
                normalizedOrigin: event.normalizedOrigin,
                variation: event.variation,
                virtualSize: vSize
            )
            particles = DistortionWaveParticle.makeList(config: cfg, salt: event.variation.particleSalt)
            dotBuffer.removeAll(keepingCapacity: true)
            if dotBuffer.capacity < cfg.particleCount {
                dotBuffer.reserveCapacity(cfg.particleCount)
            }
            self.isDark = isDark
            self.cornerRadius = cornerRadius
            self.clipsToCorners = clipsToCorners
            sharpTexture = sharp
            nearBlurTexture = nearTex
            farBlurTexture = farTex
            startTime = CACurrentMediaTime()

            let maxFPS = view.window?.screen?.maximumFramesPerSecond ?? 60
            view.preferredFramesPerSecond = max(60, min(maxFPS, 120))
            view.isHidden = false
            view.isPaused = false
            ShockwaveSoundPlayer.shared.play(for: event)
        }

        func stopIfNeeded(in view: MTKView) {
            activeEvent = nil
            activeConfig = nil
            sharpTexture = nil
            nearBlurTexture = nil
            farBlurTexture = nil
            if !view.isPaused {
                view.isPaused = true
            }
            if !view.isHidden {
                view.isHidden = true
            }
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            guard let activeEvent else { return }
            let viewSize = CGSize(
                width: max(view.bounds.width, 1),
                height: max(view.bounds.height, 1)
            )
            let (cfg, vSize, _) = DistortionWaveConfig.make(
                intensity: activeEvent.intensity,
                kind: activeEvent.resolvedWaveKind,
                variation: activeEvent.variation,
                viewSize: viewSize,
                viewCornerRadius: cornerRadius
            )
            activeConfig = cfg
            virtualSize = vSize
            sourceRect = cfg.sourceRect(
                normalizedOrigin: activeEvent.normalizedOrigin,
                variation: activeEvent.variation,
                virtualSize: vSize
            )
        }

        func draw(in view: MTKView) {
            (view as? PassThroughMTKView)?.ensureTransparentLayer()
            let runtime = ShockwaveMetalRuntime.shared
            guard let activeEvent,
                  let cfg = activeConfig,
                  let sharpTexture,
                  let nearBlurTexture,
                  let farBlurTexture,
                  let commandQueue = runtime.commandQueue,
                  let mainPipeline = runtime.mainPipelineState,
                  let dotPipeline = runtime.dotPipelineState,
                  let renderPass = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable,
                  let commandBuffer = commandQueue.makeCommandBuffer()
            else {
                stopIfNeeded(in: view)
                return
            }

            let duration = max(cfg.duration, 0.1)
            let elapsed = CACurrentMediaTime() - startTime
            let progress = elapsed / duration

            if progress >= 1.0 {
                renderPass.colorAttachments[0].loadAction = .clear
                renderPass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
                if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPass) {
                    encoder.endEncoding()
                }
                commandBuffer.present(drawable)
                commandBuffer.commit()
                stopIfNeeded(in: view)
                return
            }

            let drawableW = Float(max(view.drawableSize.width, 1))
            let drawableH = Float(max(view.drawableSize.height, 1))
            let vw = Float(max(virtualSize.width, 1))
            let vh = Float(max(virtualSize.height, 1))
            let variation = activeEvent.variation

            let front = DistortionWaveFront(
                progress: max(0.0, progress),
                source: sourceRect,
                virtualSize: virtualSize,
                config: cfg,
                leanAngle: variation.leanAngle
            )
            let lumps = DistortionWaveRim.lumps(
                time: front.time,
                virtualSize: virtualSize,
                cornerRadius: cfg.cornerRadius,
                pulse: cfg.rimPulse,
                salt: variation.rimSalt
            )
            let pal = activePreset.palette(isDark: isDark)
            let stops = pal.stops
            let acting = front.energy > 0.0
            let lensOn = acting || front.gravity > 0.0

            var uniforms = DistortionWaveUniforms(
                sizeAndPx: SIMD4<Float>(vw, vh, drawableW, drawableH),
                front0: SIMD4<Float>(
                    Float(front.ox),
                    Float(front.oy),
                    Float(front.spine),
                    Float(front.radius)
                ),
                front1: SIMD4<Float>(
                    Float(front.squash),
                    Float(front.time),
                    Float(front.energy),
                    Float(front.swell)
                ),
                front2: SIMD4<Float>(
                    Float(front.gravity),
                    Float(front.glow),
                    Float(front.clearRadius),
                    Float(front.rim)
                ),
                front3: SIMD4<Float>(
                    Float(front.tilt),
                    front.ring ? 1.0 : 0.0,
                    Float(front.hold),
                    Float(front.hairClearRadius)
                ),
                lensParams: SIMD4<Float>(
                    Float(cfg.amplitude),
                    Float(cfg.lensWidth),
                    Float(cfg.aberration),
                    lensOn ? 1.0 : 0.0
                ),
                blurParams: SIMD4<Float>(
                    acting ? Float(max(cfg.blur, DistortionWaveConfig.nearBlurPt)) : 0.0,
                    Float(cfg.blurAhead),
                    Float(cfg.blurBehind),
                    Float(DistortionWaveConfig.nearBlurPt)
                ),
                bandParams: SIMD4<Float>(
                    Float(cfg.lead),
                    Float(cfg.tail),
                    Float(cfg.strength),
                    isDark ? 1.0 : 0.0
                ),
                rimParams0: SIMD4<Float>(
                    Float(cfg.rimWidth),
                    Float(cfg.rimSoftness),
                    Float(cfg.cornerRadius),
                    Float(cfg.rimUnevenness)
                ),
                rimParams1: SIMD4<Float>(
                    Float(cfg.rimPulse),
                    Float(cfg.hairlineWidth),
                    Float(cfg.hairlineOpacity),
                    Float(cfg.hairlineWhite)
                ),
                paletteMeta: SIMD4<Float>(
                    Float(min(stops.count, 7)),
                    pal.chromaScale,
                    clipsToCorners ? 1.0 : 0.0,
                    0.0
                ),
                waveSeed0: SIMD4<Float>(
                    variation.bendFreq,
                    variation.bendPhase1,
                    variation.bendPhase2,
                    variation.lobePhase
                ),
                waveSeed1: SIMD4<Float>(
                    variation.colorOffset,
                    variation.colorDirection,
                    variation.shimmerDirection,
                    0.0
                ),
                pal0: stops[0 % stops.count].oklab,
                pal1: stops[1 % stops.count].oklab,
                pal2: stops[2 % stops.count].oklab,
                pal3: stops[3 % stops.count].oklab,
                pal4: stops[4 % stops.count].oklab,
                pal5: stops[5 % stops.count].oklab,
                pal6: stops[6 % stops.count].oklab,
                fringeAhead: pal.ahead.oklab,
                fringeBehind: pal.behind.oklab,
                lump0: lumps[0],
                lump1: lumps[1],
                lump2: lumps[2],
                lump3: lumps[3],
                lump4: lumps[4],
                lump5: lumps[5],
                lump6: lumps[6]
            )

            dotBuffer.removeAll(keepingCapacity: true)
            if front.time > 0.0 {
                for p in particles {
                    if let instance = p.evaluate(on: front, source: sourceRect, config: cfg) {
                        dotBuffer.append(instance)
                        if dotBuffer.count >= 128 { break }
                    }
                }
            }

            renderPass.colorAttachments[0].loadAction = .clear
            renderPass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)

            guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPass) else {
                return
            }

            encoder.setRenderPipelineState(mainPipeline)
            encoder.setFragmentTexture(sharpTexture, index: 0)
            encoder.setFragmentTexture(nearBlurTexture, index: 1)
            encoder.setFragmentTexture(farBlurTexture, index: 2)
            encoder.setFragmentBytes(
                &uniforms,
                length: MemoryLayout<DistortionWaveUniforms>.stride,
                index: 0
            )
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

            if !dotBuffer.isEmpty {
                var dotUniforms = DistortionDotUniforms(
                    meta: SIMD4<Float>(vw, vh, drawableW / vw, 0.0),
                    color: pal.dotTint
                )
                encoder.setRenderPipelineState(dotPipeline)
                dotBuffer.withUnsafeBytes { rawBytes in
                    if let base = rawBytes.baseAddress {
                        encoder.setVertexBytes(base, length: rawBytes.count, index: 0)
                    }
                }
                encoder.setVertexBytes(
                    &dotUniforms,
                    length: MemoryLayout<DistortionDotUniforms>.stride,
                    index: 1
                )
                encoder.setFragmentBytes(
                    &dotUniforms,
                    length: MemoryLayout<DistortionDotUniforms>.stride,
                    index: 0
                )
                encoder.drawPrimitives(
                    type: .triangle,
                    vertexStart: 0,
                    vertexCount: dotBuffer.count * 6
                )
            }

            encoder.endEncoding()
            commandBuffer.present(drawable)
            commandBuffer.commit()
        }

        private func buildBlurredCopies(
            from sharp: MTLTexture,
            virtualWidth: Double,
            farBlurPt: Double,
            device: MTLDevice,
            commandQueue: MTLCommandQueue,
            runtime: ShockwaveMetalRuntime
        ) -> (MTLTexture, MTLTexture)? {
            guard let copyPipeline = runtime.copyMipPipelineState,
                  let blurPipeline = runtime.blurPipelineState,
                  let cmd = commandQueue.makeCommandBuffer()
            else {
                return nil
            }

            if sharp.mipmapLevelCount > 1, let blit = cmd.makeBlitCommandEncoder() {
                blit.generateMipmaps(for: sharp)
                blit.endEncoding()
            }

            guard let nearTex = encodeDownsampledGaussianBlur(
                sharp: sharp,
                virtualWidth: virtualWidth,
                sigmaPt: DistortionWaveConfig.nearBlurPt,
                device: device,
                commandBuffer: cmd,
                copyPipeline: copyPipeline,
                blurPipeline: blurPipeline
            ),
            let farTex = encodeDownsampledGaussianBlur(
                sharp: sharp,
                virtualWidth: virtualWidth,
                sigmaPt: farBlurPt,
                device: device,
                commandBuffer: cmd,
                copyPipeline: copyPipeline,
                blurPipeline: blurPipeline
            ) else {
                return nil
            }

            cmd.commit()
            return (nearTex, farTex)
        }

        private func encodeDownsampledGaussianBlur(
            sharp: MTLTexture,
            virtualWidth: Double,
            sigmaPt: Double,
            device: MTLDevice,
            commandBuffer: MTLCommandBuffer,
            copyPipeline: MTLRenderPipelineState,
            blurPipeline: MTLRenderPipelineState
        ) -> MTLTexture? {
            let pxPerPt = Double(sharp.width) / max(virtualWidth, 1.0)
            let sigmaPx = max(sigmaPt * pxPerPt, 0.5)
            let factor = max(1, Int((sigmaPx / 5.0).rounded()))
            let dw = max(1, Int((Double(sharp.width) / Double(factor)).rounded()))
            let dh = max(1, Int((Double(sharp.height) / Double(factor)).rounded()))

            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: dw,
                height: dh,
                mipmapped: false
            )
            desc.usage = [.shaderRead, .renderTarget]
            desc.storageMode = .private

            guard let targetTex = device.makeTexture(descriptor: desc),
                  let scratchTex = device.makeTexture(descriptor: desc)
            else {
                return nil
            }

            func runPass(
                into destination: MTLTexture,
                pipeline: MTLRenderPipelineState,
                source: MTLTexture,
                params: SIMD4<Float>
            ) {
                let rp = MTLRenderPassDescriptor()
                rp.colorAttachments[0].texture = destination
                rp.colorAttachments[0].loadAction = .dontCare
                rp.colorAttachments[0].storeAction = .store
                guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: rp) else { return }
                var blurU = DistortionBlurUniforms(params: params)
                enc.setRenderPipelineState(pipeline)
                enc.setFragmentTexture(source, index: 0)
                enc.setFragmentBytes(
                    &blurU,
                    length: MemoryLayout<DistortionBlurUniforms>.stride,
                    index: 0
                )
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                enc.endEncoding()
            }

            let lod = Float(log2(Double(factor)))
            let downSigma = Float(max(sigmaPx / Double(factor), 0.01))

            runPass(
                into: targetTex,
                pipeline: copyPipeline,
                source: sharp,
                params: SIMD4<Float>(0, 0, lod, 0)
            )
            runPass(
                into: scratchTex,
                pipeline: blurPipeline,
                source: targetTex,
                params: SIMD4<Float>(1.0 / Float(dw), 0.0, downSigma, 0.0)
            )
            runPass(
                into: targetTex,
                pipeline: blurPipeline,
                source: scratchTex,
                params: SIMD4<Float>(0.0, 1.0 / Float(dh), downSigma, 0.0)
            )

            return targetTex
        }

        private func captureSnapshotTexture(
            of view: MTKView,
            device: MTLDevice,
            surfaceBackgroundColor: NSColor
        ) -> MTLTexture? {
            if surfaceBackgroundColor.alphaComponent <= 0.001 {
                let texW = 4
                let texH = 4
                let desc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .bgra8Unorm,
                    width: texW,
                    height: texH,
                    mipmapped: false
                )
                desc.usage = [.shaderRead]
                desc.storageMode = .shared
                guard let tex = device.makeTexture(descriptor: desc) else { return nil }
                var zeros = [UInt8](repeating: 0, count: texW * texH * 4)
                tex.replace(
                    region: MTLRegionMake2D(0, 0, texW, texH),
                    mipmapLevel: 0,
                    withBytes: &zeros,
                    bytesPerRow: texW * 4
                )
                return tex
            }

            guard let hostView = view.window?.contentView,
                  view.bounds.width >= 2,
                  view.bounds.height >= 2
            else {
                return nil
            }

            let rectInHost = view.convert(view.bounds, to: hostView)
            guard rectInHost.width >= 2, rectInHost.height >= 2 else {
                return nil
            }

            let wasHidden = view.isHidden
            view.isHidden = true
            defer { view.isHidden = wasHidden }

            hostView.layoutSubtreeIfNeeded()
            guard let rep = hostView.bitmapImageRepForCachingDisplay(in: rectInHost) else {
                return nil
            }
            hostView.cacheDisplay(in: rectInHost, to: rep)

            guard let cgImage = rep.cgImage else { return nil }
            let texW = max(1, rep.pixelsWide)
            let texH = max(1, rep.pixelsHigh)
            let bytesPerRow = texW * 4
            let colorSpace = view.colorspace
                ?? view.window?.colorSpace?.cgColorSpace
                ?? CGColorSpace(name: CGColorSpace.sRGB)
                ?? CGColorSpaceCreateDeviceRGB()

            let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            guard let ctx = CGContext(
                data: nil,
                width: texW,
                height: texH,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ),
                  let buffer = ctx.data
            else {
                return nil
            }

            let fullRect = CGRect(x: 0, y: 0, width: texW, height: texH)
            if surfaceBackgroundColor.alphaComponent > 0.001 {
                var resolvedFill: CGColor?
                view.effectiveAppearance.performAsCurrentDrawingAppearance {
                    let opaqueNS = surfaceBackgroundColor.withAlphaComponent(1.0)
                    resolvedFill = opaqueNS.usingColorSpace(.sRGB)?.cgColor ?? opaqueNS.cgColor
                }
                if let resolvedFill {
                    ctx.setFillColor(resolvedFill)
                    ctx.fill(fullRect)
                } else {
                    ctx.setFillColor(red: isDark ? 0.12 : 1.0, green: isDark ? 0.12 : 1.0, blue: isDark ? 0.13 : 1.0, alpha: 1.0)
                    ctx.fill(fullRect)
                }
            }

            ctx.draw(cgImage, in: fullRect)

            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: texW,
                height: texH,
                mipmapped: texW > 1 || texH > 1
            )
            desc.usage = [.shaderRead]
            desc.storageMode = .shared

            guard let texture = device.makeTexture(descriptor: desc) else {
                return nil
            }
            texture.replace(
                region: MTLRegionMake2D(0, 0, texW, texH),
                mipmapLevel: 0,
                withBytes: buffer,
                bytesPerRow: bytesPerRow
            )
            return texture
        }
    }
}

private final class PassThroughMTKView: MTKView {
    override var isOpaque: Bool { false }

    func ensureTransparentLayer() {
        layer?.isOpaque = false
        layer?.backgroundColor = NSColor.clear.cgColor
        if let metalLayer = layer as? CAMetalLayer {
            metalLayer.isOpaque = false
            metalLayer.backgroundColor = NSColor.clear.cgColor
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        ensureTransparentLayer()
    }

    override func layout() {
        super.layout()
        ensureTransparentLayer()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

@MainActor
private final class ShockwaveMetalRuntime {
    static let shared = ShockwaveMetalRuntime()

    let device: MTLDevice? = MTLCreateSystemDefaultDevice()
    private(set) var commandQueue: MTLCommandQueue?
    private(set) var copyMipPipelineState: MTLRenderPipelineState?
    private(set) var blurPipelineState: MTLRenderPipelineState?
    private(set) var mainPipelineState: MTLRenderPipelineState?
    private(set) var dotPipelineState: MTLRenderPipelineState?
    private var didAttemptPrepare = false

    private init() {}

    @discardableResult
    func prepare() -> Bool {
        if didAttemptPrepare {
            return mainPipelineState != nil
                && dotPipelineState != nil
                && copyMipPipelineState != nil
                && blurPipelineState != nil
                && commandQueue != nil
        }
        didAttemptPrepare = true

        guard let device,
              let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: ShockwaveMetalShader.source, options: nil),
              let fullScreenVertexFn = library.makeFunction(name: "shockwaveVertex"),
              let copyMipFn = library.makeFunction(name: "waveCopyMipFragment"),
              let blurFn = library.makeFunction(name: "waveBlurFragment"),
              let mainFn = library.makeFunction(name: "waveMainFragment"),
              let dotVertexFn = library.makeFunction(name: "waveDotVertex"),
              let dotFragmentFn = library.makeFunction(name: "waveDotFragment")
        else {
            return false
        }

        func makePipeline(
            vertex: MTLFunction,
            fragment: MTLFunction,
            blending: Bool
        ) -> MTLRenderPipelineState? {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vertex
            desc.fragmentFunction = fragment
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            desc.colorAttachments[0].isBlendingEnabled = blending
            if blending {
                desc.colorAttachments[0].rgbBlendOperation = .add
                desc.colorAttachments[0].alphaBlendOperation = .add
                desc.colorAttachments[0].sourceRGBBlendFactor = .one
                desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                desc.colorAttachments[0].sourceAlphaBlendFactor = .one
                desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try? device.makeRenderPipelineState(descriptor: desc)
        }

        guard let copyPipeline = makePipeline(vertex: fullScreenVertexFn, fragment: copyMipFn, blending: false),
              let blurPipeline = makePipeline(vertex: fullScreenVertexFn, fragment: blurFn, blending: false),
              let mainPipeline = makePipeline(vertex: fullScreenVertexFn, fragment: mainFn, blending: false),
              let dotPipeline = makePipeline(vertex: dotVertexFn, fragment: dotFragmentFn, blending: true)
        else {
            return false
        }

        commandQueue = queue
        copyMipPipelineState = copyPipeline
        blurPipelineState = blurPipeline
        mainPipelineState = mainPipeline
        dotPipelineState = dotPipeline
        return true
    }
}
