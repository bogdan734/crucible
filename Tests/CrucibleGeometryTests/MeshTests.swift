import CrucibleCore
import CrucibleGPU
import Foundation
import Testing
import simd

@testable import CrucibleGeometry

@Suite(.serialized) struct MeshTests {
    /// A unit cube centred at the origin, 12 triangles facing out.
    static let cube: TriangleMesh = {
        let v: [SIMD3<Float>] = (0..<8).map { k in SIMD3(k & 1 == 0 ? -0.5 : 0.5, k & 2 == 0 ? -0.5 : 0.5, k & 4 == 0 ? -0.5 : 0.5) }
        let faces: [[UInt32]] = [[0, 2, 3, 1], [4, 5, 7, 6], [0, 1, 5, 4], [2, 6, 7, 3], [0, 4, 6, 2], [1, 3, 7, 5]]
        return TriangleMesh(vertices: v, triangles: faces.flatMap { f in [SIMD3(f[0], f[1], f[2]), SIMD3(f[0], f[2], f[3])] })
    }()

    /// The same cube as an STL file stores it: every triangle with its own three corners.
    static var cubeSTL: String {
        var text = "solid cube\n"
        for t in cube.triangles {
            text += "facet normal 0 0 0\nouter loop\n"
            for i in [t.x, t.y, t.z] {
                let p = cube.vertices[Int(i)]
                text += "vertex \(p.x * 1000) \(p.y * 1000) \(p.z * 1000)\n"
            }
            text += "endloop\nendfacet\n"
        }
        return text + "endsolid cube\n"
    }

    /// A sphere of radius 0.5 from a subdivided icosahedron.
    static func sphere(subdivisions: Int) -> TriangleMesh {
        let t = Float((1 + 5.0.squareRoot()) / 2)
        var points: [SIMD3<Float>] = [
            [-1, t, 0], [1, t, 0], [-1, -t, 0], [1, -t, 0], [0, -1, t], [0, 1, t], [0, -1, -t], [0, 1, -t],
            [t, 0, -1], [t, 0, 1], [-t, 0, -1], [-t, 0, 1],
        ].map { simd_normalize($0) * 0.5 }
        var faces: [SIMD3<UInt32>] = [
            [0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
            [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1],
        ]
        for _ in 0..<subdivisions {
            var middles: [SIMD2<UInt32>: UInt32] = [:]
            func middle(_ a: UInt32, _ b: UInt32) -> UInt32 {
                let key = SIMD2(min(a, b), max(a, b))
                if let found = middles[key] { return found }
                points.append(simd_normalize(points[Int(a)] + points[Int(b)]) * 0.5)
                middles[key] = UInt32(points.count - 1)
                return UInt32(points.count - 1)
            }
            var finer: [SIMD3<UInt32>] = []
            for f in faces {
                let ab = middle(f.x, f.y)
                let bc = middle(f.y, f.z)
                let ca = middle(f.z, f.x)
                finer.append(SIMD3(f.x, ab, ca))
                finer.append(SIMD3(f.y, bc, ab))
                finer.append(SIMD3(f.z, ca, bc))
                finer.append(SIMD3(ab, bc, ca))
            }
            faces = finer
        }
        return TriangleMesh(vertices: points, triangles: faces)
    }

    @Test func cubeIsClosed() {
        #expect(Self.cube.report().isClosed)
        var corners: [SIMD3<Float>] = []
        for t in Self.cube.triangles {
            for i in [t.x, t.y, t.z] { corners.append(Self.cube.vertices[Int(i)]) }
        }
        let faces: [SIMD3<UInt32>] = (0..<UInt32(12)).map { k in SIMD3<UInt32>(3 * k, 3 * k + 1, 3 * k + 2) }
        let split = TriangleMesh(vertices: corners, triangles: faces)
        #expect(split.report().isClosed, "corners repeated per triangle, as in STL, weld back together")
    }

    @Test func openMeshReported() {
        var holed = Self.cube
        holed.triangles.removeLast()
        let report = holed.report()
        #expect(report.openEdges == 3 && !report.isClosed)
    }

    @Test func meshedSphereMatchesAnalytic() {
        let volume = SDFVolume.build(Self.sphere(subdivisions: 4), cells: 48)
        var worst: Float = 0
        for k in 0..<400 {
            let angle = Float(k)
            let raw = SIMD3<Float>(sin(angle * 1.7), cos(angle * 2.3), sin(angle * 0.7 + 1))
            let direction = simd_normalize(raw)
            let radius: Float = 0.5 + (Float(k % 9) - 4) * 0.4 * volume.cell
            let p = direction * radius
            let g = (p - volume.origin) / volume.cell
            let i = SIMD3<Int>(g.rounded(.toNearestOrAwayFromZero))
            let n = SIMD3<Int>(Int(volume.size.x), Int(volume.size.y), Int(volume.size.z))
            let value = volume.values[i.x + n.x * (i.y + n.y * i.z)]
            let centre = volume.origin + SIMD3<Float>(i) * volume.cell
            worst = max(worst, abs(value - (simd_length(centre) - 0.5)))
        }
        #expect(worst < volume.cell, "largest error \(worst) against a cell of \(volume.cell)")
    }

    /// Shadows and ambient occlusion sample far beyond the three exact cells: a value held there would darken flat faces.
    @Test func farFromTheSurfaceTheVolumeStillHoldsTheDistance() {
        func value(_ volume: SDFVolume, at p: SIMD3<Float>) -> (value: Float, centre: SIMD3<Float>) {
            let i = SIMD3<Int>(((p - volume.origin) / volume.cell).rounded(.toNearestOrAwayFromZero))
            let n = SIMD3<Int>(Int(volume.size.x), Int(volume.size.y), Int(volume.size.z))
            return (volume.values[i.x + n.x * (i.y + n.y * i.z)], volume.origin + SIMD3<Float>(i) * volume.cell)
        }
        let cube = SDFVolume.build(Self.cube, cells: 48)
        // Inside, ten cells under the middle of the top face and at the very centre.
        for depth in [10 * cube.cell, 0.5] {
            let found = value(cube, at: [0, 0, 0.5 - depth])
            let exact = -min(0.5 - abs(found.centre.z), 0.5 - abs(found.centre.x), 0.5 - abs(found.centre.y))
            #expect(abs(found.value - exact) < 0.05 * cube.cell, "\(found.value) against \(exact)")
        }
        let sphere = SDFVolume.build(Self.sphere(subdivisions: 4), cells: 48)
        // The corner of the grid is 18 cells off the sphere; the centre is 24 cells inside it.
        for p in [SIMD3<Float>(0.49, 0.49, 0.49), SIMD3<Float>(0, 0, 0), SIMD3<Float>(-0.45, 0.45, -0.45)] {
            let found = value(sphere, at: p)
            let exact = simd_length(found.centre) - 0.5
            #expect(abs(found.value - exact) < sphere.cell, "\(found.value) against \(exact)")
        }
    }

    @Test func stlLoadsAndRunsThroughTheStore() throws {
        let data = Data(Self.cubeSTL.utf8)
        let hash = try MeshStore.shared.add(data: data, name: "cube.stl")
        #expect(try MeshStore.shared.add(data: data, name: "copy.stl") == hash)
        let report = try #require(MeshStore.shared.report(hash))
        #expect(report.triangles == 12 && report.isClosed)

        var graph = ModelGraph()
        let mesh = Component(id: "part", kind: "mesh", name: "cube.stl", values: ["asset": .text(hash), "cells": .integer(40)])
        graph = try graph.applying(.add(mesh), registry: ShapeKinds.registry).graph
        let program = try ShapeCompiler.compile(graph, bodies: ["part"], registry: ShapeKinds.registry)
        #expect(program.missingMeshes.isEmpty)
        // Exact within three cells of the wall, and the distance carried on from there: the centre is half a side from it.
        let distances = try ShapeSampler(context: GPUContext(), program: program).distances([[0.55, 0, 0], [0.46, 0.1, 0], [0, 0, 0]])
        #expect(abs(distances[0] - 0.05) < 2e-3 && abs(distances[1] + 0.04) < 2e-3 && abs(distances[2] + 0.5) < 0.03, "\(distances)")

        graph = try graph.applying(.set("part", "asset", .text("nothing")), registry: ShapeKinds.registry).graph
        #expect(try ShapeCompiler.compile(graph, bodies: ["part"], registry: ShapeKinds.registry).missingMeshes == ["part"])
    }

    /// Windows and parts that build the same solid add the same bytes together; each call reads its own copy of the file.
    @Test func theSameBytesAddedAtOnceAllLoad() async throws {
        for round in 1...6 {
            // Bytes the store has not met, so that every call really reads a file.
            let data = Data(Self.cubeSTL.replacingOccurrences(of: "solid cube", with: "solid cube\(round)").utf8)
            let hashes = try await withThrowingTaskGroup(of: String.self) { group in
                for copy in 0..<12 { group.addTask { try MeshStore.shared.add(data: data, name: "cube\(copy).stl") } }
                return try await group.reduce(into: Set<String>()) { $0.insert($1) }
            }
            #expect(hashes.count == 1, "round \(round): \(hashes)")
        }
    }

    @Test func packageKeepsAsset() throws {
        let assets = ["abc.stl": Data(Self.cubeSTL.utf8)]
        let wrapper = try ProjectPackage.write(ModelGraph(), [], assets: assets)
        #expect(try ProjectPackage.read(wrapper).assets == assets)
    }
}
