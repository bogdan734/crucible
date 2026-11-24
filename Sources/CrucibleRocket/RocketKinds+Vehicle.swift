import CrucibleCore
import Foundation

extension RocketKinds {
    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    /// The pressure drag above Mach 1 a rocket keeps as words, pairs of a Mach number and a coefficient parted by semicolons; nil for
    /// none. The Mach numbers are above 1 and rise.
    public static func wavePoints(_ text: String) throws(Problem) -> [RocketAirframe.WavePoint]? {
        let pairs = text.split(separator: ";").filter { !$0.allSatisfy(\.isWhitespace) }.map { $0.split(whereSeparator: \.isWhitespace).map { Double($0) } }
        guard !pairs.isEmpty else { return nil }
        let points = pairs.compactMap { pair -> RocketAirframe.WavePoint? in
            guard pair.count == 2, let mach = pair[0], let coefficient = pair[1], mach > 1 else { return nil }
            return .init(mach: mach, coefficient: coefficient)
        }
        guard points.count == pairs.count, zip(points, points.dropFirst()).allSatisfy({ $0.mach < $1.mach }) else {
            throw Problem("waveDrag is pairs of a Mach number above 1 and a coefficient, the Mach numbers rising, as \"1.5 0.11; 2 0.10\": \(text)")
        }
        return points
    }

    /// The words a rocket keeps `points` as.
    public static func waveText(_ points: [RocketAirframe.WavePoint]) -> String {
        points.map { String(format: "%g %.4g", $0.mach, $0.coefficient) }.joined(separator: "; ")
    }

    /// What flies of a rocket component: its stage, the motor in it, and where its mass is centred at liftoff, m from the nose's tip.
    public struct Vehicle: Equatable, Sendable {
        public var stage: RocketStage
        public var motor: RocketCatalogMotor

        public var wetCentre: Double {
            let propellant = motor.propellantMass
            return (stage.dryMass * stage.dryCentre + propellant * stage.propellantCentre) / (stage.dryMass + propellant)
        }
    }

    /// The stage of the rocket `id`: its values as a single stage whose motor sits flush with the tail, the motor's case joining the dry
    /// mass at the motor's middle, where its propellant is too; across its axis it turns as a rod of its length would.
    public static func vehicle(of id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry) throws(Problem) -> Vehicle {
        guard let component = graph.components[id] else { throw Problem("there is no component \(id.raw)") }
        guard component.kind == rocket.kind else { throw Problem("\(id.raw) is a \(component.kind), not a rocket") }
        let read = ComponentValues(graph: graph, registry: registry, id: id)
        guard let shape = RocketAirframe.NoseShape(rawValue: read.choice("noseShape")) else { throw Problem("noseShape is cone, ogive or parabola") }
        guard let motor = RocketMotorCatalog.named(read.choice("motor")) else { throw Problem("there is no motor \(read.choice("motor")) in the catalog") }
        let (nose, diameter, body) = (read.number("noseLength"), read.number("diameter"), read.number("bodyLength"))
        guard motor.diameter <= diameter, motor.length <= body else {
            throw Problem(
                String(
                    format: "the %@ motor, %.0f mm across and %.0f mm long, does not fit a body %.0f mm across and %.0f mm long", motor.commonName,
                    motor.diameter * 1000, motor.length * 1000, diameter * 1000, body * 1000))
        }
        let count = read.integer("finCount"), root = read.number("finRoot")
        guard [0, 3, 4, 6].contains(count) else { throw Problem("finCount is 3, 4 or 6, as Barrowman's equations take, or 0 for none") }
        let fins =
            count == 0
            ? []
            : [
                RocketAirframe.Fins(
                    count: count, rootChord: root, tipChord: read.number("finTip"), span: read.number("finSpan"), sweep: read.number("finSweep"),
                    position: nose + body - root, thickness: read.number("finThickness"))
            ]
        let airframe = RocketAirframe(
            nose: .init(shape: shape, length: nose, diameter: diameter), sections: [.tube(length: body)], fins: fins, roughness: read.number("roughness"),
            waveDrag: try wavePoints(read.text("waveDrag")))
        let length = nose + body, motorCentre = length - motor.length / 2
        let (empty, casing) = (read.number("dryMass"), motor.totalMass - motor.propellantMass)
        let dry = empty + casing, area = read.number("parachuteArea")
        let stage = RocketStage(
            airframe: airframe, dryMass: dry, dryCentre: (empty * read.number("dryCentre") + casing * motorCentre) / dry, dryInertia: dry * length * length / 12,
            engine: motor.engine, propellantCentre: motorCentre, nozzle: length, separation: 0,
            parachute: area > 0 ? RocketParachute(area: area, dragCoefficient: read.number("parachuteDrag"), delay: read.number("parachuteDelay")) : nil)
        return Vehicle(stage: stage, motor: motor)
    }
}
