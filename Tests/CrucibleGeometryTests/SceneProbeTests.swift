import CrucibleCore
import CrucibleGPU
import Testing
import simd

@testable import CrucibleGeometry

@Suite(.serialized) struct SceneProbeTests {
    let registry = ShapeKinds.registry
    let probe: SceneProbe

    init() throws { probe = SceneProbe(context: try GPUContext()) }

    private func graph(_ commands: [Command]) throws -> ModelGraph {
        var graph = ModelGraph()
        for command in commands { graph = try graph.applying(command, registry: registry).graph }
        return graph
    }

    private func node(
        _ id: ComponentID, _ kind: String, parent: ComponentID? = nil, _ values: [ParamKey: ParamValue] = [:]
    ) -> Command {
        .add(Component(id: id, kind: kind, name: id.raw, parent: parent, values: values))
    }

    private func expectBox(
        _ box: AABB, min: SIMD3<Double>, max: SIMD3<Double>, tolerance: Double = 5e-4, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        for axis in 0..<3 {
            #expect(abs(box.min[axis] - min[axis]) <= tolerance, "min[\(axis)] \(box.min[axis]) vs \(min[axis])", sourceLocation: sourceLocation)
            #expect(abs(box.max[axis] - max[axis]) <= tolerance, "max[\(axis)] \(box.max[axis]) vs \(max[axis])", sourceLocation: sourceLocation)
        }
    }

    @Test func boxExtentIsExact() throws {
        let scene = try graph([
            node("b", "box", ["x": .number(1), "y": .number(-2), "z": .number(3), "sizeX": .number(2), "sizeY": .number(1), "sizeZ": .number(0.5)])
        ])
        let part = try #require(try probe.extents(scene, registry: registry)["b"])
        expectBox(part.bounds, min: [0, -2.5, 2.75], max: [2, -1.5, 3.25])
        #expect(abs(part.volume - 1.0) <= 0.02)
        #expect(!part.approximate)
    }

    @Test func rotatedCylinderExtent() throws {
        let scene = try graph([node("c", "cylinder", ["z": .number(1), "radius": .number(0.25), "length": .number(1), "rx": .number(.pi / 2)])])
        let part = try #require(try probe.extents(scene, registry: registry)["c"])
        expectBox(part.bounds, min: [-0.25, -0.5, 0.75], max: [0.25, 0.5, 1.25])
    }

    @Test func sphereVolumeWithinThreePercent() throws {
        let scene = try graph([node("s", "sphere", ["radius": .number(0.5)])])
        let part = try #require(try probe.extents(scene, registry: registry)["s"])
        #expect(abs(part.volume - 4 / 3 * .pi * 0.125) <= 0.03 * 4 / 3 * .pi * 0.125, "\(part.volume)")
    }

    @Test func theSceneVolumeOfThinPartsIsWithinTwoPercent() throws {
        // A top 3 cm thick on four legs 5 cm square: thinner than the cells of a coarse grid over the whole table.
        var commands = [node("top", "box", ["z": .number(0.735), "sizeX": .number(1.2), "sizeY": .number(0.6), "sizeZ": .number(0.03)])]
        for (index, corner) in [(1.0, 1.0), (1.0, -1.0), (-1.0, 1.0), (-1.0, -1.0)].enumerated() {
            commands.append(
                node(
                    ComponentID("leg\(index)"), "box", parent: "top",
                    ["x": .number(0.575 * corner.0), "y": .number(0.275 * corner.1), "z": .number(-0.375), "sizeX": .number(0.05), "sizeY": .number(0.05),
                     "sizeZ": .number(0.72)]))
        }
        let wanted = 1.2 * 0.6 * 0.03 + 4 * 0.05 * 0.05 * 0.72
        let found = try probe.volume(in: graph(commands), registry: registry)
        #expect(abs(found - wanted) <= 0.02 * wanted, "\(found) against \(wanted)")
        #expect(try probe.volume(in: graph(commands), registry: registry) == found, "the same scene gives the same number")
    }

    @Test func cutShrinksTheExtent() throws {
        let scene = try graph([
            node("block", "box", ["sizeX": .number(1), "sizeY": .number(1), "sizeZ": .number(1)]),
            node("cutter", "box", parent: "block", ["x": .number(0.5), "sizeX": .number(1), "sizeY": .number(2), "sizeZ": .number(2), "mode": .choice("cut")]),
        ])
        let found = try probe.extents(scene, registry: registry)
        expectBox(try #require(found["block"]).bounds, min: [-0.5, -0.5, -0.5], max: [0, 0.5, 0.5])
        expectBox(try #require(found["cutter"]).bounds, min: [0, -1, -1], max: [1, 1, 1])
    }

    @Test func aPartCutAwayEntirelyIsEmpty() throws {
        let scene = try graph([
            node("block", "box"),
            node("cutter", "box", parent: "block", ["sizeX": .number(3), "sizeY": .number(3), "sizeZ": .number(3), "mode": .choice("cut")]),
        ])
        let part = try #require(try probe.extents(scene, registry: registry)["block"])
        #expect(part.bounds.isEmpty)
        #expect(part.volume == 0)
    }

    @Test func aThinShellIsStillMeasured() throws {
        let scene = try graph([node("ball", "sphere", ["radius": .number(1), "shell": .number(1e-4)])])
        let part = try #require(try probe.extents(scene, registry: registry)["ball"])
        expectBox(part.bounds, min: [-1, -1, -1], max: [1, 1, 1], tolerance: 1e-3)
    }

    /// Rays on a lattice can slip past a fin two millimetres thick; the parts added to a part count in its box.
    @Test func partsAddedToAPartCountInItsBox() throws {
        let scene = try graph([
            node("body", "box", ["sizeX": .number(4), "sizeY": .number(2), "sizeZ": .number(1)]),
            node("fin", "box", parent: "body", ["z": .number(0.75), "sizeX": .number(1), "sizeY": .number(0.002), "sizeZ": .number(0.5)]),
        ])
        let part = try #require(try probe.extents(scene, registry: registry)["body"])
        #expect(abs(part.bounds.max.z - 1.0) <= 5e-4, "\(part.bounds.max.z)")
    }

    @Test func nodeBoundsAreInWorld() throws {
        let scene = try graph([
            node("base", "box", ["x": .number(10), "sizeX": .number(2)]),
            node("ball", "sphere", parent: "base", ["x": .number(2), "radius": .number(0.5)]),
        ])
        let program = try ShapeCompiler.compile(scene, bodies: ["base"], registry: registry)
        let index = try #require(program.nodes.firstIndex(of: "ball"))
        expectBox(program.nodeBounds[index], min: [11.5, -0.5, -0.5], max: [12.5, 0.5, 0.5], tolerance: 1e-9)
    }
}
