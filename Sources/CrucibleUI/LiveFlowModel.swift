import CrucibleCore
import CrucibleFlow
import CrucibleGPU
import Foundation
import Observation

/// The live tunnel of a window: it runs while switched on and follows every edit of the model.
@MainActor @Observable
public final class LiveFlowModel {
    public private(set) var isOn = false
    public private(set) var overlay: FlowOverlay?
    public private(set) var status: LiveTunnel.Status?
    public private(set) var failure: String?
    private var live: LiveTunnel?
    private var task: Task<Void, Never>?

    public init() {}

    public func start(graph: ModelGraph, tunnel: ComponentID) {
        stop()
        let context: GPUContext
        do { context = try GPUContext() } catch {
            failure = "Нет GPU: \(error)"
            return
        }
        let live = LiveTunnel(context: context)
        self.live = live
        isOn = true
        failure = nil
        task = Task.detached(priority: .userInitiated) { [weak self] in
            await live.follow(graph, tunnel: tunnel)
            do {
                try await live.run { frame, status in
                    let overlay = FlowOverlay(frame: frame)
                    Task { @MainActor in self?.show(overlay, status) }
                }
            } catch is CancellationError {
            } catch {
                let message = "\(error)"
                Task { @MainActor in self?.fail(message) }
            }
        }
    }

    /// The model changed: the live flow picks it up between steps.
    public func follow(graph: ModelGraph, tunnel: ComponentID) {
        guard let live else { return }
        Task { await live.follow(graph, tunnel: tunnel) }
    }

    public func stop() {
        task?.cancel()
        task = nil
        live = nil
        isOn = false
        overlay = nil
        status = nil
    }

    private func show(_ overlay: FlowOverlay, _ status: LiveTunnel.Status) {
        guard isOn else { return }
        self.overlay = overlay
        self.status = status
    }

    private func fail(_ message: String) {
        stop()
        failure = message
    }
}
