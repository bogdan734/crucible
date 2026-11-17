import Foundation

/// A car as its maker and its testers publish it: what a straight-line and a cornering test need. Each number's origin is in
/// `sources`, a figure estimated where nothing was published said so there.
public struct VehicleSpec: Codable, Sendable, Equatable {
    public enum Drive: String, Codable, Sendable {
        case front, rear
    }

    /// A tyre by its size marking, as 225/45 R17 91: width mm, aspect %, rim inches, load index; with its grip and its rolling
    /// resistance.
    public struct Tire: Codable, Sendable, Equatable {
        public var width: Double
        public var aspect: Double
        public var rim: Double
        public var loadIndex: Int
        /// The tyre's coefficient of friction on a dry road.
        public var friction: Double
        public var rollingResistance: Double

        public init(width: Double, aspect: Double, rim: Double, loadIndex: Int, friction: Double, rollingResistance: Double) {
            (self.width, self.aspect, self.rim, self.loadIndex, self.friction, self.rollingResistance) = (width, aspect, rim, loadIndex, friction, rollingResistance)
        }

        /// m: unloaded, from the rim and the sidewall.
        public var radius: Double { rim * 0.0254 / 2 + width / 1000 * aspect / 100 }
    }

    public var name: String
    /// kg as tested, with the driver and the fuel.
    public var mass: Double
    /// The share of the weight on the front axle.
    public var frontShare: Double
    /// m: the centre of mass above the ground.
    public var centreHeight: Double
    /// m.
    public var wheelbase: Double
    public var frontTrack: Double
    public var rearTrack: Double
    /// [rpm, N·m] at full throttle, rising in rpm.
    public var torque: [[Double]]
    public var maxRPM: Double
    /// The gears from first, as published: 3.77 turns of the engine for one of the gearbox's output.
    public var gears: [Double]
    public var finalDrive: Double
    /// rpm: an automatic shifts up at `shiftUp` and down at `shiftDown`.
    public var shiftUp: Double
    public var shiftDown: Double
    public var drive: Drive
    public var tire: Tire
    /// N·m on each wheel at full braking, front and rear.
    public var frontBrake: Double
    public var rearBrake: Double
    public var dragCoefficient: Double
    /// m².
    public var frontalArea: Double
    public var sources: [String]

    public init(
        name: String, mass: Double, frontShare: Double, centreHeight: Double, wheelbase: Double, frontTrack: Double, rearTrack: Double,
        torque: [[Double]], maxRPM: Double, gears: [Double], finalDrive: Double, shiftUp: Double, shiftDown: Double, drive: Drive, tire: Tire,
        frontBrake: Double, rearBrake: Double, dragCoefficient: Double, frontalArea: Double, sources: [String]
    ) {
        (self.name, self.mass, self.frontShare, self.centreHeight, self.wheelbase, self.frontTrack, self.rearTrack) =
            (name, mass, frontShare, centreHeight, wheelbase, frontTrack, rearTrack)
        (self.torque, self.maxRPM, self.gears, self.finalDrive, self.shiftUp, self.shiftDown, self.drive, self.tire) =
            (torque, maxRPM, gears, finalDrive, shiftUp, shiftDown, drive, tire)
        (self.frontBrake, self.rearBrake, self.dragCoefficient, self.frontalArea, self.sources) = (frontBrake, rearBrake, dragCoefficient, frontalArea, sources)
    }
}
