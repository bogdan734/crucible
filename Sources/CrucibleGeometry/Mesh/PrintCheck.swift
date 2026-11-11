import Foundation
import simd

/// Which way is up while a part prints. The face that lies on the bed is the one that looks the other way.
public struct PrintUp: Hashable, Sendable {
    public let axis: WorldAxis
    public let positive: Bool

    public init(_ axis: WorldAxis, positive: Bool = true) {
        self.axis = axis
        self.positive = positive
    }

    /// "z", "+z" or "-x", in either case.
    public init?(name: String) {
        var text = name.trimmingCharacters(in: .whitespaces).lowercased()
        var positive = true
        if let sign = text.first, sign == "+" || sign == "-" {
            positive = sign == "+"
            text.removeFirst()
        }
        guard let axis = WorldAxis.allCases.first(where: { $0.letter.lowercased() == text }) else { return nil }
        self.init(axis, positive: positive)
    }

    public var name: String { (positive ? "+" : "-") + axis.letter.lowercased() }
    public var direction: SIMD3<Double> { positive ? axis.direction : -axis.direction }

    public static let all: [PrintUp] = WorldAxis.allCases.flatMap { [PrintUp($0), PrintUp($0, positive: false)] }
}

/// What a 3D printer would trouble over in a closed mesh in metres: walls thinner than it can lay down, and faces that lean out
/// over nothing. The wall under a face is measured as print add-ons for Blender do it: a ray from the face inward, to the first
/// surface it meets. The limits come from the caller; they differ with nozzle, material and cooling.
public enum PrintCheck {
    /// Where a check starts when nobody names a printer: a wall of three passes of a 0.4 mm nozzle, in metres, and the angle of the
    /// "45 degree rule", in degrees. Starting points, not the limits of any one printer.
    public static let usualMinWall = 0.0012
    public static let usualOverhang = 45.0

    public struct Walls: Sendable, Equatable {
        /// The thickness under which a wall counts as thin, metres.
        public var limit: Double
        /// The thinnest wall any ray measured, metres; infinite when no ray could be measured.
        public var thinnest: Double
        /// Where on the surface the ray of the thinnest wall began, metres.
        public var at: SIMD3<Double>
        /// The area, metres², of faces standing on walls thinner than `limit`; a face counts by the share of its rays that are.
        public var thinArea: Double
    }

    public struct Overhang: Sendable, Equatable {
        public var up: PrintUp
        /// Degrees from the vertical beyond which a face leans too far out, as asked.
        public var angle: Double
        /// The area, metres², of faces that lean beyond `angle` over nothing: not those lying flat on the bed.
        public var area: Double
        /// How tall the part stands this way up, metres.
        public var height: Double
    }

    public struct Report: Sendable, Equatable {
        /// The area of the whole surface, metres².
        public var surface: Double
        public var walls: Walls
        /// Every way up, the one with the least overhanging area first; of equal areas the lower one.
        public var orientations: [Overhang]
    }

    public enum Failure: Error, Equatable, CustomStringConvertible {
        case notClosed(openEdges: Int, sharedEdges: Int)

        public var description: String {
            switch self {
            case .notClosed(let open, let shared):
                "the mesh is not closed (\(open) open edges, \(shared) edges shared by more than two faces): inside and outside are not defined"
            }
        }
    }

    /// Rays from each face: its middle and three points near its corners, so that a wall which thins out under a big face is seen.
    private static let samples: [SIMD3<Double>] = [[1.0 / 3, 1.0 / 3, 1.0 / 3], [0.8, 0.1, 0.1], [0.1, 0.8, 0.1], [0.1, 0.1, 0.8]]

    public static func walls(of mesh: TriangleMesh, below limit: Double) -> Walls {
        walls(in: corners(of: mesh), below: limit)
    }

    public static func overhang(of mesh: TriangleMesh, up: PrintUp, beyond degrees: Double) -> Overhang {
        overhang(in: corners(of: mesh), up: up, beyond: degrees)
    }

    /// The whole check; a mesh that is not closed has no inside, so it is refused.
    public static func report(of mesh: TriangleMesh, minWall: Double, overhangAngle: Double) throws(Failure) -> Report {
        let shape = mesh.report()
        guard shape.isClosed else { throw .notClosed(openEdges: shape.openEdges, sharedEdges: shape.nonManifoldEdges) }
        let faces = corners(of: mesh)
        let ways = PrintUp.all.map { overhang(in: faces, up: $0, beyond: overhangAngle) }
            .sorted { (($0.area / 1e-9).rounded(), $0.height) < (($1.area / 1e-9).rounded(), $1.height) }
        return Report(
            surface: faces.reduce(0) { $0 + facing($1).area }, walls: walls(in: faces, below: minWall), orientations: ways)
    }

    private static func corners(of mesh: TriangleMesh) -> [TriangleBVH.Corners] {
        mesh.triangles.compactMap { t in
            let face = (SIMD3<Double>(mesh.vertices[Int(t.x)]), SIMD3<Double>(mesh.vertices[Int(t.y)]), SIMD3<Double>(mesh.vertices[Int(t.z)]))
            return simd_length(simd_cross(face.1 - face.0, face.2 - face.0)) > 1e-18 ? face : nil
        }
    }

    /// The unit normal of a face, as its corners wind round it, and its area.
    private static func facing(_ face: TriangleBVH.Corners) -> (normal: SIMD3<Double>, area: Double) {
        let cross = simd_cross(face.1 - face.0, face.2 - face.0)
        let twice = simd_length(cross)
        return (cross / twice, twice / 2)
    }

    private static func walls(in faces: [TriangleBVH.Corners], below limit: Double) -> Walls {
        let tree = TriangleBVH(faces)
        var low = SIMD3<Double>(repeating: .infinity)
        var high = -low
        for face in faces {
            low = simd_min(low, simd_min(face.0, simd_min(face.1, face.2)))
            high = simd_max(high, simd_max(face.0, simd_max(face.1, face.2)))
        }
        // A ray that starts on a face meets the faces around it in the plane it starts in; a hit nearer than this is that.
        let nearest = 1e-7 * simd_length(high - low)
        var thinnest = Double.infinity
        var at = SIMD3<Double>.zero
        var thinArea = 0.0
        for (index, face) in faces.enumerated() {
            let (normal, area) = facing(face)
            var thin = 0
            for weights in samples {
                let start = weights.x * face.0 + weights.y * face.1 + weights.z * face.2
                guard let wall = tree.firstHit(from: start, along: -normal, skipping: index, farther: nearest) else { continue }
                if wall < thinnest {
                    thinnest = wall
                    at = start
                }
                if wall < limit { thin += 1 }
            }
            thinArea += area * Double(thin) / Double(samples.count)
        }
        return Walls(limit: limit, thinnest: thinnest, at: at, thinArea: thinArea)
    }

    private static func overhang(in faces: [TriangleBVH.Corners], up: PrintUp, beyond degrees: Double) -> Overhang {
        let direction = up.direction
        var low = Double.infinity
        var high = -Double.infinity
        for face in faces {
            for corner in [face.0, face.1, face.2] {
                let height = simd_dot(corner, direction)
                low = Swift.min(low, height)
                high = Swift.max(high, height)
            }
        }
        let bed = low + 1e-4 * (high - low)
        let steepest = sin(degrees * .pi / 180)
        var area = 0.0
        for face in faces {
            let (normal, size) = facing(face)
            let down = -simd_dot(normal, direction)
            guard down > steepest else { continue }
            // Flat, at the lowest level: that face stands on the bed, and nothing is under it to hold up.
            if down > 1 - 1e-6, simd_dot((face.0 + face.1 + face.2) / 3, direction) <= bed { continue }
            area += size
        }
        return Overhang(up: up, angle: degrees, area: area, height: high - low)
    }
}
