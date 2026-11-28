import Foundation

/// Drones as their makers sell them: built from what the makers' sheets say and, where a sheet is silent, from the nearest part
/// this module knows, each such stand-in told beside it.
public enum DronePresets {
    /// A camera quadcopter: 3DR IRIS+ (2014), by its manual — 1282 g with its battery, a 3S 5.1 Ah lithium-polymer battery,
    /// motors of 920 kV, propellers of 9.5 × 4.5 in; up to 22 minutes in the air without a gimbal. Stand-ins: the motor's
    /// resistance and no-load current are T-Motor MN2212 V2 920 kV's, 142 mΩ and 0.5 A at 10 V (the IRIS+'s own are not
    /// published); the propeller is APC's 10 × 4.7 Slow Flyer blade from the UIUC database cut to 9.5 in, a pitch of 4.47 in
    /// (T-Motor's own blade is not published). The battery's resistance, 30 mΩ, its curve, the frame's inertia (the PX4
    /// simulator's iris) and its drag are not checked.
    public static func cameraQuad() throws -> Multicopter {
        let propeller = try Propeller(uiuc: apcSlowFlyer10x47, diameter: 9.5 * 0.0254, airfoil: .apcSlowFlyer)
        let battery = try Battery(cells: 3, capacity: 5.1, resistance: 0.03, curve: Battery.lithiumPolymer(capacity: 5.1), ratedCurrent: 5.1)
        return quad(
            mass: 1.282, inertia: [0.029, 0.029, 0.055], dragArea: 0.05, diagonal: 0.55, propeller: propeller, upTo: 12000,
            motor: Motor(kv: 920, resistance: 0.142, noLoadCurrent: 0.5), rotorInertia: 7e-5, battery: battery)
    }

    /// A five-inch quadcopter: DJI FPV (2021), by DJI's sheet — 795 g with its battery and propellers, a 6S 2000 mAh 22.2 V
    /// lithium-polymer battery; about 16 minutes' hover in still air. Stand-ins: the motor is T-Motor Velox V2306 V3 1750 kV,
    /// 0.85 A at 10 V (DJI's own is not published, nor the Velox's resistance: 60 mΩ is a guess); the propeller, DJI's
    /// three-blade 5.3 × 2.8 in, is APC's 10 × 4.7 Slow Flyer blade cut to 5.3 in, its angles turned to a pitch of 2.8 in, three of
    /// them. The battery's resistance, 60 mΩ, its curve, the 245 mm between opposite motors, the inertia and the drag are not
    /// checked. It hovers about 31 % longer than DJI's sheet says: no electronics draw from its battery, and the stand-ins are
    /// not DJI's parts.
    public static func fpvQuad() throws -> Multicopter {
        let blade = try Propeller(uiuc: apcSlowFlyer10x47, diameter: 5.3 * 0.0254, airfoil: .apcSlowFlyer)
        let ratio = (2.8 / 5.3) / (4.7 / 10)
        let stations = blade.stations.map { Propeller.Station(radius: $0.radius, chord: $0.chord, pitch: atan(tan($0.pitch) * ratio)) }
        let propeller = try Propeller(diameter: 5.3 * 0.0254, blades: 3, stations: stations, airfoil: .apcSlowFlyer)
        let battery = try Battery(cells: 6, capacity: 2, resistance: 0.06, curve: Battery.lithiumPolymer(capacity: 2), ratedCurrent: 2)
        return quad(
            mass: 0.795, inertia: [0.002, 0.002, 0.004], dragArea: 0.02, diagonal: 0.245, propeller: propeller, upTo: 30000,
            motor: Motor(kv: 1750, resistance: 0.06, noLoadCurrent: 0.85), rotorInertia: 2e-5, battery: battery)
    }

    /// A fixed-wing trainer of 2 m span on 0.45 m², 2.5 kg, on APC's 10 × 4.7 Slow Flyer turned by a motor of 920 kV from a 3S
    /// 3 Ah battery. No maker's sheet stands behind it — none found gives both a wing's area and a propeller the UIUC database
    /// has — so how long it flies is not checked against one; its derivatives are `Airframe`'s, typical of a light aircraft and
    /// not checked, and its motor's resistance, 0.1 Ω, and no-load current, 0.5 A, are not checked either.
    public static func trainer() throws -> FixedWing {
        let propeller = try Propeller(uiuc: apcSlowFlyer10x47, diameter: 0.254, airfoil: .apcSlowFlyer)
        let battery = try Battery(cells: 3, capacity: 3, resistance: 0.03, curve: Battery.lithiumPolymer(capacity: 3), ratedCurrent: 3)
        let map = RotorMap(propeller, upTo: 12000, steps: 60, streams: [0, 5, 10, 15, 20, 25, 30])
        return FixedWing(motor: Motor(kv: 920, resistance: 0.1, noLoadCurrent: 0.5), map: map, rotorInertia: 1e-4, battery: battery)
    }

    /// APC's 10 × 4.7 Slow Flyer blade as the UIUC propeller database gives it (volume 1, apcsf_10x4.7_geom.txt): r/R, c/R and
    /// the angle in degrees.
    static let apcSlowFlyer10x47 = """
        0.15 0.109 21.11
        0.20 0.132 23.90
        0.25 0.156 24.65
        0.30 0.176 24.11
        0.35 0.193 22.78
        0.40 0.206 21.01
        0.45 0.216 19.00
        0.50 0.223 17.06
        0.55 0.226 15.33
        0.60 0.225 13.82
        0.65 0.219 12.51
        0.70 0.210 11.36
        0.75 0.197 10.27
        0.80 0.179 9.32
        0.85 0.157 8.36
        0.90 0.130 7.27
        0.95 0.087 6.15
        1.00 0.042 5.04
        """

    /// Four rotors in an X, `diagonal` m between opposite motors; the front right and the rear left turn anticlockwise seen
    /// from above.
    private static func quad(
        mass: Double, inertia: SIMD3<Double>, dragArea: Double, diagonal: Double, propeller: Propeller, upTo rpm: Double, motor: Motor,
        rotorInertia: Double, battery: Battery
    ) -> Multicopter {
        let side = diagonal / 2 / 2.squareRoot()
        let rotors = [
            Multicopter.Rotor(position: [side, -side, 0], spin: 1), Multicopter.Rotor(position: [-side, side, 0], spin: 1),
            Multicopter.Rotor(position: [side, side, 0], spin: -1), Multicopter.Rotor(position: [-side, -side, 0], spin: -1),
        ]
        return Multicopter(
            mass: mass, inertia: inertia, dragArea: dragArea, rotors: rotors, motor: motor, map: RotorMap(propeller, upTo: rpm),
            rotorInertia: rotorInertia, battery: battery)
    }
}
