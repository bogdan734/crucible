import Foundation

/// A commercial motor as its RASP file gives it, the `.eng` of wRASP, OpenRocket and ThrustCurve.org: after comments led by `;`, a header
/// of designation, diameter and length in mm, delays in s (a dash or comma between them, P for none), propellant and loaded mass in kg
/// and the maker, then lines of a time in s from ignition and the thrust in N then, from nothing at 0 s, which the file may leave out, to
/// nothing at burnout. The thrust is as fired on a stand at the ground and is held at every height, the file knowing no nozzle; the
/// propellant burns in step with the thrust, as wRASP and OpenRocket have it (as remembered: не проверено).
public struct RocketCatalogMotor: Equatable, Sendable {
    public var manufacturer: String
    public var designation: String
    public var commonName: String
    /// m.
    public var diameter: Double
    /// m.
    public var length: Double
    /// s from burnout to the ejection charge, each one the maker offers; none when the motor is plugged.
    public var delays: [Double]
    /// kg.
    public var propellantMass: Double
    /// kg, loaded.
    public var totalMass: Double
    /// s from ignition, from 0.
    public var times: [Double]
    /// N at those times.
    public var thrust: [Double]

    /// The motor of `rasp` under the names a catalog gives it: the file's own designation is often another of the motor's names.
    public init(manufacturer: String, designation: String, commonName: String, rasp: String) throws(RocketError) {
        var header: (diameter: Double, length: Double, delays: [Double], propellant: Double, total: Double)?
        var times: [Double] = [], thrust: [Double] = []
        for (index, line) in rasp.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let fields = line.prefix { $0 != ";" }.split(whereSeparator: \.isWhitespace)
            if fields.isEmpty { continue }
            if header == nil {
                guard fields.count >= 7, let diameter = Self.number(fields[1]), let length = Self.number(fields[2]),
                    let propellant = Self.number(fields[4]), let total = Self.number(fields[5]),
                    let delays = fields[3].lowercased() == "p" ? [] : Self.numbers(fields[3]),
                    diameter > 0, length > 0, propellant > 0, total >= propellant
                else { throw .motorFile(line: index + 1) }
                header = (diameter / 1000, length / 1000, delays, propellant, total)
                continue
            }
            guard fields.count == 2, let time = Self.number(fields[0]), let force = Self.number(fields[1]), time >= 0, force >= 0,
                time > (times.last ?? -1)
            else { throw .motorFile(line: index + 1) }
            times.append(time)
            thrust.append(force)
        }
        guard let header, let first = times.first, thrust.contains(where: { $0 > 0 }) else { throw .motorFile(line: 0) }
        if first > 0 {
            times.insert(0, at: 0)
            thrust.insert(0, at: 0)
        }
        self.manufacturer = manufacturer
        self.designation = designation
        self.commonName = commonName
        (diameter, length, delays, propellantMass, totalMass) = header
        self.times = times
        self.thrust = thrust
    }

    private static func number(_ text: Substring) -> Double? { Double(text).flatMap { $0.isFinite ? $0 : nil } }

    private static func numbers(_ text: Substring) -> [Double]? {
        let values = text.split { $0 == "-" || $0 == "," }.map(number)
        return values.contains(nil) ? nil : values.compactMap { $0 }
    }

    /// N·s: the area under the curve, straight between its points.
    public var totalImpulse: Double {
        zip(times.indices.dropFirst(), times.indices).reduce(0) { total, pair in
            total + (thrust[pair.0] + thrust[pair.1]) / 2 * (times[pair.0] - times[pair.1])
        }
    }

    /// The motor as a stage's engine: its curve with no exit area for the air to press on, the propellant burnt in step with the thrust.
    public var engine: RocketEngine {
        let share = propellantMass / totalImpulse
        return RocketEngine(times: times, vacuumThrust: thrust, massFlow: thrust.map { $0 * share }, exitArea: 0)
    }
}
