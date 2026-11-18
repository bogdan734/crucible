import Foundation

/// Reads a strength study the way a model writes it, `{"material": "steel", "supports": [{"face": "left"}], "loads": [{"region":
/// {"face": "right"}, "force": [0, 0, -100]}]}`, and names what is wrong with it before any solver sees it.
public enum CADStudyReader {
    public struct Failure: Error, Equatable, CustomStringConvertible {
        public let description: String
    }

    static let numbers = ["youngsGPa", "poisson", "densityKgM3", "yieldMPa"]
    private static let members = ["material", "supports", "loads", "gravity", "plastic", "hardeningMPa", "meshSize", "largeDeflection"] + numbers
    private static let regionMembers = ["face", "axis", "near", "radius"]
    private static let loadMembers = ["region", "force", "pressure", "displacement", "steady"]

    /// The study `object` says; the part it is about is the caller's. `known` are the project's material cards, found by name.
    public static func study(from object: [String: Any], known: [CADMaterial] = []) throws(Failure) -> CADStudy {
        for member in object.keys.sorted() where !members.contains(member) {
            throw Failure(description: "\(member) is no member of a study; the members are \(members.joined(separator: ", "))")
        }
        var supports: [CADRegion] = []
        for (index, item) in try list(object["supports"], name: "supports", hint: "regions that hold the part still, like [{\"face\": \"left\"}]").enumerated() {
            supports.append(try region(item, path: "supports[\(index)]"))
        }
        let weight = try gravity(object["gravity"])
        var loads: [CADLoad] = []
        // The part's own weight may be all that loads it.
        let unloaded = weight != nil && (object["loads"] == nil || (object["loads"] as? [Any])?.isEmpty == true)
        let hint = "loads like [{\"region\": {\"face\": \"right\"}, \"force\": [0, 0, -100]}], or gravity: true for the part's own weight alone"
        for (index, item) in try (unloaded ? [] : list(object["loads"], name: "loads", hint: hint)).enumerated() {
            loads.append(try load(item, path: "loads[\(index)]"))
        }
        var size: Double?
        if let given = object["meshSize"] {
            guard let number = given as? Double else { throw Failure(description: "meshSize must be a number, the element size in mm") }
            size = number
        }
        var large = false
        if let given = object["largeDeflection"] {
            guard let flag = given as? Bool else { throw Failure(description: "largeDeflection must be true or false") }
            large = flag
        }
        let study = CADStudy(
            material: try material(object, known: known), supports: supports, loads: loads, gravity: weight, hardening: try hardening(object), meshSize: size,
            largeDeflection: large)
        if let problem = study.problem() { throw Failure(description: placed(problem)) }
        return study
    }

    /// `message` with the part of a study it names as a model writes it: the engine and a study's own check count from 1
    /// (`held temperature 2 has …`), a model's list from 0 (`held[1] has …`).
    public static func placed(_ message: String) -> String {
        let lists = [("support ", "supports"), ("load ", "loads"), ("held temperature ", "held"), ("inflow ", "inflows"), ("air ", "air")]
        for (word, list) in lists where message.hasPrefix(word) {
            let rest = message.dropFirst(word.count)
            if let number = Int(rest.prefix(while: \.isNumber)) { return "\(list)[\(number - 1)]" + rest.drop(while: \.isNumber) }
        }
        return message
    }

    /// How the material flows past its yield strength, pascals per unit of plastic strain: nil unless `plastic` is true, 0 unless
    /// `hardeningMPa` says otherwise.
    private static func hardening(_ object: [String: Any]) throws(Failure) -> Double? {
        guard let given = object["plastic"] else {
            if object["hardeningMPa"] != nil { throw Failure(description: "hardeningMPa goes with plastic: true") }
            return nil
        }
        guard let plastic = given as? Bool else { throw Failure(description: "plastic must be true or false") }
        guard plastic else {
            if object["hardeningMPa"] != nil { throw Failure(description: "hardeningMPa goes with plastic: true") }
            return nil
        }
        guard let slope = object["hardeningMPa"] else { return 0 }
        guard let number = slope as? Double else { throw Failure(description: "hardeningMPa must be a number, MPa per unit of plastic strain") }
        return number * 1e6
    }

    /// Gravity as a model writes it: true for the standard one down the part's -z, false for none, or a vector [gx, gy, gz] in m/s².
    static func gravity(_ value: Any?) throws(Failure) -> SIMD3<Double>? {
        guard let value else { return nil }
        if let vector = value as? [Double], vector.count == 3 { return SIMD3(vector[0], vector[1], vector[2]) }
        if let on = value as? Bool { return on ? SIMD3(0, 0, -CADStudy.standardGravity) : nil }
        throw Failure(description: "gravity must be true, for the part's own weight at 9.81 m/s2 down its -z, false, or a vector [gx, gy, gz] in m/s2")
    }

    /// A material card of the project or of the table by its name, the card first, or one of their own when all four numbers come with it.
    static func material(_ object: [String: Any], known: [CADMaterial] = []) throws(Failure) -> CADMaterial {
        var name: String?
        if let given = object["material"] {
            guard let text = given as? String else { throw Failure(description: "material must be text, like steel") }
            name = text
        }
        let names = (known.map(\.name) + CADMaterials.all.map(\.name)).joined(separator: ", ")
        guard numbers.contains(where: { object[$0] != nil }) else {
            guard let name else { throw Failure(description: "material is required: one of \(names)") }
            let wanted = name.trimmingCharacters(in: .whitespaces).lowercased()
            guard let found = known.first(where: { $0.name.lowercased() == wanted }) ?? CADMaterials.named(name) else {
                throw Failure(description: "material \(name) is none of \(names); for another one give \(numbers.joined(separator: ", ")) with it")
            }
            return found
        }
        let missing = numbers.filter { object[$0] == nil }
        guard missing.isEmpty else {
            throw Failure(description: "a material of your own needs \(numbers.joined(separator: ", ")) together; missing \(missing.joined(separator: ", "))")
        }
        var value: [String: Double] = [:]
        for member in numbers {
            guard let number = object[member] as? Double else { throw Failure(description: "\(member) must be a number") }
            value[member] = number
        }
        let own = CADMaterial(
            name: name ?? "custom", youngs: value["youngsGPa", default: 0] * 1e9, poisson: value["poisson", default: 0],
            density: value["densityKgM3", default: 0], yieldStrength: value["yieldMPa", default: 0] * 1e6)
        if let problem = own.problem() { throw Failure(description: problem) }
        return own
    }

    static func list(_ value: Any?, name: String, hint: String) throws(Failure) -> [Any] {
        guard let items = value as? [Any], !items.isEmpty else { throw Failure(description: "\(name) is required: \(hint)") }
        return items
    }

    static func region(_ value: Any?, path: String) throws(Failure) -> CADRegion {
        guard let given = value as? [String: Any] else {
            throw Failure(description: "\(path) must be a region like {\"face\": \"left\"} or {\"axis\": \"z\"}")
        }
        for member in given.keys.sorted() where !regionMembers.contains(member) {
            throw Failure(description: "\(path).\(member) is no member of a region; the members are \(regionMembers.joined(separator: ", "))")
        }
        var region = CADRegion()
        for member in ["face", "axis"] where given[member] != nil {
            guard let text = given[member] as? String else { throw Failure(description: "\(path).\(member) must be text") }
            if member == "face" { region.face = text } else { region.axis = text }
        }
        if let near = given["near"] {
            guard let point = near as? [Double] else { throw Failure(description: "\(path).near must be a list of numbers, a point [x, y, z] in mm") }
            region.near = point
        }
        if let radius = given["radius"] {
            guard let number = radius as? Double else { throw Failure(description: "\(path).radius must be a number in mm") }
            region.radius = number
        }
        if let problem = region.problem() { throw Failure(description: "\(path): \(problem)") }
        return region
    }

    static func load(_ value: Any, path: String) throws(Failure) -> CADLoad {
        guard let given = value as? [String: Any] else {
            throw Failure(description: "\(path) must be a load like {\"region\": {\"face\": \"right\"}, \"force\": [0, 0, -100]}")
        }
        for member in given.keys.sorted() where !loadMembers.contains(member) {
            throw Failure(description: "\(path).\(member) is no member of a load; the members are \(loadMembers.joined(separator: ", ")); \(member) goes in region")
        }
        guard given["region"] != nil else { throw Failure(description: "\(path).region is required: where the load acts, like {\"face\": \"right\"}") }
        var load = CADLoad(region: try region(given["region"], path: "\(path).region"))
        if let force = given["force"] {
            guard let components = force as? [Double] else { throw Failure(description: "\(path).force must be a list of numbers, [fx, fy, fz] in N") }
            load.force = components
        }
        if let pressure = given["pressure"] {
            guard let number = pressure as? Double else { throw Failure(description: "\(path).pressure must be a number in MPa") }
            load.pressure = number
        }
        if let displacement = given["displacement"] {
            guard let components = displacement as? [Double] else { throw Failure(description: "\(path).displacement must be a list of numbers, [dx, dy, dz] in mm") }
            load.displacement = components
        }
        if let steady = given["steady"] {
            guard let flag = steady as? Bool else { throw Failure(description: "\(path).steady must be true or false") }
            load.steady = flag
        }
        if let problem = load.problem() { throw Failure(description: "\(path): \(problem)") }
        return load
    }
}
