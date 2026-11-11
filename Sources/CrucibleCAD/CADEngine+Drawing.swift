import Foundation
import simd

extension CADEngine {
    /// The lines of `recipe`'s solid seen from each of `sides`, in that order: FreeCAD's TechDraw projects the exact solid and
    /// sorts the edges into seen, smooth and hidden. With a `section`, the view of its side is of the part cut across and the views
    /// that look along the plane say where it stands. Throws when a step of the recipe fails or the section cannot be cut.
    public func drawing(_ recipe: CADRecipe, sides: [CADDrawing.Side], section: CADDrawing.Section? = nil) async throws -> CADDrawing {
        try await drawn(
            ["recipe": try recipe.resolvedJSON(), "imports": try stageImports(of: recipe).path], sides: sides, section: section)
    }

    /// The lines of the parts of an assembly, each where it stands, as one solid: what a view of the assembly shows, with the parts
    /// in front hiding those behind. A section cuts every part it meets. There are no holes cut for threads to name (the parts'
    /// steps are not here), so the sheet writes the diameter of each. With `explode`, a move for each part in metres, the isometric view
    /// shows the parts moved apart that way, with a trail from the middle of each part that moved to where it went; the other views show
    /// the parts where they stand.
    public func drawing(
        placing parts: [CADAssemblyPart], sides: [CADDrawing.Side], section: CADDrawing.Section? = nil, explode: [SIMD3<Double>]? = nil
    ) async throws -> CADDrawing {
        if let explode, explode.count != parts.count { throw CADError.failed("an exploded view needs one move for each part: \(explode.count) for \(parts.count)") }
        let placed = parts.map { part -> [String: Any] in
            [
                "name": part.name, "step": part.step.path, "position": Self.millimetres(part.pose.position), "rotation": Self.degrees(part.pose.rotation),
                "fastener": part.fastener, "whole": part.whole,
            ]
        }
        var what: [String: Any] = ["parts": placed]
        if let explode { what["explode"] = explode.map(Self.millimetres) }
        return try await drawn(what, sides: sides, section: section)
    }

    private func drawn(_ what: [String: Any], sides: [CADDrawing.Side], section: CADDrawing.Section?) async throws -> CADDrawing {
        var message: [String: Any] = what.merging(["op": "drawing", "views": sides.map(\.rawValue)]) { first, _ in first }
        if let section {
            var cut: [String: Any] = ["side": section.side.rawValue]
            if let at = section.at { cut["at"] = at }
            message["section"] = cut
        }
        let reply = try await request(message)
        guard let views = reply["views"] as? [[String: Any]], views.count == sides.count else {
            throw CADError.failed("the engine's drawing reply does not hold a view for each side")
        }
        guard let volume = reply["volume"] as? Double else { throw CADError.failed("the engine's drawing reply does not hold the volume of the part") }
        return CADDrawing(views: try zip(sides, views).map { try Self.view($1, side: $0) }, volume: volume)
    }

    private static func view(_ entry: [String: Any], side: CADDrawing.Side) throws -> CADDrawing.View {
        func strokes(_ name: String) throws -> [CADDrawing.Stroke] {
            guard let list = entry[name] as? [Any] else { throw CADError.failed("the engine's \(side.rawValue) view lacks \(name)") }
            return try list.map(stroke)
        }
        guard let threads = entry["threads"] as? [Any] else { throw CADError.failed("the engine's \(side.rawValue) view lacks threads") }
        guard let bores = entry["bores"] as? [Any] else { throw CADError.failed("the engine's \(side.rawValue) view lacks bores") }
        guard let arcs = entry["arcs"] as? [Any] else { throw CADError.failed("the engine's \(side.rawValue) view lacks arcs") }
        return CADDrawing.View(
            side: side, visible: try strokes("visible"), smooth: try strokes("smooth"), hidden: try strokes("hidden"), threads: try threads.map(tapped),
            bores: try bores.map(bore), arcs: try arcs.map(arc), cut: try (entry["cut"] as? [String: Any]).map(cut),
            cutLine: try (entry["cutLine"] as? [String: Any]).map(cutLine), anchors: try (entry["anchors"] as? [Any] ?? []).map(anchor),
            trails: try (entry["trails"] as? [Any] ?? []).map { try ends($0, of: "trail") },
            axes: try (entry["axes"] as? [Any] ?? []).map { try ends($0, of: "axis") })
    }

    /// The two ends of a line that a view carries, a trail or an axis.
    private static func ends(_ entry: Any, of what: String) throws -> [SIMD2<Double>] {
        guard let points = entry as? [[Double]], points.count == 2, points.allSatisfy({ $0.count == 2 }) else {
            throw CADError.failed("a \(what) of the drawing is not two points")
        }
        return points.map { SIMD2($0[0], $0[1]) }
    }

    private static func anchor(_ entry: Any) throws -> CADDrawing.Anchor {
        guard let found = entry as? [String: Any], let part = found["part"] as? Int, let points = found["points"] as? [[Double]], points.allSatisfy({ $0.count == 2 })
        else { throw CADError.failed("an anchor of the drawing lacks its part or its points") }
        return CADDrawing.Anchor(item: part + 1, points: points.map { SIMD2($0[0], $0[1]) })
    }

    private static func arc(_ entry: Any) throws -> CADDrawing.Arc {
        guard let piece = entry as? [String: Any], let centre = piece["c"] as? [Double], centre.count == 2, let radius = piece["r"] as? Double,
            let middle = piece["mid"] as? Double, let span = piece["span"] as? Double
        else { throw CADError.failed("an arc of the drawing lacks its centre, its radius, its middle or its span") }
        return CADDrawing.Arc(centre: SIMD2(centre[0], centre[1]), radius: radius, middle: middle, span: span)
    }

    private static func cut(_ entry: [String: Any]) throws -> CADDrawing.Cut {
        guard let at = entry["at"] as? Double, let loops = entry["loops"] as? [[[Double]]], loops.allSatisfy({ $0.allSatisfy { $0.count == 2 } }) else {
            throw CADError.failed("the cut face of a section lacks its place or its outlines")
        }
        guard let owners = entry["owners"] as? [Int], owners.count == loops.count else {
            throw CADError.failed("the cut face of a section does not say which part each outline is of")
        }
        return CADDrawing.Cut(at: at, loops: loops.map { $0.map { SIMD2($0[0], $0[1]) } }, owners: owners)
    }

    private static func cutLine(_ entry: [String: Any]) throws -> CADDrawing.CutLine {
        guard let from = entry["from"] as? [Double], from.count == 2, let to = entry["to"] as? [Double], to.count == 2, let look = entry["look"] as? [Double],
            look.count == 2
        else { throw CADError.failed("the cutting line of a section lacks its ends or the way it is looked at") }
        return CADDrawing.CutLine(from: SIMD2(from[0], from[1]), to: SIMD2(to[0], to[1]), look: SIMD2(look[0], look[1]))
    }

    private static func bore(_ entry: Any) throws -> CADDrawing.Bore {
        guard let hole = entry as? [String: Any], let centre = hole["c"] as? [Double], centre.count == 2, let radius = hole["r"] as? Double,
            let depth = hole["depth"] as? Double
        else { throw CADError.failed("a bore of the drawing lacks its centre, its radius or its depth") }
        return CADDrawing.Bore(centre: SIMD2(centre[0], centre[1]), radius: radius, depth: depth, angle: hole["angle"] as? Double)
    }

    private static func tapped(_ entry: Any) throws -> CADDrawing.Tapped {
        guard let hole = entry as? [String: Any], let centre = hole["c"] as? [Double], centre.count == 2, let radius = hole["r"] as? Double,
            let thread = hole["thread"] as? String
        else { throw CADError.failed("a tapped hole of the drawing lacks its centre, its radius or its thread") }
        return CADDrawing.Tapped(centre: SIMD2(centre[0], centre[1]), radius: radius, thread: thread)
    }

    static func stroke(_ entry: Any) throws -> CADDrawing.Stroke {
        if let points = entry as? [[Double]], points.allSatisfy({ $0.count == 2 }) {
            let run = points.map { SIMD2($0[0], $0[1]) }
            return circle(through: run).map { .circle(centre: $0.centre, radius: $0.radius) } ?? .line(run)
        }
        if let circle = entry as? [String: Any], let centre = circle["c"] as? [Double], centre.count == 2, let radius = circle["r"] as? Double {
            return .circle(centre: SIMD2(centre[0], centre[1]), radius: radius)
        }
        throw CADError.failed("a stroke of the drawing is neither a line nor a circle")
    }

    /// The circle a run of points goes once round, for an edge that is a circle and is not described as one, a spline: the ends of a loft,
    /// the outline of a sphere. Nil for a run that is not closed, for fewer than eight points (a polygon could pass for a circle), and for a
    /// curve that leaves the circle through three of its points by more than a thousandth of a millimetre and a hundred-thousandth of its
    /// radius.
    static func circle(through run: [SIMD2<Double>]) -> (centre: SIMD2<Double>, radius: Double)? {
        guard run.count >= 8, let first = run.first, simd_distance(first, run[run.count - 1]) < 1e-5 else { return nil }
        let p = run[run.count / 3] - first, q = run[2 * run.count / 3] - first
        let twice = 2 * (p.x * q.y - p.y * q.x)
        guard abs(twice) > 1e-9 else { return nil }
        let (pp, qq) = (simd_length_squared(p), simd_length_squared(q))
        let centre = first + SIMD2((q.y * pp - p.y * qq) / twice, (p.x * qq - q.x * pp) / twice)
        let radius = simd_distance(first, centre)
        guard run.allSatisfy({ abs(simd_distance($0, centre) - radius) <= 1e-3 + 1e-5 * radius }) else { return nil }
        return (centre, radius)
    }
}
