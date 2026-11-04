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

/// Draws the floor grid, the axes and the bodies of a `ViewportScene` with an `OrbitCamera`.
@MainActor
final class ViewportRenderer: NSObject, MTKViewDelegate {
    private struct SceneUniforms {
        var viewProjection: simd_float4x4
        var lightDirection: SIMD3<Float>
        var ambient: Float
    }

    private struct Instance {
        var model: simd_float4x4
        var normalMatrix: simd_float4x4
        var color: SIMD4<Float>
    }

    private struct LineVertex {
        var position: SIMD3<Float>
        var color: SIMD4<Float>
    }

    private struct GPUMesh {
        let vertices: any MTLBuffer
        let indices: any MTLBuffer
        let indexCount: Int
    }

    private let context: GPUContext
    private let meshPipeline: any MTLRenderPipelineState
    private let linePipeline: any MTLRenderPipelineState
    private let depthState: any MTLDepthStencilState
    private let meshes: [ViewportScene.Shape: GPUMesh]
    private let lines: any MTLBuffer
    private let lineCount: Int

    private static let colorFormat = MTLPixelFormat.bgra8Unorm
    private static let depthFormat = MTLPixelFormat.depth32Float
    private static let sampleCount = 4
    private static let clearColor = MTLClearColor(red: 0.055, green: 0.063, blue: 0.078, alpha: 1)

    var scene = ViewportScene()
    var camera = OrbitCamera.initial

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
        func pipeline(_ vertex: String, _ fragment: String) throws -> any MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            descriptor.colorAttachments[0].pixelFormat = Self.colorFormat
            descriptor.depthAttachmentPixelFormat = Self.depthFormat
            descriptor.rasterSampleCount = Self.sampleCount
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        meshPipeline = try pipeline("mesh_vertex", "mesh_fragment")
        linePipeline = try pipeline("line_vertex", "line_fragment")

        let depth = MTLDepthStencilDescriptor()
        depth.depthCompareFunction = .lessEqual
        depth.isDepthWriteEnabled = true
        guard let depthState = device.makeDepthStencilState(descriptor: depth) else { throw GPUError.noDevice }
        self.depthState = depthState

        func upload(_ mesh: Mesh) throws -> GPUMesh {
            guard
                let vertices = device.makeBuffer(
                    bytes: mesh.vertices, length: mesh.vertices.count * MemoryLayout<MeshVertex>.stride, options: .storageModeShared),
                let indices = device.makeBuffer(
                    bytes: mesh.indices, length: mesh.indices.count * MemoryLayout<UInt32>.stride, options: .storageModeShared)
            else { throw GPUError.noDevice }
            return GPUMesh(vertices: vertices, indices: indices, indexCount: mesh.indices.count)
        }
        meshes = [
            .sphere: try upload(MeshBuilder.sphere()),
            .cylinder: try upload(MeshBuilder.cylinder()),
            .box: try upload(MeshBuilder.box()),
        ]

        let floor = Self.floorLines()
        guard let lineBuffer = device.makeBuffer(
            bytes: floor, length: floor.count * MemoryLayout<LineVertex>.stride, options: .storageModeShared)
        else { throw GPUError.noDevice }
        lines = lineBuffer
        lineCount = floor.count
        super.init()
        view.delegate = self
    }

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
        drawScene(into: encoder, aspect: Float(view.drawableSize.width / max(view.drawableSize.height, 1)))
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
        drawScene(into: encoder, aspect: Float(width) / Float(height))
        commands.commit()
        commands.waitUntilCompleted()

        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        resolved.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return RenderedImage(width: width, height: height, bgra: bytes)
    }

    /// Draws everything and ends the encoder.
    private func drawScene(into encoder: any MTLRenderCommandEncoder, aspect: Float) {
        var uniforms = SceneUniforms(
            viewProjection: camera.projection(aspect: aspect) * camera.viewMatrix(),
            lightDirection: simd_normalize(SIMD3<Float>(0.4, -0.5, 0.8)), ambient: 0.35)
        let uniformsLength = MemoryLayout<SceneUniforms>.stride

        encoder.setDepthStencilState(depthState)
        encoder.setRenderPipelineState(linePipeline)
        encoder.setVertexBuffer(lines, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: uniformsLength, index: 1)
        encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: lineCount)

        encoder.setRenderPipelineState(meshPipeline)
        encoder.setCullMode(.none)
        encoder.setVertexBytes(&uniforms, length: uniformsLength, index: 2)
        encoder.setFragmentBytes(&uniforms, length: uniformsLength, index: 0)
        for (shape, mesh) in meshes {
            let instances = scene.bodies.filter { $0.shape == shape }.map(Self.instance)
            guard !instances.isEmpty,
                let buffer = context.device.makeBuffer(
                    bytes: instances, length: instances.count * MemoryLayout<Instance>.stride, options: .storageModeShared)
            else { continue }
            encoder.setVertexBuffer(mesh.vertices, offset: 0, index: 0)
            encoder.setVertexBuffer(buffer, offset: 0, index: 1)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: mesh.indexCount, indexType: .uint32, indexBuffer: mesh.indices,
                indexBufferOffset: 0, instanceCount: instances.count)
        }
        encoder.endEncoding()
    }

    private static func instance(_ body: ViewportScene.Body) -> Instance {
        var model = matrix_identity_float4x4
        model.columns.0.x = body.size.x
        model.columns.1.y = body.size.y
        model.columns.2.z = body.size.z
        model.columns.3 = SIMD4(body.center, 1)
        var normal = matrix_identity_float4x4
        normal.columns.0.x = 1 / body.size.x
        normal.columns.1.y = 1 / body.size.y
        normal.columns.2.z = 1 / body.size.z
        let color: SIMD4<Float> = body.isSelected ? [1.0, 0.72, 0.28, 1] : [0.42, 0.62, 0.90, 1]
        return Instance(model: model, normalMatrix: normal, color: color)
    }

    /// A 20 m floor grid with a stronger line every 5 m, and the X, Y and Z axes in red, green and blue.
    private static func floorLines() -> [LineVertex] {
        var vertices: [LineVertex] = []
        for step in -10...10 {
            let offset = Float(step)
            let color: SIMD4<Float> = step.isMultiple(of: 5) ? [0.33, 0.36, 0.42, 1] : [0.18, 0.20, 0.24, 1]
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
