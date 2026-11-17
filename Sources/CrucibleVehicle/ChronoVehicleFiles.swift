import Foundation

/// A `VehicleSpec` as the set of JSON files Project Chrono builds a wheeled vehicle from, every file in one folder: the bridge sets
/// that folder as Chrono's vehicle data path and loads `vehicle.json`. The suspensions and the steering are Chrono's generic sedan's
/// (double wishbones and a rack, BSD-3, `vendor/chrono/src/data/vehicle/sedan`), their wheel-side points moved out to the spec's
/// tracks and their springs set for the body to ride at 1.3 Hz in front and 1.5 Hz behind.
public struct ChronoVehicleFiles: Sendable {
    public let spec: VehicleSpec

    public init(_ spec: VehicleSpec) { self.spec = spec }

    /// The sedan template's half track, m, and the lateral places of its lower arm: the chassis pivot, the spring, the upright.
    static let templateHalfTrack = 0.7979
    static let (pivot, springOnArm, uprightOnArm) = (0.445, 0.62, 0.77)
    /// kg of a wheel and of a tyre, as the template has them (estimates for a 17 inch alloy and its tyre).
    static let (wheelMass, tireMass) = (13.2, 11.5)
    /// kg of one corner's suspension parts that ride with the wheel: the template's spindle, upright and arms.
    static let partsMass = 1.103 + 1.397 + 1.032 + 1.611
    /// m: the suspension's mounting height in the vehicle frame, and the spindle below it in the template.
    static let (mount, spindleDrop) = (0.25, 0.1199)

    /// The files by name, each a JSON object.
    public var files: [String: [String: Any]] {
        let spec = self.spec, wheelbase = spec.wheelbase
        let corner = Self.wheelMass + Self.tireMass + Self.partsMass, sprung = spec.mass - 4 * corner
        let ground = Self.mount - Self.spindleDrop - spec.tire.radius
        // The centre of mass: (1 − front share) of the wheelbase behind the front axle, its height above the ground.
        let centre = [(spec.frontShare - 0.5) * wheelbase, 0, ground + spec.centreHeight]
        // Inertia of a box the size of the car's body, lighter at its middle (0.8): an estimate.
        let (length, width, height) = (wheelbase + 1.6, max(spec.frontTrack, spec.rearTrack) + 0.2, 1.4)
        let inertia = [
            0.8 * sprung / 12 * (width * width + height * height), 0.8 * sprung / 12 * (length * length + height * height),
            0.8 * sprung / 12 * (length * length + width * width),
        ]
        var files: [String: [String: Any]] = [:]
        files["vehicle.json"] = [
            "Name": spec.name, "Type": "Vehicle", "Template": "WheeledVehicle", "Chassis": ["Input File": "chassis.json"],
            "Axles": [
                [
                    "Suspension Input File": "front.json", "Suspension Location": [wheelbase / 2, 0, Self.mount], "Steering Index": 0,
                    "Left Wheel Input File": "wheel.json", "Right Wheel Input File": "wheel.json", "Left Brake Input File": "brake_front.json",
                    "Right Brake Input File": "brake_front.json",
                ],
                [
                    "Suspension Input File": "rear.json", "Suspension Location": [-wheelbase / 2, 0, Self.mount], "Left Wheel Input File": "wheel.json",
                    "Right Wheel Input File": "wheel.json", "Left Brake Input File": "brake_rear.json", "Right Brake Input File": "brake_rear.json",
                ],
            ],
            "Steering Subsystems": [["Input File": "steering.json", "Location": [wheelbase / 2 - 0.188, 0, 0.14], "Orientation": [1, 0, 0, 0]]],
            "Wheelbase": wheelbase, "Minimum Turning Radius": 5.5, "Maximum Steering Angle (deg)": 25.0,
            "Driveline": ["Input File": "driveline.json", "Suspension Indexes": [spec.drive == .front ? 0 : 1]],
        ]
        files["chassis.json"] = [
            "Name": "\(spec.name) chassis", "Type": "Chassis", "Template": "RigidChassis",
            "Components": [
                [
                    "Centroidal Frame": ["Location": centre, "Orientation": [1, 0, 0, 0]], "Mass": sprung, "Moments of Inertia": inertia,
                    "Products of Inertia": [0, 0, 0], "Void": false,
                ]
            ],
            "Driver Position": ["Location": [0.0, 0.4, 1.0], "Orientation": [1, 0, 0, 0]], "Rear Connector Location": [-wheelbase / 2 - 1, 0, -0.1],
        ]
        files["front.json"] = suspension(halfTrack: spec.frontTrack / 2, cornerMass: spec.mass * spec.frontShare / 2, frequency: 1.3)
        files["rear.json"] = suspension(halfTrack: spec.rearTrack / 2, cornerMass: spec.mass * (1 - spec.frontShare) / 2, frequency: 1.5)
        files["steering.json"] = [
            "Name": "Rack-pinion steering", "Type": "Steering", "Template": "RackPinion",
            "Steering Link": ["Mass": 1.889, "COM": 0, "Inertia": [0.138, 0.00009, 0.138], "Radius": 0.03, "Length": 0.5],
            "Pinion": ["Radius": 0.3, "Maximum Angle (deg)": 15.5],
        ]
        files["wheel.json"] = [
            "Name": "Wheel", "Type": "Wheel", "Template": "Wheel", "Mass": Self.wheelMass, "Inertia": [0.24, 0.42, 0.24],
        ]
        files["brake_front.json"] = ["Name": "Front brake", "Type": "Brake", "Template": "BrakeSimple", "Maximum Torque": spec.frontBrake]
        files["brake_rear.json"] = ["Name": "Rear brake", "Type": "Brake", "Template": "BrakeSimple", "Maximum Torque": spec.rearBrake]
        files["driveline.json"] = [
            "Name": "Driveline", "Type": "Driveline", "Template": "ShaftsDriveline2WD",
            "Shaft Direction": ["Motor Block": [1, 0, 0], "Axle": [0, 1, 0]], "Shaft Inertia": ["Driveshaft": 0.5, "Differential Box": 0.6],
            // Chrono writes a gear as the output's turns per input turn.
            "Gear Ratio": ["Conical Gear": 1 / spec.finalDrive], "Axle Differential Locking Limit": 100,
        ]
        files["engine.json"] = [
            "Name": "Engine", "Type": "Engine", "Template": "EngineSimpleMap", "Maximal Engine Speed RPM": spec.maxRPM,
            "Map Full Throttle": [[-10.0, spec.torque.first?[1] ?? 0]] + spec.torque,
            "Map Zero Throttle": [[-10, 0.0], [10, 0.0], [1000, -10.0], [2000, -15.0], [3000, -15.0], [4000, -20.0], [5000, -50.0], [6000, -70.0], [spec.maxRPM, -100.0]],
        ]
        files["transmission.json"] = [
            "Name": "Automatic", "Type": "Transmission", "Template": "AutomaticTransmissionSimpleMap",
            "Gear Box": [
                "Reverse Gear Ratio": -1 / (spec.gears.first ?? 3), "Forward Gear Ratios": spec.gears.map { 1 / $0 },
                "Shift Points Map RPM": spec.gears.map { _ in [spec.shiftDown, spec.shiftUp] },
            ],
        ]
        let tire = spec.tire
        files["tire.json"] = [
            "Name": "TMeasy tire", "Type": "Tire", "Template": "TMeasyTire",
            "Design": [
                "Unloaded Radius [m]": tire.radius, "Mass [kg]": Self.tireMass, "Inertia [kg.m2]": [0.156, 0.679, 0.156], "Width [m]": tire.width / 1000,
                "Rim Radius [m]": tire.rim * 0.0254 / 2,
            ],
            "Coefficient of Friction": tire.friction, "Rolling Resistance Coefficient": tire.rollingResistance, "Vehicle Type": "Passenger",
            "Load Index": tire.loadIndex,
        ]
        return files
    }

    /// The template's double wishbone for a half track and the corner's share of the car's weight: the upright's side moved out by
    /// the difference of half tracks, the arms longer for it; the spring as stiff as a body bouncing at `frequency` on it needs
    /// through the arm's lever, a third of critical damping, and as long free as carries the corner at the template's height.
    func suspension(halfTrack: Double, cornerMass: Double, frequency: Double) -> [String: Any] {
        let out = halfTrack - Self.templateHalfTrack
        func moved(_ point: [Double]) -> [Double] { [point[0], point[1] + out, point[2]] }
        let lever = (Self.springOnArm - Self.pivot) / (Self.uprightOnArm + out - Self.pivot)
        let bouncing = cornerMass - Self.wheelMass - Self.tireMass - Self.partsMass
        let wheelRate = bouncing * pow(2 * Double.pi * frequency, 2), springRate = wheelRate / (lever * lever)
        let damping = 2 * 0.3 * (wheelRate * bouncing).squareRoot() / (lever * lever)
        let springChassis = [-0.04, 0.52, 0.23], springArm = [0.0, 0.62, -0.27]
        let length = zip(springChassis, springArm).map { ($0 - $1) * ($0 - $1) }.reduce(0, +).squareRoot()
        let free = length + bouncing * 9.81 / lever / springRate
        return [
            "Name": "Double wishbone", "Type": "Suspension", "Template": "DoubleWishbone", "Camber Angle (deg)": 0, "Toe Angle (deg)": 0,
            "Spindle": ["Mass": 1.103, "COM": moved([0, 0.7979, -Self.spindleDrop]), "Inertia": [0.000478, 0.000496, 0.000478], "Radius": 0.1, "Width": 0.02],
            "Upright": [
                "Mass": 1.397, "COM": moved([-0.0224, 0.7470, -0.1118]), "Moments of Inertia": [0.0138, 0.0146, 0.00283], "Products of Inertia": [0, 0, 0],
                "Radius": 0.025,
            ],
            "Upper Control Arm": [
                "Mass": 1.032, "COM": [-0.1083, 0.5972 + out / 2, 0.1063], "Moments of Inertia": [0.00591, 0.00190, 0.00769], "Products of Inertia": [0, 0, 0],
                "Radius": 0.02, "Location Chassis Front": [-0.100, 0.4700, 0.1050], "Location Chassis Back": [-0.250, 0.5100, 0.1100],
                "Location Upright": moved([-0.040, 0.6950, 0.1050]),
            ],
            "Lower Control Arm": [
                "Mass": 1.611, "COM": [0.0048, 0.6112 + out / 2, -0.2932], "Moments of Inertia": [0.0151, 0.0207, 0.0355], "Products of Inertia": [0, 0, 0],
                "Radius": 0.03, "Location Chassis Front": [0.2, 0.4200, -0.2700], "Location Chassis Back": [-0.2, 0.4700, -0.2650],
                "Location Upright": moved([0.0, 0.7700, -0.3200]),
            ],
            "Tierod": ["Location Chassis": [-0.2, 0.4200, -0.1200], "Location Upright": moved([-0.15, 0.7700, -0.1200])],
            "Spring": ["Location Chassis": springChassis, "Location Arm": springArm, "Free Length": free, "Spring Coefficient": springRate],
            "Shock": ["Location Chassis": springChassis, "Location Arm": springArm, "Damping Coefficient": damping],
            "Axle": ["Inertia": 0.4],
        ]
    }

    /// Writes every file into `directory`, which is made if it is not there.
    public func write(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, object) in files {
            try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]).write(to: directory.appendingPathComponent(name))
        }
    }
}
