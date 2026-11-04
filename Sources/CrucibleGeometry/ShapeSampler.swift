import CrucibleGPU
import Metal

/// Evaluates a shape program on the GPU at given points: for tests, picking and anything that asks "where is the wall".
public final class ShapeSampler: @unchecked Sendable {
    private let context: GPUContext
    private let program: ShapeProgram
    private let sceneKernel: any MTLComputePipelineState
    private let nodeKernel: any MTLComputePipelineState
    private let parameters: any MTLBuffer

    public init(context: GPUContext, program: ShapeProgram) throws(GPUError) {
        self.context = context
        self.program = program
        let source = program.source + Self.kernels
        sceneKernel = try context.pipeline("sample_scene", source: source)
        nodeKernel = try context.pipeline("sample_node", source: source)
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

        kernel void sample_node(const device float4* points [[buffer(0)]], device float2* out [[buffer(1)]],
                                const device float* P [[buffer(2)]], constant uint& count [[buffer(3)]],
                                constant uint& node [[buffer(4)]], uint i [[thread_position_in_grid]]) {
            if (i < count) out[i] = float2(node_distance(node, points[i].xyz, P), 0.0f);
        }
        """
}
