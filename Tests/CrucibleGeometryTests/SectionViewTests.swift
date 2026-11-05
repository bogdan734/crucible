import CrucibleCore
import CrucibleGPU
import Testing

@testable import CrucibleGeometry

@Suite(.serialized) struct SectionViewTests {
    let registry = ShapeKinds.registry
    let probe: SceneProbe

    init() throws { probe = SceneProbe(context: try GPUContext()) }

    private func graph(_ components: [Component]) throws -> ModelGraph {
        var graph = ModelGraph()
        for component in components { graph = try graph.applying(.add(component), registry: registry).graph }
        return graph
    }

    private func node(_ id: ComponentID, _ kind: String, parent: ComponentID? = nil, _ values: [ParamKey: ParamValue] = [:]) -> Component {
        Component(id: id, kind: kind, name: id.raw, parent: parent, values: values)
    }

    private static let unit: [ParamKey: ParamValue] = ["sizeX": .number(1), "sizeY": .number(1), "sizeZ": .number(1)]

    /// The first and last page column, and the first and last page row, that hold `symbol`.
    private func extent(of symbol: Character, in picture: SectionPicture) -> (columns: ClosedRange<Int>, rows: ClosedRange<Int>)? {
        let rows = picture.rows.indices.filter { picture.rows[$0].contains(symbol) }
        let columns = picture.rows.flatMap { row in row.enumerated().filter { $0.element == symbol }.map(\.offset) }
        guard let firstRow = rows.min(), let lastRow = rows.max(), let firstColumn = columns.min(), let lastColumn = columns.max() else { return nil }
        return (firstColumn...lastColumn, firstRow...lastRow)
    }

    @Test func drawsABoxWhereItIs() throws {
        let scene = try graph([node("b", "box", ["x": .number(1), "z": .number(0.5), "sizeX": .number(2), "sizeY": .number(1), "sizeZ": .number(1)])])
        let picture = try probe.section(.side, columns: 40, floor: false, in: scene, registry: registry)
        let found = try #require(extent(of: "A", in: picture))
        let (dx, dy) = (picture.metresPerColumn, picture.metresPerRow)
        let left = picture.horizontal.lowerBound + Double(found.columns.lowerBound) * dx
        let right = picture.horizontal.lowerBound + Double(found.columns.upperBound + 1) * dx
        let top = picture.vertical.upperBound - Double(found.rows.lowerBound) * dy
        let bottom = picture.vertical.upperBound - Double(found.rows.upperBound + 1) * dy
        #expect(abs(left - 0) <= dx && abs(right - 2) <= dx, "x from \(left) to \(right)")
        #expect(abs(bottom - 0) <= dy && abs(top - 1) <= dy, "z from \(bottom) to \(top)")
        #expect(picture.legend == [.init(symbol: "A", id: "b")])
        #expect(abs(picture.at) < 1e-6)
        #expect(picture.rows.allSatisfy { $0.count == picture.columns })
    }

    @Test func aHoleShowsAsAGap() throws {
        let scene = try graph([
            node("plate", "box", ["z": .number(0.5), "sizeX": .number(2), "sizeY": .number(2), "sizeZ": .number(0.2)]),
            node("hole", "cylinder", parent: "plate", ["radius": .number(0.3), "length": .number(1), "mode": .choice("cut")]),
        ])
        let top = try probe.section(.top, columns: 40, floor: false, in: scene, registry: registry)
        let middle = Array(top.rows[top.rows.count / 2])
        let centre = middle.count / 2
        #expect(middle[centre] == ".", "the hole is air: \(String(middle))")
        #expect(middle[centre - 8] == "A" && middle[centre + 8] == "A", "the plate is solid around it: \(String(middle))")
        // The hole is a cut, so it takes no letter of its own.
        #expect(top.legend.map(\.id) == ["plate"])
        // Cut through the hole from the side, the plate has a gap in the middle.
        let side = try probe.section(.side, columns: 40, floor: false, in: scene, registry: registry)
        let row = try #require(side.rows.first { $0.contains("A") })
        let letters = Array(row)
        #expect(letters.first { $0 != "." } == "A" && letters.contains("."))
        let solid = letters.indices.filter { letters[$0] == "A" }
        #expect(zip(solid, solid.dropFirst()).contains { $1 - $0 > 5 }, "a gap between the two walls: \(row)")
    }

    @Test func floorRowIsDrawn() throws {
        let resting = try graph([node("b", "box", ["z": .number(0.5), "sizeX": .number(1), "sizeY": .number(1), "sizeZ": .number(1)])])
        let picture = try probe.section(.side, columns: 40, floor: true, in: resting, registry: registry)
        let line = try #require(picture.rows.firstIndex { $0.allSatisfy { $0 == "=" } })
        #expect(picture.rows[line - 1].contains("A"), "the box stands right on the floor line")
        #expect(picture.rows[(line + 1)...].allSatisfy { !$0.contains("A") }, "nothing is under the floor")
        #expect(picture.floorLine == line)

        let floating = try graph([node("b", "box", ["z": .number(1), "sizeX": .number(1), "sizeY": .number(1), "sizeZ": .number(1)])])
        let air = try probe.section(.side, columns: 40, floor: true, in: floating, registry: registry)
        let airLine = try #require(air.rows.firstIndex { $0.allSatisfy { $0 == "=" } })
        #expect(!air.rows[airLine - 1].contains("A"), "there is air between the floor and the box")

        let withoutFloor = try probe.section(.side, columns: 40, floor: false, in: resting, registry: registry)
        #expect(withoutFloor.floorLine == nil && !withoutFloor.rows.contains { $0.contains("=") })
        // Seen from above the floor is everywhere, so no line is drawn.
        let above = try probe.section(.top, columns: 40, floor: true, in: resting, registry: registry)
        #expect(above.floorLine == nil)
    }

    @Test func legendNamesTheBodies() throws {
        let scene = try graph([
            node("body", "box", ["sizeX": .number(2), "sizeY": .number(1), "sizeZ": .number(1)]),
            node("wing", "box", ["y": .number(3), "sizeX": .number(2), "sizeY": .number(1), "sizeZ": .number(1)]),
            node("pin", "cylinder", parent: "body", ["radius": .number(0.1), "length": .number(3)]),
        ])
        let middle = try probe.section(.side, columns: 60, floor: false, in: scene, registry: registry)
        // The wing stands at y = 3, far from this cut; the pin is part of the body and is drawn over it.
        #expect(middle.legend.map(\.id) == ["body", "pin"])
        let symbols = Dictionary(uniqueKeysWithValues: middle.legend.map { ($0.id, $0.symbol) })
        #expect(middle.rows.contains { $0.contains(symbols["pin"] ?? "?") })
        // A letter stays with its part from one cut to the next.
        let wing = try probe.section(.side, at: 3, columns: 60, floor: false, in: scene, registry: registry)
        #expect(wing.legend.map(\.id) == ["wing"])
        #expect(wing.legend.first?.symbol == "C" && abs(wing.at - 3) < 1e-9)
    }

    @Test func zoomsOnOnePart() throws {
        let scene = try graph([
            node("plate", "box", ["z": .number(0.5), "sizeX": .number(2), "sizeY": .number(2), "sizeZ": .number(0.2)]),
            node("bolt", "cylinder", parent: "plate", ["radius": .number(0.01), "length": .number(0.1)]),
        ])
        let picture = try probe.section(.side, columns: 40, only: "bolt", floor: true, in: scene, registry: registry)
        #expect(picture.horizontal.upperBound - picture.horizontal.lowerBound < 0.05)
        #expect(picture.legend.map(\.id) == ["bolt"])
        // A part framed alone is drawn without the floor, which is far away.
        #expect(picture.floorLine == nil)
        #expect(extent(of: "A", in: picture) != nil)
    }

    @Test func theCutSizeIsBounded() throws {
        let scene = try graph([node("tall", "box", ["z": .number(2), "sizeX": .number(0.2), "sizeY": .number(0.2), "sizeZ": .number(4)])])
        let tall = try probe.section(.side, columns: 500, floor: false, in: scene, registry: registry)
        #expect(tall.rows.count <= 60 && tall.columns <= 120 && tall.columns >= 8)
        let found = try #require(extent(of: "A", in: tall))
        let (width, height) = (Double(found.columns.count) * tall.metresPerColumn, Double(found.rows.count) * tall.metresPerRow)
        #expect(abs(width - 0.2) <= 2 * tall.metresPerColumn && abs(height - 4) <= 2 * tall.metresPerRow)
    }

    @Test func aModelWithNoSolidHasNothingToDraw() throws {
        let empty = try graph([
            node("block", "box"),
            node("eraser", "box", parent: "block", ["sizeX": .number(3), "sizeY": .number(3), "sizeZ": .number(3), "mode": .choice("cut")]),
        ])
        #expect(throws: SectionError.nothingToDraw) {
            try probe.section(.side, floor: false, in: empty, registry: registry)
        }
    }
}
