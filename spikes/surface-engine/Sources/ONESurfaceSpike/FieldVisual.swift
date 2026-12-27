import MetalKit
import SwiftUI

private struct FieldUniforms {
    var clock = SIMD4<Float>.zero
    var sound = SIMD4<Float>.zero
    var main = SIMD4<Float>.zero
    var accent = SIMD4<Float>.zero
    var surface = SIMD4<Float>.zero
    var figureA = SIMD4<Float>.zero
    var figureB = SIMD4<Float>.zero
}

/// The cover's corner as a share of the stage: Sand and Drops live in the same rounded frame.
private let frameCorner = Float(SurfaceLayout.mediaTileCornerRadius / SurfaceLayout.mediaTileSize)

/// Chooses the plate figure from the strongest bands: low sound gives a simple figure, high sound a lattice.
struct SandFigure {
    // Ordered from simple to intricate, one per spectrum band (n² + m² grows with pitch).
    static let modes: [SIMD2<Float>] = [
        [1, 2], [1, 3], [2, 3], [1, 4], [2, 4], [3, 4], [2, 5], [3, 5], [1, 6], [4, 5], [3, 6], [2, 7], [5, 6], [4, 7],
        [3, 8], [6, 7], [5, 8], [4, 9], [7, 8], [6, 9], [5, 10], [8, 9], [7, 10], [6, 11], [9, 10], [8, 11], [7, 12], [10, 11]
    ]
    private var slow = [Float](repeating: 0, count: ProbeFeatures.bandCount)
    private(set) var strongest = 4
    private(set) var other = 14
    private var heldStrongest: Float = 9
    private var heldOther: Float = 9

    mutating func update(_ levels: [Float], dt: Float) {
        for band in slow.indices { slow[band] += (levels[band] - slow[band]) * (1 - exp(-dt * 2.5)) }
        guard slow.contains(where: { $0 > 0.05 }) else { return }
        func best(_ range: Range<Int>) -> Int { range.max { slow[$0] < slow[$1] }! }
        // A figure holds for a moment and needs a clear winner, so it never flickers between two.
        heldStrongest += dt; heldOther += dt
        let first = best(slow.indices)
        if first != strongest, heldStrongest > 0.9, slow[first] > slow[strongest] + 0.05 { strongest = first; heldStrongest = 0 }
        let second = strongest < 10 ? best(12..<slow.count) : best(0..<10)
        let sameSide = (other < 10) == (strongest < 10)
        if second != other, sameSide || (heldOther > 1.4 && slow[second] > slow[other] + 0.05) { other = second; heldOther = 0 }
    }

    var plates: (SIMD4<Float>, SIMD4<Float>) {
        let a = Self.modes[strongest], b = Self.modes[other]
        let share = slow[strongest] > 0.01 ? min(1, slow[other] / slow[strongest]) : 0
        return (SIMD4(a.x, a.y, 1, 0), SIMD4(b.x, b.y, 0.15 + share * 0.55, 0))
    }
}

/// Nine liquid bodies; each follows its own three bands, so bass is one big drop and air is a scatter.
struct DropField {
    struct Drop { var place = SIMD4<Float>.zero; var color = SIMD4<Float>.zero }
    private(set) var drops = [Drop](repeating: Drop(), count: 9)
    private var position = [SIMD2<Float>](repeating: [0.5, 0.55], count: 9)
    private var velocity = [SIMD2<Float>](repeating: .zero, count: 9)
    private var radius = [Float](repeating: 0, count: 9)
    private var elapsed: Float = 0

    mutating func update(_ frame: VisualAudioFrame, hit: Bool, reaction: Float, ink: VisualInk, dt: Float) {
        elapsed += dt * (0.6 + frame.energy * 0.5)
        for index in drops.indices {
            let order = Float(index)
            let level = min(1, frame.levels[(index * 3)..<(index * 3 + 3)].max()! * reaction)
            let swing = 0.72 + 0.28 * min(1.6, index < 3 ? frame.bass : frame.mid)
            let target = level < 0.06 ? 0 : 0.018 + (0.215 - 0.0175 * order) * pow(level, 0.8) * swing
            radius[index] += (target - radius[index]) * (1 - exp(-dt * (target > radius[index] ? 26 : 5)))
            let angle = order * 2.4 + elapsed * (0.16 + 0.05 * order) * (index % 2 == 0 ? 1 : -1)
            let reach = 0.05 + 0.30 * pow(order / 8, 0.75)
            let home = SIMD2(0.5 + reach * cos(angle), 0.55 - 0.004 * order + reach * sin(angle))
            if hit {
                let away = position[index] - SIMD2(0.5, 0.58), length = max(0.05, (away * away).sum().squareRoot())
                velocity[index] += away / length * frame.onset * reaction * (0.35 + 0.11 * order)
            }
            velocity[index] += (home - position[index]) * 38 * dt
            velocity[index] *= exp(-dt * 5.5)
            position[index] += velocity[index] * dt
            let margin = radius[index] + 0.03
            position[index] = SIMD2(min(1 - margin, max(margin, position[index].x)), min(1 - margin, max(margin, position[index].y)))
            // A small drop follows the curve of the frame's corner instead of being cut by it.
            let corner = frameCorner, room = corner - margin
            let middle = SIMD2(min(max(position[index].x, corner), 1 - corner), min(max(position[index].y, corner), 1 - corner))
            let out = position[index] - middle, distance = (out * out).sum().squareRoot()
            if room > 0, distance > room { position[index] = middle + out / distance * room }
            let color = ink.main + (ink.accent - ink.main) * (order / 8)
            drops[index] = Drop(place: SIMD4(position[index].x, position[index].y, radius[index], level), color: SIMD4(color, 1))
        }
    }
}

@MainActor final class FieldRenderer: NSObject, MTKViewDelegate {
    private static let grainCount = 7000
    private let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let sandStep: any MTLComputePipelineState
    private let glow: any MTLRenderPipelineState, grain: any MTLRenderPipelineState, liquid: any MTLRenderPipelineState
    private let grains: any MTLBuffer
    private let inFlight = DispatchSemaphore(value: 2)
    private var figure = SandFigure(), field = DropField(), presence = VisualPresence()
    private var previousTime: TimeInterval = 0
    private var frameNumber = 0
    private var hits: UInt32?
    private var failed = false
    var style = VisualStyle.sand
    var ink: VisualInk
    weak var controller: AudioVisualController?
    var failure: ((String) -> Void)?

    init(device: any MTLDevice, ink: VisualInk) throws {
        self.device = device
        self.ink = ink
        guard let queue = device.makeCommandQueue() else { throw fieldError("Metal queue unavailable") }
        self.queue = queue
        // One bundled source for every Metal visual; the packaging step copies exactly this file.
        let url = Bundle.main.url(forResource: "ASCIIFlow", withExtension: "metal")
            ?? Bundle.module.url(forResource: "ASCIIFlow", withExtension: "metal")
        guard let url else { throw fieldError("Shader source not found") }
        let library = try device.makeLibrary(source: String(contentsOf: url, encoding: .utf8), options: nil)
        guard let step = library.makeFunction(name: "sandStep") else { throw fieldError("Shader sandStep not found") }
        sandStep = try device.makeComputePipelineState(function: step)
        func pipeline(_ vertex: String, _ fragment: String) throws -> any MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            let color = descriptor.colorAttachments[0]!
            color.pixelFormat = .bgra8Unorm
            color.isBlendingEnabled = true
            color.sourceRGBBlendFactor = .one; color.sourceAlphaBlendFactor = .one
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha; color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        glow = try pipeline("sandGlowVertex", "sandGlow")
        grain = try pipeline("sandGrainVertex", "sandGrain")
        liquid = try pipeline("flowVertex", "dropsFragment")
        var random = SystemRandomNumberGenerator()
        let start = (0..<Self.grainCount).map { _ in
            SIMD4(Float.random(in: 0.04...0.96, using: &random), Float.random(in: 0.04...0.96, using: &random), 0, 0)
        }
        guard let grains = device.makeBuffer(bytes: start, length: MemoryLayout<SIMD4<Float>>.stride * start.count,
                                             options: .storageModeShared) else { throw fieldError("Sand buffer unavailable") }
        self.grains = grains
        super.init()
    }

    func resetClock() { previousTime = 0 }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { resetClock() }

    fileprivate func encode(_ frame: VisualAudioFrame, strength: Float, dt: Float, pixels: Float,
                            pass: MTLRenderPassDescriptor, into command: any MTLCommandBuffer) throws {
        let reaction = 0.4 + strength * 0.92
        let hit = hits != nil && frame.hits != hits && frame.onset > 0
        hits = frame.hits
        frameNumber &+= 1
        presence.update(energy: frame.energy, dt: dt)
        var uniforms = FieldUniforms()
        uniforms.clock = SIMD4(dt, Float(frameNumber % 997) / 30, presence.value, pixels / 280)
        uniforms.sound = SIMD4(frame.energy, frame.onset * reaction, reaction, frameCorner)
        uniforms.main = SIMD4(ink.main, 1); uniforms.accent = SIMD4(ink.accent, 1)
        uniforms.surface = SIMD4(ink.background, ink.usesLightInk ? 1 : 0)
        if style == .drops { field.update(frame, hit: hit, reaction: reaction, ink: ink, dt: dt) }
        else {
            figure.update(frame.levels, dt: dt)
            (uniforms.figureA, uniforms.figureB) = figure.plates
            guard let encoder = command.makeComputeCommandEncoder() else { throw fieldError("Metal compute encoder unavailable") }
            encoder.setComputePipelineState(sandStep)
            encoder.setBytes(&uniforms, length: MemoryLayout<FieldUniforms>.stride, index: 0)
            encoder.setBuffer(grains, offset: 0, index: 1)
            encoder.dispatchThreads(MTLSize(width: Self.grainCount, height: 1, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
            encoder.endEncoding()
        }
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { throw fieldError("Metal render encoder unavailable") }
        defer { encoder.endEncoding() }
        guard presence.value > 0 else { return }
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<FieldUniforms>.stride, index: 0)
        if style == .drops {
            encoder.setRenderPipelineState(liquid)
            field.drops.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 1) }
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        } else {
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<FieldUniforms>.stride, index: 0)
            encoder.setVertexBuffer(grains, offset: 0, index: 1)
            for pipeline in [glow, grain] {
                encoder.setRenderPipelineState(pipeline)
                encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: Self.grainCount)
            }
        }
    }

    func draw(in view: MTKView) {
        guard !failed, let controller, inFlight.wait(timeout: .now()) == .success else { return }
        guard let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor,
              let command = queue.makeCommandBuffer() else { inFlight.signal(); return }
        let time = ProcessInfo.processInfo.systemUptime
        let dt = Float(previousTime == 0 ? 1.0 / 30 : min(1.0 / 20, max(0.001, time - previousTime)))
        previousTime = time
        do {
            try encode(controller.frame.fresh(at: time), strength: controller.strength, dt: dt,
                       pixels: Float(view.drawableSize.width), pass: pass, into: command)
        } catch {
            failed = true
            inFlight.signal()
            failure?(error.localizedDescription)
            return
        }
        command.present(drawable)
        let semaphore = inFlight
        command.addCompletedHandler { [weak self] completed in
            semaphore.signal()
            guard let message = completed.error?.localizedDescription else { return }
            Task { @MainActor [weak self] in self?.failed = true; self?.failure?("Metal: \(message)") }
        }
        command.commit()
    }

    /// Runs the real shaders offscreen and returns premultiplied BGRA.
    fileprivate func renderForCheck(frames: Int, pixels: Int, _ frame: (Int) -> VisualAudioFrame) throws -> [UInt8] {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: pixels, height: pixels, mipmapped: false)
        descriptor.usage = [.renderTarget]; descriptor.storageMode = .shared
        guard let target = device.makeTexture(descriptor: descriptor) else { throw fieldError("Check target unavailable") }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        for index in 0..<frames {
            guard let command = queue.makeCommandBuffer() else { throw fieldError("Check command unavailable") }
            try encode(frame(index), strength: 0.65, dt: 1.0 / 30, pixels: Float(pixels), pass: pass, into: command)
            command.commit(); command.waitUntilCompleted()
            if let error = command.error { throw error }
        }
        var bytes = [UInt8](repeating: 0, count: pixels * pixels * 4)
        bytes.withUnsafeMutableBytes { target.getBytes($0.baseAddress!, bytesPerRow: pixels * 4,
            from: MTLRegionMake2D(0, 0, pixels, pixels), mipmapLevel: 0) }
        return bytes
    }
}

private func fieldError(_ message: String) -> NSError {
    NSError(domain: "SPIKE.FieldVisual", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
}

private final class FieldStageView: MTKView {
    override var isOpaque: Bool { false }
}

struct FieldCanvas: NSViewRepresentable {
    @ObservedObject var controller: AudioVisualController
    let active: Bool
    let style: VisualStyle
    let ink: VisualInk
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var renderer: FieldRenderer? }

    func makeNSView(context: Context) -> MTKView {
        let view = FieldStageView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.clearColor = MTLClearColorMake(0, 0, 0, 0)
        view.layer?.isOpaque = false
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 30
        view.isPaused = true
        do {
            guard let device = view.device else { throw fieldError("Metal unavailable") }
            let renderer = try FieldRenderer(device: device, ink: ink)
            renderer.style = style
            renderer.controller = controller
            renderer.failure = { [weak controller] message in controller?.rendererFailed(message) }
            context.coordinator.renderer = renderer
            view.delegate = renderer
        } catch {
            let message = "\(style.title) unavailable: \(error.localizedDescription)"
            Task { @MainActor in controller.rendererFailed(message) }
        }
        return view
    }

    func updateNSView(_ view: MTKView, context: Context) {
        let renderer = context.coordinator.renderer
        renderer?.style = style
        renderer?.ink = ink
        let running = active && controller.enabled && renderer != nil
        if view.isPaused == running { renderer?.resetClock() }
        view.isPaused = !running
    }

    static func dismantleNSView(_ view: MTKView, coordinator: Coordinator) {
        view.isPaused = true
        view.delegate = nil
        coordinator.renderer = nil
    }
}

/// Real shaders on a light and a dark background: empty silence, visible shape, valid premultiplication,
/// different sound gives a different figure.
@MainActor func checkFieldVisual(savingTo folder: URL? = nil) {
    do {
        guard let device = MTLCreateSystemDefaultDevice() else { throw fieldError("Metal unavailable") }
        let pixels = 280
        let cover = ArtworkPalette(primary: .zero, secondary: .zero, cover: (SIMD3(0.98, 0.91, 0.04), SIMD3(0.93, 0.3, 0.4)))
        func frame(_ index: Int, low: Bool, sounding: Bool) -> VisualAudioFrame {
            var frame = VisualAudioFrame()
            guard sounding else { return frame }
            frame.energy = 0.8; frame.bass = 1; frame.mid = 1
            for band in frame.levels.indices where low ? band < 6 : band > 20 { frame.levels[band] = band == 2 || band == 24 ? 0.95 : 0.7 }
            frame.hits = UInt32(index / 30)
            frame.onset = index % 30 == 0 ? 0.8 : 0
            return frame
        }
        for style in [VisualStyle.sand, .drops] {
            for background: Float in [1, 0.1] {
                let ink = VisualInk(appearance: SurfaceAppearance(backgroundRGB: SIMD3(repeating: background)), palette: cover)
                func render(_ low: Bool, sounding: Int, silent: Int = 0) throws -> [UInt8] {
                    let renderer = try FieldRenderer(device: device, ink: ink)
                    renderer.style = style
                    return try renderer.renderForCheck(frames: sounding + silent, pixels: pixels) { frame($0, low: low, sounding: $0 < sounding) }
                }
                let silence = try render(true, sounding: 0, silent: 4), pause = try render(true, sounding: 40, silent: 90)
                precondition(silence.allSatisfy { $0 == 0 }, "Silence must stay clear: \(style)")
                precondition(pause.allSatisfy { $0 == 0 }, "A pause must clear \(style)")
                let low = try render(true, sounding: 115), high = try render(false, sounding: 115)
                var readable = 0, clear = 0, changed = 0
                for i in stride(from: 0, to: low.count, by: 4) {
                    let alpha = Float(low[i + 3]) / 255
                    precondition((0..<3).allSatisfy { Int(low[i + $0]) <= Int(low[i + 3]) + 1 }, "Premultiplied output expected")
                    if low[i + 3] == 0 { clear += 1 }
                    if abs(Int(low[i + 3]) - Int(high[i + 3])) > 90 { changed += 1 }
                    let seen = SIMD3(Float(low[i + 2]), Float(low[i + 1]), Float(low[i])) / 255 + ink.background * (1 - alpha)
                    if SurfaceAppearance.contrast(seen, ink.background) > 2 { readable += 1 }
                }
                // Outside the cover's rounded corner nothing may be drawn, and sand must trace that curve.
                let corner = Int(frameCorner * Float(pixels))
                var traced = 0
                for y in 0..<corner { for x in 0..<corner {
                    let away = (pow(Float(corner - x) - 0.5, 2) + pow(Float(corner - y) - 0.5, 2)).squareRoot() - Float(corner)
                    let alpha = max(low[(y * pixels + x) * 4 + 3], high[(y * pixels + x) * 4 + 3])
                    precondition(away < 1.5 || alpha == 0, "\(style) leaves the rounded frame at \(x),\(y)")
                    if away > -8, alpha > 100 { traced += 1 }
                } }
                precondition(style != .sand || traced > 40, "Sand must draw the frame's corner: \(traced)")
                precondition(clear > 8000, "\(style) must leave the surface visible: \(clear)")
                precondition(readable > 500, "\(style) does not read on \(background): \(readable)")
                precondition(changed > 1500, "Low and high sound look the same in \(style): \(changed)")
                if let folder {
                    for (name, bytes) in [("low", low), ("high", high)] {
                        var copy = bytes
                        let image = copy.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: pixels, height: pixels, bitsPerComponent: 8,
                            bytesPerRow: pixels * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!.makeImage()! }
                        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                            .write(to: folder.appendingPathComponent("\(style.rawValue)-\(background == 1 ? "light" : "dark")-\(name).png"))
                    }
                }
            }
        }
        print("Sand and Drops Metal checks passed: silence and pause clear, visible on light and dark, premultiplied, low ≠ high")
    } catch { fatalError("Field visual check: \(error)") }
}
