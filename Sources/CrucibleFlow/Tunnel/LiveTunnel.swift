import CrucibleCore
import CrucibleGPU
import Foundation

/// The tunnel at look fidelity that runs until stopped and follows the model: a shape edit re-voxelizes the running
/// flow; new air, speed or road, or a body that outgrew the domain, start it afresh.
public actor LiveTunnel {
    public struct Status: Sendable, Equatable {
        /// Cd of all bodies over the last flow-through, once there is one.
        public let cd: Double?
        /// The last two halves of that window agree within 2 %.
        public let settled: Bool
        public let steps: Int
        /// Times the flow had to start from rest since `run` began.
        public let restarts: Int
    }

    private let context: GPUContext
    private let cells: Int
    private var rig: TunnelRig?
    private var pending: (graph: ModelGraph, tunnel: ComponentID)?
    private var history: [Double] = []
    private var series: [SIMD2<Double>] = []
    private var restarts = 0

    public init(context: GPUContext, cells: Int = TunnelSizing.defaultCells[.look]!) {
        self.context = context
        self.cells = cells
    }

    /// The model to follow; picked up between steps.
    public func follow(_ graph: ModelGraph, tunnel: ComponentID) { pending = (graph, tunnel) }

    /// Whether a flow is held in GPU memory.
    public var isHoldingFlow: Bool { rig != nil }

    /// Steps until the calling task is cancelled, sending a frame with the status about every `interval` seconds.
    /// The flow is let go when it ends.
    public func run(every interval: Double = 0.5, _ send: @escaping @Sendable (TunnelFrame, Status) -> Void) async throws {
        defer { rig = nil }
        var lastFrame = Date.distantPast
        while !Task.isCancelled {
            try takePending()
            guard let rig else {
                try await Task.sleep(for: .milliseconds(50))
                continue
            }
            let flowThrough = Double(rig.setup.grid.nx) / rig.setup.units.uLattice
            let started = Date()
            rig.solver.step(Swift.max(10, Int(flowThrough / 60)))
            let cd = rig.forces().reduce(.zero, +).x * rig.coefficientScale
            history.append(cd)
            series.append([Double(rig.solver.timeStep) * rig.setup.units.dt, cd])
            if series.count > 4000 { series.removeFirst(series.count - 4000) }
            if Date().timeIntervalSince(lastFrame) >= interval {
                lastFrame = Date()
                send(rig.frame(series: series, progress: nil), status(window: 60))
            }
            // Stepping back to back kept the GPU at 100 %, and the rest of the Mac, which draws on it too, stuttered.
            try await Task.sleep(for: .seconds(Self.pause(afterBusy: Date().timeIntervalSince(started))))
        }
    }

    /// The pause after a stretch of stepping that took `busy` seconds: as long as the stepping, so the flow takes half of
    /// the GPU at most (without pauses it took all of it, and measured with the window open it added 49 points to the
    /// GPU's load of 40 %, which the other apps felt).
    static func pause(afterBusy busy: Double) -> Double { busy }

    /// Cd over the last `window` samples (one flow-through) and whether its halves agree.
    private func status(window: Int) -> Status {
        let steps = rig?.solver.timeStep ?? 0
        guard history.count >= window else { return Status(cd: nil, settled: false, steps: steps, restarts: restarts) }
        let recent = history.suffix(window)
        let mean = recent.reduce(0, +) / Double(window)
        let first = recent.prefix(window / 2).reduce(0, +) / Double(window / 2)
        let second = recent.suffix(window / 2).reduce(0, +) / Double(window / 2)
        return Status(cd: mean, settled: abs(second - first) <= 0.02 * abs(mean), steps: steps, restarts: restarts)
    }

    private func takePending() throws {
        guard let (graph, tunnel) = pending else { return }
        pending = nil
        if let rig, try rig.reshape(graph, tunnel: tunnel) {
            history.removeAll()
            return
        }
        rig = nil
        rig = try TunnelRig(context: context, graph: graph, tunnel: tunnel, cells: cells)
        history.removeAll()
        series.removeAll()
        restarts += 1
    }
}
