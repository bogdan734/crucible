import Foundation

extension CADStudyReader {
    private static let assemblyMembers = ["material", "supports", "loads", "gravity", "meshSize", "screws", "welded", "cycle"] + numbers

    /// Reads a strength study of an assembly the way a model writes it: each support and the region of each load names its part,
    /// `{"supports": [{"part": "base", "face": "bottom"}], "loads": [{"region": {"part": "lid", "face": "top"}, "force": [0, 0, -500]}]}`,
    /// regions and directions in the assembly's frame. `own` is the material of each part that has one; `material` (or the four numbers
    /// of one) is for the parts that have none.
    public static func assemblyStudy(
        from object: [String: Any], parts: [String], own: [String: CADMaterial], known: [CADMaterial] = []
    ) throws(Failure) -> CADAssemblyStudy {
        for member in object.keys.sorted() where !assemblyMembers.contains(member) {
            throw Failure(description: "\(member) is no member of a study of an assembly; the members are \(assemblyMembers.joined(separator: ", "))")
        }
        let given = object["material"] != nil || numbers.contains { object[$0] != nil } ? try material(object, known: known) : nil
        var materials: [String: CADMaterial] = [:]
        for part in parts {
            guard let found = own[part] ?? given else {
                throw Failure(description: "part \(part) has no material: give it one, or name a material here for the parts that have none")
            }
            materials[part] = found
        }
        func split(_ value: Any?, path: String) throws(Failure) -> (part: String, rest: [String: Any]) {
            guard var region = value as? [String: Any] else { throw Failure(description: "\(path) must be a region of a part like {\"part\": \"base\", \"face\": \"bottom\"}") }
            guard let part = region.removeValue(forKey: "part") as? String, parts.contains(part) else {
                throw Failure(description: "\(path).part must name a part of the assembly: one of \(parts.joined(separator: ", "))")
            }
            return (part, region)
        }
        var supports: [CADPartRegion] = []
        for (index, item) in try list(object["supports"], name: "supports", hint: "regions of parts that hold them still, like [{\"part\": \"base\", \"face\": \"bottom\"}]").enumerated() {
            let path = "supports[\(index)]"
            let (part, rest) = try split(item, path: path)
            supports.append(CADPartRegion(part: part, region: try region(rest, path: path)))
        }
        let weight = try gravity(object["gravity"])
        var loads: [CADPartLoad] = []
        let tightened = try screws(object["screws"], parts: parts)
        // The weight, or the screws' preload, may be all that loads it.
        let unloaded = (weight != nil || !tightened.isEmpty) && (object["loads"] == nil || (object["loads"] as? [Any])?.isEmpty == true)
        let hint = "loads like [{\"region\": {\"part\": \"lid\", \"face\": \"top\"}, \"force\": [0, 0, -500]}], or gravity: true for the weight alone"
        for (index, item) in try (unloaded ? [] : list(object["loads"], name: "loads", hint: hint)).enumerated() {
            let path = "loads[\(index)]"
            guard var given = item as? [String: Any] else { throw Failure(description: "\(path) must be a load like {\"region\": {\"part\": \"lid\", \"face\": \"top\"}, \"force\": [0, 0, -500]}") }
            let (part, rest) = try split(given["region"], path: "\(path).region")
            given["region"] = rest
            loads.append(CADPartLoad(part: part, load: try load(given, path: path)))
        }
        let cycle = try object["cycle"].map { value throws(Failure) in try CADStudyReader.cycle(from: value) }
        if cycle == nil { try steadyNeedsCycle(loads.map(\.load)) }
        let welds = try welded(object["welded"], parts: parts)
        var size: Double?
        if let value = object["meshSize"] {
            guard let number = value as? Double else { throw Failure(description: "meshSize must be a number, the element size in mm") }
            size = number
        }
        let study = CADAssemblyStudy(
            materials: materials, supports: supports, loads: loads, gravity: weight, meshSize: size, screws: tightened, welds: welds, cycle: cycle)
        if let problem = study.problem(parts: parts) { throw Failure(description: placed(problem)) }
        return study
    }

    /// The joints marked as welded, `[{"between": ["base", "rib"], "category": 71}]`, categories in MPa.
    private static func welded(_ value: Any?, parts: [String]) throws(Failure) -> [CADWeld] {
        guard let value else { return [] }
        guard let items = value as? [Any] else { throw Failure(description: #"welded must be a list like [{"between": ["base", "rib"], "category": 71}]"#) }
        var welds: [CADWeld] = []
        for (index, item) in items.enumerated() {
            let path = "welded[\(index)]"
            guard let given = item as? [String: Any] else { throw Failure(description: "\(path) must be an object like {\"between\": [\"base\", \"rib\"]}") }
            for member in given.keys.sorted() where !["between", "category", "shearCategory"].contains(member) {
                throw Failure(description: "\(path).\(member) is no member of a weld; the members are between, category, shearCategory")
            }
            guard let between = given["between"] as? [String], between.count == 2, between.allSatisfy(parts.contains) else {
                throw Failure(description: "\(path).between must name the two parts the weld joins: of \(parts.joined(separator: ", "))")
            }
            var weld = CADWeld(between: between)
            for (member, set) in [("category", { (weld: inout CADWeld, value: Double) in weld.category = value }), ("shearCategory", { (weld: inout CADWeld, value: Double) in weld.shearCategory = value })] {
                guard let found = given[member] else { continue }
                guard let megapascals = found as? Double else { throw Failure(description: "\(path).\(member) must be a number, MPa at 2e6 cycles") }
                set(&weld, megapascals * 1e6)
            }
            welds.append(weld)
        }
        return welds
    }
}
