import CrucibleCore
import CrucibleFlow
import CrucibleGPU
import Foundation
import Observation

/// One wind-tunnel run at a time for a window: progress, the numbers and the picture.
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
    private var work: Task<TunnelSimulation.Outcome, any Error>?

    public init() {}

    public var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    /// Starts a run in the background; a new run replaces the one in flight.
    public func run(graph: ModelGraph, tunnel: ComponentID, fidelity: Fidelity, cells: [Fidelity: Int] = TunnelSizing.defaultCells) {
        work?.cancel()
        state = .running(progress: 0)
        let work = Task.detached(priority: .userInitiated) { [weak self] in
            let simulation = TunnelSimulation(context: try GPUContext(), cells: cells)
            return try await simulation.outcome(graph, target: tunnel, fidelity: fidelity) { progress in
                Task { @MainActor in self?.report(progress) }
            }
        }
        self.work = work
        Task {
            do {
                let outcome = try await work.value
                guard self.work == work else { return }
                result = outcome.result
                overlay = FlowOverlay(outcome: outcome)
                state = .finished
            } catch is CancellationError {
                if self.work == work { state = .idle }
            } catch {
                if self.work == work { state = .failed("\(error)") }
            }
        }
    }

    public func cancel() {
        work?.cancel()
    }

    private func report(_ progress: Double) {
        if case .running = state { state = .running(progress: progress) }
    }
}
