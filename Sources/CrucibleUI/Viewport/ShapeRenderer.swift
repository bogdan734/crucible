import CrucibleCore
import CrucibleGPU
import CrucibleGeometry
import MetalKit
import simd

/// Where a click met the model: the node and the point of its surface, world metres.
struct ViewportHit: Equatable, Sendable {
    let node: ComponentID
    let point: SIMD3<Float>
}

/// Draws the shapes of a `ShapeProgram` by marching rays through their distance field, and finds the node under a
/// pixel. A new program with the same source only uploads its numbers; the pipelines stay.
@MainActor
final class ShapeRenderer {
    private struct Uniforms {
        var viewProjection: simd_float4x4
        var inverseViewProjection: simd_float4x4
        var camera: SIMD4<Float>
        var light: SIMD4<Float>
        var boundsMin: SIMD4<Float>
        var boundsMax: SIMD4<Float>
        var view: SIMD4<Float>
        var selected: Int32
        var hovered: Int32
        var pad1: Int32 = 0
        var pad2: Int32 = 0
        var clip: SIMD4<Float>
    }

    private struct PickRay {
        var origin: SIMD4<Float>
        var direction: SIMD4<Float>
        var boundsMin: SIMD4<Float>
        var boundsMax: SIMD4<Float>
        var leafCount: UInt32
        var pad0: UInt32 = 0
        var pad1: UInt32 = 0
        var pad2: UInt32 = 0
        var clip: SIMD4<Float>
    }

    /// Towards the key light: high, from the front left.
    static let lightDirection = simd_normalize(SIMD3<Float>(0.45, -0.55, 0.75))

    private let context: GPUContext
    private let colorFormat: MTLPixelFormat
    private let depthFormat: MTLPixelFormat
    private let sampleCount: Int
    private(set) var program: ShapeProgram?
    private var source: String?
    private var drawPipeline: (any MTLRenderPipelineState)?
    private var pickPipeline: (any MTLComputePipelineState)?
    private var parameters: (any MTLBuffer)?
    private var leaves: (any MTLBuffer)?
    private var colours: [SIMD4<Float>] = []

    /// Body paint in sRGB with glossiness: calm engineering colours; tyres in matte rubber.
    private static let palette: [SIMD4<Float>] = [
        [0.62, 0.70, 0.80, 0.7], [0.80, 0.80, 0.82, 0.8], [0.56, 0.69, 0.61, 0.6], [0.79, 0.68, 0.56, 0.6],
        [0.67, 0.62, 0.79, 0.6], [0.60, 0.74, 0.78, 0.7],
    ]
    private static let rubber: SIMD4<Float> = [0.11, 0.11, 0.12, 0.05]

    init(context: GPUContext, colorFormat: MTLPixelFormat, depthFormat: MTLPixelFormat, sampleCount: Int) {
        self.context = context
        self.colorFormat = colorFormat
        self.depthFormat = depthFormat
        self.sampleCount = sampleCount
    }

    func update(_ program: ShapeProgram?) throws {
        guard let program, !program.bodies.isEmpty else {
            self.program = nil
            return
        }
        if program.source != source {
            let full = program.source + ShapeRenderMSL.source
            let library = try context.library(source: full)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "shape_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "shape_fragment")
            let color = descriptor.colorAttachments[0]!
            color.pixelFormat = colorFormat
            color.isBlendingEnabled = true
            color.sourceRGBBlendFactor = .sourceAlpha
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color.sourceAlphaBlendFactor = .one
            color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            descriptor.depthAttachmentPixelFormat = depthFormat
            descriptor.rasterSampleCount = sampleCount
            drawPipeline = try context.device.makeRenderPipelineState(descriptor: descriptor)
            pickPipeline = try context.pipeline("pick_shape", source: full)
            source = program.source
        }
        parameters = try buffer(program.parameters.isEmpty ? [0] : program.parameters)
        leaves = try buffer(program.leaves.isEmpty ? [0] : program.leaves.map(UInt32.init))
        var paints = 0
        colours = program.bodies.map { body in
            if body.kind == "wheel" { return Self.rubber }
            defer { paints += 1 }
            return Self.palette[paints % Self.palette.count]
        }
        self.program = program
    }

    /// `size` is the target in pixels; `hovered` is the node under the pointer, tinted lighter than the selection; `clip` is the
    /// section plane as `ViewportSection.clip` gives it.
    func encode(
        _ encoder: any MTLRenderCommandEncoder, camera: OrbitCamera, size: SIMD2<Float>, selected: ComponentID?, hovered: ComponentID?,
        clip: SIMD4<Float>
    ) {
        guard let program, let drawPipeline, let parameters else { return }
        let viewProjection = camera.projection(aspect: size.x / Swift.max(size.y, 1)) * camera.viewMatrix()
        let bounds = Self.marchBounds(program)
        let pixelAngle = 2 * tan(camera.fieldOfView / 2) / Swift.max(size.y, 1)
        var uniforms = Uniforms(
            viewProjection: viewProjection, inverseViewProjection: viewProjection.inverse, camera: SIMD4(camera.position, 1),
            light: SIMD4(Self.lightDirection, 0), boundsMin: SIMD4(bounds.min, 0), boundsMax: SIMD4(bounds.max, 0),
            view: [pixelAngle, 0, 0, 0], selected: selected.flatMap { program.nodes.firstIndex(of: $0) }.map(Int32.init) ?? -1,
            hovered: hovered.flatMap { program.nodes.firstIndex(of: $0) }.map(Int32.init) ?? -1, clip: clip)
        encoder.setRenderPipelineState(drawPipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentBuffer(parameters, offset: 0, index: 1)
        encoder.setFragmentBytes(colours, length: colours.count * MemoryLayout<SIMD4<Float>>.stride, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    /// The node under a point of the view given in normalized device coordinates (−1…1, y up), and the point of its surface
    /// the ray meets, in world metres; nil over empty space.
    func hit(ndc: SIMD2<Float>, camera: OrbitCamera, aspect: Float, clip: SIMD4<Float>) -> ViewportHit? {
        guard let program, let pickPipeline, let parameters, let leaves else { return nil }
        let inverse = (camera.projection(aspect: aspect) * camera.viewMatrix()).inverse
        let near = inverse * SIMD4<Float>(ndc.x, ndc.y, 0, 1)
        let far = inverse * SIMD4<Float>(ndc.x, ndc.y, 1, 1)
        let direction = simd_normalize(SIMD3(far.x, far.y, far.z) / far.w - SIMD3(near.x, near.y, near.z) / near.w)
        let bounds = Self.marchBounds(program)
        var ray = PickRay(
            origin: SIMD4(camera.position, 1), direction: SIMD4(direction, 0), boundsMin: SIMD4(bounds.min, 0),
            boundsMax: SIMD4(bounds.max, 0), leafCount: UInt32(program.leaves.count), clip: clip)
        guard let output = context.device.makeBuffer(length: 16, options: .storageModeShared),
            let commands = context.queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder()
        else { return nil }
        encoder.setComputePipelineState(pickPipeline)
        encoder.setBytes(&ray, length: MemoryLayout<PickRay>.stride, index: 0)
        encoder.setBuffer(parameters, offset: 0, index: 1)
        encoder.setBuffer(leaves, offset: 0, index: 2)
        encoder.setBuffer(output, offset: 0, index: 3)
        encoder.dispatchThreads(MTLSize(width: 1, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        let hit = output.contents().load(as: SIMD4<Float>.self)
        guard hit.x > 0.5, hit.z >= 0 else { return nil }
        return ViewportHit(node: program.nodes[Int(hit.z)], point: camera.position + direction * hit.y)
    }

    /// The box rays march through: the shapes' bounds with a margin for rounding of floats.
    private static func marchBounds(_ program: ShapeProgram) -> (min: SIMD3<Float>, max: SIMD3<Float>) {
        let bounds = program.bounds
        let box = bounds.expanded(by: 0.01 * Swift.max(simd_length(bounds.size), 1e-3))
        return (SIMD3<Float>(box.min), SIMD3<Float>(box.max))
    }

    private func buffer<T>(_ values: [T]) throws -> any MTLBuffer {
        guard let buffer = context.device.makeBuffer(
            bytes: values, length: values.count * MemoryLayout<T>.stride, options: .storageModeShared)
        else { throw GPUError.compilation("cannot allocate a shape buffer") }
        return buffer
    }
}
