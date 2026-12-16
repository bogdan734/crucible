import Compression
import Foundation
import Testing

@testable import CrucibleWorld

/// The ground's height from elevation tiles: a Copernicus DEM GeoTIFF read back, tiles stitched at their edges, and the heights of known
/// places (`Validation/refs/known_heights.json`) from the tiles kept in `vendor/dem`.
@Suite struct WorldTerrainTests {
    private let degree = Double.pi / 180

    private static let tiles = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("vendor/dem")

    /// A plane of heights, m: 100 plus 2 a degree north and 3 a degree east.
    private func plane(_ latitude: Double, _ longitude: Double) -> Double { 100 + 2 * latitude + 3 * longitude }

    /// The plane sampled on a tile whose north-west sample is at (`north`, `west`) degrees.
    private func planeTile(north: Double, west: Double, rowStep: Double, columnStep: Double, width: Int, height: Int) -> WorldElevationTile {
        var samples: [Float] = []
        for row in 0..<height {
            for column in 0..<width { samples.append(Float(plane(north - Double(row) * rowStep, west + Double(column) * columnStep))) }
        }
        return WorldElevationTile(north: north, west: west, rowStep: rowStep, columnStep: columnStep, width: width, height: height, samples: samples)
    }

    /// Four 1° tiles of the plane from 49° to 51° N and 30° to 32° E: the northern pair with columns a third of a degree apart, the
    /// southern a half, as the tiles' longitude spacing changes at 50°.
    private func fourTiles() -> WorldTerrain {
        WorldTerrain(tiles: [
            planeTile(north: 51, west: 30, rowStep: 0.25, columnStep: 1.0 / 3, width: 3, height: 4),
            planeTile(north: 51, west: 31, rowStep: 0.25, columnStep: 1.0 / 3, width: 3, height: 4),
            planeTile(north: 50, west: 30, rowStep: 0.25, columnStep: 0.5, width: 2, height: 4),
            planeTile(north: 50, west: 31, rowStep: 0.25, columnStep: 0.5, width: 2, height: 4),
        ])
    }

    @Test func theTilesOfAFolderAreListedByTheirNamesSouthToNorthAndWestToEast() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tiles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in [
            "Copernicus_DSM_COG_10_N50_00_E030_00_DEM.tif", "Copernicus_DSM_COG_10_S17_00_W069_00_DEM.tif", "Copernicus_DSM_COG_10_N46_00_E006_00_DEM.tif",
            "Copernicus_DSM_COG_10_N50_00_E006_00_DEM.tif", "notes.txt", "Copernicus_DSM_COG_10_N50_00_E030_00_DEM.tif.aux.xml",
        ] {
            try Data().write(to: folder.appendingPathComponent(name))
        }
        let corners = WorldTerrain.corners(in: folder).map { "\($0.latitude) \($0.longitude)" }
        #expect(corners == ["-17 -69", "46 6", "50 6", "50 30"], "\(corners)")
        #expect(WorldTerrain.corners(in: folder.appendingPathComponent("not-there")).isEmpty)
    }

    @Test func aCornerIsLabelledAsTheFileNamesWriteIt() {
        #expect(WorldTerrain.label(latitude: 50, longitude: 30) == "N50 E030")
        #expect(WorldTerrain.label(latitude: -17, longitude: -69) == "S17 W069")
        #expect(WorldTerrain.label(latitude: 5, longitude: 6) == "N05 E006")
    }

    @Test func tilesAreStitchedAtTheirEdges() throws {
        // Interpolated straight between samples, the plane comes back anywhere: inside a tile, between its last row and the first of the
        // tile south of it (whose columns lie elsewhere), between its last column and the first of the tile east of it, and in the corner.
        let terrain = fourTiles()
        // On the last row or column of the loaded tiles it needs nothing beyond them.
        for (latitude, longitude) in [(50.6, 30.5), (50.1, 30.5), (50.6, 30.8), (50.1, 30.8), (49.6, 30.9), (50.9, 31.2), (50.0, 31.0), (49.25, 30.5), (49.6, 31.5)] {
            let height = try terrain.height(latitude: latitude * degree, longitude: longitude * degree)
            #expect(abs(height - plane(latitude, longitude)) < 1e-4, "\(latitude)°, \(longitude)°: \(height) m")
        }
        // A tile alone, asked on its last row (50.25° comes back from radians exact): nothing south of it is wanted.
        let alone = WorldTerrain(tiles: [planeTile(north: 51, west: 30, rowStep: 0.25, columnStep: 1.0 / 3, width: 3, height: 4)])
        #expect(abs(try alone.height(latitude: 50.25 * degree, longitude: 30.5 * degree) - plane(50.25, 30.5)) < 1e-4)
        // East of 179° the next tile is at −180°.
        let dateline = WorldTerrain(tiles: [
            WorldElevationTile(north: 1, west: 179, rowStep: 0.5, columnStep: 0.5, width: 2, height: 2, samples: [10, 20, 10, 20]),
            WorldElevationTile(north: 1, west: -180, rowStep: 0.5, columnStep: 0.5, width: 2, height: 2, samples: [40, 0, 40, 0]),
        ])
        #expect(abs(try dateline.height(latitude: 0.75 * degree, longitude: 179.75 * degree) - 30) < 1e-9)
    }

    @Test func aDirectoryOfTilesIsReadByTheirNames() throws {
        // Files named as Copernicus names its tiles are read, other files passed over; a tile whose name says another place is refused.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-terrain-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let tile = geoTIFF(width: 2, height: 2, samples: [1, 2, 3, 4], north: 51, west: 30, scale: (0.5, 0.5))
        try tile.write(to: directory.appendingPathComponent("Copernicus_DSM_COG_10_N50_00_E030_00_DEM.tif"))
        try Data("not a tile".utf8).write(to: directory.appendingPathComponent("readme.txt"))
        #expect(abs(try WorldTerrain(directory: directory).height(latitude: 50.75 * degree, longitude: 30.25 * degree) - 2.5) < 1e-9)
        try tile.write(to: directory.appendingPathComponent("Copernicus_DSM_COG_10_S10_00_W020_00_DEM.tif"))
        #expect(throws: WorldTerrain.Problem.self) { try WorldTerrain(directory: directory) }
    }

    @Test func aMissingTileIsNamed() {
        // Far from any tile, or in the strip whose eastern samples lie in a tile not loaded: the tile wanted is named by its south-west
        // corner.
        let terrain = fourTiles()
        #expect(throws: WorldTerrain.Problem.noTile(latitude: 10, longitude: 10)) { try terrain.height(latitude: 10.5 * degree, longitude: 10.5 * degree) }
        #expect(throws: WorldTerrain.Problem.noTile(latitude: 50, longitude: 32)) { try terrain.height(latitude: 50.5 * degree, longitude: 31.8 * degree) }
    }

    /// A little-endian GeoTIFF as Copernicus DEM writes one: 32-bit floats in 16 by 16 tiles, deflated with the floating-point predictor,
    /// its first sample's centre at (`north`, `west`), `scale` degrees east and north between samples, `bits` per sample.
    private func geoTIFF(width: Int, height: Int, samples: [Float], north: Double, west: Double, scale: (Double, Double), bits: UInt16 = 32) -> Data {
        let side = 16
        var raw = [UInt8]()
        for row in 0..<side {
            // Byte planes, the most significant first, each row differenced byte by byte.
            var planes = [UInt8](repeating: 0, count: side * 4)
            for column in 0..<side where row < height && column < width {
                let bits = samples[row * width + column].bitPattern
                for plane in 0..<4 { planes[plane * side + column] = UInt8(truncatingIfNeeded: bits >> (8 * (3 - plane))) }
            }
            for index in stride(from: planes.count - 1, to: 0, by: -1) { planes[index] = planes[index] &- planes[index - 1] }
            raw += planes
        }
        var deflated = [UInt8](repeating: 0, count: raw.count + 1024)
        let size = compression_encode_buffer(&deflated, deflated.count, raw, raw.count, nil, COMPRESSION_ZLIB)
        let stream = [0x78, 0x9C] + Array(deflated[0..<size]) + [0, 0, 0, 0]
        var data = Data()
        func short(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func long(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func double(_ value: Double) { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        let keys: [UInt16] = [1, 1, 0, 3, 1024, 0, 1, 2, 1025, 0, 1, 2, 2048, 0, 1, 4326]
        // Header, then the directory of 16 entries at 8, its arrays after it, then the tile.
        let directory = 8, arrays = directory + 2 + 16 * 12 + 4
        let (scaleAt, tieAt, keysAt) = (arrays, arrays + 24, arrays + 72)
        let tileAt = keysAt + keys.count * 2
        data.append(contentsOf: [0x49, 0x49])
        short(42)
        long(UInt32(directory))
        short(16)
        let entries: [(UInt16, UInt16, UInt32, UInt32)] = [
            (256, 3, 1, UInt32(width)), (257, 3, 1, UInt32(height)), (258, 3, 1, UInt32(bits)), (259, 3, 1, 8), (262, 3, 1, 1), (277, 3, 1, 1),
            (284, 3, 1, 1), (317, 3, 1, 3), (322, 3, 1, UInt32(side)), (323, 3, 1, UInt32(side)), (324, 4, 1, UInt32(tileAt)),
            (325, 4, 1, UInt32(stream.count)), (339, 3, 1, 3), (33550, 12, 3, UInt32(scaleAt)), (33922, 12, 6, UInt32(tieAt)),
            (34735, 3, UInt32(keys.count), UInt32(keysAt)),
        ]
        for (tag, type, count, value) in entries {
            short(tag)
            short(type)
            long(count)
            if type == 3, count == 1 {
                short(UInt16(value))
                short(0)
            } else {
                long(value)
            }
        }
        long(0)
        for value in [scale.0, scale.1, 0, 0, 0, 0, west, north, 0] { double(value) }
        for key in keys { short(key) }
        data.append(contentsOf: stream)
        return data
    }

    @Test func aGeoTIFFReadsAsWritten() throws {
        // Three by two samples, 1.5″ apart east and 1″ north, the first at 51° N 30° E: the tile gives them back where they were put.
        let samples: [Float] = [130.25, 131.5, -2.75, 4061.5, 0, 372]
        let tile = try WorldElevationTile(geoTIFF: geoTIFF(width: 3, height: 2, samples: samples, north: 51, west: 30, scale: (1.5 / 3600, 1.0 / 3600)))
        #expect(tile.width == 3 && tile.height == 2 && tile.north == 51 && tile.west == 30, "\(tile.width) \(tile.height) \(tile.north) \(tile.west)")
        #expect(abs(tile.columnStep - 1.5 / 3600) < 1e-15 && abs(tile.rowStep - 1.0 / 3600) < 1e-15)
        #expect((0..<2).flatMap { row in (0..<3).map { tile.sample(row: row, column: $0) } } == samples.map(Double.init))
        // Samples of 16 bits are not Copernicus's: refused.
        #expect(throws: WorldTerrain.Problem.self) { try WorldElevationTile(geoTIFF: geoTIFF(width: 3, height: 2, samples: samples, north: 51, west: 30, scale: (1, 1), bits: 16)) }
    }

    private struct Known: Decodable {
        struct Point: Decodable {
            var name: String
            var latitude: Double
            var longitude: Double
            var heightM: Double
        }

        var points: [Point]
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: tiles.path), "the Copernicus DEM tiles are in vendor/dem"))
    func knownPlacesHaveTheirHeights() throws {
        // Kyiv's two airports on their flat fields and the surfaces of Lake Geneva and of Lake Titicaca at 3.8 km: the ground read from
        // the tiles lies within 5 m of the heights published for them, the plan's gate (2 to 4 m below when this was written). Geneva's
        // and La Paz's airports were tried and left out: their runways slope, and the height published is the high end's.
        let url = Self.tiles.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Validation/refs/known_heights.json")
        let known = try JSONDecoder().decode(Known.self, from: Data(contentsOf: url))
        #expect(known.points.count == 4)
        let terrain = try WorldTerrain(directory: Self.tiles)
        for point in known.points {
            let height = try terrain.height(latitude: point.latitude * degree, longitude: point.longitude * degree)
            #expect(abs(height - point.heightM) < 5, "\(point.name): \(height) m against \(point.heightM)")
        }
    }
}
