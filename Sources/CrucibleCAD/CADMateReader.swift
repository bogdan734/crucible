import Foundation

/// Reads a mate the way a model writes it, `{"kind": "concentric", "a": {"part": "block", "axis": "z"}, "b": {"part": "pin",
/// "axis": "z"}}`, and names what is wrong with it before any solver sees it.
public enum CADMateReader {
    public struct Failure: Error, Equatable, CustomStringConvertible {
        public let description: String
    }

    private static let members = ["kind", "a", "b", "value", "flush"]
    private static let endMembers = ["part", "face", "axis", "near", "radius"]

    /// The mate `object` says; `path` names it in a failure.
    public static func mate(from object: [String: Any], path: String) throws(Failure) -> CADMate {
        for member in object.keys.sorted() where !members.contains(member) {
            throw Failure(description: "\(path).\(member) is no member of a mate; the members are \(members.joined(separator: ", "))")
        }
        guard let name = object["kind"] as? String, let kind = CADMate.Kind(rawValue: name) else {
            throw Failure(description: "\(path).kind must be one of \(CADMate.Kind.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        let first = try end(object["a"], path: "\(path).a")
        let second = try end(object["b"], path: "\(path).b")
        var value: Double?
        if let given = object["value"] {
            guard let number = given as? Double else { throw Failure(description: "\(path).value must be a number") }
            value = number
        }
        var flush: Bool?
        if let given = object["flush"] {
            guard let flag = given as? Bool else { throw Failure(description: "\(path).flush must be true or false") }
            flush = flag
        }
        let mate = CADMate(kind, first, second, value: value, flush: flush)
        if let problem = mate.problem() { throw Failure(description: "\(path): \(problem)") }
        return mate
    }

    private static func end(_ value: Any?, path: String) throws(Failure) -> CADMate.End {
        guard let given = value as? [String: Any] else {
            throw Failure(description: "\(path) is required: an end like {\"part\": \"block\", \"face\": \"top\"} or {\"part\": \"pin\", \"axis\": \"z\"}")
        }
        for member in given.keys.sorted() where !endMembers.contains(member) {
            throw Failure(description: "\(path).\(member) is no member of an end; the members are \(endMembers.joined(separator: ", "))")
        }
        guard let part = given["part"] as? String, !part.isEmpty else { throw Failure(description: "\(path).part is required: the id of a part of the assembly") }
        var end = CADMate.End(part: part)
        for member in ["face", "axis"] where given[member] != nil {
            guard let text = given[member] as? String else { throw Failure(description: "\(path).\(member) must be text") }
            if member == "face" { end.face = text } else { end.axis = text }
        }
        if let near = given["near"] {
            guard let point = near as? [Double] else { throw Failure(description: "\(path).near must be a list of numbers, a point [x, y, z] in mm") }
            end.near = point
        }
        if let radius = given["radius"] {
            guard let number = radius as? Double else { throw Failure(description: "\(path).radius must be a number in mm") }
            end.radius = number
        }
        return end
    }
}
