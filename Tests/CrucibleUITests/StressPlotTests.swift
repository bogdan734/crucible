import AppKit
import CrucibleCAD
import CrucibleGeometry
import Foundation
import Metal
import SceneKit
import Testing
import simd

@testable import CrucibleUI

/// A part's stress drawn on its surface: the ramp, the smooth normals and a scene that shows the colours on the screen.
@MainActor @Suite(.serialized) struct StressPlotTests {
    /// A box of 100 by 10 by 10 mm.
    private func beam() -> TriangleMesh {
        let corners: [SIMD3<Float>] = [[0, 0, 0], [100, 0, 0], [100, 10, 0], [0, 10, 0], [0, 0, 10], [100, 0, 10], [100, 10, 10], [0, 10, 10]]
        let faces: [SIMD3<UInt32>] = [
            [0, 2, 1], [0, 3, 2], [4, 5, 6], [4, 6, 7], [0, 1, 5], [0, 5, 4], [1, 2, 6], [1, 6, 5], [2, 3, 7], [2, 7, 6], [3, 0, 4], [3, 4, 7],
        ]
        return TriangleMesh(vertices: corners, triangles: faces)
    }

    @Test func theRampRunsFromBlueThroughGreenAndYellowToRedAndStaysOnItsEnds() {
        #expect(simd_length(StressPlot.color(share: 0) - [0, 0, 0.6]) < 1e-6 && simd_length(StressPlot.color(share: 1) - [0.9, 0.1, 0]) < 1e-6)
        #expect(StressPlot.color(share: -3) == StressPlot.color(share: 0) && StressPlot.color(share: 7) == StressPlot.color(share: 1))
        let middle = StressPlot.color(share: 0.5)
        #expect(middle.y > middle.x && middle.y > middle.z, "green in the middle: \(middle)")
        let quarter = StressPlot.color(share: 0.25), threeQuarters = StressPlot.color(share: 0.75)
        #expect(quarter.z > quarter.x && threeQuarters.x > threeQuarters.z)
    }

    @Test func aFlatFaceHasItsOwnNormalAndACornerTheMeanOfItsFaces() {
        let flat = TriangleMesh(vertices: [[0, 0, 0], [1, 0, 0], [0, 1, 0]], triangles: [[0, 1, 2]])
        #expect(StressPlot.normals(of: flat) == [[0, 0, 1], [0, 0, 1], [0, 0, 1]])
        let normals = StressPlot.normals(of: beam())
        #expect(normals.allSatisfy { abs(simd_length($0) - 1) < 1e-5 })
        #expect(normals[0].x < 0 && normals[0].y < 0 && normals[0].z < 0, "the corner at the origin leans out of the box: \(normals[0])")
        #expect(normals[6].x > 0 && normals[6].y > 0 && normals[6].z > 0, "and the one across from it the other way: \(normals[6])")
    }

    /// The beam seen as the plot draws it with a stress of 0 to 100 MPa along it and `limit` for red: how many pixels lean blue and how
    /// many lean red.
    private func seen(limit: Float, name: String) throws -> (blue: Int, red: Int) {
        let mesh = beam()
        let plot = StressPlot.scene(mesh: mesh, values: mesh.vertices.map { $0.x }, limit: limit)
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = plot.scene
        renderer.pointOfView = plot.camera
        let image = renderer.snapshot(atTime: 0, with: CGSize(width: 480, height: 320), antialiasingMode: .none)
        let tiff = try #require(image.tiffRepresentation)
        let bitmap = try #require(NSBitmapImageRep(data: tiff))
        var (blue, red) = (0, 0)
        var bgra: [UInt8] = []
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                let colour = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) ?? .black
                bgra += [UInt8(colour.blueComponent * 255), UInt8(colour.greenComponent * 255), UInt8(colour.redComponent * 255), 255]
                if colour.blueComponent > colour.redComponent + 0.25 { blue += 1 }
                if colour.redComponent > colour.blueComponent + 0.25 { red += 1 }
            }
        }
        dumpSnapshot(RenderedImage(width: bitmap.pixelsWide, height: bitmap.pixelsHigh, bgra: bgra), name: name)
        return (blue, red)
    }

    @Test func thePartFillsThePictureWithoutLeavingIt() throws {
        // A flat plate and a long beam, the shapes a view framed round a sphere would leave small.
        for (name, mesh) in [("plate", TriangleMesh(vertices: beam().vertices.map { [$0.x, $0.y * 6, $0.z * 0.8] }, triangles: beam().triangles)), ("beam", beam())] {
            let plot = StressPlot.scene(mesh: mesh, values: mesh.vertices.map { _ in 50 }, limit: 100, aspect: 1.5)
            let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
            renderer.scene = plot.scene
            renderer.pointOfView = plot.camera
            let tiff = try #require(renderer.snapshot(atTime: 0, with: CGSize(width: 300, height: 200), antialiasingMode: .none).tiffRepresentation)
            let bitmap = try #require(NSBitmapImageRep(data: tiff))
            var (left, right, top, bottom) = (bitmap.pixelsWide, 0, bitmap.pixelsHigh, 0)
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) ?? .white
                    // The part is coloured; the background is grey.
                    let colours = [c.redComponent, c.greenComponent, c.blueComponent]
                    if colours.max()! - colours.min()! > 0.2 { (left, right, top, bottom) = (min(left, x), max(right, x), min(top, y), max(bottom, y)) }
                }
            }
            let (across, down) = (Float(right - left) / Float(bitmap.pixelsWide), Float(bottom - top) / Float(bitmap.pixelsHigh))
            #expect(left > 0 && top > 0 && right < bitmap.pixelsWide - 1 && bottom < bitmap.pixelsHigh - 1, "\(name) leaves the picture")
            #expect(max(across, down) > 0.75, "\(name): \(across) across, \(down) down")
        }
    }

    @Test func theSceneShowsTheColoursOnTheScreenBlueWhereThereIsNoStressAndRedWhereThereIsMuch() throws {
        let (blue, red) = try seen(limit: 100, name: "stress-plot-beam")
        #expect(blue > 500 && red > 500, "\(blue) bluish pixels, \(red) reddish")
    }

    @Test func aLimitFarAboveEveryStressLeavesTheRedOutOfThePicture() throws {
        // At 400 MPa the 100 MPa at the far end is a quarter of the way up the ramp: blue and a little green, no red.
        let (blue, red) = try seen(limit: 400, name: "stress-plot-beam-low")
        #expect(blue > 500 && red < 50, "\(blue) bluish pixels, \(red) reddish")
    }

    @Test func theSurfaceIsSplitUntilNoEdgeIsLongerThanTheSolversElementAndKeepsItsShape() {
        func area(_ mesh: TriangleMesh) -> Float {
            mesh.triangles.reduce(0) { total, t in
                let (a, b, c) = (mesh.vertices[Int(t.x)], mesh.vertices[Int(t.y)], mesh.vertices[Int(t.z)])
                return total + simd_length(simd_cross(b - a, c - a)) / 2
            }
        }
        let coarse = beam(), fine = StressPlot.refined(coarse, maxEdge: 5)
        #expect(fine.vertices.count > 200 && fine.bounds == coarse.bounds && abs(area(fine) - area(coarse)) < 0.01 * area(coarse))
        #expect(fine.triangles.allSatisfy { t in
            let (a, b, c) = (fine.vertices[Int(t.x)], fine.vertices[Int(t.y)], fine.vertices[Int(t.z)])
            return max(simd_distance(a, b), simd_distance(b, c), simd_distance(c, a)) <= 5.001
        })
        // A point in the middle of the long side is a corner now: the colour there is the field's, not a blend of the ends.
        #expect(fine.vertices.contains { simd_distance($0, [50, 0, 0]) < 4 })
        #expect(StressPlot.refined(coarse, maxEdge: 1000).vertices.count == coarse.vertices.count, "nothing to split")
    }

    @Test func aPlotIsLoadedFromTheFieldAndTheMeshAndSaysWhyWhenItCannotBe() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plot-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stl = folder.appendingPathComponent("beam.stl")
        try beam().asciiSTL.write(to: stl, atomically: true, encoding: .utf8)
        let field = folder.appendingPathComponent("beam.field")
        var data = Data()
        for row in beam().vertices.map({ [$0.x, $0.y, $0.z, $0.x] }) { for value in row { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } } }
        try data.write(to: field)
        let plot = StressPlotModel(limit: 100)
        await plot.load(field: field, maxEdge: 5) { stl }
        guard case .ready = plot.state else { Issue.record("\(plot.state)"); return }
        let broken = StressPlotModel(limit: 100)
        await broken.load(field: folder.appendingPathComponent("gone.field"), maxEdge: 5) { stl }
        guard case .failed(let why) = broken.state else { Issue.record("\(broken.state)"); return }
        #expect(!why.isEmpty)
    }
}
