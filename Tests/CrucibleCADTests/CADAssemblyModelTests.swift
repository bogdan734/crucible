import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A block 40 x 20 x 10 mm with a 6.4 mm hole at (20, 10), and a pin 6 mm across that fits it.
private enum Stock {
    static let block = CADPartRecipe(features: [
        .box("body", size: [40, 20, 10]), .cylinder("bore", radius: 3.2, height: 10, at: [20, 10, 0]), .cut("block", base: "body", tool: "bore"),
    ])
    static let pin = CADPartRecipe(features: [.cylinder("pin", radius: 3, height: 30)])

    /// The pin stands in the hole, its foot level with the block's.
    static let mates = [
        CADMate(.concentric, .init(part: "block", axis: "z"), .init(part: "pin", axis: "z")),
        CADMate(.coincident, .init(part: "block", face: "bottom"), .init(part: "pin", face: "bottom"), flush: true),
    ]

    static let standing: [ParamKey: ParamValue] = ["x": .number(0.1)]
    /// Lying somewhere off to one side, tilted.
    static let tilted: [ParamKey: ParamValue] = [
        "x": .number(0.007), "y": .number(0.008), "z": .number(0.009), "rx": .number(0.3), "ry": .number(0.2), "rz": .number(0.5),
    ]
}

/// The tunnel with an assembly in it: a block at x = 100 mm and pins that are not in it yet.
@MainActor private struct Bench {
    let store = ProjectStore(registry: FlowKinds.registry)
    let builder = CADPartBuilder()

    func setUp(
        ground: String = "block", block: [ParamKey: ParamValue] = Stock.standing, pin: [ParamKey: ParamValue] = Stock.tilted,
        morePins: [ComponentID] = []
    ) throws {
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Tunnel")), origin: .cli)
        let spec = try CADAssembly.text(of: CADAssemblySpec(ground: ground, mates: Stock.mates))
        try store.apply(.add(Component(id: "asm", kind: "group", name: "Assembly", parent: "tunnel", values: ["assembly": .text(spec)])), origin: .cli)
        try store.apply(try CADPart.new("block", name: "Block", parent: "asm", parameters: [], recipe: Stock.block, values: block), origin: .cli)
        for id in ["pin"] + morePins {
            try store.apply(try CADPart.new(id, name: "Pin", parent: "asm", parameters: [], recipe: Stock.pin, values: pin), origin: .cli)
        }
    }

    func read() throws -> CADAssembly { try CADAssembly.read("asm", in: store.graph, registry: store.registry) }

    func number(_ key: ParamKey, of id: ComponentID) throws -> Double {
        guard case .number(let value)? = store.graph.value(of: id, key: key, registry: store.registry) else { throw Missing() }
        return value
    }

    struct Missing: Error {}
}

private func message(_ work: () throws -> Void) -> String? {
    do {
        try work()
        return nil
    } catch {
        return "\(error)"
    }
}

/// An assembly read from the model, and what is done with its numbers; none of it needs FreeCAD.
@Suite @MainActor struct CADAssemblyModelTests {
    @Test func theMatesTravelWithTheProject() throws {
        let bench = Bench()
        try bench.setUp()
        let reopened = try JSONDecoder().decode(ModelGraph.self, from: JSONEncoder().encode(bench.store.graph))
        let assembly = try CADAssembly.read("asm", in: reopened, registry: bench.store.registry)
        #expect(assembly.spec == CADAssemblySpec(ground: "block", mates: Stock.mates))
        #expect(assembly.parts.map(\.id) == ["block", "pin"])
    }

    @Test func theGroundPartComesFirst() throws {
        let bench = Bench()
        try bench.setUp(ground: "pin")
        #expect(try bench.read().parts.map(\.id) == ["pin", "block"])
    }

    @Test func whatCannotBeSolvedIsNamedWhenItIsRead() throws {
        let ghost = Bench()
        try ghost.setUp(ground: "ghost")
        #expect(message { _ = try ghost.read() } == "ghost is not a part of the assembly (the parts are block, pin)")

        let scaled = Bench()
        try scaled.setUp(pin: Stock.tilted.merging(["scale": .number(2)]) { $1 })
        #expect(message { _ = try scaled.read() } == "pin is scaled, and a mate solves parts at their own size; set its scale back to 1")

        let broken = Bench()
        try broken.setUp()
        try broken.store.apply(.set("asm", "assembly", .text("{\"mates\": 3}")), origin: .cli)
        #expect(message { _ = try broken.read() }?.hasPrefix("the assembly of asm cannot be read: ") == true)
    }

    @Test func onlyWhatMovedIsSet() throws {
        let bench = Bench()
        try bench.setUp(block: Stock.standing.merging(["rz": .number(4)]) { $1 })
        // The block is where it was, though the solver names its turn the other way round; the pin has dropped into the hole.
        let solution = CADAssemblySolution(
            poses: [
                "block": CADPose(position: [0.1, 0, 0], rotation: [0, 0, 4 - 2 * .pi]),
                "pin": CADPose(position: [0.12, 0.01, 0], rotation: [0, 0, 0.5]),
            ], bounds: [:], interferences: [])
        let expected: [Command] = [
            .set("pin", "x", .number(0.12)), .set("pin", "y", .number(0.01)), .set("pin", "z", .number(0)),
            .set("pin", "rx", .number(0)), .set("pin", "ry", .number(0)),
        ]
        #expect(try bench.read().commands(for: solution) == Command.batch(expected))
    }

    @Test func aFormulaOnAPositionIsNamed() throws {
        let bench = Bench()
        try bench.setUp()
        try bench.store.apply(.setFormula("pin", "x", Formula("y")), origin: .cli)
        let solution = CADAssemblySolution(poses: ["pin": CADPose(position: [0.12, 0.01, 0], rotation: [0.3, 0.2, 0.5])], bounds: [:], interferences: [])
        let said = try #require(message { _ = try bench.read().commands(for: solution) })
        #expect(
            said == "x of pin is a formula (y), and solving moves a part by changing its x, y, z, rx, ry and rz; "
                + "free it first with {\"op\": \"set\", \"part\": \"pin\", \"formulas\": {\"x\": \"\"}}", "\(said)")
    }

    @Test func partsNoMateReachesAreUnmated() throws {
        let bench = Bench()
        try bench.setUp(morePins: ["spare"])
        #expect(try bench.read().unmated == ["spare"], "the block is the ground and the pin is mated")
        try bench.store.apply(.set("asm", "assembly", .text(try CADAssembly.text(of: CADAssemblySpec(ground: "block")))), origin: .cli)
        #expect(try bench.read().unmated == ["pin", "spare"], "with no mate at all only the ground is reached")
    }

    @Test func onlyAGroupThatRemembersMatesIsAnAssembly() throws {
        let bench = Bench()
        try bench.setUp()
        #expect(bench.store.graph.components["asm"].map(CADAssembly.isAssembly) == true)
        #expect(bench.store.graph.components["block"].map(CADAssembly.isAssembly) == false, "a part is no assembly")
        try bench.store.apply(.add(Component(id: "plain", kind: "group", name: "Plain", parent: "tunnel")), origin: .cli)
        #expect(bench.store.graph.components["plain"].map(CADAssembly.isAssembly) == false, "a group that stores no mates is only a group")
    }

    @Test func aGroupThatHoldsNoPartsHasNothingToDraw() async throws {
        let bench = Bench()
        try bench.setUp()
        try bench.store.apply(.add(Component(id: "plain", kind: "group", name: "Plain", parent: "tunnel")), origin: .cli)
        await #expect(throws: CADExportError.noParts("plain")) {
            try await bench.builder.drawing("plain", in: bench.store.graph, registry: bench.store.registry, sides: [.front])
        }
    }

    @Test func theExtentIsTheBoxRoundAllTheParts() {
        let solution = CADAssemblySolution(
            poses: [:],
            bounds: ["a": AABB(min: [0, 0, 0], max: [0.04, 0.02, 0.01]), "b": AABB(min: [0.01, 0.005, 0], max: [0.02, 0.015, 0.03])],
            interferences: [])
        #expect(solution.extent.min == [0, 0, 0] && solution.extent.max == [0.04, 0.02, 0.03], "\(solution.extent)")
        #expect(CADAssemblySolution(poses: [:], bounds: [:], interferences: []).extent.isEmpty)
    }

    @Test func theBillOpensAsACSVFile() {
        let lines = [
            CADBillLine(name: "Block", count: 1, ids: ["block"], volume: 7.6783e-6),
            CADBillLine(name: "Pin, 6 mm \"long\"", count: 2, ids: ["pin", "pin2"], volume: 8.482e-7),
        ]
        // A field with a comma or a quote is wrapped in quotes, and its own quotes are doubled.
        let expected = ["name,count,volume_cm3,parts", "Block,1,7.678,block", "\"Pin, 6 mm \"\"long\"\"\",2,0.848,pin pin2"].joined(separator: "\n")
        #expect(CADBillLine.csv(lines) == expected)
    }
}

/// The solver and the bill, which build the parts; the suite waits for `vendor/FreeCAD.app`.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) @MainActor struct CADAssemblySolveTests {
    @Test func solvingMovesThePartsWithOneUndo() async throws {
        let bench = Bench()
        try bench.setUp()
        let before = bench.store.graph
        let assembly = try bench.read()
        let solution = try await assembly.solve(builder: bench.builder)
        try bench.store.apply(try assembly.commands(for: solution), origin: .user)

        // The hole is at (20, 10) of the block, which stands at x = 100 mm; the pin's axis runs through its own origin.
        let place = SIMD3(try bench.number("x", of: "pin"), try bench.number("y", of: "pin"), try bench.number("z", of: "pin"))
        #expect(simd_length(place - [0.12, 0.01, 0]) < 1e-6, "\(place)")
        let turn = ShapeFrame.rotation(rx: try bench.number("rx", of: "pin"), ry: try bench.number("ry", of: "pin"), rz: try bench.number("rz", of: "pin"))
        #expect(simd_length(turn * SIMD3(0, 0, 1) - [0, 0, 1]) < 1e-6, "the pin stands straight")
        #expect(try bench.number("x", of: "block") == 0.1, "the ground part stays")

        bench.store.undo()
        #expect(bench.store.graph == before, "one undo puts every part back")
        await bench.builder.stop()
    }

    @Test func measuringTakesThePartsWhereTheyStand() async throws {
        let bench = Bench()
        try bench.setUp()
        // The pin lies tilted off to one side of the block, and no mate is solved.
        let solution = try await bench.read().measure(builder: bench.builder)
        let pin = try #require(solution.poses["pin"])
        #expect(simd_length(pin.position - [0.007, 0.008, 0.009]) < 1e-9, "no mate moved it: \(pin)")
        #expect(solution.poses["block"]?.position == [0.1, 0, 0])
        #expect(abs(solution.extent.max.x - 0.14) < 1e-9 && solution.extent.min.x < 0.1, "the box takes both parts: \(solution.extent)")
        await bench.builder.stop()
    }

    @Test func bomCountsParts() async throws {
        let bench = Bench()
        try bench.setUp(morePins: ["pin2"])
        let lines = try await bench.read().bom(builder: bench.builder)
        #expect(lines.map(\.name) == ["Block", "Pin"] && lines.map(\.count) == [1, 2], "\(lines)")
        #expect(lines.map(\.ids) == [["block"], ["pin", "pin2"]])
        #expect(abs(lines[0].volume - (40 * 20 * 10 - Double.pi * 3.2 * 3.2 * 10) / 1e9) < 1e-12)
        #expect(abs(lines[1].volume - Double.pi * 3 * 3 * 30 / 1e9) < 1e-12)
        await bench.builder.stop()
    }

    /// The block stands at x = 100 mm with a pin in its hole and a second pin free beside it, at x = 160 mm.
    private func beside(_ bench: Bench) throws {
        try bench.setUp(pin: ["x": .number(0.12), "y": .number(0.01)], morePins: ["pin2"])
        try bench.store.apply(.set("pin2", "x", .number(0.16)), origin: .user)
    }

    @Test func anAssemblyIsDrawnWhereItsPartsStandWithAListOfWhatItIsMadeOf() async throws {
        let bench = Bench()
        try beside(bench)
        let stuff: [(ComponentID, String)] = [("block", "steel"), ("pin", "aluminium"), ("pin2", "aluminium")]
        for (id, material) in stuff { try bench.store.apply(.set(id, "material", .choice(material)), origin: .user) }
        let drawing = try await bench.read().drawing(builder: bench.builder, sides: [.front, .top, .iso])
        // From the block's side at 100 to the far side of the second pin at 163; 30 tall, as the pins are.
        let front = try #require(drawing.views.first { $0.side == .front })
        #expect(abs(front.bounds.size.x - 63) < 1e-6 && abs(front.bounds.size.y - 30) < 1e-6, "\(front.bounds)")
        #expect(drawing.bill.map(\.name) == ["Block", "Pin"] && drawing.bill.map(\.count) == [1, 2], "\(drawing.bill)")
        #expect(drawing.bill.map(\.material) == ["steel", "aluminium"], "\(drawing.bill)")
        let steel = try #require(CADMaterials.named("steel")), aluminium = try #require(CADMaterials.named("aluminium"))
        let block = try #require(drawing.bill[0].mass), pin = try #require(drawing.bill[1].mass)
        #expect(abs(block - (40 * 20 * 10 - Double.pi * 3.2 * 3.2 * 10) * 1e-9 * steel.density) < 1e-9, "\(block) kg")
        #expect(abs(pin - Double.pi * 3 * 3 * 30 * 1e-9 * aluminium.density) < 1e-9, "\(pin) kg")
        // The isometric view says where each line of the bill shows: the two pins are one line, and its balloon may point at either.
        let iso = try #require(drawing.views.first { $0.side == .iso })
        #expect(iso.anchors.map(\.item) == [1, 2], "numbered by the bill, not by the parts: \(iso.anchors.map(\.item))")
        let across = try #require(iso.anchors.first { $0.item == 2 }).points.map(\.x)
        let reach = try #require(across.max()) - (try #require(across.min()))
        #expect(reach > 20, "the points of both pins are offered to the one balloon: \(reach)")
        await bench.builder.stop()
    }

    @Test func theBuilderDrawsAGroupAsItsPartsWhereTheyStandAndAPartAsItself() async throws {
        let bench = Bench()
        try beside(bench)
        try bench.store.apply(.set("block", "material", .choice("steel")), origin: .user)
        let group = try await bench.builder.drawing("asm", in: bench.store.graph, registry: bench.store.registry, sides: [.front])
        #expect(group.bill.map(\.name) == ["Block", "Pin"] && group.bill.map(\.count) == [1, 2], "\(group.bill)")
        let part = try await bench.builder.drawing("block", in: bench.store.graph, registry: bench.store.registry, sides: [.front])
        #expect(part.bill.isEmpty && part.material?.name == "steel", "a part has no list and keeps its material: \(part.bill) \(String(describing: part.material))")
        await bench.builder.stop()
    }

    @Test func aBoltOfTheGroupIsLeftWholeWhereASectionCutsItAlongItsAxis() async throws {
        let bench = Bench()
        try bench.setUp(pin: ["x": .number(0.12), "y": .number(0.01)])
        let bolt = CADPartRecipe(features: [.bolt("bolt", thread: "M8", length: 30)])
        let place: [ParamKey: ParamValue] = ["x": .number(0.16), "y": .number(0.01), "z": .number(0.01)]
        try bench.store.apply(try CADPart.new("bolt", name: "Bolt", parent: "asm", parameters: [], recipe: bolt, values: place), origin: .user)
        // Along y = 10 the plane runs through the axes of the hole, the bolt and the pin.
        let drawing = try await bench.read().drawing(builder: bench.builder, sides: [.front], section: .init(side: .front, at: 10))
        let cut = try #require(drawing.views.first?.cut)
        #expect(cut.owners.sorted() == [0, 0, 2], "the block's two strips and the pin; the bolt, the part between them, has no outline: \(cut.owners)")
        await bench.builder.stop()
    }

    @Test func aPartMarkedWholeIsLeftWholeWhereASectionRunsAlongItsLength() async throws {
        let bench = Bench()
        try bench.setUp(pin: ["x": .number(0.12), "y": .number(0.01)])
        // Along y = 10 the plane runs through the axes of the hole and of the pin, which stands in it.
        let section = CADDrawing.Section(side: .front, at: 10)
        let before = try #require(try await bench.read().drawing(builder: bench.builder, sides: [.front], section: section).views.first?.cut)
        #expect(before.owners.sorted() == [0, 0, 1], "the block's two strips and the pin, which nothing marks: \(before.owners)")
        try bench.store.apply(.set("pin", "section", .choice("whole")), origin: .user)
        let after = try #require(try await bench.read().drawing(builder: bench.builder, sides: [.front], section: section).views.first?.cut)
        #expect(after.owners == [0, 0], "marked, the pin has no outline to hatch: \(after.owners)")
        await bench.builder.stop()
    }

    @Test func aKeyOfTheGroupIsLeftWholeWithoutBeingMarked() async throws {
        let bench = Bench()
        try bench.setUp(pin: ["x": .number(0.12), "y": .number(0.01)])
        let key = CADPartRecipe(features: [.key("key", shaft: 12, length: 20)])
        let place: [ParamKey: ParamValue] = ["x": .number(0.15), "y": .number(0.01)]
        try bench.store.apply(try CADPart.new("key", name: "Key", parent: "asm", parameters: [], recipe: key, values: place), origin: .user)
        // Along y = 10 the plane runs through the middle of the key, which lies along x beside the block, and through the pin.
        let cut = try #require(try await bench.read().drawing(builder: bench.builder, sides: [.front], section: .init(side: .front, at: 10)).views.first?.cut)
        #expect(cut.owners.sorted() == [0, 0, 2], "the block's two strips and the pin; the key, between them in the order, has no outline: \(cut.owners)")
        await bench.builder.stop()
    }

    @Test func anAssemblyIsDrawnPulledApartAlongAnAxisInItsIsometricViewOnly() async throws {
        let bench = Bench()
        try bench.setUp(pin: ["x": .number(0.12), "y": .number(0.01)])
        let sides: [CADDrawing.Side] = [.front, .iso]
        let whole = try await bench.read().drawing(builder: bench.builder, sides: sides)
        let apart = try await bench.read().drawing(builder: bench.builder, sides: sides, exploded: Explosion(group: "asm", axis: .z, factor: 1))
        // The block stands z 0 to 10 and the pin z 0 to 30: the middle of the group is at 15, the block's at 5, the pin's at 15. With a
        // factor of 1 the block goes 10 mm down and the pin does not move.
        let iso = try #require(apart.views.first { $0.side == .iso })
        let trail = try #require(iso.trails.first)
        #expect(iso.trails.count == 1 && trail.count == 2, "one trail, for the block: \(iso.trails)")
        #expect(trail[1].y < trail[0].y && abs(trail[1].x - trail[0].x) < 1e-6, "straight down: \(trail)")
        #expect(abs(simd_length(trail[1] - trail[0]) - 10 * (2.0 / 3).squareRoot()) < 1e-3, "10 mm along z, foreshortened by the isometric view: \(trail)")
        #expect(apart.views.first { $0.side == .front } == whole.views.first { $0.side == .front }, "the other views are not pulled apart")
        #expect(apart.bill == whole.bill, "the list is the same")
        await bench.builder.stop()
    }

    @Test func partsOfOneShapeInTwoMaterialsAreTwoLinesAndAPartWithNoMaterialHasNoMass() async throws {
        let bench = Bench()
        try beside(bench)
        try bench.store.apply(.set("pin", "material", .choice("steel")), origin: .user)
        try bench.store.apply(.set("pin2", "material", .choice("aluminium")), origin: .user)
        let bill = try await bench.read().drawing(builder: bench.builder, sides: [.front]).bill
        #expect(bill.map(\.name) == ["Block", "Pin", "Pin"] && bill.map(\.count) == [1, 1, 1], "\(bill)")
        #expect(bill.map(\.material) == [nil, "steel", "aluminium"], "\(bill)")
        #expect(bill.map { $0.mass != nil } == [false, true, true], "\(bill)")
        await bench.builder.stop()
    }
}
