import Foundation
import Testing

@testable import CrucibleWorld

/// The ground round a place as a square of heights in the place's frame: what the terrain says, less the Earth's curving away, and
/// the pyramid of maxima a ray walks.
@Suite struct WorldHeightfieldTests {
    private let degree = Double.pi / 180

    /// A tile of 1° by 1° south-east of 51° N 30° E, 120 samples a side, heights by row (counted south from 51°) and column.
    private func terrain(_ height: (Int, Int) -> Float) -> WorldTerrain {
        let side = 120, step = 1.0 / Double(side)
        let samples = (0..<side * side).map { height($0 / side, $0 % side) }
        return WorldTerrain(tiles: [WorldElevationTile(north: 51, west: 30, rowStep: step, columnStep: step, width: side, height: side, samples: samples)])
    }

    /// The radii of curvature at `latitude`: along the meridian and across it.
    private func radii(_ latitude: Double) -> (meridian: Double, across: Double) {
        let (a, e2, sine) = (WorldEllipsoid.semiMajorAxis, WorldEllipsoid.eccentricitySquared, sin(latitude))
        let w = 1 - e2 * sine * sine
        return (a * (1 - e2) / (w * w.squareRoot()), a / w.squareRoot())
    }

    @Test func flatGroundFallsAwayAsTheEarthCurves() throws {
        // 100 m everywhere: the centre at 100, the middle of each edge 5 km out lower by d²/2R, R the radius of curvature that way.
        let field = try WorldHeightfield(terrain: terrain { _, _ in 100 }, latitude: 50.5 * degree, longitude: 30.5 * degree, span: 10_000, cells: 16)
        let (meridian, across) = radii(50.5 * degree)
        #expect(abs(field.heights.count - 17 * 17) == 0 && abs(Double(field.heights[8 * 17 + 8]) - 100) < 1e-4)
        let east = try #require(field.height(east: 5000, north: 0)), north = try #require(field.height(east: 0, north: 5000))
        #expect(abs(east - (100 - 5000 * 5000 / (2 * across))) < 2e-3, "\(east)")
        #expect(abs(north - (100 - 5000 * 5000 / (2 * meridian))) < 2e-3, "\(north)")
        #expect(field.height(east: 5001, north: 0) == nil && field.height(east: -5001, north: 0) == nil)
        #expect(field.height(east: 0, north: 5001) == nil && field.height(east: 0, north: -5001) == nil)
    }

    @Test func aSlopeIsReadAsTheTerrainHasIt() throws {
        // Rising 0.5 m a row southward, 60 m a degree: 4 km north of the centre the ground is lower by 60 m a degree of the latitude
        // gained, 4/M rad, and by the curve.
        let ground = terrain { row, _ in 50 + 0.5 * Float(row) }
        let field = try WorldHeightfield(terrain: ground, latitude: 50.5 * degree, longitude: 30.5 * degree, span: 8000, cells: 32)
        let centre = try ground.height(latitude: 50.5 * degree, longitude: 30.5 * degree)
        let meridian = radii(50.5 * degree).meridian
        #expect(abs(try #require(field.height(east: 0, north: 0)) - centre) < 1e-4)
        let expected = centre - 60 * (4000 / meridian) / degree - 4000 * 4000 / (2 * meridian)
        #expect(abs(try #require(field.height(east: 0, north: 4000)) - expected) < 1e-2)
        // Between the corners it is straight: a quarter of the way across a cell, a quarter of the rise.
        let step = 8000.0 / 32, (low, high) = (try #require(field.height(east: 0, north: 0)), try #require(field.height(east: 0, north: step)))
        #expect(abs(try #require(field.height(east: 0, north: step / 4)) - (low + (high - low) / 4)) < 1e-9)
    }

    @Test func aProfileFollowsTheGroundAlongAHeading() throws {
        // On the slope, from the centre: northward every 500 m for 3 km the heights the square has there, eastward likewise; a line
        // that leaves the square has no profile.
        let field = try WorldHeightfield(terrain: terrain { row, _ in 50 + 0.5 * Float(row) }, latitude: 50.5 * degree, longitude: 30.5 * degree, span: 8000, cells: 32)
        let north = try #require(field.profile(east: 0, north: 0, heading: 0, length: 3000, step: 500))
        #expect(north.map { $0[0] } == [0, 500, 1000, 1500, 2000, 2500, 3000])
        for point in north { #expect(abs(point[1] - (try #require(field.height(east: 0, north: point[0])))) < 1e-9) }
        let east = try #require(field.profile(east: 100, north: -200, heading: .pi / 2, length: 1000, step: 400))
        #expect(east.map { $0[0] } == [0, 400, 800, 1000])
        for point in east { #expect(abs(point[1] - (try #require(field.height(east: 100 + point[0], north: -200)))) < 1e-6) }
        #expect(field.profile(east: 0, north: 0, heading: 0, length: 5000, step: 500) == nil)
    }

    @Test func thePyramidHoldsEachCellsHighestPoint() throws {
        // Rough ground: level 0 is the highest of each cell's four corners, each next level the highest of four below, the last the
        // highest of all.
        let field = try WorldHeightfield(
            terrain: terrain { row, column in Float((row * 37 + column * 101) % 53) }, latitude: 50.5 * degree, longitude: 30.5 * degree, span: 6000, cells: 8)
        #expect(field.levels.map(\.count) == [64, 16, 4, 1])
        let side = 9
        for cell in 0..<64 {
            let (row, column) = (cell / 8, cell % 8)
            let corners = [field.heights[row * side + column], field.heights[row * side + column + 1], field.heights[(row + 1) * side + column], field.heights[(row + 1) * side + column + 1]]
            #expect(field.levels[0][cell] == corners.max())
        }
        for level in 1..<field.levels.count {
            let wide = 8 >> (level - 1), half = wide / 2
            for cell in 0..<half * half {
                let (row, column) = (2 * (cell / half), 2 * (cell % half)), below = field.levels[level - 1]
                #expect(field.levels[level][cell] == [below[row * wide + column], below[row * wide + column + 1], below[(row + 1) * wide + column], below[(row + 1) * wide + column + 1]].max())
            }
        }
        #expect(field.levels.last == [try #require(field.heights.max())])
    }

    @Test func groundBeyondTheTilesIsSaid() {
        // A square reaching north of 51°, where no tile is loaded.
        #expect(throws: WorldTerrain.Problem.noTile(latitude: 51, longitude: 30)) {
            try WorldHeightfield(terrain: terrain { _, _ in 0 }, latitude: 50.99 * degree, longitude: 30.5 * degree, span: 10_000, cells: 4)
        }
    }
}
