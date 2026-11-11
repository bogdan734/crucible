import Foundation
import simd

extension CADEngine {
    /// The flat pattern of `recipe`'s solid: a flat sheet and the flanges bent from it, the last step a flange. `k` places the
    /// neutral line of each bend (see `CADFlatPattern.defaultK`). Throws when a step fails, and when the part is not a sheet with
    /// flanges that all rise along one axis.
    public func flatPattern(_ recipe: CADRecipe, k: Double = CADFlatPattern.defaultK) async throws -> CADFlatPattern {
        let reply = try await request([
            "op": "flat", "recipe": try recipe.resolvedJSON(), "imports": try stageImports(of: recipe).path, "k": k,
        ])
        guard let outline = reply["outline"] as? [[Double]], outline.count >= 4, outline.allSatisfy({ $0.count == 2 }),
            let holes = reply["holes"] as? [Any], let bends = reply["bends"] as? [[String: Any]],
            let thickness = reply["thickness"] as? Double
        else { throw CADError.failed("the engine's flat pattern lacks its outline, holes, bends or thickness") }
        return CADFlatPattern(
            outline: outline.map { SIMD2($0[0], $0[1]) }, holes: try holes.map(Self.stroke), bends: try bends.map(Self.bend),
            thickness: thickness, k: k)
    }

    private static func bend(_ entry: [String: Any]) throws -> CADFlatPattern.Bend {
        guard let from = entry["from"] as? [Double], from.count == 2, let to = entry["to"] as? [Double], to.count == 2,
            let angle = entry["angle"] as? Double, let radius = entry["radius"] as? Double, let raised = entry["raised"] as? Bool
        else { throw CADError.failed("a bend of the engine's flat pattern lacks its line, angle, radius or side") }
        return CADFlatPattern.Bend(from: SIMD2(from[0], from[1]), to: SIMD2(to[0], to[1]), angle: angle, radius: radius, raised: raised)
    }
}
