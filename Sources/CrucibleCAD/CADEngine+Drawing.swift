import Foundation
import simd

extension CADEngine {
    /// The lines of `recipe`'s solid seen from each of `sides`, in that order: FreeCAD's TechDraw projects the exact solid and
    /// sorts the edges into seen, smooth and hidden. Throws when a step of the recipe fails.
    public func drawing(_ recipe: CADRecipe, sides: [CADDrawing.Side]) async throws -> CADDrawing {
        let reply = try await request([
            "op": "drawing", "recipe": try recipe.resolvedJSON(), "imports": try stageImports(of: recipe).path, "views": sides.map(\.rawValue),
        ])
        guard let views = reply["views"] as? [[String: Any]], views.count == sides.count else {
            throw CADError.failed("the engine's drawing reply does not hold a view for each side")
        }
        return CADDrawing(views: try zip(sides, views).map { try Self.view($1, side: $0) })
    }

    private static func view(_ entry: [String: Any], side: CADDrawing.Side) throws -> CADDrawing.View {
        func strokes(_ name: String) throws -> [CADDrawing.Stroke] {
            guard let list = entry[name] as? [Any] else { throw CADError.failed("the engine's \(side.rawValue) view lacks \(name)") }
            return try list.map(stroke)
        }
        guard let threads = entry["threads"] as? [Any] else { throw CADError.failed("the engine's \(side.rawValue) view lacks threads") }
        return CADDrawing.View(
            side: side, visible: try strokes("visible"), smooth: try strokes("smooth"), hidden: try strokes("hidden"), threads: try threads.map(tapped))
    }

    private static func tapped(_ entry: Any) throws -> CADDrawing.Tapped {
        guard let hole = entry as? [String: Any], let centre = hole["c"] as? [Double], centre.count == 2, let radius = hole["r"] as? Double,
            let thread = hole["thread"] as? String
        else { throw CADError.failed("a tapped hole of the drawing lacks its centre, its radius or its thread") }
        return CADDrawing.Tapped(centre: SIMD2(centre[0], centre[1]), radius: radius, thread: thread)
    }

    static func stroke(_ entry: Any) throws -> CADDrawing.Stroke {
        if let points = entry as? [[Double]], points.allSatisfy({ $0.count == 2 }) {
            return .line(points.map { SIMD2($0[0], $0[1]) })
        }
        if let circle = entry as? [String: Any], let centre = circle["c"] as? [Double], centre.count == 2, let radius = circle["r"] as? Double {
            return .circle(centre: SIMD2(centre[0], centre[1]), radius: radius)
        }
        throw CADError.failed("a stroke of the drawing is neither a line nor a circle")
    }
}
