import CrucibleCore
import CrucibleGPU
import Foundation
import Testing
import simd

@testable import CrucibleGeometry

/// The bodies' surface as triangles: closed, as large and holding as much as the solid, its shadow the solid's, flat where the
/// solid is flat.
@Suite(.serialized) struct BodySurfaceTests {
    let context: GPUContext

    init() throws { context = try GPUContext() }

    private func surface(_ kind: String, _ values: [ParamKey: ParamValue], cells: Int) throws -> BodySurface {
        let graph = try ModelGraph().applying(.add(Component(id: "body", kind: kind, name: "body", values: values)), registry: ShapeKinds.registry).graph
        let program = try ShapeCompiler.compile(graph, bodies: ["body"], registry: ShapeKinds.registry)
        return try BodySurface.make(program: program, context: context, cells: cells)
    }

    private func areaAndVolume(_ mesh: TriangleMesh) -> (area: Double, volume: Double) {
        var (area, volume) = (0.0, 0.0)
        for triangle in mesh.triangles {
            let (a, b, c) = (SIMD3<Double>(mesh.vertices[Int(triangle.x)]), SIMD3<Double>(mesh.vertices[Int(triangle.y)]), SIMD3<Double>(mesh.vertices[Int(triangle.z)]))
            area += simd_length(simd_cross(b - a, c - a)) / 2
            volume += simd_dot(a, simd_cross(b, c)) / 6
        }
        return (area, volume)
    }

    @Test func aSphereIsClosedAndAsLargeAsItsSolid() throws {
        // r 0.1 m on 32 cells across, counterclockwise from outside: area 4πr² within 0.15 % (−0.07 % now; −0.24 % left off the
        // surface), volume 4/3 πr³ within 0.25 % (−0.16 %), shadow πr² within 0.1 % (+0.04 %).
        let found = try surface("sphere", ["radius": .number(0.1)], cells: 32)
        #expect(found.mesh.welded().report().isClosed)
        let (area, volume) = areaAndVolume(found.mesh)
        let r = 0.1
        #expect(abs(area / (4 * .pi * r * r) - 1) < 0.0015, "\(area)")
        #expect(abs(volume / (4.0 / 3 * .pi * r * r * r) - 1) < 0.0025, "\(volume)")
        #expect(abs(found.frontalArea / (.pi * r * r) - 1) < 0.001, "\(found.frontalArea)")
    }

    @Test func aBoxKeepsItsFlatFaces() throws {
        // A box 0.4 × 0.2 × 0.1 m on 80 cells: area 0.28 m² within 0.2 % (−0.02 % now; −3.8 % left off the surface, the edges
        // bevelled), volume within 0.1 %, shadow 0.2 × 0.1 within 0.1 %.
        let found = try surface("box", ["sizeX": .number(0.4), "sizeY": .number(0.2), "sizeZ": .number(0.1)], cells: 80)
        #expect(found.mesh.welded().report().isClosed)
        let (area, volume) = areaAndVolume(found.mesh)
        #expect(abs(area / 0.28 - 1) < 0.002, "\(area)")
        #expect(abs(volume / 0.008 - 1) < 0.001, "\(volume)")
        #expect(abs(found.frontalArea / 0.02 - 1) < 0.001, "\(found.frontalArea)")
    }

    @Test func twoBodiesCastOneShadow() throws {
        // Spheres of r 0.1 m, the second 0.5 m behind and 0.15 m aside: the shadow is the two circles' union, 2πr² less their lens
        // (0.0583 m²), within 0.5 %.
        var graph = ModelGraph()
        for (id, x, y) in [("front", 0.0, 0.0), ("back", 0.5, 0.15)] {
            let values: [ParamKey: ParamValue] = ["radius": .number(0.1), "x": .number(x), "y": .number(y)]
            graph = try graph.applying(.add(Component(id: ComponentID(id), kind: "sphere", name: id, values: values)), registry: ShapeKinds.registry).graph
        }
        let program = try ShapeCompiler.compile(graph, bodies: ["front", "back"], registry: ShapeKinds.registry)
        let found = try BodySurface.make(program: program, context: context, cells: 64)
        let (r, d) = (0.1, 0.15)
        let lens = 2 * r * r * acos(d / (2 * r)) - d / 2 * (4 * r * r - d * d).squareRoot()
        #expect(abs(found.frontalArea / (2 * .pi * r * r - lens) - 1) < 0.005, "\(found.frontalArea)")
    }

    @Test func theSurfaceIsWrittenAsAsciiSTL() throws {
        let found = try surface("sphere", ["radius": .number(0.1)], cells: 16)
        let text = found.mesh.asciiSTL
        #expect(text.hasPrefix("solid body\n") && text.hasSuffix("endsolid body\n"))
        #expect(text.components(separatedBy: "\n  vertex ").count - 1 == 3 * found.mesh.triangles.count)
    }
}
