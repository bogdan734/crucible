import CryptoKit
import Foundation

/// One step of a solid's recipe. Lengths are millimetres, angles degrees; a number may be a formula.
public struct CADFeature: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case box, cylinder
        case cut, union, common
        /// Extrudes `sketch` by `distance` along its normal; joins `base` when one is named.
        case pad
        /// Cuts `base` with `sketch` extruded by `distance`.
        case pocket
        /// Turns `sketch` by `angle` degrees about its own `axis` ("x" or "y"); joins `base` when named.
        case revolve
        /// Rounds the `edges` of `base` with `radius`.
        case fillet
        /// Bevels the `edges` of `base` by `distance`.
        case chamfer
        /// The solid of a STEP file the project keeps, named by `file` (see `CADSources`), in the frame the file draws it in.
        /// `cad_import` makes it; nobody writes one, since nobody knows the hash.
        case `import`
    }

    public var kind: Kind
    public var id: String
    public var size: [CADValue]?
    public var radius: CADValue?
    public var height: CADValue?
    public var at: [CADValue]?
    public var base: String?
    public var tool: String?
    public var sketch: CADSketch?
    public var distance: CADValue?
    public var angle: CADValue?
    public var axis: String?
    /// "all", "vertical", "top", "bottom" or "parallel-x" / "-y" / "-z".
    public var edges: String?
    /// The content hash of the STEP file an `import` reads.
    public var file: String?

    public init(
        kind: Kind, id: String, size: [CADValue]? = nil, radius: CADValue? = nil, height: CADValue? = nil,
        at: [CADValue]? = nil, base: String? = nil, tool: String? = nil, sketch: CADSketch? = nil,
        distance: CADValue? = nil, angle: CADValue? = nil, axis: String? = nil, edges: String? = nil, file: String? = nil
    ) {
        self.kind = kind
        self.id = id
        self.size = size
        self.radius = radius
        self.height = height
        self.at = at
        self.base = base
        self.tool = tool
        self.sketch = sketch
        self.distance = distance
        self.angle = angle
        self.axis = axis
        self.edges = edges
        self.file = file
    }

    public static func box(_ id: String, size: [CADValue], at: [CADValue] = [0, 0, 0]) -> CADFeature {
        CADFeature(kind: .box, id: id, size: size, at: at)
    }

    public static func cylinder(_ id: String, radius: CADValue, height: CADValue, at: [CADValue] = [0, 0, 0]) -> CADFeature {
        CADFeature(kind: .cylinder, id: id, radius: radius, height: height, at: at)
    }

    public static func cut(_ id: String, base: String, tool: String) -> CADFeature {
        CADFeature(kind: .cut, id: id, base: base, tool: tool)
    }

    public static func union(_ id: String, base: String, tool: String) -> CADFeature {
        CADFeature(kind: .union, id: id, base: base, tool: tool)
    }

    public static func pad(_ id: String, sketch: CADSketch, distance: CADValue, base: String? = nil) -> CADFeature {
        CADFeature(kind: .pad, id: id, base: base, sketch: sketch, distance: distance)
    }

    public static func pocket(_ id: String, sketch: CADSketch, distance: CADValue, base: String) -> CADFeature {
        CADFeature(kind: .pocket, id: id, base: base, sketch: sketch, distance: distance)
    }

    public static func fillet(_ id: String, base: String, radius: CADValue, edges: String = "all") -> CADFeature {
        CADFeature(kind: .fillet, id: id, radius: radius, base: base, edges: edges)
    }

    public static func imported(_ id: String, file: String) -> CADFeature {
        CADFeature(kind: .import, id: id, file: file)
    }
}

/// A solid described as steps. The result is the last step unless `result` names another.
public struct CADRecipe: Codable, Equatable, Sendable {
    public var parameters: [String: CADValue]
    public var features: [CADFeature]
    public var result: String?

    public init(parameters: [String: CADValue] = [:], features: [CADFeature], result: String? = nil) {
        self.parameters = parameters
        self.features = features
        self.result = result
    }

    /// The same recipe always has the same hash; the engine caches by it.
    public var hash: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(self)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined().prefix(24).description
    }

    /// The recipe as the engine reads it: every formula already a number.
    func resolvedJSON() throws -> Any {
        let encoder = JSONEncoder()
        encoder.userInfo[CADResolver.userInfoKey] = try CADResolver(parameters: parameters)
        return try JSONSerialization.jsonObject(with: encoder.encode(self))
    }
}
