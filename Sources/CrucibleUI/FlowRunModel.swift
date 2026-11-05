import CrucibleCore
import CrucibleFlow
import CrucibleGPU
import Foundation
import Observation
import simd

/// One wind-tunnel run at a time for a window: progress, the numbers and the picture, which develops while it runs.
@MainActor @Observable
public final class FlowRunModel {
    public enum State: Equatable {
        case idle
        case running(progress: Double)
        case finished
        case failed(String)
    }

    public private(set) var state: State = .idle
    public private(set) var result: RunResult?
    public private(set) var overlay: FlowOverlay?
    /// Cd against time while the run goes on.
    public private(set) var series: [SIMD2<Double>] = []
    private var work: Task<TunnelSimulation.Outcome, any Error>?
    /// A run takes two thirds of the GPU at most, so that the rest of the Mac stays smooth; it lasts half as long again.
    public nonisolated static let gpuShare = 2.0 / 3

    public init() {}

    public var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    /// Starts a run in the background; a new run replaces the one in flight. `onFinish` gets the result of a run
    /// that went to the end; the returned task gives it too, and throws for a run that failed or was replaced.
    @discardableResult
    public func run(
        graph: ModelGraph, tunnel: ComponentID, fidelity: Fidelity, cells: [Fidelity: Int] = TunnelSizing.defaultCells,
        onFinish: @escaping @MainActor (RunResult) -> Void = { _ in }
    ) -> Task<RunResult, any Error> {
        work?.cancel()
        state = .running(progress: 0)
        series = []
        let work = Task.detached(priority: .userInitiated) { [weak self] in
            let simulation = TunnelSimulation(context: try GPUContext(), cells: cells, gpuShare: Self.gpuShare)
            return try await simulation.outcome(
                graph, target: tunnel, fidelity: fidelity,
                progress: { progress in Task { @MainActor in self?.report(progress) } },
                frames: { frame in
                    // Streamlines are traced here, off the main thread.
                    let overlay = FlowOverlay(frame: frame)
                    Task { @MainActor in self?.show(overlay, series: frame.series) }
                })
        }
        self.work = work
        return Task {
            do {
                let outcome = try await work.value
                guard self.work == work else { throw CancellationError() }
                result = outcome.result
                overlay = FlowOverlay(outcome: outcome)
                state = .finished
                onFinish(outcome.result)
                return outcome.result
            } catch is CancellationError {
                if self.work == work { state = .idle }
                throw CancellationError()
            } catch {
                if self.work == work { state = .failed("\(error)") }
                throw error
            }
        }
    }

    public func cancel() {
        work?.cancel()
    }

    private func report(_ progress: Double) {
        if case .running = state { state = .running(progress: progress) }
    }

    private func show(_ overlay: FlowOverlay, series: [SIMD2<Double>]) {
        guard isRunning else { return }
        self.overlay = overlay
        self.series = series
    }
}
