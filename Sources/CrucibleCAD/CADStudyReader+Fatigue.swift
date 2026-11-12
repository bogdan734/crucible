import Foundation

extension CADStudyReader {
    private static let cycleMembers = ["ratio", "cycles", "finish", "roughnessRz", "reliability", "loading", "residualMPa"]

    /// Reads how the loads of a study come and go the way a model writes it, `{"ratio": -1, "cycles": 1e6, "finish": "machined"}`,
    /// and names what is wrong with it before any solver sees it.
    public static func cycle(from value: Any) throws(Failure) -> CADCycle {
        guard let object = value as? [String: Any] else { throw Failure(description: #"cycle must be an object like {"ratio": -1}"#) }
        for member in object.keys.sorted() where !cycleMembers.contains(member) {
            throw Failure(description: "cycle.\(member) is no member of a cycle; the members are \(cycleMembers.joined(separator: ", "))")
        }
        func number(_ member: String, _ meaning: String) throws(Failure) -> Double? {
            guard let given = object[member] else { return nil }
            guard let value = given as? Double else { throw Failure(description: "cycle.\(member) must be a number, \(meaning)") }
            return value
        }
        let meaning = "the least load over the largest: -1 back and forth, 0 from nothing to full"
        guard let ratio = try number("ratio", meaning) else { throw Failure(description: "cycle.ratio is required: \(meaning)") }
        var cycle = CADCycle(ratio: ratio, cycles: try number("cycles", "how many the part must last"), roughness: try number("roughnessRz", "Rz in µm"))
        if let given = object["finish"] {
            guard let text = given as? String, let finish = CADFatigueRules.Finish(rawValue: text) else {
                throw Failure(description: "cycle.finish must be one of \(CADFatigueRules.Finish.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            if cycle.roughness != nil { throw Failure(description: "cycle takes finish or roughnessRz, not both") }
            cycle.finish = finish
        }
        if let given = object["loading"] {
            guard let text = given as? String, let loading = CADFatigueRules.Loading(rawValue: text) else {
                throw Failure(description: "cycle.loading must be axial or bending")
            }
            cycle.loading = loading
        }
        if let reliability = try number("reliability", "the percent of parts that must last") { cycle.reliability = reliability }
        if let residual = try number("residualMPa", "the residual stress at the surface in MPa") { cycle.residual = residual * 1e6 }
        if let problem = cycle.problem() { throw Failure(description: "cycle: \(problem)") }
        return cycle
    }

    /// A load marked steady says something only against loads that come and go: without a cycle it is a mistake, named here.
    public static func steadyNeedsCycle(_ loads: [CADLoad]) throws(Failure) {
        if let index = loads.firstIndex(where: \.steady) {
            throw Failure(description: "loads[\(index)].steady goes with cycle: a steady load stays while the others come and go, and no cycle is given")
        }
    }
}
