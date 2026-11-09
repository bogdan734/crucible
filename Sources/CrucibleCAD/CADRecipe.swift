import CryptoKit
import Foundation

/// One step of a solid's recipe. Lengths are millimetres, the unit of CAD drawings.
public struct CADFeature: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case box, cylinder, cut, union, common }

    public var kind: Kind
    public var id: String
    public var size: [Double]?
    public var radius: Double?
    public var height: Double?
    public var at: [Double]?
    public var base: String?
    public var tool: String?

    public static func box(_ id: String, size: [Double], at: [Double] = [0, 0, 0]) -> CADFeature {
        CADFeature(kind: .box, id: id, size: size, at: at)
    }

    public static func cylinder(_ id: String, radius: Double, height: Double, at: [Double] = [0, 0, 0]) -> CADFeature {
        CADFeature(kind: .cylinder, id: id, radius: radius, height: height, at: at)
    }

    public static func cut(_ id: String, base: String, tool: String) -> CADFeature {
        CADFeature(kind: .cut, id: id, base: base, tool: tool)
    }
}

/// A solid described as steps. The result is the last step unless `result` names another.
public struct CADRecipe: Codable, Equatable, Sendable {
    public var features: [CADFeature]
    public var result: String?

    public init(features: [CADFeature], result: String? = nil) {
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
}
