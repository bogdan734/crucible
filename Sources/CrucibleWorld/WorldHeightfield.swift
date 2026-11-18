import Foundation

/// The ground round a place as a square of heights in the place's own frame, for drawing: east, north and up from the ellipsoid's
/// point under the place. The Earth curves away from that plane, so the ground falls toward the square's edges as it does.
public struct WorldHeightfield: Sendable {
    /// rad: the square's centre.
    public let latitude: Double
    public let longitude: Double
    /// m: the square's side.
    public let span: Double
    /// Cells along a side, a power of two. The heights stand at the cells' corners, (cells + 1)² of them, row by row from the
    /// south-west corner, rows going north and columns east.
    public let cells: Int
    /// m above the plane.
    public let heights: [Float]
    /// The highest point of each cell: level 0 the cells themselves, each next level a quarter as many, the last the whole square.
    /// A ray above a cell's maximum crosses it without touching the ground.
    public let levels: [[Float]]

    public init(terrain: WorldTerrain, latitude: Double, longitude: Double, span: Double, cells: Int) throws(WorldTerrain.Problem) {
        precondition(cells > 0 && cells & (cells - 1) == 0 && span > 0, "a heightfield has a positive span and a power of two of cells")
        let origin = WorldEllipsoid.position(latitude: latitude, longitude: longitude, height: 0)
        let east = SIMD3(-sin(longitude), cos(longitude), 0)
        let north = SIMD3(-sin(latitude) * cos(longitude), -sin(latitude) * sin(longitude), cos(latitude))
        let side = cells + 1, step = span / Double(cells)
        var heights = [Float](repeating: 0, count: side * side)
        for row in 0..<side {
            for column in 0..<side {
                let point = origin + (Double(column) * step - span / 2) * east + (Double(row) * step - span / 2) * north
                // The plane's point stands above the ellipsoid by its curving away; the ground is that much lower in the plane's terms.
                let place = WorldEllipsoid.geodetic(point)
                heights[row * side + column] = Float(try terrain.height(latitude: place.latitude, longitude: place.longitude) - place.height)
            }
        }
        var levels: [[Float]] = [(0..<cells * cells).map { cell in
            let (row, column) = (cell / cells, cell % cells)
            return max(heights[row * side + column], heights[row * side + column + 1], heights[(row + 1) * side + column], heights[(row + 1) * side + column + 1])
        }]
        while levels[levels.count - 1].count > 1 {
            let below = levels[levels.count - 1], wide = Int(Double(below.count).squareRoot()), half = wide / 2
            levels.append((0..<half * half).map { cell in
                let (row, column) = (2 * (cell / half), 2 * (cell % half))
                return max(below[row * wide + column], below[row * wide + column + 1], below[(row + 1) * wide + column], below[(row + 1) * wide + column + 1])
            })
        }
        (self.latitude, self.longitude, self.span, self.cells, self.heights, self.levels) = (latitude, longitude, span, cells, heights, levels)
    }

    /// The ground along a straight line from `east` and `north` m off the centre on the bearing `heading` (rad clockwise from
    /// north): [m along, m up] every `step` m and at `length`; nil when the line leaves the square.
    public func profile(east: Double, north: Double, heading: Double, length: Double, step: Double) -> [[Double]]? {
        var points: [[Double]] = []
        for along in Array(stride(from: 0, to: length, by: step)) + [length] {
            guard let up = height(east: east + along * sin(heading), north: north + along * cos(heading)) else { return nil }
            points.append([along, up])
        }
        return points
    }

    /// m above the plane at `east` and `north` m from the centre, straight between the four heights round it; nil off the square.
    public func height(east: Double, north: Double) -> Double? {
        let step = span / Double(cells), (u, v) = ((east + span / 2) / step, (north + span / 2) / step)
        guard u >= 0, v >= 0, u <= Double(cells), v <= Double(cells) else { return nil }
        let (column, row) = (min(Int(u), cells - 1), min(Int(v), cells - 1)), (across, along) = (u - Double(column), v - Double(row)), side = cells + 1
        func at(_ r: Int, _ c: Int) -> Double { Double(heights[r * side + c]) }
        let south = at(row, column) + (at(row, column + 1) - at(row, column)) * across
        let northern = at(row + 1, column) + (at(row + 1, column + 1) - at(row + 1, column)) * across
        return south + (northern - south) * along
    }
}
