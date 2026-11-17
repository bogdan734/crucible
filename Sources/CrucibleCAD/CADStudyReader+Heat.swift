import Foundation
import simd

extension CADStudyReader {
    private static let thermalNumbers = ["conductivityWmK", "expansionUmMK"]
    private static let heatMembers = ["material", "held", "inflows", "air", "power", "supports", "gravity", "probes", "meshSize"] + numbers + thermalNumbers

    /// Reads a heat study the way a model writes it, temperatures in °C and heat in watts, `{"material": "aluminium", "held":
    /// [{"region": {"face": "left"}, "celsius": 80}], "air": [{"coefficient": 10, "celsius": 20}]}`, and names what is wrong with it
    /// before any solver sees it. The part is free of stress at 20 °C.
    public static func heatStudy(from object: [String: Any], known: [CADMaterial] = []) throws(Failure) -> CADHeatStudy {
        for member in object.keys.sorted() where !heatMembers.contains(member) {
            throw Failure(description: "\(member) is no member of a heat study; the members are \(heatMembers.joined(separator: ", "))")
        }
        var held: [CADHeldTemperature] = []
        for (index, item) in try entries(object["held"], name: "held").enumerated() {
            let path = "held[\(index)]"
            let given = try entry(item, path: path, members: ["region", "celsius"], like: #"{"region": {"face": "left"}, "celsius": 80}"#)
            held.append(
                CADHeldTemperature(
                    region: try region(required(given, "region", path: path, meaning: "the face kept at the temperature"), path: "\(path).region"),
                    kelvin: try celsius(given, path: path, meaning: "the temperature the face is kept at, in °C")))
        }
        var inflows: [CADHeatInflow] = []
        for (index, item) in try entries(object["inflows"], name: "inflows").enumerated() {
            let path = "inflows[\(index)]"
            let given = try entry(item, path: path, members: ["region", "watts"], like: #"{"region": {"face": "bottom"}, "watts": 30}"#)
            inflows.append(
                CADHeatInflow(
                    region: try region(required(given, "region", path: path, meaning: "the face the heat comes in through"), path: "\(path).region"),
                    watts: try number(required(given, "watts", path: path, meaning: "the heat let in, in W"), at: "\(path).watts", meaning: "the heat let in, in W")))
        }
        var air: [CADConvection] = []
        for (index, item) in try entries(object["air"], name: "air").enumerated() {
            let path = "air[\(index)]"
            let given = try entry(item, path: path, members: ["region", "coefficient", "celsius"], like: #"{"coefficient": 10, "celsius": 20}"#)
            let meaning = "the film coefficient in W/(m2 K)"
            air.append(
                CADConvection(
                    region: try given["region"].map { (place) throws(Failure) in try region(place, path: "\(path).region") },
                    coefficient: try number(required(given, "coefficient", path: path, meaning: meaning), at: "\(path).coefficient", meaning: meaning),
                    ambient: try celsius(given, path: path, meaning: "the temperature of the air away from the part, in °C")))
        }
        var supports: [CADRegion] = []
        for (index, item) in try entries(object["supports"], name: "supports").enumerated() {
            supports.append(try region(item, path: "supports[\(index)]"))
        }
        var probes: [SIMD3<Double>] = []
        for (index, item) in try entries(object["probes"], name: "probes").enumerated() {
            guard let point = item as? [Double], point.count == 3 else { throw Failure(description: "probes[\(index)] must be a point [x, y, z] in mm") }
            probes.append(SIMD3(point[0], point[1], point[2]) / 1000)
        }
        var power: Double?
        if let given = object["power"] { power = try number(given, at: "power", meaning: "the watts made evenly inside the part") }
        var size: Double?
        if let given = object["meshSize"] { size = try number(given, at: "meshSize", meaning: "the element size in mm") }
        let study = CADHeatStudy(
            material: try heatMaterial(object, supported: !supports.isEmpty, known: known), held: held, inflows: inflows, convection: air, power: power,
            supports: supports, gravity: try gravity(object["gravity"]), probes: probes, meshSize: size)
        if let problem = study.problem() { throw Failure(description: placed(problem)) }
        return study
    }

    /// A material as a strength study reads it; one of their own needs its conductivity besides, and its expansion when supports ask
    /// for the stress of the growth they stop. A material of the table has both.
    private static func heatMaterial(_ object: [String: Any], supported: Bool, known: [CADMaterial]) throws(Failure) -> CADMaterial {
        let own = numbers.contains { object[$0] != nil }
        if !own, let extra = thermalNumbers.first(where: { object[$0] != nil }) {
            throw Failure(description: "\(extra) is for a material of your own, given with \(numbers.joined(separator: ", ")); a material of the table has its own")
        }
        var found = try material(object, known: known)
        if own {
            let conductivity = "its thermal conductivity in W/(m K)"
            guard let given = object["conductivityWmK"] else {
                throw Failure(description: "a material of your own needs conductivityWmK too, \(conductivity), to be heated")
            }
            found.conductivity = try number(given, at: "conductivityWmK", meaning: conductivity)
            if let given = object["expansionUmMK"] {
                found.expansion = try number(given, at: "expansionUmMK", meaning: "its thermal expansion in µm/(m K)") / 1e6
            }
        }
        if supported && found.expansion == nil {
            throw Failure(description: "supports ask for the stress of the growth they stop: give expansionUmMK, the thermal expansion of \(found.name) in µm/(m K)")
        }
        return found
    }

    /// A list that may be left out.
    private static func entries(_ value: Any?, name: String) throws(Failure) -> [Any] {
        guard let value else { return [] }
        guard let items = value as? [Any] else { throw Failure(description: "\(name) must be a list") }
        return items
    }

    private static func entry(_ value: Any, path: String, members: [String], like example: String) throws(Failure) -> [String: Any] {
        guard let given = value as? [String: Any] else { throw Failure(description: "\(path) must be an object like \(example)") }
        for member in given.keys.sorted() where !members.contains(member) {
            throw Failure(description: "\(path).\(member) is no member; the members are \(members.joined(separator: ", "))")
        }
        return given
    }

    private static func required(_ given: [String: Any], _ member: String, path: String, meaning: String) throws(Failure) -> Any {
        guard let value = given[member] else { throw Failure(description: "\(path).\(member) is required: \(meaning)") }
        return value
    }

    private static func number(_ value: Any, at path: String, meaning: String) throws(Failure) -> Double {
        guard let number = value as? Double else { throw Failure(description: "\(path) must be a number: \(meaning)") }
        return number
    }

    /// The member `celsius` of `given`, in kelvin.
    private static func celsius(_ given: [String: Any], path: String, meaning: String) throws(Failure) -> Double {
        try number(required(given, "celsius", path: path, meaning: meaning), at: "\(path).celsius", meaning: meaning) + CADHeatStudy.zeroCelsius
    }
}
