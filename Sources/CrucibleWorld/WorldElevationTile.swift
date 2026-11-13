import Compression
import Foundation

/// A tile of the ground's heights, m above the EGM2008 geoid as Copernicus DEM gives them: samples on rows of latitude from north to south
/// and columns of longitude from west to east, the first at (`north`, `west`) degrees, `rowStep` and `columnStep` degrees apart.
public struct WorldElevationTile: Sendable {
    public let north: Double
    public let west: Double
    public let rowStep: Double
    public let columnStep: Double
    public let width: Int
    public let height: Int
    /// Row by row from the north.
    let samples: [Float]

    public init(north: Double, west: Double, rowStep: Double, columnStep: Double, width: Int, height: Int, samples: [Float]) {
        self.north = north
        self.west = west
        self.rowStep = rowStep
        self.columnStep = columnStep
        self.width = width
        self.height = height
        self.samples = samples
    }

    /// m at a sample.
    public func sample(row: Int, column: Int) -> Double { Double(samples[row * width + column]) }

    /// A Copernicus DEM tile as its Cloud Optimized GeoTIFF holds it: little-endian, its full-resolution image first, 32-bit floats in
    /// square tiles deflated with no predictor or the floating-point one, placed by a tie point and a pixel scale on geographic WGS 84,
    /// each sample a point or the middle of an area.
    public init(geoTIFF data: Data) throws(WorldTerrain.Problem) {
        let bytes = [UInt8](data)
        func refuse(_ reason: String) -> WorldTerrain.Problem { .file(reason) }
        func short(_ at: Int) throws(WorldTerrain.Problem) -> Int {
            guard at >= 0, at + 2 <= bytes.count else { throw refuse("ends inside a field at \(at)") }
            return Int(bytes[at]) | Int(bytes[at + 1]) << 8
        }
        func long(_ at: Int) throws(WorldTerrain.Problem) -> Int {
            guard at >= 0, at + 4 <= bytes.count else { throw refuse("ends inside a field at \(at)") }
            return (0..<4).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) }
        }
        func double(_ at: Int) throws(WorldTerrain.Problem) -> Double {
            guard at >= 0, at + 8 <= bytes.count else { throw refuse("ends inside a field at \(at)") }
            return Double(bitPattern: (0..<8).reduce(UInt64(0)) { $0 | UInt64(bytes[at + $1]) << (8 * UInt64($1)) })
        }
        guard bytes.count >= 8, bytes[0] == 0x49, bytes[1] == 0x49, try short(2) == 42 else { throw refuse("not a little-endian TIFF") }
        // The first directory's entries: tag → its values as numbers.
        let directory = try long(4)
        var tags: [Int: [Double]] = [:]
        for entry in 0..<(try short(directory)) {
            let at = directory + 2 + 12 * entry
            let (tag, type, count) = (try short(at), try short(at + 2), try long(at + 4))
            let size: Int
            switch type {
            case 3: size = 2
            case 4: size = 4
            case 12: size = 8
            default: continue
            }
            let start = size * count <= 4 ? at + 8 : try long(at + 8)
            var values: [Double] = []
            for index in 0..<count {
                switch type {
                case 3: values.append(Double(try short(start + 2 * index)))
                case 4: values.append(Double(try long(start + 4 * index)))
                default: values.append(try double(start + 8 * index))
                }
            }
            tags[tag] = values
        }
        func one(_ tag: Int) throws(WorldTerrain.Problem) -> Int {
            guard let value = tags[tag]?.first else { throw refuse("no tag \(tag)") }
            return Int(value)
        }
        let (width, height, tileWidth, tileHeight) = (try one(256), try one(257), try one(322), try one(323))
        guard try one(258) == 32, (tags[339]?.first ?? 1) == 3, (tags[277]?.first ?? 1) == 1 else { throw refuse("samples are not single 32-bit floats") }
        guard try one(259) == 8 else { throw refuse("compression \(try one(259)) is not deflate") }
        let predictor = Int(tags[317]?.first ?? 1)
        guard predictor == 1 || predictor == 3 else { throw refuse("predictor \(predictor) is neither none nor floating point") }
        guard let offsets = tags[324], let counts = tags[325], let scale = tags[33550], let tie = tags[33922], scale.count >= 2, tie.count >= 6,
            tie[0] == 0, tie[1] == 0, width > 0, height > 0, tileWidth > 0, tileHeight > 0
        else { throw refuse("no tiles or no placing on the Earth") }
        let across = (width + tileWidth - 1) / tileWidth, down = (height + tileHeight - 1) / tileHeight
        guard offsets.count == across * down, counts.count == offsets.count else { throw refuse("\(offsets.count) tiles where \(across * down) are needed") }
        // GeoKey 1025, the raster's type: 2 is a sample at a point; 1, or none, a sample over the area whose corner the tie point is.
        let keys = tags[34735] ?? []
        let isPoint = stride(from: 4, to: keys.count - 3, by: 4).contains { keys[$0] == 1025 && keys[$0 + 3] == 2 }
        var samples = [Float](repeating: 0, count: width * height)
        let rowBytes = tileWidth * 4
        var plain = [UInt8](repeating: 0, count: rowBytes * tileHeight)
        for index in 0..<offsets.count {
            let (start, length) = (Int(offsets[index]), Int(counts[index]))
            guard start >= 0, length > 2, start + length <= bytes.count else { throw refuse("tile \(index) lies outside the file") }
            // A zlib stream: two bytes of header, then raw deflate.
            let written = bytes.withUnsafeBufferPointer { source in
                compression_decode_buffer(&plain, plain.count, source.baseAddress! + start + 2, length - 2, nil, COMPRESSION_ZLIB)
            }
            guard written == plain.count else { throw refuse("tile \(index) inflates to \(written) bytes, not \(plain.count)") }
            let (tileRow, tileColumn) = (index / across, index % across)
            plain.withUnsafeMutableBufferPointer { line in
                for row in 0..<tileHeight where tileRow * tileHeight + row < height {
                    let base = row * rowBytes
                    // The floating-point predictor: the row's bytes differenced one after another, each float's bytes in planes, the
                    // most significant plane first.
                    if predictor == 3 {
                        for at in (base + 1)..<(base + rowBytes) { line[at] = line[at] &+ line[at - 1] }
                    }
                    for column in 0..<tileWidth where tileColumn * tileWidth + column < width {
                        let bits: UInt32 =
                            predictor == 3
                            ? UInt32(line[base + column]) << 24 | UInt32(line[base + tileWidth + column]) << 16
                                | UInt32(line[base + 2 * tileWidth + column]) << 8 | UInt32(line[base + 3 * tileWidth + column])
                            : UInt32(line[base + 4 * column]) | UInt32(line[base + 4 * column + 1]) << 8 | UInt32(line[base + 4 * column + 2]) << 16
                                | UInt32(line[base + 4 * column + 3]) << 24
                        samples[(tileRow * tileHeight + row) * width + tileColumn * tileWidth + column] = Float(bitPattern: bits)
                    }
                }
            }
        }
        let shift = isPoint ? 0 : 0.5
        self.init(
            north: tie[4] - shift * scale[1], west: tie[3] + shift * scale[0], rowStep: scale[1], columnStep: scale[0], width: width, height: height,
            samples: samples)
    }
}
