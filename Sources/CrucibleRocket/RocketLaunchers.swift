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

    /// A launcher of the Falcon 9's class flown without recovery, with `payload` kg. Published: 549 054 kg at lift-off; nine Merlin 1D
    /// of 7 607 kN at sea level and 8 227 kN in vacuum, 312 s in vacuum, burning 162 s; one Merlin 1D Vacuum of 981 kN at 348 s,
    /// burning 397 s; 22 800 kg to low orbit (Wikipedia's Falcon 9 and Falcon 9 Full Thrust from SpaceX's pages; the lift-off mass
    /// also in AIAA's vehicle guide). The stages' masses are not published: 22 200 kg dry with 411 000 kg of propellant and 4 000 kg
    /// with 107 500 kg are the estimates that hold the published numbers together (не проверено по первичному источнику): with the
    /// 1 900 kg fairing they make 546 600 kg, 0.4 % under the lift-off mass; at full thrust they burn 152.8 and 374 s, 94 % of the
    /// published times on both stages, as an engine throttled through the thickest air and at the end would; the table of Wikipedia's
    /// article, 25 600 with 395 700 kg and 3 900 with 92 670 kg, is the older v1.1's and leaves the second stage short of orbit. The
    /// fairing rides on the first stage and leaves with it (it went 30 s later); the first stage's exit, 6.12 m², is what the two
    /// thrusts imply (nine nozzles of 0.92 m are 5.98 m²), the second's is left out, as it burns above the air. From SLC-40,
    /// 28.5619° N 80.5774° W, due east, to a circle at 200 km. The kick is 5°, not the Saturn V's 2°: with a first stage of 1.37
    /// times its weight in thrust, 2° lofts it to 123 km at staging and leaves the second stage climbing to 290 km and falling back;
    /// 5° stages it at 70 km and 2.8 km/s, the height flights show (не проверено по телеметрии), with 22.8 t reaching 199 × 212 km.
    public static func falcon9(payload: Double = 22_800) -> RocketLauncher {
        let fairing = RocketAirframe.Nose(shape: .ogive, length: 6.7, diameter: 5.2)
        let full = RocketAirframe(nose: fairing, sections: [.tube(length: 4.5), .transition(length: 1.9, aftDiameter: 3.66), .tube(length: 56.9)], fins: [], roughness: 50e-6)
        let upper = RocketAirframe(nose: fairing, sections: [.tube(length: 4.5), .transition(length: 1.9, aftDiameter: 3.66), .tube(length: 9.2)], fins: [], roughness: 50e-6)
        let first = engine(vacuumThrust: 8_227_000, impulse: 312, propellant: 411_000, exitArea: (8_227_000 - 7_607_000) / 101_325)
        let second = engine(vacuumThrust: 981_000, impulse: 348, propellant: 107_500, exitArea: 0)
        return RocketLauncher(
            id: "falcon-9", title: "Ракета класса «Фалкон 9»",
            stages: [
                stage(full, dry: 22_200 + 1_900, centre: full.length - 20, engine: first, separation: 1),
                stage(upper, dry: 4_000 + payload, centre: upper.length - 5, engine: second, separation: 0),
            ],
            launch: RocketLaunch(
                altitude: 0, elevation: .pi / 2, azimuth: 90 * degree, railLength: 10, earth: .wgs84(latitude: 28.5619 * degree, longitude: -80.5774 * degree)),
            guidance: RocketPitchProgram(riseSpeed: 40, kick: 5 * degree, kickTime: 10, azimuth: 90 * degree, orbitAltitude: 200_000),
            source: "Wikipedia's Falcon 9 and Falcon 9 Full Thrust from SpaceX's pages; the stages' masses estimated to fit the lift-off mass, the burn times and the payload")
    }

    /// A launcher of the Electron's class with `payload` kg, its kick stage left out. Published (Wikipedia's Electron, from Rocket Lab's
    /// payload user's guide): 13 000 kg at lift-off; nine Rutherford of 224.3 kN at sea level and 234 kN in vacuum, 311 s; one Rutherford
    /// Vacuum of 25.8 kN at 343 s; 300 kg to low orbit. The stages, 950 kg dry with 9 250 kg of propellant and 250 kg with 2 050 kg, are
    /// a secondary estimate (the r/RocketLab wiki: не проверено по первичному источнику), and the fairing's 50 kg is a guess (не
    /// проверено); at full thrust they burn 121.6 and 267 s, some 80 % of the published times, as engines throttled through the thick
    /// air would. From LC-1 at Mahia, 39.2622° S 177.8649° E, due east, to a circle at 200 km. What it carries there turns on the
    /// steering, which is not published: a kick of 14° stages it at 76 km and carries 329 kg; 13° carries 297 kg and 17° 378 kg.
    public static func electron(payload: Double = 300) -> RocketLauncher {
        let fairing = RocketAirframe.Nose(shape: .ogive, length: 2.5, diameter: 1.2)
        let full = RocketAirframe(nose: fairing, sections: [.tube(length: 15.5)], fins: [], roughness: 50e-6)
        let upper = RocketAirframe(nose: fairing, sections: [.tube(length: 3.0)], fins: [], roughness: 50e-6)
        let first = engine(vacuumThrust: 234_000, impulse: 311, propellant: 9_250, exitArea: (234_000 - 224_300) / 101_325)
        let second = engine(vacuumThrust: 25_800, impulse: 343, propellant: 2_050, exitArea: 0)
        return RocketLauncher(
            id: "electron", title: "Ракета класса Electron",
            stages: [
                stage(full, dry: 950 + 50, centre: full.length - 6, engine: first, separation: 1),
                stage(upper, dry: 250 + payload, centre: upper.length - 1.5, engine: second, separation: 0),
            ],
            launch: RocketLaunch(
                altitude: 0, elevation: .pi / 2, azimuth: 90 * degree, railLength: 10, earth: .wgs84(latitude: -39.2622 * degree, longitude: 177.8649 * degree)),
            guidance: RocketPitchProgram(riseSpeed: 40, kick: 14 * degree, kickTime: 10, azimuth: 90 * degree, orbitAltitude: 200_000),
            source: "Wikipedia's Electron from Rocket Lab's payload user's guide; the stages' masses a secondary estimate, the steering chosen to stage at 76 km")
    }
}
