import Foundation

extension CADStudyReader {
    private static let environmentMembers = ["class", "years", "outdoors", "celsius", "zincUm"]

    /// Reads where a part lives and for how long the way a model writes it, `{"class": "C3", "years": 20, "outdoors": true}`, and names
    /// what is wrong with it.
    public static func environment(from value: Any) throws(Failure) -> CADEnvironment {
        guard let object = value as? [String: Any] else { throw Failure(description: #"environment must be an object like {"class": "C3", "years": 20}"#) }
        for member in object.keys.sorted() where !environmentMembers.contains(member) {
            throw Failure(description: "environment.\(member) is no member of an environment; the members are \(environmentMembers.joined(separator: ", "))")
        }
        let classes = CADEnvironmentRules.Corrosivity.allCases.map(\.rawValue)
        let named = classes.dropLast().joined(separator: ", ") + " or " + (classes.last ?? "")
        let meaning = "ISO 9223's class of the air round the part, \(named); immersion, soil and chemicals are not covered"
        guard let given = object["class"] else { throw Failure(description: "environment.class is required: \(meaning)") }
        guard let text = given as? String, let corrosivity = CADEnvironmentRules.Corrosivity(rawValue: text.uppercased()) else {
            throw Failure(description: "environment.class must be \(meaning)")
        }
        func number(_ member: String, _ meaning: String) throws(Failure) -> Double? {
            guard let given = object[member] else { return nil }
            guard let value = given as? Double else { throw Failure(description: "environment.\(member) must be a number, \(meaning)") }
            return value
        }
        guard let years = try number("years", "how long the part must last") else {
            throw Failure(description: "environment.years is required: how long the part must last")
        }
        var environment = CADEnvironment(corrosivity: corrosivity, years: years)
        if let given = object["outdoors"] {
            guard let outdoors = given as? Bool else { throw Failure(description: "environment.outdoors must be true or false") }
            environment.outdoors = outdoors
        }
        environment.celsius = try number("celsius", "the temperature the part works at")
        environment.zinc = (try number("zincUm", "the zinc on the steel in µm") ?? 0) * 1e-6
        if let problem = environment.problem() { throw Failure(description: "environment: \(problem)") }
        return environment
    }
}
