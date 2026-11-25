import CrucibleGas
import Foundation

/// A wedge of 5° of a space of revolution, for blockMesh: the space lies between an inner and an outer radius given at stations along
/// the axis, and gets one column of cells between each two stations. Where the inner radius is nought the column's inner edge is on
/// the axis; where it is not, its inner face is a body's surface. The cells of column i, from the inside out, are i · radialCells on.
struct FoamAxialMesh {
    /// Cells from the axis out in two bands: `near` cells all alike up to `band`, then `far` cells that grow to `reach`, the first of
    /// them as wide as the near ones. No far cells, and the near ones reach all the way.
    struct Radial: Equatable {
        let band: Double
        let near: Int
        let reach: Double
        let far: Int

        var cells: Int { near + far }

        /// How many times each far cell is wider than the one inside it.
        var ratio: Double {
            let steps = (reach - band) / (band / Double(near))
            return GasDynamics.root(between: 1, and: 4) { growth in (pow(growth, Double(far)) - 1) / (growth - 1) < steps }
        }

        /// blockMesh's grading for the two bands: each its share of the radius, its cells, and its last cell over its first.
        var grading: String {
            guard far > 0 else { return "1" }
            return String(format: "((%.12g %d 1) (%.12g %d %.12g))", band / reach, near, 1 - band / reach, far, pow(ratio, Double(far - 1)))
        }

        /// The radii of the cells' faces, from the axis to the reach.
        var faces: [Double] {
            let step = (far > 0 ? band : reach) / Double(near), growth = far > 0 ? ratio : 1
            var faces = (0...near).map { Double($0) * step }
            for cell in 0..<far { faces.append(faces[faces.count - 1] + step * pow(growth, Double(cell))) }
            return faces
        }
    }

    /// Half the wedge's angle, rad; and how many wedges make the circle.
    static let half = 2.5 * Double.pi / 180
    static let sector = 72.0

    let stations: [Double]
    let inner: [Double]
    let outer: [Double]
    let radialCells: Int
    /// blockMesh's grading of each column's cells from the inside out: 1 for cells all alike.
    var radialGrading = "1"

    /// Points from `start` toward `end`: the first a step of `first` away, each next step `ratio` times the one before, the last
    /// point on `end` itself.
    static func stretched(from start: Double, first: Double, ratio: Double, to end: Double) -> [Double] {
        let toward = end > start ? 1.0 : -1.0
        var (points, place, step) = ([Double](), start, first)
        while (end - place) * toward > 1.5 * step {
            place += toward * step
            points.append(place)
            step *= ratio
        }
        return points + [end]
    }

    /// topoSet's actions for a zone of cells `name` on the axis between `from` and `to` out to `radius`, and the zone of faces
    /// `name`Faces at its `from` end, within `slack` of it.
    static func zone(_ name: String, from: Double, to: Double, radius: Double, slack: Double) -> String {
        String(format: """
            { name %1$@; type cellSet; action new; source cylinderToCell; p1 (%2$.12g 0 0); p2 (%3$.12g 0 0); radius %4$.12g; }
            { name %1$@; type cellZoneSet; action new; source setToCellZone; set %1$@; }
            { name %1$@Faces; type faceSet; action new; source cylinderToFace; p1 (%5$.12g 0 0); p2 (%6$.12g 0 0); radius %4$.12g; }
            { name %1$@Faces; type faceZoneSet; action new; source setToFaceZone; faceSet %1$@Faces; }
            """, name, from, to, radius, from - slack, from + slack)
    }

    var columns: Int { stations.count - 1 }

    /// Each station's points: its inner one on the wedge's two faces (one point where it is on the axis) and its outer one on both.
    private var corners: [(innerFront: Int, innerBack: Int, outerFront: Int, outerBack: Int)] {
        var next = 0
        return inner.map { radius in
            defer { next += radius > 0 ? 4 : 3 }
            return radius > 0 ? (next, next + 1, next + 2, next + 3) : (next, next, next + 1, next + 2)
        }
    }

    var vertices: String {
        func point(_ x: Double, _ radius: Double, _ side: Double) -> String {
            String(format: "(%.12g %.12g %.12g)", x, radius * cos(Self.half), side * radius * sin(Self.half))
        }
        return stations.indices.map { station in
            let (x, within) = (stations[station], inner[station])
            let inside = within > 0 ? "\(point(x, within, -1)) \(point(x, within, 1))" : String(format: "(%.12g 0 0)", x)
            return "\(inside) \(point(x, outer[station], -1)) \(point(x, outer[station], 1))"
        }.joined(separator: "\n")
    }

    var blocks: String {
        let corners = corners
        return (0..<columns).map { column in
            let (here, there) = (corners[column], corners[column + 1])
            return "hex (\(here.innerFront) \(there.innerFront) \(there.outerFront) \(here.outerFront) \(here.innerBack) \(there.innerBack) \(there.outerBack) \(here.outerBack)) (1 \(radialCells) 1) simpleGrading (1 \(radialGrading) 1)"
        }.joined(separator: "\n")
    }

    /// The faces of the first and the last station.
    var inlet: String { corners.first.map { "(\($0.innerFront) \($0.innerBack) \($0.outerBack) \($0.outerFront))" } ?? "" }
    var outlet: String { corners.last.map { "(\($0.innerFront) \($0.outerFront) \($0.outerBack) \($0.innerBack))" } ?? "" }

    /// The columns' outer faces; their inner faces on a body; their inner edges on the axis; and the wedge's two faces.
    var outerFaces: String { faces { here, there in "(\(here.outerFront) \(here.outerBack) \(there.outerBack) \(there.outerFront))" } }
    var bodyFaces: String { faces(where: { $0 > 0 || $1 > 0 }) { here, there in "(\(here.innerFront) \(there.innerFront) \(there.innerBack) \(here.innerBack))" } }
    var axisFaces: String { faces(where: { $0 == 0 && $1 == 0 }) { here, there in "(\(here.innerFront) \(there.innerFront) \(there.innerBack) \(here.innerBack))" } }
    var front: String { faces { here, there in "(\(here.innerFront) \(here.outerFront) \(there.outerFront) \(there.innerFront))" } }
    var back: String { faces { here, there in "(\(here.innerBack) \(there.innerBack) \(there.outerBack) \(here.outerBack))" } }

    private typealias Corners = (innerFront: Int, innerBack: Int, outerFront: Int, outerBack: Int)

    private func faces(where keep: (Double, Double) -> Bool = { _, _ in true }, _ face: (Corners, Corners) -> String) -> String {
        let corners = corners
        return (0..<columns).filter { keep(inner[$0], inner[$0 + 1]) }.map { face(corners[$0], corners[$0 + 1]) }.joined(separator: " ")
    }
}
