import CrucibleCore
import CrucibleGPU
import Foundation
import Testing

@testable import CrucibleFlow

@Suite(.serialized) struct LiveTunnelTests {
    /// What the live tunnel sent, safe to read from the test.
    final class Inbox: @unchecked Sendable {
        private let lock = NSLock()
        private var statuses: [LiveTunnel.Status] = []
        private var finite = true
        func add(_ frame: TunnelFrame, _ status: LiveTunnel.Status) {
            let ok = frame.field.u.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }
            lock.withLock {
                statuses.append(status)
                finite = finite && ok
            }
        }
        var all: [LiveTunnel.Status] { lock.withLock { statuses } }
        var allFinite: Bool { lock.withLock { finite } }
    }

    private func start(_ live: LiveTunnel, _ inbox: Inbox) -> Task<Void, any Error> {
        Task.detached { try await live.run(every: 0) { frame, status in inbox.add(frame, status) } }
    }

    private func waitFor(_ condition: () -> Bool, seconds: Double) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
    }

    @Test func editKeepsRunning() async throws {
        let live = LiveTunnel(context: try GPUContext(), cells: 150_000)
        let inbox = Inbox()
        var graph = FlowKinds.starterGraph()
        await live.follow(graph, tunnel: "tunnel")
        let run = start(live, inbox)
        try await waitFor({ (inbox.all.last?.steps ?? 0) > 500 }, seconds: 30)
        let before = try #require(inbox.all.last)
        graph = try graph.applying(.set("body1", "radius", .number(0.45)), registry: FlowKinds.registry).graph
        await live.follow(graph, tunnel: "tunnel")
        try await waitFor({ (inbox.all.last?.steps ?? 0) > before.steps + 500 }, seconds: 30)
        run.cancel()
        let after = try #require(inbox.all.last)
        #expect(after.steps > before.steps, "the flow went on")
        #expect(after.restarts == 1, "the edit reshaped the running flow instead of starting again")
        #expect(inbox.allFinite)
    }

    @Test func cdSettlesOnSphere() async throws {
        let live = LiveTunnel(context: try GPUContext(), cells: 150_000)
        let inbox = Inbox()
        await live.follow(FlowKinds.starterGraph(), tunnel: "tunnel")
        let run = start(live, inbox)
        try await waitFor({ inbox.all.last?.settled == true }, seconds: 120)
        run.cancel()
        let status = try #require(inbox.all.last)
        #expect(status.settled)
        let cd = try #require(status.cd)
        #expect(cd > 0.05 && cd < 2, "Cd \(cd)")
    }

    @Test func stopReleasesGPU() async throws {
        let live = LiveTunnel(context: try GPUContext(), cells: 150_000)
        let inbox = Inbox()
        await live.follow(FlowKinds.starterGraph(), tunnel: "tunnel")
        let run = start(live, inbox)
        try await waitFor({ !inbox.all.isEmpty }, seconds: 30)
        #expect(await live.isHoldingFlow)
        run.cancel()
        _ = await run.result
        #expect(await live.isHoldingFlow == false)
    }

    /// After each stretch of stepping the GPU rests as long, so the flow never takes more than half of it.
    @Test func pauseLeavesTheGPUHalfOfItsTime() {
        #expect(LiveTunnel.pause(afterBusy: 0.09) == 0.09)
        #expect(LiveTunnel.pause(afterBusy: 0) == 0)
    }
}
