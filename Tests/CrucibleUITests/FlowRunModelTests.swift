import CrucibleCore
import CrucibleFlow
import Foundation
import Testing

@testable import CrucibleUI

/// The window's runs: a reference run goes to OpenFOAM, and without it says so instead of running the lattice.
@MainActor @Suite struct FlowRunModelTests {
    @Test func aReferenceRunWithoutOpenFOAMSaysSo() async throws {
        var graph = ModelGraph()
        graph = try graph.applying(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "tunnel")), registry: FlowKinds.registry).graph
        graph = try graph.applying(
            .add(Component(id: "ball", kind: "sphere", name: "ball", parent: "tunnel", values: ["radius": .number(0.1)])), registry: FlowKinds.registry).graph
        let flow = FlowRunModel(foamApp: URL(fileURLWithPath: "/nonexistent/OpenFOAM.app"))
        do {
            _ = try await flow.run(graph: graph, tunnel: "tunnel", fidelity: .reference).value
            Issue.record("the run went on without OpenFOAM")
        } catch {
            // Said before any work: not a failure of OpenFOAM's launcher half a minute in.
            #expect(error is FlowRunModel.NoOpenFOAM && "\(error)".contains("OpenFOAM"), "\(error)")
        }
        guard case .failed(let reason) = flow.state else {
            Issue.record("the run is \(flow.state)")
            return
        }
        #expect(reason.contains("OpenFOAM") && flow.overlay == nil)
    }
}
