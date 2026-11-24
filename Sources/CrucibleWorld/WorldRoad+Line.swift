import Foundation
import simd

extension WorldRoad {
    /// The line a driver takes down this closed road: the path that bends least while no point of it lies more than `reach` m from the
    /// road's middle there, the middle sampled as many times as `step` m go into the road, evenly (a point for each point of `heights`,
    /// whose spacing it matches to within a step over the lap; `reach` 0 is the middle itself). It cuts the corners the road's width
    /// allows and gives up the wobbles of a middle drawn by hand.
    public func line(step: Double, reach: Double) throws -> WorldLine {
        guard isClosed else { throw Problem.loop("a line is drawn down a closed road") }
        let count = Int((length / step).rounded(.down))
        guard count >= 8 else { throw Problem.loop("a road of \(count) points is too short to draw a line down") }
        var spots: [SIMD3<Double>] = []
        for index in 0..<count {
            let here = try place(at: Double(index) * length / Double(count))
            spots.append(WorldEllipsoid.position(latitude: here.latitude, longitude: here.longitude, height: 0))
        }
        // The plane that touches the ground at the first point: the middle in metres east and north of it.
        let start = WorldEllipsoid.geodetic(spots[0])
        let (sinLat, cosLat, sinLon, cosLon) = (sin(start.latitude), cos(start.latitude), sin(start.longitude), cos(start.longitude))
        let east = SIMD3(-sinLon, cosLon, 0), north = SIMD3(-sinLat * cosLon, -sinLat * sinLon, cosLat)
        let middle = spots.map { SIMD2(simd_dot($0 - spots[0], east), simd_dot($0 - spots[0], north)) }
        let normal = LineOffsets.normals(of: middle), offsets = LineOffsets.solve(middle: middle, reach: reach)
        let path = (0..<count).map { middle[$0] + normal[$0] * offsets[$0] }
        return WorldLine(
            lengths: (0..<count).map { simd_distance(path[$0], path[($0 + 1) % count]) },
            curvatures: (0..<count).map { abs(LineOffsets.curvature(path[($0 + count - 1) % count], path[$0], path[($0 + 1) % count])) })
    }
}
