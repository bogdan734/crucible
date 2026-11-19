import Foundation

extension CADStudyReader {
    private static let contactMembers = ["between", "friction", "gap"]
    private static let strikeMembers = ["mass", "speed"]
    private static let alienMembers = ["gravity", "screws", "welded", "cycle"]

    /// Reads a study of parts that touch the way a model writes it: the members of an assembly's study, regions naming their parts, and
    /// `contacts: [{"between": ["ball", "plate"], "friction": 0.2}]` (gap in mm, 0.05 if left out) and `fineSize`, the element size in
    /// mm round each contact. What presses the parts together is a load that moves a face: `{"region": …, "displacement": [0, 0, 0.02]}`,
    /// or a force on a part that only its contacts hold: `{"region": …, "force": [0, 0, -2000]}`, which moves its face until it bears it.
    public static func contactStudy(
        from object: [String: Any], parts: [String], own: [String: CADMaterial], known: [CADMaterial] = []
    ) throws(Failure) -> CADContactStudy {
        var rest = object
        rest.removeValue(forKey: "impact")  // `strike` reads it
        for word in alienMembers where rest[word] != nil { throw Failure(description: "\(word) is no member of a study of contacts: it is for a bonded assembly") }
        let contacts = try contacts(rest.removeValue(forKey: "contacts"), parts: parts)
        var fine: Double?
        if let value = rest.removeValue(forKey: "fineSize") {
            guard let number = value as? Double else { throw Failure(description: "fineSize must be a number, the element size in mm round each contact") }
            fine = number
        }
        let held = try assemblyStudy(from: rest, parts: parts, own: own, known: known)
        let study = CADContactStudy(
            materials: held.materials, contacts: contacts, supports: held.supports, loads: held.loads, meshSize: held.meshSize, fineSize: fine)
        if let problem = study.problem(parts: parts) { throw Failure(description: placed(problem)) }
        return study
    }

    /// Reads what strikes the parts of a study of contacts the way a model writes it: `impact: {"mass": 0.5, "speed": 2}`, kilograms and
    /// metres per second as the body touches. Nil when the study has no impact.
    public static func strike(from object: [String: Any]) throws(Failure) -> CADImpact? {
        guard let value = object["impact"] else { return nil }
        guard let given = value as? [String: Any] else {
            throw Failure(description: #"impact must be an object like {"mass": 0.5, "speed": 2}: the body's mass in kg and its speed in m/s"#)
        }
        for member in given.keys.sorted() where !strikeMembers.contains(member) {
            throw Failure(description: "impact.\(member) is no member of an impact; the members are \(strikeMembers.joined(separator: ", "))")
        }
        func number(_ name: String, _ meaning: String) throws(Failure) -> Double {
            guard let found = given[name] as? Double else { throw Failure(description: "impact.\(name) must be a number, \(meaning)") }
            return found
        }
        let strike = CADImpact(mass: try number("mass", "the mass of the striking body in kg"), speed: try number("speed", "its speed as it touches the parts, in m/s"))
        if let problem = strike.problem() { throw Failure(description: "impact: \(problem)") }
        return strike
    }

    private static func contacts(_ value: Any?, parts: [String]) throws(Failure) -> [CADContact] {
        let hint = #"pairs of parts that touch, like [{"between": ["ball", "plate"], "friction": 0.2}]"#
        var found: [CADContact] = []
        for (index, item) in try list(value, name: "contacts", hint: hint).enumerated() {
            let path = "contacts[\(index)]"
            guard let given = item as? [String: Any] else { throw Failure(description: "\(path) must be an object like {\"between\": [\"ball\", \"plate\"]}") }
            for member in given.keys.sorted() where !contactMembers.contains(member) {
                throw Failure(description: "\(path).\(member) is no member of a contact; the members are \(contactMembers.joined(separator: ", "))")
            }
            guard let between = given["between"] as? [String] else {
                throw Failure(description: "\(path).between must name the two parts that touch: of \(parts.joined(separator: ", "))")
            }
            var contact = CADContact(between: between)
            if let friction = given["friction"] {
                guard let number = friction as? Double else { throw Failure(description: "\(path).friction must be a number, the coefficient of friction") }
                contact.friction = number
            }
            if let gap = given["gap"] {
                guard let number = gap as? Double else { throw Failure(description: "\(path).gap must be a number, mm") }
                contact.gap = number
            }
            if let problem = contact.problem(parts: parts) { throw Failure(description: "\(path): \(problem)") }
            found.append(contact)
        }
        return found
    }
}
