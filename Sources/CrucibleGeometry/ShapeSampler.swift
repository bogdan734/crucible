import CrucibleGPU
import Metal

/// Evaluates a shape program on the GPU at given points: for tests, picking and anything that asks "where is the wall".
public final class ShapeSampler: @unchecked Sendable {
    private let context: GPUContext
    private let program: ShapeProgram
    private let sceneKernel: any MTLComputePipelineState
    private let nodeKernel: any MTLComputePipelineState
    private let traceKernel: any MTLComputePipelineState
    private let parameters: any MTLBuffer

    public init(context: GPUContext, program: ShapeProgram) throws(GPUError) {
        self.context = context
        self.program = program
        let source = program.source + Self.kernels
        sceneKernel = try context.pipeline("sample_scene", source: source)
        nodeKernel = try context.pipeline("sample_node", source: source)
        traceKernel = try context.pipeline("trace_node", source: source)
        let values = program.parameters.isEmpty ? [Float(0)] : program.parameters
        guard
            let buffer = context.device.makeBuffer(
                bytes: values, length: values.count * MemoryLayout<Float>.stride, options: .storageModeShared)
        else { throw .compilation("cannot allocate shape parameters") }
        parameters = buffer
    }

    /// Distance to the nearest body and that body's index in `program.bodies`, -1 where there is none.
    public func scene(_ points: [SIMD3<Float>]) -> [(distance: Float, body: Int)] {
        run(sceneKernel, points, node: 0).map { ($0.x, Int($0.y)) }
    }

    public func distances(_ points: [SIMD3<Float>]) -> [Float] { scene(points).map(\.distance) }

    /// World distance of one node, by its index in `program.nodes`.
    public func distances(ofNode node: Int, _ points: [SIMD3<Float>]) -> [Float] {
        run(nodeKernel, points, node: UInt32(node)).map(\.x)
    }

    /// A ray for `trace`: where it starts, its unit direction and how far it may go.
    public struct Ray: Sendable {
        public var origin: SIMD3<Float>
        public var direction: SIMD3<Float>
        public var limit: Float

        public init(origin: SIMD3<Float>, direction: SIMD3<Float>, limit: Float) {
            self.origin = origin
            self.direction = direction
            self.limit = limit
        }
    }

    /// How far each ray goes before it meets the surface of a node, by sphere tracing, so a ray needs no start inside
    /// the solid and cannot slip through a thin wall; nil for a ray that does not meet it within its limit.
    public func trace(node: Int, _ rays: [Ray]) -> [Float?] {
        guard !rays.isEmpty else { return [] }
        let device = context.device
        let origins = rays.map { SIMD4<Float>($0.origin, $0.limit) }
        let directions = rays.map { SIMD4<Float>($0.direction, 0) }
        guard
            let originBuffer = device.makeBuffer(bytes: origins, length: origins.count * 16, options: .storageModeShared),
            let directionBuffer = device.makeBuffer(bytes: directions, length: directions.count * 16, options: .storageModeShared),
            let output = device.makeBuffer(length: rays.count * 4, options: .storageModeShared),
            let commands = context.queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder()
        else { preconditionFailure("Metal cannot run the shape sampler") }
        var count = UInt32(rays.count)
        var index = UInt32(node)
        encoder.setComputePipelineState(traceKernel)
        encoder.setBuffer(originBuffer, offset: 0, index: 0)
        encoder.setBuffer(directionBuffer, offset: 0, index: 1)
        encoder.setBuffer(output, offset: 0, index: 2)
        encoder.setBuffer(parameters, offset: 0, index: 3)
        encoder.setBytes(&count, length: 4, index: 4)
        encoder.setBytes(&index, length: 4, index: 5)
        encoder.dispatchThreads(
            MTLSize(width: rays.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        let hits = output.contents().bindMemory(to: Float.self, capacity: rays.count)
        return (0..<rays.count).map { hits[$0] >= 0 ? hits[$0] : nil }
    }

    private func run(_ kernel: any MTLComputePipelineState, _ points: [SIMD3<Float>], node: UInt32) -> [SIMD2<Float>] {
        guard !points.isEmpty else { return [] }
        let device = context.device
        let packed = points.map { SIMD4<Float>($0, 0) }
        guard
            let input = device.makeBuffer(bytes: packed, length: packed.count * 16, options: .storageModeShared),
            let output = device.makeBuffer(length: points.count * 8, options: .storageModeShared),
            let commands = context.queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder()
        else { preconditionFailure("Metal cannot run the shape sampler") }
        var count = UInt32(points.count)
        var index = node
        encoder.setComputePipelineState(kernel)
        encoder.setBuffer(input, offset: 0, index: 0)
        encoder.setBuffer(output, offset: 0, index: 1)
        encoder.setBuffer(parameters, offset: 0, index: 2)
        encoder.setBytes(&count, length: 4, index: 3)
        encoder.setBytes(&index, length: 4, index: 4)
        encoder.dispatchThreads(
            MTLSize(width: points.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        let values = output.contents().bindMemory(to: SIMD2<Float>.self, capacity: points.count)
        return Array(UnsafeBufferPointer(start: values, count: points.count))
    }

    private static let kernels = """
        kernel void sample_scene(const device float4* points [[buffer(0)]], device float2* out [[buffer(1)]],
                                 const device float* P [[buffer(2)]], constant uint& count [[buffer(3)]],
                                 uint i [[thread_position_in_grid]]) {
            if (i < count) out[i] = scene(points[i].xyz, P);
        }

        kernel void trace_node(const device float4* origins [[buffer(0)]], const device float4* directions [[buffer(1)]],
                               device float* hits [[buffer(2)]], const device float* P [[buffer(3)]],
                               constant uint& count [[buffer(4)]], constant uint& node [[buffer(5)]],
                               uint i [[thread_position_in_grid]]) {
            if (i >= count) return;
            const float3 start = origins[i].xyz;
            const float3 direction = directions[i].xyz;
            const float limit = origins[i].w;
            float travelled = 0.0f;
            float hit = -1.0f;
            for (int step = 0; step < 200; step++) {
                const float d = node_distance(node, start + direction * travelled, P);
                if (d < 2e-5f) { hit = travelled; break; }
                travelled += d;
                if (travelled > limit) break;
            }
            hits[i] = hit;
        }

        kernel void sample_node(const device float4* points [[buffer(0)]], device float2* out [[buffer(1)]],
                                const device float* P [[buffer(2)]], constant uint& count [[buffer(3)]],
                                constant uint& node [[buffer(4)]], uint i [[thread_position_in_grid]]) {
            if (i < count) out[i] = float2(node_distance(node, points[i].xyz, P), 0.0f);
        }
        """
}
