import Foundation

/// The ground's height over the Earth from elevation tiles of 1° by 1°, each known by its south-west corner, as Copernicus DEM GLO-30 gives
/// them: interpolated straight between the samples along a row, then between rows. A row past a tile's last is the first of the tile
/// south of it, whose columns may lie elsewhere, and a column past its last the first of the tile east of it, so tiles join without a seam.
public struct WorldTerrain: Sendable {
    public enum Problem: Error, Equatable, Sendable {
        /// No tile loaded whose south-west corner is at these degrees.
        case noTile(latitude: Int, longitude: Int)
        /// A tile's file that cannot be read, and why.
        case file(String)
    }

    struct Corner: Hashable, Sendable {
        let latitude: Int
        let longitude: Int
    }

    let tiles: [Corner: WorldElevationTile]

    /// Each tile under the corner its first row's latitude lies a degree north of.
    public init(tiles: [WorldElevationTile]) {
        self.tiles = Dictionary(tiles.map { (Corner(latitude: Int($0.north.rounded()) - 1, longitude: Int($0.west.rounded())), $0) }) { first, _ in first }
    }

    /// Every Copernicus DEM tile in `directory`, named `Copernicus_DSM_COG_10_N50_00_E030_00_DEM.tif` by its south-west corner.
    public init(directory: URL) throws(Problem) {
        let names: [String]
        do { names = try FileManager.default.contentsOfDirectory(atPath: directory.path) } catch { throw .file("\(directory.path): \(error)") }
        var tiles: [WorldElevationTile] = []
        for name in names.sorted() {
            guard let corner = Self.corner(named: name) else { continue }
            let data: Data
            do { data = try Data(contentsOf: directory.appendingPathComponent(name)) } catch { throw .file("\(name): \(error)") }
            let tile = try WorldElevationTile(geoTIFF: data)
            guard Int(tile.north.rounded()) - 1 == corner.latitude, Int(tile.west.rounded()) == corner.longitude else {
                throw .file("\(name) lies at \(tile.north)° N, \(tile.west)° E, not where its name says")
            }
            tiles.append(tile)
        }
        self.init(tiles: tiles)
    }

    /// The south-west corner a Copernicus DEM tile's file name gives, as in `Copernicus_DSM_COG_10_N50_00_E030_00_DEM.tif`.
    static func corner(named name: String) -> Corner? {
        let (head, tail) = ("Copernicus_DSM_COG_10_", "_DEM.tif")
        guard name.hasPrefix(head), name.hasSuffix(tail) else { return nil }
        let parts = name.dropFirst(head.count).dropLast(tail.count).split(separator: "_")
        guard parts.count == 4, parts[1] == "00", parts[3] == "00", let north = parts[0].first, let east = parts[2].first, "NS".contains(north),
            "EW".contains(east), let latitude = Int(parts[0].dropFirst()), let longitude = Int(parts[2].dropFirst())
        else { return nil }
        return Corner(latitude: north == "N" ? latitude : -latitude, longitude: east == "E" ? longitude : -longitude)
    }

    /// The south-west corners of the tiles `directory` holds by their file names, south to north and west to east; none when the folder
    /// cannot be read.
    public static func corners(in directory: URL) -> [(latitude: Int, longitude: Int)] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.compactMap(corner(named:)).sorted { ($0.latitude, $0.longitude) < ($1.latitude, $1.longitude) }.map { ($0.latitude, $0.longitude) }
    }

    /// A tile's corner as the file names write it: `N50 E030`, `S17 W069`.
    public static func label(latitude: Int, longitude: Int) -> String {
        func padded(_ value: Int, _ width: Int) -> String {
            let digits = String(abs(value))
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        return "\(latitude < 0 ? "S" : "N")\(padded(latitude, 2)) \(longitude < 0 ? "W" : "E")\(padded(longitude, 3))"
    }

    /// m above the geoid at geodetic `latitude` and `longitude`, rad.
    public func height(latitude: Double, longitude: Double) throws(Problem) -> Double {
        let (north, east) = (latitude * 180 / .pi, longitude * 180 / .pi)
        let corner = Corner(latitude: Int(floor(north)), longitude: Int(floor(east)))
        guard let tile = tiles[corner] else { throw .noTile(latitude: corner.latitude, longitude: corner.longitude) }
        let place = (tile.north - north) / tile.rowStep
        let row = Int(floor(place)), share = place - Double(row)
        let upper = try along(corner, tile, row: row, longitude: east)
        guard share > 0 else { return upper }
        return upper + share * (try along(corner, tile, row: row + 1, longitude: east) - upper)
    }

    /// m along the tile's row at `longitude`, degrees; a row past its last is the first of the tile south of it.
    private func along(_ corner: Corner, _ tile: WorldElevationTile, row: Int, longitude: Double) throws(Problem) -> Double {
        if row >= tile.height {
            let south = Corner(latitude: corner.latitude - 1, longitude: corner.longitude)
            guard let next = tiles[south] else { throw .noTile(latitude: south.latitude, longitude: south.longitude) }
            return try along(south, next, row: row - tile.height, longitude: longitude)
        }
        let place = (longitude - tile.west) / tile.columnStep
        let column = Int(floor(place)), share = place - Double(column)
        let left = tile.sample(row: row, column: column)
        guard share > 0 else { return left }
        guard column + 1 >= tile.width else { return left + share * (tile.sample(row: row, column: column + 1) - left) }
        let east = Corner(latitude: corner.latitude, longitude: corner.longitude == 179 ? -180 : corner.longitude + 1)
        guard let next = tiles[east] else { throw .noTile(latitude: east.latitude, longitude: east.longitude) }
        return left + share * (next.sample(row: row, column: column + 1 - tile.width) - left)
    }
}
