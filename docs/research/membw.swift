import Metal
import Foundation

let device = MTLCreateSystemDefaultDevice()!
print("name:", device.name)
print("recommendedMaxWorkingSetSize GB:", Double(device.recommendedMaxWorkingSetSize) / 1e9)
print("maxBufferLength GB:", Double(device.maxBufferLength) / 1e9)
print("hasUnifiedMemory:", device.hasUnifiedMemory)
print("physical RAM GB:", Double(ProcessInfo.processInfo.physicalMemory) / 1e9)

let src = """
#include <metal_stdlib>
using namespace metal;
kernel void copy4(device const float4* a [[buffer(0)]], device float4* b [[buffer(1)]], uint i [[thread_position_in_grid]]) {
    b[i] = a[i];
}
"""
let lib = try device.makeLibrary(source: src, options: nil)
let pso = try device.makeComputePipelineState(function: lib.makeFunction(name: "copy4")!)
let queue = device.makeCommandQueue()!

let n = 64 * 1024 * 1024
let bytes = n * 16
let a = device.makeBuffer(length: bytes, options: .storageModePrivate)!
let b = device.makeBuffer(length: bytes, options: .storageModePrivate)!

func run(iters: Int) -> Double {
    let cb = queue.makeCommandBuffer()!
    let enc = cb.makeComputeCommandEncoder()!
    enc.setComputePipelineState(pso)
    enc.setBuffer(a, offset: 0, index: 0)
    enc.setBuffer(b, offset: 0, index: 1)
    for _ in 0..<iters {
        enc.dispatchThreads(MTLSize(width: n, height: 1, depth: 1),
                            threadsPerThreadgroup: MTLSize(width: 256, height: 1, depth: 1))
    }
    enc.endEncoding()
    cb.commit()
    cb.waitUntilCompleted()
    return cb.gpuEndTime - cb.gpuStartTime
}

_ = run(iters: 3)
for _ in 0..<3 {
    let iters = 20
    let t = run(iters: iters)
    let moved = Double(bytes) * 2 * Double(iters)
    print("copy bandwidth GB/s:", String(format: "%.1f", moved / t / 1e9))
}
