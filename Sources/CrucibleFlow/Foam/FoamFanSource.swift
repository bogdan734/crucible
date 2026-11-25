import Foundation
import simd

/// A fan or a propeller's disk as OpenFOAM's fanMomentumSource has it: in a zone of cells a force along the fan's axis, the
/// pressure its curve gives for the flow through the zone's front faces spread over the zone's thickness. A curve that is level is a
/// disk of a given thrust. The zone of cells bears the source's name, the faces round it that name and "Faces".
///
/// In the zone's own cells the solver's cell velocities overshoot (by 12 % in a zone one cell thick that adds one dynamic pressure):
/// a force that starts and stops at a cell's face is not balanced there by the pressure the cell sees. The flows through the faces
/// are right, and the flow told here is theirs.
struct FoamFanSource: Equatable {
    let name: String
    /// Pa the fan adds against m³/s through the zone as the mesh has it: a wedge passes a 72nd of the circle's.
    let curve: [FanCurve.Point]
    let direction: SIMD3<Double>
    /// m of the zone along the direction; kg/m³.
    let thickness: Double
    let density: Double

    /// The entry of `constant/fvOptions`.
    var entry: String {
        func text(_ value: Double) -> String { String(format: "%.12g", value) }
        let table = curve.map { "(\(text($0.flow)) \(text($0.pressure)))" }.joined(separator: " ")
        return """
            \(name)
            {
                type fanMomentumSource;
                selectionMode cellZone;
                cellZone \(name);
                faceZone \(name)Faces;
                fanCurve table (\(table));
                flowDir (\(text(direction.x)) \(text(direction.y)) \(text(direction.z)));
                thickness \(text(thickness));
                rho \(text(density));
            }
            """
    }

    /// The flow through the zone, m³/s as the mesh has it, and the pressure the fan adds at it, Pa, as the solver wrote them with
    /// the time in `time`.
    func read(under time: URL) throws -> (flow: Double, pressure: Double) {
        let file = time.appendingPathComponent("uniform/\(name)Properties")
        let text = try String(contentsOf: file, encoding: .utf8)
        func number(_ key: String) throws -> Double {
            guard let found = text.firstMatch(of: try Regex("\\b\(key)\\s+([-+0-9.eE]+);")), let value = found.output[1].substring.flatMap({ Double($0) }) else {
                throw FoamEngine.Failure("\(file.path) has no \(key)")
            }
            return value
        }
        return (try number("flow_rate"), try number("gradient") * thickness * density)
    }
}
