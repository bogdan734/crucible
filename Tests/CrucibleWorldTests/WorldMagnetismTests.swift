import Foundation
import Testing

@testable import CrucibleWorld

/// The Earth's magnetic field by the World Magnetic Model 2025 against NOAA's own test values (`Validation/refs/wmm2025.json`).
@Suite struct WorldMagnetismTests {
    private struct Reference: Decodable {
        struct Point: Decodable {
            var year: Double
            var heightKm: Double
            var latitude: Double
            var longitude: Double
            var declination: Double
            var inclination: Double
            var h: Double
            var x: Double
            var y: Double
            var z: Double
            var f: Double
        }

        var points: [Point]
        var report: [Point]
    }

    private func reference() throws -> Reference {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Validation/refs/wmm2025.json")
        return try JSONDecoder().decode(Reference.self, from: Data(contentsOf: url))
    }

    private let degree = Double.pi / 180

    /// Our field at `point` against its numbers: nT within `nanotesla`, the angles within `angle` degrees.
    private func check(_ point: Reference.Point, nanotesla: Double, angle: Double) throws {
        let field = try WorldMagnetism.wmm2025.field(
            latitude: point.latitude * degree, longitude: point.longitude * degree, height: point.heightKm * 1000, year: point.year)
        let where_ = "\(point.year) \(point.heightKm) km \(point.latitude)° \(point.longitude)°"
        for (name, ours, theirs) in [("X", field.north, point.x), ("Y", field.east, point.y), ("Z", field.down, point.z), ("H", field.horizontal, point.h), ("F", field.total, point.f)] {
            #expect(abs(ours - theirs) < nanotesla, "\(where_) \(name): \(ours) nT against \(theirs)")
        }
        #expect(abs(field.declination / degree - point.declination) < angle, "\(where_) D: \(field.declination / degree)° against \(point.declination)")
        #expect(abs(field.inclination / degree - point.inclination) < angle, "\(where_) I: \(field.inclination / degree)° against \(point.inclination)")
    }

    @Test func theFieldIsNOAAsAtItsHundredPoints() throws {
        // NOAA's software at 100 points from 89° to the equator, the ground to 100 km, 2025.0 to 2029.5: north, east, down, horizontal
        // and total within 0.002 nT of its numbers kept to 1e-6 (7e-4 when this was written), declination and inclination within their
        // rounding to 0.01°.
        let points = try reference().points
        #expect(points.count == 100)
        for point in points { try check(point, nanotesla: 0.002, angle: 0.0051) }
    }

    @Test func theReportsTestValuesHold() throws {
        // The WMM2025 report's twelve: 80° N, the equator and 80° S, at the ground and 100 km up, in 2025.0 and 2027.5, rounded to 0.1 nT
        // and 0.01°.
        let report = try reference().report
        #expect(report.count == 12)
        for point in report { try check(point, nanotesla: 0.051, angle: 0.0051) }
    }

    @Test func theModelSaysWhereItDoesNotHold() {
        // Five years from its epoch and from a kilometre under the ellipsoid to 850 km above it; outside, it says so.
        let model = WorldMagnetism.wmm2025
        #expect(model.epoch == 2025 && model.degree == 12)
        #expect(throws: WorldMagnetism.Problem.year(2031)) { try model.field(latitude: 0, longitude: 0, height: 0, year: 2031) }
        #expect(throws: WorldMagnetism.Problem.year(2024.9)) { try model.field(latitude: 0, longitude: 0, height: 0, year: 2024.9) }
        #expect(throws: WorldMagnetism.Problem.height(900_000)) { try model.field(latitude: 0, longitude: 0, height: 900_000, year: 2026) }
        #expect(throws: WorldMagnetism.Problem.height(-2000)) { try model.field(latitude: 0, longitude: 0, height: -2000, year: 2026) }
        // At the pole itself the field is the limit along the meridian asked for, finite and pointing down.
        let pole = try? model.field(latitude: .pi / 2, longitude: 0, height: 0, year: 2026)
        #expect(pole.map { $0.north.isFinite && $0.east.isFinite && $0.down > 50_000 } == true, "\(String(describing: pole))")
    }

    @Test func aCoefficientFileIsReadOrRefused() {
        // A head of epoch, name and date, then n, m, g, h and their yearly changes to the model's degree, ended by a line of nines; a
        // term that does not read, one given twice, a missing one, no nines or no head at all is refused at its line, 0 when the file
        // ends first.
        let head = "    2025.0            WMM-2025     11/13/2024\n"
        let one = head + "  1  0  -29351.8       0.0       12.0        0.0\n  1  1   -1410.8    4545.4        9.7      -21.5\n9999\n"
        #expect((try? WorldMagnetism(cof: one))?.degree == 1)
        #expect(throws: WorldMagnetism.Problem.line(3)) { try WorldMagnetism(cof: head + "  1  0  -29351.8  0.0  12.0  0.0\n  1  1  x  4545.4  9.7  -21.5\n9999\n") }
        #expect(throws: WorldMagnetism.Problem.line(2)) { try WorldMagnetism(cof: head + "  1  2  -29351.8  0.0  12.0  0.0\n9999\n") }
        #expect(throws: WorldMagnetism.Problem.line(0)) { try WorldMagnetism(cof: head + "  1  0  -29351.8  0.0  12.0  0.0\n9999\n") }
        #expect(throws: WorldMagnetism.Problem.line(3)) { try WorldMagnetism(cof: head + "  1  0  -29351.8  0.0  12.0  0.0\n  1  0  -29351.8  0.0  12.0  0.0\n9999\n") }
        #expect(throws: WorldMagnetism.Problem.line(0)) { try WorldMagnetism(cof: head + "  1  0  -29351.8  0.0  12.0  0.0\n  1  1   -1410.8    4545.4        9.7      -21.5\n") }
        #expect(throws: WorldMagnetism.Problem.line(0)) { try WorldMagnetism(cof: "") }
        #expect(throws: WorldMagnetism.Problem.line(1)) { try WorldMagnetism(cof: "WMM-2025 2025.0\n") }
    }
}
