import Foundation

/// A wedge of 5° of a space of revolution, for blockMesh: the space lies between an inner and an outer radius given at stations along
/// the axis, and gets one column of cells between each two stations. Where the inner radius is nought the column's inner edge is on
/// the axis; where it is not, its inner face is a body's surface. The cells of column i, from the inside out, are i · radialCells on.
struct FoamAxialMesh {
    /// Half the wedge's angle, rad.
    static let half = 2.5 * Double.pi / 180

    let stations: [Double]
    let inner: [Double]
    let outer: [Double]
    let radialCells: Int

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
            return "hex (\(here.innerFront) \(there.innerFront) \(there.outerFront) \(here.outerFront) \(here.innerBack) \(there.innerBack) \(there.outerBack) \(here.outerBack)) (1 \(radialCells) 1) simpleGrading (1 1 1)"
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
