import Foundation

extension CADStudyReader {
    private static let screwMembers = ["part", "size", "diameterMm", "pitchMm", "grade", "torqueNm", "preloadKN", "method", "threadFriction", "headFriction", "settlingUm"]

    /// Reads the screws of an assembly the way a model writes them, `[{"part": "bolt", "size": "M8", "torqueNm": 25}]`, and names what is
    /// wrong with each before any solver sees it.
    static func screws(_ value: Any?, parts: [String]) throws(Failure) -> [CADScrew] {
        guard let value else { return [] }
        guard let items = value as? [Any] else { throw Failure(description: #"screws must be a list like [{"part": "bolt", "size": "M8", "torqueNm": 25}]"#) }
        var screws: [CADScrew] = []
        for (index, item) in items.enumerated() {
            let path = "screws[\(index)]"
            guard let given = item as? [String: Any] else { throw Failure(description: "\(path) must be an object like {\"part\": \"bolt\", \"size\": \"M8\", \"torqueNm\": 25}") }
            for member in given.keys.sorted() where !screwMembers.contains(member) {
                throw Failure(description: "\(path).\(member) is no member of a screw; the members are \(screwMembers.joined(separator: ", "))")
            }
            guard let part = given["part"] as? String, parts.contains(part) else {
                throw Failure(description: "\(path).part must name the part that is the screw: one of \(parts.joined(separator: ", "))")
            }
            func number(_ member: String, _ meaning: String) throws(Failure) -> Double? {
                guard let found = given[member] else { return nil }
                guard let number = found as? Double else { throw Failure(description: "\(path).\(member) must be a number, \(meaning)") }
                return number
            }
            let diameter: Double
            if let size = given["size"] {
                guard let text = size as? String, text.uppercased().hasPrefix("M"), let millimetres = Double(text.dropFirst()) else {
                    throw Failure(description: "\(path).size must be a metric size like \"M8\"")
                }
                diameter = millimetres / 1000
            } else if let millimetres = try number("diameterMm", "the thread's diameter in mm") {
                diameter = millimetres / 1000
            } else {
                throw Failure(description: "\(path) needs its size, like \"M8\", or diameterMm")
            }
            var screw = CADScrew(
                part: part, diameter: diameter, pitch: try number("pitchMm", "the thread's pitch in mm").map { $0 / 1000 },
                torque: try number("torqueNm", "the tightening torque in N·m"), preload: try number("preloadKN", "the preload in kN").map { $0 * 1000 })
            if let grade = given["grade"] {
                guard let text = grade as? String else { throw Failure(description: "\(path).grade must be a class like \"8.8\"") }
                screw.grade = text
            }
            if let method = given["method"] {
                guard let text = method as? String, let found = CADBoltRules.Method(rawValue: text) else {
                    throw Failure(description: "\(path).method must be one of \(CADBoltRules.Method.allCases.map(\.rawValue).joined(separator: ", "))")
                }
                screw.method = found
            }
            if let friction = try number("threadFriction", "the friction in the thread") { screw.threadFriction = friction }
            if let friction = try number("headFriction", "the friction under the head") { screw.headFriction = friction }
            if let settling = try number("settlingUm", "how far the joint settles, µm") { screw.settling = settling / 1e6 }
            if let problem = screw.problem() { throw Failure(description: "\(path): \(problem)") }
            screws.append(screw)
        }
        return screws
    }
}
