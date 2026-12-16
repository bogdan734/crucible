import CrucibleCore
import CrucibleGPU
import MetalKit
import simd

struct RenderedImage: Sendable {
    let width: Int
    let height: Int
    /// Rows of blue, green, red, alpha bytes, top row first.
    let bgra: [UInt8]

    func pixel(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) {
        let i = (y * width + x) * 4
        return (Int(bgra[i + 2]), Int(bgra[i + 1]), Int(bgra[i]))
    }
}

/// Draws the shapes of a `ViewportScene`, the floor grid, the axes and the flow with an `OrbitCamera`.
@MainActor
final class ViewportRenderer: NSObject, MTKViewDelegate {
    private struct SceneUniforms {
        var viewProjection: simd_float4x4
        var lightDirection: SIMD3<Float>
        var ambient: Float
    }

    private struct LineVertex {
        var position: SIMD3<Float>
        var color: SIMD4<Float>
    }

    private struct SliceVertex {
        var position: SIMD3<Float>
        var uv: SIMD2<Float>
    }

    struct OverlayVertex {
        var position: SIMD4<Float>
        var color: SIMD4<Float>
    }

    private let context: GPUContext
    private let linePipeline: any MTLRenderPipelineState
    private let slicePipeline: any MTLRenderPipelineState
    private let overlayPipeline: any MTLRenderPipelineState
    private let depthState: any MTLDepthStencilState
    private let onTopState: any MTLDepthStencilState
    private let backdropPipeline: any MTLRenderPipelineState
    private var lines: any MTLBuffer
    private var lineCount: Int
    private var linesBackground: ViewportBackground

    private static let colorFormat = MTLPixelFormat.bgra8Unorm
    private static let depthFormat = MTLPixelFormat.depth32Float
    private static let sampleCount = 4
    private static let clearColor = MTLClearColor(red: 0.055, green: 0.063, blue: 0.078, alpha: 1)

    var scene = ViewportScene() {
        didSet {
            do { try shapes.update(scene.shapes) } catch { assertionFailure("the shape shader failed: \(error)") }
        }
    }
    /// Where the view looks from, shared with the controls that move it (the view cube, the standard views).
    var navigator = ViewportNavigator() {
        didSet { navigator.boundsProvider = { [weak self] in self?.scene.shapes?.bounds } }
    }
    var camera: OrbitCamera {
        get { navigator.camera }
        set { navigator.camera = newValue }
    }
    /// The world round the project's place, drawn in place of the floor while it is on.
    var world: WorldModeModel?
    private var worldRenderer: WorldRenderer?
    private var worldFieldID = -1
    /// The arrow being dragged, drawn brighter.
    var activeHandle: Int?
    /// The shape node under the pointer, tinted; the view sets it, and asks for a new picture itself.
    var hovered: ComponentID?
    private let shapes: ShapeRenderer
    /// Flow results drawn with the bodies; GPU copies are rebuilt only when a new overlay arrives.
    var overlay: FlowOverlay? {
        didSet { if overlay?.id != oldValue?.id { uploadOverlay() } }
    }
    private var sliceTexture: (any MTLTexture)?
    private var sliceVertices: (any MTLBuffer)?
    private var streamlineVertices: (any MTLBuffer)?
    private var streamlineCount = 0

    init(context: GPUContext, view: MTKView) throws {
        self.context = context
        let device = context.device
        view.device = device
        view.colorPixelFormat = Self.colorFormat
        view.depthStencilPixelFormat = Self.depthFormat
        view.sampleCount = Self.sampleCount
        view.clearColor = Self.clearColor
        view.enableSetNeedsDisplay = true
        view.isPaused = true

        let library = try context.library(source: ViewportShaders.source)
        func pipeline(_ vertex: String, _ fragment: String, blended: Bool = false) throws -> any MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            descriptor.colorAttachments[0].pixelFormat = Self.colorFormat
            if blended {
                descriptor.colorAttachments[0].isBlendingEnabled = true
                descriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
                descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            }
            descriptor.depthAttachmentPixelFormat = Self.depthFormat
            descriptor.rasterSampleCount = Self.sampleCount
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        linePipeline = try pipeline("line_vertex", "line_fragment")
        slicePipeline = try pipeline("slice_vertex", "slice_fragment")
        overlayPipeline = try pipeline("overlay_vertex", "line_fragment", blended: true)
        backdropPipeline = try pipeline("backdrop_vertex", "backdrop_fragment")

        shapes = ShapeRenderer(
            context: context, colorFormat: Self.colorFormat, depthFormat: Self.depthFormat, sampleCount: Self.sampleCount)

        let depth = MTLDepthStencilDescriptor()
        depth.depthCompareFunction = .lessEqual
        depth.isDepthWriteEnabled = true
        guard let depthState = device.makeDepthStencilState(descriptor: depth) else { throw GPUError.noDevice }
        self.depthState = depthState
        let onTop = MTLDepthStencilDescriptor()
        onTop.depthCompareFunction = .always
        onTop.isDepthWriteEnabled = false
        guard let onTopState = device.makeDepthStencilState(descriptor: onTop) else { throw GPUError.noDevice }
        self.onTopState = onTopState

        let background = ViewportBackground.cad
        let floor = Self.floorLines(background)
        guard let lineBuffer = device.makeBuffer(
            bytes: floor, length: floor.count * MemoryLayout<LineVertex>.stride, options: .storageModeShared)
        else { throw GPUError.noDevice }
        lines = lineBuffer
        lineCount = floor.count
        linesBackground = background
        super.init()
        navigator.boundsProvider = { [weak self] in self?.scene.shapes?.bounds }
        view.delegate = self
    }

    /// The shape node under a point of a view of the given aspect, in normalized device coordinates, and where its surface is.
    func hit(ndc: SIMD2<Float>, aspect: Float) -> ViewportHit? {
        guard !showsWorld else { return nil }
        return shapes.hit(ndc: ndc, camera: camera, aspect: aspect, clip: scene.section?.clip ?? ViewportSection.none)
    }

    /// The world is on and has a place to show: the camera is the world's and nothing in the scene can be picked.
    var showsWorld: Bool { world?.frame != nil }

    func pick(ndc: SIMD2<Float>, aspect: Float) -> ComponentID? { hit(ndc: ndc, aspect: aspect)?.node }

    nonisolated func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        MainActor.assumeIsolated { view.needsDisplay = true }
    }

    nonisolated func draw(in view: MTKView) {
        MainActor.assumeIsolated { render(in: view) }
    }

    private func render(in view: MTKView) {
        guard let descriptor = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
            let commands = context.queue.makeCommandBuffer(),
            let encoder = commands.makeRenderCommandEncoder(descriptor: descriptor)
        else { return }
        drawScene(into: encoder, size: [Float(view.drawableSize.width), Float(view.drawableSize.height)])
        commands.present(drawable)
        commands.commit()
    }

    /// The scene rendered off screen: what tests look at, and what an image export would use.
    func snapshot(width: Int, height: Int) -> RenderedImage? {
        func texture(
            _ format: MTLPixelFormat, multisample: Bool, usage: MTLTextureUsage, storage: MTLStorageMode
        ) -> (any MTLTexture)? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: format, width: width, height: height, mipmapped: false)
            descriptor.textureType = multisample ? .type2DMultisample : .type2D
            descriptor.sampleCount = multisample ? Self.sampleCount : 1
            descriptor.usage = usage
            descriptor.storageMode = storage
            return context.device.makeTexture(descriptor: descriptor)
        }
        guard let color = texture(Self.colorFormat, multisample: true, usage: .renderTarget, storage: .private),
            let resolved = texture(Self.colorFormat, multisample: false, usage: [.renderTarget, .shaderRead], storage: .shared),
            let depth = texture(Self.depthFormat, multisample: true, usage: .renderTarget, storage: .private),
            let commands = context.queue.makeCommandBuffer()
        else { return nil }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].resolveTexture = resolved
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.colorAttachments[0].clearColor = Self.clearColor
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        drawScene(into: encoder, size: [Float(width), Float(height)])
        commands.commit()
        commands.waitUntilCompleted()

        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        resolved.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return RenderedImage(width: width, height: height, bgra: bytes)
    }

    /// The gradient behind everything, and the grid in colours that show on it.
    private func drawBackdrop(into encoder: any MTLRenderCommandEncoder) {
        let background = navigator.background
        if background != linesBackground {
            let floor = Self.floorLines(background)
            if let buffer = context.device.makeBuffer(
                bytes: floor, length: floor.count * MemoryLayout<LineVertex>.stride, options: .storageModeShared)
            {
                (lines, lineCount, linesBackground) = (buffer, floor.count, background)
            }
        }
        var colors = [SIMD4<Float>(background.gradient.top, 1), SIMD4<Float>(background.gradient.bottom, 1)]
        encoder.setDepthStencilState(onTopState)
        encoder.setRenderPipelineState(backdropPipeline)
        encoder.setFragmentBytes(&colors, length: MemoryLayout<SIMD4<Float>>.stride * 2, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    /// Draws everything and ends the encoder.
    private func drawScene(into encoder: any MTLRenderCommandEncoder, size: SIMD2<Float>) {
        drawBackdrop(into: encoder)
        let aspect = size.x / max(size.y, 1)
        var uniforms = SceneUniforms(
            viewProjection: camera.projection(aspect: aspect) * camera.viewMatrix(),
            lightDirection: simd_normalize(SIMD3<Float>(0.4, -0.5, 0.8)), ambient: 0.35)
        let uniformsLength = MemoryLayout<SceneUniforms>.stride

        encoder.setDepthStencilState(depthState)
        if let frame = world?.frame, drawWorld(frame, into: encoder, size: size) {
            encoder.endEncoding()
            return
        }
        // Shapes first: they write depth, so the grid and the flow are hidden where they should be.
        shapes.encode(
            encoder, camera: camera, size: size, selected: scene.selection, hovered: hovered, clip: scene.section?.clip ?? ViewportSection.none)
        encoder.setRenderPipelineState(linePipeline)
        encoder.setVertexBuffer(lines, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: uniformsLength, index: 1)
        encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: lineCount)
        if let sliceTexture, let sliceVertices {
            encoder.setRenderPipelineState(slicePipeline)
            encoder.setVertexBuffer(sliceVertices, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: uniformsLength, index: 1)
            encoder.setFragmentTexture(sliceTexture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }
        // Streamlines lie in the slice plane; drawn after it, equal depth passes.
        if let streamlineVertices, streamlineCount > 0 {
            encoder.setRenderPipelineState(linePipeline)
            encoder.setVertexBuffer(streamlineVertices, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: uniformsLength, index: 1)
            encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: streamlineCount)
        }

        if let gizmo = scene.gizmo, let arrows = gizmo.screenArrows(camera, aspect: aspect) {
            let vertices = Self.arrowVertices(arrows, aspect: aspect, height: size.y, active: activeHandle)
            encoder.setRenderPipelineState(overlayPipeline)
            encoder.setDepthStencilState(onTopState)
            encoder.setVertexBytes(vertices, length: vertices.count * MemoryLayout<OverlayVertex>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
        }
        if let ruler = scene.ruler {
            let vertices = RulerOverlay.vertices(ruler, camera: camera, aspect: aspect, height: size.y)
            if !vertices.isEmpty {
                encoder.setRenderPipelineState(overlayPipeline)
                encoder.setDepthStencilState(onTopState)
                encoder.setVertexBytes(vertices, length: vertices.count * MemoryLayout<OverlayVertex>.stride, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
            }
        }
        encoder.endEncoding()
    }

    /// The world round the place, with the model standing on its ground when the eye is near enough to see it; false when the world's
    /// shader cannot be built, and the scene is drawn as without it.
    private func drawWorld(_ frame: WorldModeModel.Frame, into encoder: any MTLRenderCommandEncoder, size: SIMD2<Float>) -> Bool {
        if worldRenderer == nil {
            worldRenderer = try? WorldRenderer(context: context, colorFormat: Self.colorFormat, depthFormat: Self.depthFormat, sampleCount: Self.sampleCount)
        }
        guard let worldRenderer else { return false }
        if worldFieldID != frame.fieldID {
            guard (try? worldRenderer.update(frame.field)) != nil else { return false }
            worldFieldID = frame.fieldID
        }
        encoder.setDepthStencilState(onTopState)
        worldRenderer.encode(encoder, view: frame.view, size: size)
        encoder.setDepthStencilState(depthState)
        if let camera = OrbitCamera(seeing: frame.view, groundAtPlace: frame.groundAtPlace, within: Self.modelRange) {
            shapes.encode(
                encoder, camera: camera, size: size, selected: nil, hovered: nil, clip: scene.section?.clip ?? ViewportSection.none)
        }
        return true
    }

    /// How near the eye is to the place, m, for the model to be drawn on it.
    private static let modelRange = 3000.0

    /// Each arrow as a 3-pixel band with a head, in clip space; arrows come with x stretched by the aspect.
    private static func arrowVertices(
        _ arrows: [(start: SIMD2<Float>, tip: SIMD2<Float>)], aspect: Float, height: Float, active: Int?
    ) -> [OverlayVertex] {
        let pixel = 2 / max(height, 1)
        var vertices: [OverlayVertex] = []
        func add(_ points: [SIMD2<Float>], _ color: SIMD4<Float>) {
            vertices += points.map { OverlayVertex(position: [$0.x / aspect, $0.y, 0, 1], color: color) }
        }
        for (axis, arrow) in arrows.enumerated() {
            let along = arrow.tip - arrow.start
            let length = simd_length(along)
            guard length > 1e-5 else { continue }
            let direction = along / length
            let side = SIMD2(-direction.y, direction.x)
            var color = MoveGizmo.colors[axis]
            if let active { color.w = axis == active ? 1 : 0.35 }
            let half = 1.5 * pixel * (axis == active ? 1.6 : 1)
            let from = arrow.start + direction * 0.12 * length
            let neck = arrow.tip - direction * 12 * pixel
            add([from - side * half, from + side * half, neck + side * half, from - side * half, neck + side * half, neck - side * half], color)
            add([neck - side * 6 * pixel, neck + side * 6 * pixel, arrow.tip], color)
        }
        return vertices
    }

    private func uploadOverlay() {
        guard let overlay else {
            sliceTexture = nil
            sliceVertices = nil
            streamlineVertices = nil
            streamlineCount = 0
            return
        }
        let device = context.device
        let slice = overlay.slice
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: slice.width, height: slice.height, mipmapped: false)
        descriptor.usage = .shaderRead
        sliceTexture = device.makeTexture(descriptor: descriptor)
        sliceTexture?.replace(
            region: MTLRegionMake2D(0, 0, slice.width, slice.height), mipmapLevel: 0, withBytes: slice.pixels,
            bytesPerRow: slice.width * 4)
        let o = slice.origin
        let corners: [SliceVertex] = [
            SliceVertex(position: o, uv: [0, 0]), SliceVertex(position: o + slice.across, uv: [1, 0]),
            SliceVertex(position: o + slice.across + slice.up, uv: [1, 1]), SliceVertex(position: o, uv: [0, 0]),
            SliceVertex(position: o + slice.across + slice.up, uv: [1, 1]), SliceVertex(position: o + slice.up, uv: [0, 1]),
        ]
        sliceVertices = device.makeBuffer(
            bytes: corners, length: corners.count * MemoryLayout<SliceVertex>.stride, options: .storageModeShared)

        var segments: [LineVertex] = []
        for line in overlay.streamlines where line.count > 1 {
            for (a, b) in zip(line, line.dropFirst()) {
                let color = SIMD4(Colormap.viridis(a.speed / FlowOverlay.speedRange), 1)
                segments += [LineVertex(position: a.position, color: color), LineVertex(position: b.position, color: color)]
            }
        }
        streamlineCount = segments.count
        streamlineVertices = segments.isEmpty
            ? nil
            : device.makeBuffer(bytes: segments, length: segments.count * MemoryLayout<LineVertex>.stride, options: .storageModeShared)
    }

    /// A 20 m floor grid with a stronger line every 5 m, and the X, Y and Z axes in red, green and blue.
    private static func floorLines(_ background: ViewportBackground) -> [LineVertex] {
        var vertices: [LineVertex] = []
        for step in -10...10 {
            let offset = Float(step)
            let color = step.isMultiple(of: 5) ? background.grid.strong : background.grid.fine
            vertices += [LineVertex(position: [-10, offset, 0], color: color), LineVertex(position: [10, offset, 0], color: color)]
            vertices += [LineVertex(position: [offset, -10, 0], color: color), LineVertex(position: [offset, 10, 0], color: color)]
        }
        let axes: [(SIMD3<Float>, SIMD4<Float>)] = [
            ([2, 0, 0], [0.90, 0.30, 0.30, 1]), ([0, 2, 0], [0.40, 0.80, 0.40, 1]), ([0, 0, 2], [0.35, 0.55, 0.95, 1]),
        ]
        for (end, color) in axes {
            vertices += [LineVertex(position: [0, 0, 0], color: color), LineVertex(position: end, color: color)]
        }
        return vertices
    }
}
