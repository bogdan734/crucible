import CrucibleGeometry
import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A part as the mesh a slicer reads: a binary STL in millimetres, closed, and fine enough that a round hole keeps its size.
@Suite(.enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADMeshTests {
    /// 40 x 20 x 10 mm with a hole 8 mm across, so the exact volume is 8000 - pi * 16 * 10 mm3.
    private let plate = CADRecipe(features: [
        .box("plate", size: [40, 20, 10]),
        .cylinder("bore", radius: 4, height: 10, at: [20, 10, 0]),
        .cut("part", base: "plate", tool: "bore"),
    ])
    private let exactVolume = 8000 - Double.pi * 16 * 10

    /// A folder of its own, taken away when `body` is done.
    private func inNewFolder(_ body: (URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-mesh-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(folder)
    }

    /// What a closed mesh holds: the signed volumes of the tetrahedra its triangles make with the origin.
    private func volume(of mesh: TriangleMesh) -> Double {
        mesh.triangles.reduce(0) { sum, corner in
            let (a, b, c) = (mesh.vertices[Int(corner.x)], mesh.vertices[Int(corner.y)], mesh.vertices[Int(corner.z)])
            return sum + simd_dot(SIMD3<Double>(a), simd_cross(SIMD3<Double>(b), SIMD3<Double>(c))) / 6
        }
    }

    /// The surface of a mesh: the half cross products of its triangles.
    private func area(of mesh: TriangleMesh) -> Double {
        mesh.triangles.reduce(0) { sum, corner in
            let (a, b, c) = (mesh.vertices[Int(corner.x)], mesh.vertices[Int(corner.y)], mesh.vertices[Int(corner.z)])
            return sum + simd_length(simd_cross(SIMD3<Double>(b - a), SIMD3<Double>(c - a))) / 2
        }
    }

    @Test func aPartIsWrittenAsABinaryStlInMillimetres() async throws {
        try await inNewFolder { folder in
            let file = folder.appendingPathComponent("plate.stl")
            let engine = CADEngine()
            let triangles = try await engine.mesh(plate, to: file)
            let bytes = try Data(contentsOf: file)
            #expect(bytes.count == 84 + 50 * triangles, "80 bytes of header, a count, 50 bytes a triangle: \(bytes.count) for \(triangles)")
            #expect(bytes.prefix(5) != Data("solid".utf8), "a header that reads as text makes some programs take a binary file for ASCII")
            let counted = bytes.subdata(in: 80..<84).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            #expect(Int(UInt32(littleEndian: counted)) == triangles, "the count in the file")
            let mesh = try MeshImport.load(file)
            #expect(simd_distance(mesh.bounds.size, SIMD3(40, 20, 10)) < 1e-4, "\(mesh.bounds.size) in millimetres")
            #expect(mesh.report().isClosed, "a slicer needs a closed surface: \(mesh.report())")
            await engine.stop()
        }
    }

    @Test func theMeshIsFineEnoughThatARoundHoleKeepsItsSize() async throws {
        try await inNewFolder { folder in
            let file = folder.appendingPathComponent("plate.stl")
            let engine = CADEngine()
            _ = try await engine.mesh(plate, to: file)
            let held = volume(of: try MeshImport.load(file))
            // The mesh the viewport uses is off by 0.05 %; a print is meant to be well inside 0.02 %.
            #expect(abs(held - exactVolume) / exactVolume < 2e-4, "\(held) mm3 for \(exactVolume)")
            await engine.stop()
        }
    }

    @Test func roundedAndToothedPartsAreClosedAndKeepTheirVolumeToo() async throws {
        // Faces of every kind meet along edges that the mesh has to share: a crack there is a hole in the surface, and a slicer
        // cannot tell inside from outside.
        let recipes: [(name: String, recipe: CADRecipe)] = [
            ("rounded block", CADRecipe(features: [.box("b", size: [30, 20, 10]), .fillet("part", base: "b", radius: 3)])),
            ("gear", CADRecipe(features: [.gear("part", module: 2, teeth: 20, height: 6, radius: 5)])),
            ("ball", CADRecipe(features: [.sphere("part", radius: 12)])),
            ("bolt", CADRecipe(features: [.bolt("part", thread: "M8", length: 20)])),
        ]
        try await inNewFolder { folder in
            let engine = CADEngine()
            for (name, recipe) in recipes {
                let file = folder.appendingPathComponent("\(name).stl")
                _ = try await engine.mesh(recipe, to: file)
                let mesh = try MeshImport.load(file)
                let exact = try await engine.run(recipe).volume * 1e9
                #expect(mesh.report().isClosed, "\(name): \(mesh.report())")
                // The mesh lies within 0.01 mm of the surface, so what it holds is off by no more than the area times that.
                #expect(abs(volume(of: mesh) - exact) <= area(of: mesh) * 0.01, "\(name): \(volume(of: mesh)) mm3 for \(exact)")
            }
            await engine.stop()
        }
    }

    @Test func aRecipeThatFailsWritesNoFile() async throws {
        try await inNewFolder { folder in
            let file = folder.appendingPathComponent("broken.stl")
            let engine = CADEngine()
            let broken = CADRecipe(features: [.box("plate", size: [40, 20, 10]), .cut("part", base: "plate", tool: "nothing")])
            await #expect(throws: CADError.self) { try await engine.mesh(broken, to: file) }
            #expect(!FileManager.default.fileExists(atPath: file.path))
            await engine.stop()
        }
    }
}
