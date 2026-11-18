import CrucibleCore
import CrucibleFlow
import CrucibleGPU
import Foundation
import Observation
import simd

/// One wind-tunnel run at a time for a window: progress, the numbers and the picture, which develops while it runs. Reference runs
/// go to OpenFOAM (`FoamTunnelSimulation`) and have numbers only; the others run the lattice on the GPU.
@MainActor @Observable
public final class FlowRunModel {
    /// A reference run asked for where OpenFOAM is not installed.
    public struct NoOpenFOAM: Error, CustomStringConvertible {
        public let app: URL
        public var description: String {
            "Эталон считает OpenFOAM, а его нет: \(app.path) (github.com/gerlero/openfoam-app). Остальные точности считает решётка."
        }
    }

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
    private var work: Task<(result: RunResult, overlay: FlowOverlay?), any Error>?
    /// A run takes two thirds of the GPU at most, so that the rest of the Mac stays smooth; it lasts half as long again.
    public nonisolated static let gpuShare = 2.0 / 3
    /// Where OpenFOAM is.
    private let foamApp: URL

    public init(foamApp: URL = FoamEngine.defaultApp) { self.foamApp = foamApp }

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
        let foamApp = self.foamApp
        let work = Task.detached(priority: .userInitiated) { [weak self] () -> (result: RunResult, overlay: FlowOverlay?) in
            let progress: @Sendable (Double) -> Void = { progress in Task { @MainActor in self?.report(progress) } }
            if fidelity == .reference {
                guard FoamEngine.isAvailable(at: foamApp) else { throw NoOpenFOAM(app: foamApp) }
                let simulation = FoamTunnelSimulation(context: try GPUContext(), engine: FoamEngine(app: foamApp))
                return (try await simulation.run(graph, target: tunnel, fidelity: fidelity, progress: progress), nil)
            }
            let simulation = TunnelSimulation(context: try GPUContext(), cells: cells, gpuShare: Self.gpuShare)
            let outcome = try await simulation.outcome(
                graph, target: tunnel, fidelity: fidelity, progress: progress,
                frames: { frame in
                    // Streamlines are traced here, off the main thread.
                    let overlay = FlowOverlay(frame: frame)
                    Task { @MainActor in self?.show(overlay, series: frame.series) }
                })
            return (outcome.result, FlowOverlay(outcome: outcome))
        }
        self.work = work
        return Task {
            do {
                let finished = try await work.value
                guard self.work == work else { throw CancellationError() }
                result = finished.result
                overlay = finished.overlay
                state = .finished
                onFinish(finished.result)
                return finished.result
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
