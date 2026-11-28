import Foundation

@testable import CrucibleDrone

/// The UIUC propeller database (Brandt, Deters, Ananda, Dantsker and Selig, UIUC Propeller Database, Vols 1-4, University of Illinois
/// at Urbana-Champaign, m-selig.ae.illinois.edu/props, downloaded 28.11.2026) where the repository keeps it: vendor/uiuc.
enum UIUCData {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("vendor/uiuc/db/UIUC-propDB")

    static var available: Bool { FileManager.default.fileExists(atPath: folder.path) }

    /// A measured point: rpm, J, CT and CP.
    struct Point { let rpm: Double, advance: Double, thrust: Double, power: Double }

    /// The files of the four volumes whose names start with `prefix`.
    static func files(_ prefix: String) -> [URL] {
        (1...4).flatMap { volume -> [URL] in
            let data = folder.appendingPathComponent("volume-\(volume)/data")
            let names = (try? FileManager.default.contentsOfDirectory(atPath: data.path)) ?? []
            return names.filter { $0.hasPrefix(prefix) }.sorted().map { data.appendingPathComponent($0) }
        }
    }

    /// The rows of numbers in a file, its header left out.
    static func rows(_ file: URL) -> [[Double]] {
        ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { line in
            let numbers = line.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
            return numbers.count >= 3 ? numbers : nil
        }
    }

    /// The propeller named as the database names it, as "apcsf_10x4.7": two blades, its diameter in inches before the x.
    static func propeller(_ name: String, airfoil: Airfoil) throws -> Propeller {
        guard let file = files("\(name)_geom").first, let inches = Double(name.split(separator: "_")[1].split(separator: "x")[0]) else {
            throw Propeller.Problem("no geometry for \(name)")
        }
        return try Propeller(uiuc: try String(contentsOf: file, encoding: .utf8), diameter: inches * 0.0254, airfoil: airfoil)
    }

    /// The static points, and the points of the passes at constant rpm whose thrust is at least `share` of the static thrust.
    static func points(_ name: String, share: Double = 0.4) -> [Point] {
        let still = files("\(name)_static").flatMap(rows).map { Point(rpm: $0[0], advance: 0, thrust: $0[1], power: $0[2]) }
        let top = still.map(\.thrust).max() ?? 0
        let passes = files(name + "_").filter { $0.lastPathComponent.range(of: #"^.+_[a-z]{2}\d{4}_\d+\.txt$"#, options: .regularExpression) != nil }
        let moving = passes.flatMap { file -> [Point] in
            guard let rpm = Double(file.deletingPathExtension().lastPathComponent.split(separator: "_").last ?? "") else { return [] }
            return rows(file).filter { $0[1] >= share * top }.map { Point(rpm: rpm, advance: $0[0], thrust: $0[1], power: $0[2]) }
        }
        return still + moving
    }

    /// The mean of |model / measured − 1| over the points, for thrust and for power, and the largest of each.
    static func errors(_ propeller: Propeller, _ points: [Point]) -> (thrust: Double, power: Double, worstThrust: Double, worstPower: Double) {
        var air = Propeller.Air()
        air.density = 1.2
        let misses = points.map { point -> (Double, Double) in
            let found = propeller.performance(rpm: point.rpm, speed: point.advance * point.rpm / 60 * propeller.diameter, air: air)
            return (abs(found.thrustCoefficient / point.thrust - 1), abs(found.powerCoefficient / point.power - 1))
        }
        let count = Double(max(misses.count, 1))
        return (misses.map(\.0).reduce(0, +) / count, misses.map(\.1).reduce(0, +) / count, misses.map(\.0).max() ?? 0, misses.map(\.1).max() ?? 0)
    }
}
