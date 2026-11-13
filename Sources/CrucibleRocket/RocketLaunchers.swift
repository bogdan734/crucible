import Foundation

/// A launcher to start from: its stages from the lowest up, its pad and its pitch program, and where its numbers come from.
public struct RocketLauncher: Sendable {
    public let id: String
    public let title: String
    public let stages: [RocketStage]
    public let launch: RocketLaunch
    public let guidance: RocketPitchProgram
    public let source: String
}

public enum RocketLaunchers {
    private static let pound = 0.45359237, poundForce = 4.4482216152605, degree = Double.pi / 180

    /// An engine holding its vacuum thrust, N, at its vacuum specific impulse, s, until `propellant` kg is gone.
    private static func engine(vacuumThrust: Double, impulse: Double, propellant: Double, exitArea: Double) -> RocketEngine {
        let flow = vacuumThrust / (impulse * RocketIdeal.standardGravity)
        return .steady(thrust: vacuumThrust, massFlow: flow, burnTime: propellant / flow, exitArea: exitArea)
    }

    /// The whole stack above `sections` of tube and transitions under the capsule's cone with its escape tower.
    private static func stack(_ sections: [RocketAirframe.Section], fins: [RocketAirframe.Fins] = []) -> RocketAirframe {
        RocketAirframe(nose: .init(shape: .cone, length: 13, diameter: 3.9), sections: sections, fins: fins, roughness: 50e-6)
    }

    /// A stage of `dry` kg on `engine`, its mass and propellant about `centre` m from the nose, held as a rod of the stack's length.
    private static func stage(_ airframe: RocketAirframe, dry: Double, centre: Double, engine: RocketEngine, separation: Double) -> RocketStage {
        let length = airframe.length
        return RocketStage(
            airframe: airframe, dryMass: dry, dryCentre: centre, dryInertia: dry * length * length / 12, engine: engine, propellantCentre: centre,
            nozzle: length, separation: separation, parachute: nil)
    }

    /// A launcher of the Saturn V's class as Apollo flew it to its parking orbit. The stages as Wikipedia's articles on the S-IC, S-II
    /// and S-IVB give them from NASA's Saturn V news reference: the S-IC 303 000 lb empty with 4 578 000 lb of propellant, five F-1 of
    /// 7 750 000 lbf at sea level, 263 s there and 304 s in vacuum (the F-1's article), so 53 m² of exit; the S-II 79 700 lb with
    /// 977 000 lb, five J-2 of 1 000 000 lbf in vacuum at 421 s; the S-IVB 29 700 lb with 241 300 lb, one J-2 of 232 250 lbf at 421 s;
    /// a J-2's exit 6.8 ft across. On the S-IVB the spacecraft, 43 500 kg as Saturn V took it toward the Moon, and the instrument unit and
    /// the lunar module's adapter, 2041 and 1800 kg as remembered (не проверено). The escape tower, the interstage and the ullage motors
    /// are left out; the shape, the fins and where the masses sit are rough (не проверено). From pad 39A, 28.6083° N 80.6042° W, at 72°
    /// east of north as Apollo 11 left, to a parking orbit at 185 km (115 mi), where NASA gives Saturn V 140 000 kg.
    public static let saturnV: RocketLauncher = {
        let fullStack = stack(
            [.transition(length: 8.5, aftDiameter: 6.6), .tube(length: 18.8), .transition(length: 5.6, aftDiameter: 10.1), .tube(length: 66.9)],
            fins: [.init(count: 4, rootChord: 6, tipChord: 2, span: 3, sweep: 3, position: 106.8, thickness: 0.3)])
        let secondStack = stack([.transition(length: 8.5, aftDiameter: 6.6), .tube(length: 18.8), .transition(length: 5.6, aftDiameter: 10.1), .tube(length: 24.9)])
        let thirdStack = stack([.transition(length: 8.5, aftDiameter: 6.6), .tube(length: 18.8)])
        let seaLevel = 7_750_000 * poundForce, flow = seaLevel / (263 * RocketIdeal.standardGravity)
        let first = engine(vacuumThrust: flow * 304 * RocketIdeal.standardGravity, impulse: 304, propellant: 4_578_000 * pound, exitArea: flow * (304 - 263) * RocketIdeal.standardGravity / 101_325)
        let nozzle = Double.pi * pow(6.8 * 0.3048 / 2, 2)
        let second = engine(vacuumThrust: 1_000_000 * poundForce, impulse: 421, propellant: 977_000 * pound, exitArea: 5 * nozzle)
        let third = engine(vacuumThrust: 232_250 * poundForce, impulse: 421, propellant: 241_300 * pound, exitArea: nozzle)
        let spacecraft = 43_500.0 + 2041 + 1800
        return RocketLauncher(
            id: "saturn-v", title: "Ракета класса «Сатурн V»",
            stages: [
                stage(fullStack, dry: 303_000 * pound, centre: fullStack.length - 21, engine: first, separation: 1),
                stage(secondStack, dry: 79_700 * pound, centre: secondStack.length - 12, engine: second, separation: 1),
                stage(thirdStack, dry: 29_700 * pound + spacecraft, centre: thirdStack.length - 12, engine: third, separation: 0),
            ],
            launch: RocketLaunch(
                altitude: 0, elevation: .pi / 2, azimuth: 72 * degree, railLength: 10, earth: .wgs84(latitude: 28.6083 * degree, longitude: -80.6042 * degree)),
            guidance: RocketPitchProgram(riseSpeed: 40, kick: 2 * degree, kickTime: 10, azimuth: 72 * degree, orbitAltitude: 185_000),
            source: "S-IC, S-II, S-IVB, F-1 and J-2 articles of Wikipedia from NASA's Saturn V news reference; 140 000 kg to 185 km: Wikipedia's Saturn V")
    }()
}
