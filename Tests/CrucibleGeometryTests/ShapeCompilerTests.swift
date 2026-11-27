import CrucibleCore
import CrucibleGPU
import Testing
import simd

@testable import CrucibleGeometry

@Suite(.serialized) struct ShapeCompilerTests {
    let registry = ShapeKinds.registry
    let context: GPUContext

    init() throws { context = try GPUContext() }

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

    private func distances(_ graph: ModelGraph, _ points: [SIMD3<Float>]) throws -> [Float] {
        let program = try ShapeCompiler.compile(graph, bodies: ShapeCompiler.shapes(under: nil, in: graph), registry: registry)
        return try ShapeSampler(context: context, program: program).distances(points)
    }

    private func expectClose(_ got: [Float], _ want: [Float], tolerance: Float = 1e-5, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(got.count == want.count, sourceLocation: sourceLocation)
        for (g, w) in zip(got, want) { #expect(abs(g - w) <= tolerance, "\(g) vs \(w)", sourceLocation: sourceLocation) }
    }

    @Test func primitivesMatchAnalytic() throws {
        let scene = try graph([
            node("sphere", "sphere", ["radius": .number(0.5)]),
            node("box", "box", ["x": .number(5), "sizeX": .number(1), "sizeY": .number(2), "sizeZ": .number(3)]),
            node("cylinder", "cylinder", ["x": .number(10)]),
            node("cone", "cone", ["x": .number(15)]),
            node("torus", "torus", ["x": .number(20)]),
            node("capsule", "capsule", ["x": .number(25)]),
            node("ellipsoid", "ellipsoid", ["x": .number(30)]),
        ])
        let got = try distances(scene, [
            [1, 0, 0], [0, 0, 0], [5, 0, 0], [6, 0, 0], [6, 1.5, 2], [10.5, 0, 0], [10, 0, 1],
            [15, 0, 0.9], [20.4, 0, 0], [20, 0, 0], [25, 0, 1], [31, 0, 0],
        ])
        expectClose(got, [0.5, -0.5, -0.5, 0.5, Float(0.75).squareRoot(), 0.25, 0.5, 0.5, -0.12, 0.28, 0.4, 0.5])
    }

    @Test func aSceneTurnedToTheWindIsTheModelSeenAlongIt() throws {
        // A box 2 m long and half a metre across, from the origin along the model's x. Turned by 90° the tunnel's x is the model's
        // y: the box lies along the tunnel's y from 0 down to −2, and what the tunnel has at (0, −1, 0) is the box's middle.
        let scene = try graph([node("box", "box", ["x": .number(1), "sizeX": .number(2), "sizeY": .number(0.5), "sizeZ": .number(0.5)])])
        let turned = try ShapeCompiler.compile(scene, bodies: ["box"], registry: registry, turn: .pi / 2)
        let sampler = try ShapeSampler(context: context, program: turned)
        let points: [SIMD3<Float>] = [[0, -1, 0], [0, -2.5, 0], [0.75, -1, 0], [1, 0, 0]]
        expectClose(sampler.distances(points), [-0.25, 0.5, 0.5, 0.75])
        expectClose(sampler.distances(ofNode: 0, points), [-0.25, 0.5, 0.5, 0.75])
        for box in [turned.bounds, turned.bodies[0].bounds, turned.nodeBounds[0]] {
            #expect(simd_length(box.min - [-0.25, -2, -0.25]) < 1e-6 && simd_length(box.max - [0.25, 0, 0.25]) < 1e-6, "\(box)")
        }
        // Turned by 30°, the point a metre down the wind's own line from the origin is the model's (cos 30°, sin 30°, 0): 0.25 m
        // off the box's side, which is at y = 0.25.
        let slanted = try ShapeCompiler.compile(scene, bodies: ["box"], registry: registry, turn: .pi / 6)
        expectClose(try ShapeSampler(context: context, program: slanted).distances([[1, 0, 0]]), [0.25])
        // Not turned, the program is the one it was.
        let plain = try ShapeCompiler.compile(scene, bodies: ["box"], registry: registry)
        #expect(try ShapeCompiler.compile(scene, bodies: ["box"], registry: registry, turn: 0) == plain && turned.source != plain.source)
        #expect(plain.source.contains("float2 scene(float3 p, const device float* P) {\n    float2 r = float2(1e9f, -1.0f);") && !plain.source.contains("p = float3("))
        #expect(turned.source.contains("float2 scene(float3 p, const device float* P) {\n    p = float3("))
    }

    @Test func cutAndIntersect() throws {
        let scene = try graph([
            node("block", "box", ["sizeX": .number(1), "sizeY": .number(1), "sizeZ": .number(1)]),
            node("hole", "sphere", parent: "block", ["radius": .number(0.3), "mode": .choice("cut")]),
            node("cap", "box", ["x": .number(5), "sizeX": .number(1), "sizeY": .number(1), "sizeZ": .number(1)]),
            node("ball", "sphere", parent: "cap", ["radius": .number(0.6), "mode": .choice("intersect")]),
        ])
        let got = try distances(scene, [[0, 0, 0], [0.4, 0, 0], [5.5, 0.5, 0]])
        expectClose(got, [0.3, -0.1, Float(0.5.squareRoot() - 0.6)])
    }

    @Test func blendFillsCorner() throws {
        let scene = try graph([
            node("left", "sphere", ["x": .number(-0.45), "radius": .number(0.5)]),
            node("right", "sphere", parent: "left", ["x": .number(0.9), "radius": .number(0.5), "blend": .number(0.2)]),
        ])
        let sharp = Float((0.45 * 0.45 + 0.25).squareRoot() - 0.5)
        expectClose(try distances(scene, [[0, 0.5, 0]]), [sharp - 0.05])
    }

    @Test func transformRotateScale() throws {
        let scene = try graph([
            node("bar", "box", ["sizeX": .number(2), "sizeY": .number(1), "sizeZ": .number(1), "rz": .number(.pi / 2)]),
            node("ball", "sphere", ["x": .number(10), "radius": .number(0.5), "scale": .number(2)]),
        ])
        expectClose(try distances(scene, [[0, 0.9, 0], [0.9, 0, 0], [12, 0, 0]]), [-0.1, 0.4, 1])
    }

    @Test func mirrorMakesTwin() throws {
        let scene = try graph([node("ball", "sphere", ["x": .number(1), "radius": .number(0.5), "mirror": .choice("x")])])
        expectClose(try distances(scene, [[-1, 0, 0], [0, 0, 0], [1, 0, 0]]), [-0.5, 0.5, -0.5])
    }

    @Test func arrayRepeats() throws {
        let scene = try graph([
            node("bead", "sphere", ["radius": .number(0.2), "arrayCount": .integer(3), "arraySpacing": .number(1)])
        ])
        expectClose(try distances(scene, [[2, 0, 0], [3, 0, 0], [-1, 0, 0], [1, 0, 0]]), [-0.2, 0.8, 0.8, -0.2])
    }

    @Test func shellAndRound() throws {
        let scene = try graph([
            node("hollow", "sphere", ["radius": .number(0.5), "shell": .number(0.1)]),
            node("soft", "box", ["x": .number(5), "sizeX": .number(1), "sizeY": .number(1), "sizeZ": .number(1), "round": .number(0.1)]),
        ])
        expectClose(try distances(scene, [[0, 0, 0], [0.5, 0, 0], [5.6, 0, 0], [5.7, 0, 0]]), [0.45, -0.05, 0, 0.1])
    }

    @Test func extrudeRevolveLoftFollowProfile() throws {
        let square: ParamValue = .points([[-0.5, -0.5], [0.5, -0.5], [0.5, 0.5], [-0.5, 0.5]])
        let rectangle: ParamValue = .points([[0, -0.5], [0.3, -0.5], [0.3, 0.5], [0, 0.5]])
        let scene = try graph([
            node("plate", "extrude", ["profile": square, "depth": .number(1)]),
            node("drum", "revolve", ["x": .number(5), "profile": rectangle]),
            node("half", "revolve", ["x": .number(10), "profile": rectangle, "angle": .number(.pi)]),
            node("tower", "loft", [
                "x": .number(15), "height": .number(0.6),
                "profile": .points([[-0.4, -0.4], [0.4, -0.4], [0.4, 0.4], [-0.4, 0.4]]),
                "profileTop": .points([[-0.2, -0.2], [0.2, -0.2], [0.2, 0.2], [-0.2, 0.2]]),
            ]),
        ])
        let got = try distances(scene, [
            [0.7, 0.2, 0.1], [0, 0, 0], [5.5, 0, 0], [5, 0, 0.7], [10, -0.2, 0], [10, 0.1, 0], [15.4, 0, 0.3], [15, 0, 0.3],
        ])
        expectClose(Array(got[0..<6]), [0.2, -0.5, 0.2, 0.2, 0.2, -0.1])
        // A loft is a bound off its outlines: the slice distance, here 0.1 against the exact 0.0949.
        #expect(got[6] > 0.09 && got[6] < 0.101)
        #expect(abs(got[7] + 0.3) < 1e-5)
    }

    @Test func numberEditKeepsSource() throws {
        var scene = try graph([
            node("block", "box"), node("hole", "sphere", parent: "block", ["radius": .number(0.1)]),
        ])
        let bodies: [ComponentID] = ["block"]
        let first = try ShapeCompiler.compile(scene, bodies: bodies, registry: registry)
        scene = try scene.applying(.set("hole", "radius", .number(0.2)), registry: registry).graph
        let second = try ShapeCompiler.compile(scene, bodies: bodies, registry: registry)
        #expect(second.source == first.source)
        #expect(second.parameters != first.parameters)
        scene = try scene.applying(.set("hole", "mode", .choice("cut")), registry: registry).graph
        #expect(try ShapeCompiler.compile(scene, bodies: bodies, registry: registry).source != first.source)

        let compiled = context.compilations
        _ = try ShapeSampler(context: context, program: first)
        _ = try ShapeSampler(context: context, program: second)
        #expect(context.compilations == compiled + 1)
    }

    @Test func boundsContainSurface() throws {
        let (rx, rz) = (0.35, 0.5)
        let scene = try graph([
            node("plank", "box", [
                "x": .number(1), "y": .number(2), "z": .number(3), "rx": .number(rx), "rz": .number(rz),
                "sizeX": .number(1), "sizeY": .number(0.5), "sizeZ": .number(0.2),
            ]),
            node("beads", "sphere", [
                "x": .number(1), "radius": .number(0.2), "mirror": .choice("x"), "arrayCount": .integer(3),
                "arraySpacing": .number(0.5),
            ]),
        ])
        let program = try ShapeCompiler.compile(scene, bodies: ["plank", "beads"], registry: registry)
        let rotation = simd_double3x3(rows: [[cos(rz), -sin(rz), 0], [sin(rz), cos(rz), 0], [0, 0, 1]])
            * simd_double3x3(rows: [[1, 0, 0], [0, cos(rx), -sin(rx)], [0, sin(rx), cos(rx)]])
        var corners = AABB.empty
        for corner in 0..<8 {
            let local = SIMD3<Double>(corner & 1 == 0 ? -0.5 : 0.5, corner & 2 == 0 ? -0.25 : 0.25, corner & 4 == 0 ? -0.1 : 0.1)
            let point = rotation * local + [1, 2, 3]
            corners = corners.union(AABB(min: point, max: point))
        }
        let plank = program.bodies[0].bounds
        #expect(simd_length(plank.min - corners.min) < 1e-9 && simd_length(plank.max - corners.max) < 1e-9)
        let beads = program.bodies[1].bounds
        #expect(simd_length(beads.min - [-2.2, -0.2, -0.2]) < 1e-9 && simd_length(beads.max - [2.2, 0.2, 0.2]) < 1e-9)
    }

    @Test func formulasDriveShapeAndNodeDistanceIsWorld() throws {
        let scene = try graph([
            node("rig", "group", ["x": .number(2), "scale": .number(2)]),
            .addParameter("rig", CustomParameter(key: "size", name: "размер", unit: "m", value: 0.25)),
            node("ball", "sphere", parent: "rig", ["x": .number(0.5)]),
            .setFormula("ball", "radius", Formula("size")),
        ])
        let program = try ShapeCompiler.compile(scene, bodies: ["rig"], registry: registry)
        #expect(program.nodes == ["rig", "ball"])
        #expect(program.leaves == [1])
        let sampler = try ShapeSampler(context: context, program: program)
        expectClose(sampler.distances([[3, 0, 0], [4, 0, 0]]), [-0.5, 0.5])
        expectClose(sampler.distances(ofNode: 1, [[3, 0, 0], [4, 0, 0]]), [-0.5, 0.5])
        #expect(sampler.scene([[3, 0, 0]]).map(\.body) == [0])
    }
}
