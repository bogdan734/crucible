import Foundation

extension CADStudyReader {
    private static let modeMembers = ["material", "supports", "count", "meshSize"] + numbers

    /// Reads a vibration study the way a model writes it, `{"material": "steel", "supports": [{"face": "left"}], "count": 4}`, and
    /// names what is wrong with it before any solver sees it. Without supports the part is free; without a count six modes are found.
    public static func modeStudy(from object: [String: Any], known: [CADMaterial] = []) throws(Failure) -> CADModeStudy {
        for member in object.keys.sorted() where !modeMembers.contains(member) {
            throw Failure(description: "\(member) is no member of a vibration study; the members are \(modeMembers.joined(separator: ", "))")
        }
        var supports: [CADRegion] = []
        if let given = object["supports"] {
            guard let items = given as? [Any] else { throw Failure(description: "supports must be a list of regions, like [{\"face\": \"left\"}]") }
            for (index, item) in items.enumerated() {
                supports.append(try region(item, path: "supports[\(index)]"))
            }
        }
        var count = 6
        if let given = object["count"] {
            guard let number = given as? Double, number == number.rounded(), (1...Double(CADModeStudy.mostModes)).contains(number) else {
                throw Failure(description: "count must be a whole number of modes, 1 to \(CADModeStudy.mostModes)")
            }
            count = Int(number)
        }
        var size: Double?
        if let given = object["meshSize"] {
            guard let number = given as? Double else { throw Failure(description: "meshSize must be a number, the element size in mm") }
            size = number
        }
        let study = CADModeStudy(material: try material(object, known: known), supports: supports, count: count, meshSize: size)
        if let problem = study.problem() { throw Failure(description: placed(problem)) }
        return study
    }
}
