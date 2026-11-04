import Foundation
import Metal

public enum GPUError: Error, Equatable, Sendable {
    case noDevice
    case compilation(String)
    case missingFunction(String)
}

/// The Metal device and queue, plus a cache of shaders compiled from source text.
/// Compiling at run time lets a shape described in the app become shader code without an Xcode project.
public final class GPUContext: @unchecked Sendable {
    public let device: any MTLDevice
    public let queue: any MTLCommandQueue

    private struct PipelineKey: Hashable {
        let source: String
        let function: String
    }

    private let lock = NSLock()
    private var libraries: [String: any MTLLibrary] = [:]
    private var pipelines: [PipelineKey: any MTLComputePipelineState] = [:]
    private var compilationCount = 0

    /// How many times shader source was compiled; a cache hit does not count.
    public var compilations: Int { lock.withLock { compilationCount } }

    public init() throws(GPUError) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw .noDevice
        }
        self.device = device
        self.queue = queue
    }

    public func pipeline(_ function: String, source: String) throws(GPUError) -> any MTLComputePipelineState {
        let key = PipelineKey(source: source, function: function)
        if let cached = lock.withLock({ pipelines[key] }) { return cached }

        let library = try library(source: source)
        guard let shader = library.makeFunction(name: function) else { throw .missingFunction(function) }
        let state: any MTLComputePipelineState
        do { state = try device.makeComputePipelineState(function: shader) } catch {
            throw .compilation("\(error)")
        }
        lock.withLock { pipelines[key] = state }
        return state
    }

    /// A library compiled once per distinct source text.
    public func library(source: String) throws(GPUError) -> any MTLLibrary {
        if let cached = lock.withLock({ libraries[source] }) { return cached }
        let library: any MTLLibrary
        do { library = try device.makeLibrary(source: source, options: nil) } catch {
            throw .compilation("\(error)")
        }
        lock.withLock {
            libraries[source] = library
            compilationCount += 1
        }
        return library
    }
}
