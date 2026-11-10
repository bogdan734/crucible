import Foundation

/// A sketch solved on its own: where the solver puts its elements, how free it still is, and what keeps it from holding.
/// A sketch that does not hold is no error here: the editor draws it and says what is wrong.
public struct CADSketchSolution: Equatable, Sendable {
    /// The elements where the solver left them, in the order of the sketch, every point a number. When the solver gave up
    /// (`solved` is false) they are where the sketch started.
    public var elements: [CADSketch.Element]
    /// How many ways the sketch can still move: 0 when every size and place is fixed.
    public var freedom: Int
    /// The constraints (numbered from 0, as `CADSketch.constraints` is) that contradict others.
    public var conflicting: [Int]
    /// The constraints that only repeat others; the engine refuses a sketch that has one.
    public var redundant: [Int]
    public var solved: Bool
    /// True when the outline made by the elements that are not construction is closed, so that the sketch makes a face.
    public var closed: Bool

    /// Whether the engine can build with the sketch: it holds and has a closed outline.
    public var buildable: Bool { solved && closed }
}

extension CADSketch {
    /// The sketch as the engine reads it: every formula already a number.
    func resolvedJSON(parameters: [String: CADValue]) throws -> Any {
        let encoder = JSONEncoder()
        encoder.userInfo[CADResolver.userInfoKey] = try CADResolver(parameters: parameters)
        return try JSONSerialization.jsonObject(with: encoder.encode(self))
    }
}

extension CADEngine {
    /// Solves `sketch` with `parameters` (the part's own numbers, in millimetres) for the names its formulas use. Throws
    /// when a formula does not evaluate or a constraint names an element the sketch does not have.
    public func solve(_ sketch: CADSketch, parameters: [String: CADValue] = [:]) async throws -> CADSketchSolution {
        let reply = try await request(["op": "sketch", "sketch": try sketch.resolvedJSON(parameters: parameters)])
        guard let elements = reply["elements"], let solved = reply["solved"] as? Bool, let freedom = reply["freedom"] as? Int else {
            throw CADError.failed("the engine's sketch reply is incomplete")
        }
        return CADSketchSolution(
            elements: try JSONDecoder().decode([CADSketch.Element].self, from: JSONSerialization.data(withJSONObject: elements)),
            freedom: freedom, conflicting: reply["conflicting"] as? [Int] ?? [], redundant: reply["redundant"] as? [Int] ?? [],
            solved: solved, closed: reply["closed"] as? Bool ?? false)
    }
}
