import Foundation
import Testing
import simd

@testable import CrucibleGeometry

/// Meshes whose walls and overhangs are known by hand. The helpers take millimetres and make metres, as the check reads them.
struct PrintCheckTests {
    private static let metre: Float = 0.001

    /// A convex polygon in x and z (counter-clockwise with x to the right and z up) pulled out along y, every triangle facing out;
    /// `facingIn` turns them round, for the cavity of a bigger solid.
    private static func prism(_ polygon: [SIMD2<Float>], y: ClosedRange<Float> = 0...10, facingIn: Bool = false) -> TriangleMesh {
        var vertices = polygon.map { SIMD3($0.x, y.lowerBound, $0.y) * metre }
        vertices += polygon.map { SIMD3($0.x, y.upperBound, $0.y) * metre }
        let n = UInt32(polygon.count)
        var triangles: [SIMD3<UInt32>] = []
        for i in 0..<n {
            let next = (i + 1) % n
            triangles.append(SIMD3(i, next + n, next))
            triangles.append(SIMD3(i, i + n, next + n))
        }
        for i in 1..<(n - 1) {
            triangles.append(SIMD3(0, i, i + 1))
            triangles.append(SIMD3(n, n + i + 1, n + i))
        }
        if facingIn { triangles = triangles.map { SIMD3($0.x, $0.z, $0.y) } }
        return TriangleMesh(vertices: vertices, triangles: triangles)
    }

    private static func box(x: ClosedRange<Float>, y: ClosedRange<Float>, z: ClosedRange<Float>, facingIn: Bool = false) -> TriangleMesh {
        prism(
            [[x.lowerBound, z.lowerBound], [x.upperBound, z.lowerBound], [x.upperBound, z.upperBound], [x.lowerBound, z.upperBound]],
            y: y, facingIn: facingIn)
    }

    private static func joined(_ first: TriangleMesh, _ second: TriangleMesh) -> TriangleMesh {
        TriangleMesh(
            vertices: first.vertices + second.vertices,
            triangles: first.triangles + second.triangles.map { $0 &+ UInt32(first.vertices.count) })
    }

    /// 40 × 30 × 20 mm with a closed cavity that leaves every wall 1.5 mm thick.
    private static let hollowBox = joined(
        box(x: 0...40, y: 0...30, z: 0...20), box(x: 1.5...38.5, y: 1.5...28.5, z: 1.5...18.5, facingIn: true))

    /// 10 mm deep and 5 mm high: 1 mm wide at the bottom, 20 mm at the top, so that both slanted faces lean 62° from the vertical.
    private static let trapezoid = prism([[9.5, 0], [10.5, 0], [20, 5], [0, 5]])

    /// A tube along z with `segments` flat facets: the outer wall, the inner wall facing the bore, and the two rings at the ends.
    private static func tube(outer: Float, inner: Float, length: Float, segments: Int) -> TriangleMesh {
        var vertices: [SIMD3<Float>] = []
        for (radius, z) in [(outer, Float(0)), (outer, length), (inner, 0), (inner, length)] {
            for k in 0..<segments {
                let angle = 2 * Float.pi * Float(k) / Float(segments)
                vertices.append(SIMD3(radius * cos(angle), radius * sin(angle), z) * metre)
            }
        }
        let n = UInt32(segments)
        func point(_ ring: UInt32, _ k: UInt32) -> UInt32 { ring * n + k % n }
        var triangles: [SIMD3<UInt32>] = []
        for k in 0..<n {
            func quad(_ lowRing: UInt32, _ highRing: UInt32, facingOut: Bool) {
                let (a, b, c, d) = (point(lowRing, k), point(lowRing, k + 1), point(highRing, k + 1), point(highRing, k))
                triangles += facingOut ? [SIMD3(a, b, c), SIMD3(a, c, d)] : [SIMD3(a, c, b), SIMD3(a, d, c)]
            }
            quad(0, 1, facingOut: true)
            quad(2, 3, facingOut: false)
            func cap(_ outerRing: UInt32, _ innerRing: UInt32, facingUp: Bool) {
                let (a, b, c, d) = (point(outerRing, k), point(outerRing, k + 1), point(innerRing, k + 1), point(innerRing, k))
                triangles += facingUp ? [SIMD3(a, b, c), SIMD3(a, c, d)] : [SIMD3(a, c, b), SIMD3(a, d, c)]
            }
            cap(1, 3, facingUp: true)
            cap(0, 2, facingUp: false)
        }
        return TriangleMesh(vertices: vertices, triangles: triangles)
    }

    // MARK: Walls

    @Test func aPlateIsAsThickAsItsThinnestSide() {
        let plate = Self.box(x: 0...40, y: 0...20, z: 0...2)
        let walls = PrintCheck.walls(of: plate, below: 0.003)
        #expect(abs(walls.thinnest - 0.002) < 1e-7, "\(walls)")
        #expect(abs(walls.thinArea - 1600e-6) < 1e-8, "the two big faces stand on 2 mm, the four edges on 20 mm or more: \(walls)")
        #expect(PrintCheck.walls(of: plate, below: 0.0012).thinArea == 0, "2 mm is not thin for a limit of 1.2 mm")
    }

    @Test func aHollowBoxIsAsThickAsItsWalls() {
        let walls = PrintCheck.walls(of: Self.hollowBox, below: 0.002)
        #expect(abs(walls.thinnest - 0.0015) < 1e-7, "\(walls)")
        #expect(abs(walls.thinArea - 9374e-6) < 1e-7, "outer 5200 mm² and inner 4174 mm², every face on a 1.5 mm wall: \(walls)")
    }

    @Test func aThinEdgeIsFoundThoughItsFacesAreThickInTheMiddle() {
        // 0.4 mm at one end, 4.4 mm at the other. The middle of each face stands on 1.7 mm or more; 4 mm from the thin end the wall is 0.8 mm.
        let wedge = Self.prism([[0, 0], [40, 0], [40, 4.4], [0, 0.4]], y: 0...20)
        let walls = PrintCheck.walls(of: wedge, below: 0.0012)
        #expect(abs(walls.thinnest - 0.0008) < 2e-6, "\(walls)")
        #expect(walls.thinArea > 0, "\(walls)")
    }

    @Test func aTubeIsAsThickAsItsWall() {
        let walls = PrintCheck.walls(of: Self.tube(outer: 10, inner: 8, length: 30, segments: 48), below: 0.0025)
        // The facets of the two rings are parallel, so the walls are 2 mm less the sag of the chords, 2 mm × (1 − cos 3.75°) of a radius.
        #expect(abs(walls.thinnest - 0.002) < 1e-5, "\(walls)")
        #expect(walls.thinArea > 0, "the whole tube is thinner than 2.5 mm")
    }

    @Test func aSolidSphereHasNoThinWalls() {
        let walls = PrintCheck.walls(of: MeshTests.sphere(subdivisions: 3), below: 0.9)
        #expect(walls.thinnest > 0.97 && walls.thinnest < 1.0001, "a diameter of 1: \(walls)")
        #expect(walls.thinArea == 0)
    }

    @Test func theTreeFindsWhatBruteForceFinds() {
        let mesh = MeshTests.sphere(subdivisions: 2)
        let corners = mesh.triangles.map {
            (SIMD3<Double>(mesh.vertices[Int($0.x)]), SIMD3<Double>(mesh.vertices[Int($0.y)]), SIMD3<Double>(mesh.vertices[Int($0.z)]))
        }
        let tree = TriangleBVH(corners)
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func random() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 11) / Double(1 << 53) * 2 - 1
        }
        var meets = 0
        for _ in 0..<300 {
            let origin = SIMD3(random(), random(), random()) * 0.8
            let direction = simd_normalize(SIMD3(random(), random(), random()) * 0.4 - origin)
            let brute = corners.compactMap { TriangleBVH.distance(from: origin, along: direction, to: $0) }.min()
            let found = tree.firstHit(from: origin, along: direction, skipping: -1, farther: 0)
            #expect(found == brute, "from \(origin) along \(direction)")
            if found != nil { meets += 1 }
        }
        #expect(meets > 250, "aimed into the sphere, nearly every ray meets it: \(meets)")
    }

    // MARK: Overhangs

    @Test func aBoxNeedsNoSupportInAnyDirection() {
        let box = Self.box(x: 0...40, y: 0...20, z: 0...10)
        for up in PrintUp.all {
            #expect(PrintCheck.overhang(of: box, up: up, beyond: 45).area == 0, "up \(up.name): the face on the bed is not an overhang")
        }
    }

    @Test func aLeaningFaceOverhangsBeyondTheLimit() {
        let up = PrintUp(.z)
        let overhang = PrintCheck.overhang(of: Self.trapezoid, up: up, beyond: 45)
        #expect(abs(overhang.area - 214.71e-6) < 1e-8, "two slanted faces of 10 × √(9.5² + 5²) mm, and not the 1 mm foot on the bed: \(overhang)")
        #expect(abs(overhang.height - 0.005) < 1e-9)
        #expect(abs(PrintCheck.overhang(of: Self.trapezoid, up: up, beyond: 60).area - 214.71e-6) < 1e-8, "62° is beyond 60°")
        #expect(PrintCheck.overhang(of: Self.trapezoid, up: up, beyond: 65).area == 0, "62° is within 65°")
    }

    @Test func theRoofOfACavityOverhangs() {
        let overhang = PrintCheck.overhang(of: Self.hollowBox, up: PrintUp(.z), beyond: 45)
        #expect(abs(overhang.area - 999e-6) < 1e-8, "the 37 × 27 mm roof of the cavity, and not the bottom on the bed: \(overhang)")
    }

    @Test func turningAPartOverCanRemoveTheOverhang() throws {
        let report = try PrintCheck.report(of: Self.trapezoid, minWall: 0.0012, overhangAngle: 45)
        #expect(report.orientations.count == 6)
        #expect(report.orientations.first?.up == PrintUp(.z, positive: false), "upside down it stands on its wide top, and it is the lowest of the ways without overhang")
        #expect(report.orientations.first?.area == 0)
        #expect(report.orientations.last?.up == PrintUp(.z), "the right way up is the only one with an overhang")
    }

    // MARK: Report

    @Test func aReportHasTheSurfaceTheThinnestWallAndAllSixWaysUp() throws {
        let report = try PrintCheck.report(of: Self.box(x: 0...40, y: 0...20, z: 0...2), minWall: 0.0012, overhangAngle: 45)
        #expect(abs(report.surface - 1840e-6) < 1e-8, "\(report.surface)")
        #expect(abs(report.walls.thinnest - 0.002) < 1e-7)
        #expect(report.walls.limit == 0.0012)
        #expect(Set(report.orientations.map(\.up)) == Set(PrintUp.all))
        #expect(report.orientations.allSatisfy { $0.area == 0 && $0.angle == 45 })
    }

    @Test func anOpenMeshIsRefused() {
        var open = Self.box(x: 0...40, y: 0...20, z: 0...2)
        open.triangles.removeLast()
        #expect(throws: PrintCheck.Failure.self) { try PrintCheck.report(of: open, minWall: 0.0012, overhangAngle: 45) }
    }

    @Test func aDirectionUpIsNamedByItsAxisAndSign() {
        #expect(PrintUp(.z).name == "+z")
        #expect(PrintUp(.x, positive: false).name == "-x")
        #expect(PrintUp(name: "z") == PrintUp(.z))
        #expect(PrintUp(name: "+Y") == PrintUp(.y))
        #expect(PrintUp(name: " -x ") == PrintUp(.x, positive: false))
        #expect(PrintUp(name: "up") == nil)
        #expect(PrintUp(.y, positive: false).direction == SIMD3(0, -1, 0))
        #expect(PrintUp.all.count == 6)
    }
}
