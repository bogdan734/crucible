import Metal
import Testing

@testable import CrucibleGPU

@Suite(.serialized) struct GPUContextTests {
    private let addOne = """
        #include <metal_stdlib>
        using namespace metal;
        kernel void add_one(device float* a [[buffer(0)]], uint i [[thread_position_in_grid]]) {
            a[i] += 1.0f;
        }
        """

    @Test func compilesAndRunsAddOne() throws {
        let context = try GPUContext()
        let pipeline = try context.pipeline("add_one", source: addOne)

        let count = 1_000_000
        let buffer = try #require(context.device.makeBuffer(length: count * MemoryLayout<Float>.stride, options: .storageModeShared))
        let values = buffer.contents().bindMemory(to: Float.self, capacity: count)
        for i in 0..<count { values[i] = Float(i % 1000) }

        let commands = try #require(context.queue.makeCommandBuffer())
        let encoder = try #require(commands.makeComputeCommandEncoder())
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(buffer, offset: 0, index: 0)
        encoder.dispatchThreads(MTLSize(width: count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 256, height: 1, depth: 1))
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()

        #expect(commands.status == .completed)
        #expect((0..<count).allSatisfy { values[$0] == Float($0 % 1000) + 1 })
    }

    @Test func pipelineCacheHits() throws {
        let context = try GPUContext()
        let first = try context.pipeline("add_one", source: addOne)
        let second = try context.pipeline("add_one", source: addOne)
        #expect(first === second)
        #expect(context.compilations == 1)
    }

    @Test func compileErrorsAndMissingFunctionsSurface() throws {
        let context = try GPUContext()
        #expect(throws: GPUError.self) { try context.pipeline("x", source: "this is not metal") }
        #expect(throws: GPUError.missingFunction("nope")) { try context.pipeline("nope", source: addOne) }
    }
}

@Suite struct GPUBudgetTests {
    @Test func budgetRejectsOverCap() throws {
        var budget = GPUBudget(capBytes: 100)
        try budget.reserve(60)
        #expect(throws: BudgetError.exceedsCap(requested: 50, available: 40)) { try budget.reserve(50) }
        try budget.reserve(40)
        #expect(budget.reserved == 100)
    }

    @Test func defaultBudgetStaysBelowWorkingSet() throws {
        let context = try GPUContext()
        let budget = context.defaultBudget()
        let workingSet = Int(context.device.recommendedMaxWorkingSetSize)
        #expect(budget.capBytes <= 17_000_000_000)
        #expect(budget.capBytes <= workingSet - 4_000_000_000)
        #expect(budget.capBytes == min(17_000_000_000, workingSet - 4_000_000_000))
    }
}
