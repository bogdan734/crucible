import Foundation

extension CADStudyReader {
    /// The members of `cad_wear` that say how a joint slides, as against those of the study that finds the force pressing it.
    public static let wearMembers = ["between", "slidePerCycleMm", "cycles", "lubrication", "pairing", "allowableMm"]

    /// Reads how a joint slides and is oiled the way a model writes it, `{"between": ["shaft", "bush"], "slidePerCycleMm": 10, "cycles":
    /// 1e6, "lubrication": "good"}`, and names what is wrong with it.
    public static func wear(from object: [String: Any]) throws(Failure) -> CADWear {
        guard let between = object["between"] as? [String] else {
            throw Failure(description: #"between must name two parts of the assembly, like ["shaft", "bush"]"#)
        }
        func number(_ member: String, _ meaning: String) throws(Failure) -> Double? {
            guard let given = object[member] else { return nil }
            guard let value = given as? Double else { throw Failure(description: "\(member) must be a number, \(meaning)") }
            return value
        }
        func choice<Choice: RawRepresentable & CaseIterable>(_ member: String, _: Choice.Type) throws(Failure) -> Choice? where Choice.RawValue == String {
            let names = Choice.allCases.map(\.rawValue)
            let words = names.dropLast().joined(separator: ", ") + " or " + (names.last ?? "")
            guard let given = object[member] else { return nil }
            guard let text = given as? String, let chosen = Choice(rawValue: text) else { throw Failure(description: "\(member) must be \(words)") }
            return chosen
        }
        let slideMeaning = "how far the faces slide each cycle in mm: a stroke, or an angle in radians times a radius"
        guard let slide = try number("slidePerCycleMm", slideMeaning) else { throw Failure(description: "slidePerCycleMm is required: \(slideMeaning)") }
        guard let cycles = try number("cycles", "how many times the faces slide") else { throw Failure(description: "cycles is required: how many times the faces slide") }
        guard let lubrication = try choice("lubrication", CADWearRules.Lubrication.self) else {
            throw Failure(description: "lubrication is required: dry, poor, good or excellent")
        }
        return CADWear(
            between: between, slide: slide * 1e-3, cycles: cycles, lubrication: lubrication, pairing: try choice("pairing", CADWearRules.Pairing.self),
            allowable: try number("allowableMm", "the depth that may be worn in mm").map { $0 * 1e-3 })
    }
}
