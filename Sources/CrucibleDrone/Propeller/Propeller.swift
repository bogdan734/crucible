import Foundation

/// A propeller by blade element and momentum theory. Each element of a blade meets the air at the angle the axial and the
/// tangential momentum it hands the air allow: its lift and drag, times the blades, are the thrust and the torque the annulus
/// it sweeps takes, with Prandtl's losses at the tip and at the hub. The angle is found for each element by halving an interval
/// in which the balance of thrust changes sign, so a hovering propeller, in still air, is found the same way as one in a stream.
public struct Propeller: Sendable, Equatable {
    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    /// A section of the blade: its place and its chord as shares of the tip's radius, and its pitch angle, rad.
    public struct Station: Sendable, Equatable {
        public var radius: Double
        public var chord: Double
        public var pitch: Double

        public init(radius: Double, chord: Double, pitch: Double) { (self.radius, self.chord, self.pitch) = (radius, chord, pitch) }
    }

    /// The air the propeller turns in: kg/m³, Pa·s and m/s; sea level at 15 °C unless told.
    public struct Air: Sendable, Equatable {
        public var density = 1.225
        public var viscosity = 1.789e-5
        public var soundSpeed = 340.3

        public init() {}
    }

    /// What the propeller does at a speed and a stream: N, N·m and W, their coefficients by the turns a second n and the
    /// diameter D (CT = T / ρn²D⁴, CP = P / ρn³D⁵), the advance ratio J = V / nD, and J CT / CP while it pushes and is driven.
    public struct Point: Sendable, Equatable {
        public var thrust: Double
        public var torque: Double
        public var power: Double
        public var thrustCoefficient: Double
        public var powerCoefficient: Double
        public var advance: Double
        public var efficiency: Double
    }

    public let diameter: Double
    public let blades: Int
    public let stations: [Station]
    public let airfoil: Airfoil
    /// Elements a blade is cut into, evenly from the first station to the tip.
    public var elements = 40

    public init(diameter: Double, blades: Int, stations: [Station], airfoil: Airfoil) throws(Problem) {
        guard diameter > 0, blades >= 1 else { throw Problem("a propeller has a diameter above nought and a blade or more, not \(diameter) m and \(blades)") }
        guard stations.count >= 2, stations.allSatisfy({ $0.chord > 0 && $0.radius > 0 }), zip(stations, stations.dropFirst()).allSatisfy({ $0.radius < $1.radius }),
            let tip = stations.last, abs(tip.radius - 1) < 1e-9
        else { throw Problem("a blade is two stations or more outwards to the tip at r/R 1, each with a chord above nought") }
        (self.diameter, self.blades, self.stations, self.airfoil) = (diameter, blades, stations, airfoil)
    }

    /// A blade as the UIUC propeller database writes it: a header, then a line to a station of r/R, c/R and the angle in degrees.
    public init(uiuc text: String, diameter: Double, blades: Int = 2, airfoil: Airfoil) throws(Problem) {
        var stations: [Station] = []
        for line in text.split(separator: "\n") {
            let numbers = line.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
            guard numbers.count == 3 else { continue }
            stations.append(Station(radius: numbers[0], chord: numbers[1], pitch: numbers[2] * .pi / 180))
        }
        try self.init(diameter: diameter, blades: blades, stations: stations, airfoil: airfoil)
    }

    /// The propeller at `rpm` in an axial stream of `speed` m/s.
    public func performance(rpm: Double, speed: Double, air: Air = Air()) -> Point {
        let (omega, radius) = (rpm * .pi / 30, diameter / 2), hub = stations[0].radius * radius
        let width = (radius - hub) / Double(elements)
        var (thrust, torque) = (0.0, 0.0)
        for element in 0..<elements {
            let r = hub + (Double(element) + 0.5) * width, at = section(r / radius)
            let (chord, solidity) = (at.chord * radius, Double(blades) * at.chord * radius / (2 * .pi * r))
            /// At inflow angle φ: the thrust balance's error, and the speed, thrust and torque coefficients that go with φ.
            func balance(_ phi: Double) -> (error: Double, speed: Double, normal: Double, tangential: Double) {
                let loss = prandtl(r, radius, hub, phi)
                var (relative, normal, tangential) = (omega * r, 0.0, 0.0)
                // The section's Reynolds and Mach numbers need the speed it meets, which the tangential balance gives: twice round.
                for _ in 0..<3 {
                    let (lift, drag) = airfoil.coefficients(alpha: at.pitch - phi, reynolds: air.density * relative * chord / air.viscosity, mach: relative / air.soundSpeed)
                    (normal, tangential) = (lift * cos(phi) - drag * sin(phi), lift * sin(phi) + drag * cos(phi))
                    relative = omega * r / (cos(phi) + solidity * tangential / (4 * loss * sin(phi)))
                }
                let induced = solidity * normal / (4 * loss * sin(phi) * sin(phi))
                return (relative * sin(phi) * (1 - induced) - speed, relative, normal, tangential)
            }
            // The root lies before the angle at which the section lifts nothing: beyond it the element pulls back. Where the
            // stream is too fast for any root, the element windmills, and is taken at that angle.
            var (low, high) = (1e-6, min(Double.pi / 2 - 1e-6, at.pitch - airfoil.noLift)), phi = high
            if balance(high).error >= 0 {
                for _ in 0..<60 {
                    let middle = (low + high) / 2
                    if balance(middle).error < 0 { low = middle } else { high = middle }
                }
                phi = (low + high) / 2
            }
            let found = balance(phi)
            let pressure = 0.5 * air.density * found.speed * found.speed * Double(blades) * chord * width
            thrust += pressure * found.normal
            torque += pressure * found.tangential * r
        }
        let (turns, power) = (rpm / 60, torque * omega)
        let ct = thrust / (air.density * turns * turns * pow(diameter, 4)), cp = power / (air.density * pow(turns, 3) * pow(diameter, 5))
        let advance = speed / (turns * diameter)
        let efficiency = ct > 0 && cp > 0 ? advance * ct / cp : 0
        return Point(thrust: thrust, torque: torque, power: power, thrustCoefficient: ct, powerCoefficient: cp, advance: advance, efficiency: efficiency)
    }

    /// The blade's chord and pitch at `share` of the tip's radius, straight between stations.
    func section(_ share: Double) -> Station {
        guard let after = stations.firstIndex(where: { $0.radius >= share }), after > 0 else { return stations[share <= stations[0].radius ? 0 : stations.count - 1] }
        let (inner, outer) = (stations[after - 1], stations[after]), t = (share - inner.radius) / (outer.radius - inner.radius)
        return Station(radius: share, chord: inner.chord + t * (outer.chord - inner.chord), pitch: inner.pitch + t * (outer.pitch - inner.pitch))
    }

    /// Prandtl's factor for the blades' finite number at the tip and at the hub, never quite nought.
    func prandtl(_ r: Double, _ radius: Double, _ hub: Double, _ phi: Double) -> Double {
        let tip = Double(blades) * (radius - r) / (2 * r * sin(phi)), root = Double(blades) * (r - hub) / (2 * hub * sin(phi))
        return max(2 / .pi * acos(min(1, exp(-tip))) * 2 / .pi * acos(min(1, exp(-root))), 1e-4)
    }
}
