import CrucibleCore
import Foundation
import simd

/// Which way a cut through the model looks. Every view has x, y or z across the page, another up it, and the plane
/// stands at one value of the third.
public enum SectionPlane: String, Sendable, CaseIterable {
    /// Seen from the side: x (the flow) runs to the right, z up; the plane stands at a y.
    case side
    /// Seen from above: x runs to the right, y up the page; the plane stands at a z.
    case top
    /// Seen from downstream, against the flow: y runs to the right, z up; the plane stands at an x.
    case front

    /// The axes of the page as letters: across it, up it, and the one the plane is perpendicular to.
    public var axisNames: (across: String, up: String, normal: String) {
        let letters = ["x", "y", "z"]
        return (letters[axes.across], letters[axes.up], letters[axes.normal])
    }

    /// World axes (0 is x, 1 is y, 2 is z).
    var axes: (across: Int, up: Int, normal: Int) {
        switch self {
        case .side: (0, 2, 1)
        case .top: (0, 1, 2)
        case .front: (1, 2, 0)
        }
    }
}

public enum SectionError: Error, Equatable, Sendable {
    /// The model has no solid to draw.
    case nothingToDraw
}

/// A cut through the model drawn in characters: a letter for each part, `.` for air, a line of `=` for the floor.
public struct SectionPicture: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public let symbol: Character
        public let id: ComponentID
    }

    /// The page, top row first; the floor line, when there is one, is a row of its own.
    public let rows: [String]
    /// The parts that show in this cut, in the order of the model.
    public let legend: [Entry]
    /// Where the plane stands on the axis it is perpendicular to.
    public let at: Double
    /// What the model spans along that axis, so that a cut that meets nothing can say where the model is.
    public let reach: ClosedRange<Double>
    /// The world values the columns and the rows cover.
    public let horizontal: ClosedRange<Double>
    public let vertical: ClosedRange<Double>
    public let columns: Int
    public let metresPerColumn: Double
    public let metresPerRow: Double
    /// The index in `rows` of the line that stands for z = 0.
    public let floorLine: Int?
}

extension SceneProbe {
    private enum Page {
        static let columns = 20...120
        static let smallestWidth = 8
        static let rows = 4...60
        /// A character is about twice as tall as it is wide.
        static let characterAspect = 2.0
        /// Air around the part on each side, as a share of the side.
        static let margin = 0.05
        static let symbols = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
    }

    /// Cuts the model with a plane and draws what it meets. `at` is where the plane stands; without it the plane goes
    /// through the middle of the model, or through the middle of its biggest body when that cuts nothing. `only` draws
    /// one part and what is added to it, framed alone. `floor` draws the line z = 0 in views that show it.
    public func section(
        _ plane: SectionPlane, at: Double? = nil, columns requested: Int = 80, only: ComponentID? = nil, floor: Bool,
        in graph: ModelGraph, registry: ComponentRegistry
    ) throws -> SectionPicture {
        let program = try ShapeCompiler.compile(graph, bodies: ShapeCompiler.roots(in: graph), registry: registry)
        if let only, !program.nodes.contains(only) { throw ShapeError.unknownComponent(only) }
        let parts = try extents(graph, registry: registry)
        let framed = only.map { [$0] } ?? ShapeCompiler.roots(in: graph)
        let box = framed.reduce(AABB.empty) { $0.union(parts[$1]?.bounds ?? .empty) }
        guard !box.isEmpty else { throw SectionError.nothingToDraw }

        let (across, up, normal) = plane.axes
        let withFloor = floor && plane != .top && only == nil
        var (lowU, highU) = (box.min[up], box.max[up])
        if withFloor { (lowU, highU) = (min(lowU, 0), max(highU, 0)) }
        let marginA = max(Page.margin * box.size[across], 1e-4)
        let marginU = max(Page.margin * (highU - lowU), 1e-4)
        let horizontal = (box.min[across] - marginA)...(box.max[across] + marginA)
        let vertical = (lowU - marginU)...(highU + marginU)
        let (width, height) = (horizontal.upperBound - horizontal.lowerBound, vertical.upperBound - vertical.lowerBound)

        var columns = min(max(requested, Page.columns.lowerBound), Page.columns.upperBound)
        var rowCount = Int((height / (Page.characterAspect * width / Double(columns))).rounded())
        if rowCount > Page.rows.upperBound {
            rowCount = Page.rows.upperBound
            let wanted = width / (height / Double(rowCount) / Page.characterAspect)
            columns = min(max(Int(wanted.rounded()), Page.smallestWidth), Page.columns.upperBound)
        }
        rowCount = max(rowCount, Page.rows.lowerBound)
        let (dx, dy) = (width / Double(columns), height / Double(rowCount))

        let centres = at.map { [$0] } ?? Self.defaultPlanes(normal: normal, box: box, parts: parts, graph: graph)
        let sampler = try ShapeSampler(context: context, program: program)
        let scope = program.nodes.indices.filter { only == nil || Self.isInside(program.nodes[$0], of: only!, graph) }
        let owners = scope.filter { Self.canOwn(program.nodes[$0], graph, registry) }
        let depths = owners.map { Self.depth(of: program.nodes[$0], graph) }
        var picture: SectionPicture?
        for centre in centres {
            var points: [SIMD3<Float>] = []
            points.reserveCapacity(rowCount * columns)
            for row in 0..<rowCount {
                for column in 0..<columns {
                    var point = SIMD3<Double>(repeating: 0)
                    point[across] = horizontal.lowerBound + (Double(column) + 0.5) * dx
                    point[up] = vertical.upperBound - (Double(row) + 0.5) * dy
                    point[normal] = centre
                    points.append(SIMD3<Float>(point))
                }
            }
            let solid: [Float]
            if let only, let index = program.nodes.firstIndex(of: only) {
                solid = sampler.distances(ofNode: index, points)
            } else {
                solid = sampler.distances(points)
            }
            let inside = solid.indices.filter { solid[$0] <= 0 }
            let distances = inside.isEmpty ? [] : owners.map { sampler.distances(ofNode: $0, points) }
            var characters = [Character](repeating: ".", count: points.count)
            var shown = Set<Int>()
            for cell in inside {
                let owner = Self.owner(of: cell, distances: distances, depths: depths)
                characters[cell] = owner < Page.symbols.count ? Page.symbols[owner] : "#"
                shown.insert(owner)
            }
            var rows = (0..<rowCount).map { String(characters[$0 * columns..<($0 + 1) * columns]) }
            var floorLine: Int?
            if withFloor {
                let above = (0..<rowCount).filter { vertical.upperBound - (Double($0) + 0.5) * dy > 0 }.count
                rows.insert(String(repeating: "=", count: columns), at: above)
                floorLine = above
            }
            let legend = shown.sorted().filter { $0 < Page.symbols.count }.map {
                SectionPicture.Entry(symbol: Page.symbols[$0], id: program.nodes[owners[$0]])
            }
            picture = SectionPicture(
                rows: rows, legend: legend, at: centre, reach: box.min[normal]...box.max[normal], horizontal: horizontal, vertical: vertical, columns: columns,
                metresPerColumn: dx, metresPerRow: dy, floorLine: floorLine)
            if !legend.isEmpty { break }
        }
        guard let picture else { throw SectionError.nothingToDraw }
        return picture
    }

    // MARK: Choosing

    /// Through the middle of the model; failing that, through the middle of the body with the biggest box.
    private static func defaultPlanes(normal: Int, box: AABB, parts: [ComponentID: PartExtent], graph: ModelGraph) -> [Double] {
        let middle = box.center[normal]
        func volume(_ box: AABB) -> Double { box.size.x * box.size.y * box.size.z }
        let biggest = ShapeCompiler.roots(in: graph).compactMap { parts[$0]?.bounds }.filter { !$0.isEmpty }.max { volume($0) < volume($1) }
        guard let biggest, abs(biggest.center[normal] - middle) > 1e-9 else { return [middle] }
        return [middle, biggest.center[normal]]
    }

    /// A part that shows in a cut: one that adds to what it is in, or a body of its own.
    private static func canOwn(_ id: ComponentID, _ graph: ModelGraph, _ registry: ComponentRegistry) -> Bool {
        depth(of: id, graph) == 0 || graph.value(of: id, key: "mode", registry: registry) == .choice("add")
    }

    /// How many shapes the node is inside.
    private static func depth(of id: ComponentID, _ graph: ModelGraph) -> Int {
        var depth = 0
        var current = graph.components[id]?.parent
        while let parent = current, let component = graph.components[parent], ShapeKinds.isShape(component.kind) {
            depth += 1
            current = component.parent
        }
        return depth
    }

    private static func isInside(_ id: ComponentID, of ancestor: ComponentID, _ graph: ModelGraph) -> Bool {
        var current: ComponentID? = id
        while let node = current {
            if node == ancestor { return true }
            current = graph.components[node]?.parent
        }
        return false
    }

    /// The index among the owners of the part that a solid cell belongs to: of the parts the cell is inside, the one
    /// added deepest (a bolt on a plate shows as the bolt), and the nearest one when rounding put it outside them all.
    private static func owner(of cell: Int, distances: [[Float]], depths: [Int]) -> Int {
        var best = 0
        for candidate in distances.indices.dropFirst() {
            let (a, b) = (distances[best][cell], distances[candidate][cell])
            let better: Bool
            if (a <= 0) != (b <= 0) {
                better = b <= 0
            } else if a <= 0 {
                better = depths[candidate] > depths[best] || (depths[candidate] == depths[best] && b < a)
            } else {
                better = b < a
            }
            if better { best = candidate }
        }
        return best
    }
}
