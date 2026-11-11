import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleUI

private let engineIsThere = CADEngine.isAvailable()

/// A block 40 × 20 × 10 mm with a bore 3.2 mm in radius, in a wind tunnel; `wall` is a number of the part.
@MainActor private struct Bench {
    static let block: [CADFeature] = [
        .box("body", size: [40, 20, 10]), .cylinder("bore", radius: 3.2, height: 10, at: [20, 10, 0]), .cut("block", base: "body", tool: "bore"),
    ]
    static let blockVolume = (40 * 20 * 10 - Double.pi * 3.2 * 3.2 * 10) / 1e9

    let store = ProjectStore(registry: FlowKinds.registry)
    let builder = CADPartBuilder()
    let tree: FeatureTreeModel

    init(features: [CADFeature] = Bench.block, builder given: Bool = true) throws {
        tree = FeatureTreeModel(store: store, builder: given ? builder : nil)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .cli)
        let part = try CADPart.new(
            "block", name: "Блок", parent: "tunnel", parameters: [CADPart.length("wall", mm: 4)],
            recipe: CADPartRecipe(features: features), values: ["z": .number(0.5)])
        try store.apply(part, origin: .cli)
    }

    func recipe() throws -> CADPartRecipe { try CADPart.recipe(of: try #require(store.graph.components["block"])) }
    func step(_ id: String) throws -> CADFeature { try #require(try recipe().features.first { $0.id == id }) }
}

/// What the tree shows of a part's steps; none of it needs the engine.
@MainActor @Suite struct FeatureTreeRowsTests {
    @Test func listsTheStepsInOrderWithWhatEachUses() throws {
        let rows = try Bench().tree.rows(of: "block")
        #expect(rows.map(\.id) == ["body", "bore", "block"])
        #expect(rows.map(\.title) == ["Ящик", "Цилиндр", "Вычитание"])
        #expect(rows.map(\.summary) == ["40 × 20 × 10 мм", "радиус 3,2 · высота 10 мм", "«body» минус «bore»"])
        #expect(rows.map(\.uses) == [[], [], ["body", "bore"]])
        #expect(rows.map(\.isResult) == [false, false, true])
        #expect(rows.map(\.canRemove) == [false, false, true], "a step that others build on stays")
    }

    @Test func aTextShowsItsWordsAsTypedAndItsLettersItsThicknessAndItsPlaceAsNumbers() throws {
        let bench = try Bench(features: Bench.block + [.text("mark", "Вал 8", capHeight: 5, height: 1, at: [10, 5, "wall"], centered: true)])
        let rows = bench.tree.rows(of: "block")
        let mark = try #require(rows.first { $0.id == "mark" })
        #expect(mark.title == "Текст" && mark.summary == "«Вал 8», буквы 5 мм · толщина 1 мм" && mark.words == "Вал 8")
        #expect(mark.numbers.map(\.field) == [.capHeight, .height, .at(0), .at(1), .at(2)], "\(mark.numbers.map(\.field))")
        #expect(mark.numbers.map(\.label) == ["высота букв", "толщина", "положение x", "положение y", "положение z"])
        #expect(mark.numbers.map(\.text) == ["5", "1", "10", "5", "wall"])
        #expect(rows.filter { $0.id != "mark" }.allSatisfy { $0.words == nil }, "a step that is no text has no words")
    }

    @Test func aBoltShowsItsThreadAsTypedAndItsLengthAndPlaceAsNumbers() throws {
        let bench = try Bench(features: Bench.block + [.bolt("screw", thread: "M8", length: 30, at: [20, 10, "wall"]), .nut("nut", thread: "M8")])
        let rows = bench.tree.rows(of: "block")
        let screw = try #require(rows.first { $0.id == "screw" }), nut = try #require(rows.first { $0.id == "nut" })
        #expect(screw.title == "Болт" && screw.summary == "M8 × 30 мм" && screw.thread == "M8" && screw.words == nil)
        #expect(screw.numbers.map(\.field) == [.length, .at(0), .at(1), .at(2)] && screw.numbers.map(\.text) == ["30", "20", "10", "wall"])
        #expect(screw.numbers.first?.label == "длина под головкой")
        #expect(nut.title == "Гайка" && nut.summary == "M8" && nut.thread == "M8" && nut.numbers.map(\.field) == [.at(0), .at(1), .at(2)])
        #expect(rows.filter { $0.id != "screw" && $0.id != "nut" }.allSatisfy { $0.thread == nil }, "a step that is no fastener has no thread")
    }

    @Test func aSpringShowsItsCoilItsWireItsHeightItsTurnsAndItsPlaceAsNumbers() throws {
        let bench = try Bench(features: Bench.block + [.spring("coil", radius: 8, wire: 2, height: 30, turns: 5, at: [20, 10, "wall"])])
        let coil = try #require(bench.tree.rows(of: "block").first { $0.id == "coil" })
        #expect(coil.title == "Пружина" && coil.summary == "радиус 8 · проволока 2 · высота 30 мм · 5 витков", "\(coil.summary)")
        #expect(coil.numbers.map(\.field) == [.radius, .wire, .height, .turns, .at(0), .at(1), .at(2)], "\(coil.numbers.map(\.field))")
        #expect(coil.numbers.map(\.label) == ["наружный радиус", "диаметр проволоки", "высота", "число витков", "положение x", "положение y", "положение z"])
        #expect(coil.numbers.map(\.text) == ["8", "2", "30", "5", "20", "10", "wall"])
    }

    @Test func aStepNamedAsTheResultIsTheResultWhereverItStands() throws {
        let bench = try Bench()
        try bench.store.apply(.set("block", "recipe", .text(try CADPart.text(of: CADPartRecipe(features: Bench.block, result: "bore")))), origin: .user)
        let rows = bench.tree.rows(of: "block")
        #expect(rows.map(\.isResult) == [false, true, false])
        #expect(rows.map(\.canRemove) == [false, false, true], "the result cannot be removed, the step after it can")
    }

    @Test func numbersAreTheMembersAStepCanBeEditedBy() throws {
        let rows = try Bench().tree.rows(of: "block")
        let body = try #require(rows.first { $0.id == "body" })
        #expect(body.numbers.map(\.field) == [.size(0), .size(1), .size(2), .at(0), .at(1), .at(2)])
        #expect(body.numbers.map(\.text) == ["40", "20", "10", "0", "0", "0"])
        #expect(body.numbers.map(\.label) == ["длина", "ширина", "высота", "положение x", "положение y", "положение z"])
        let bore = try #require(rows.first { $0.id == "bore" })
        #expect(bore.numbers.map(\.field) == [.radius, .height, .at(0), .at(1), .at(2)])
        #expect(bore.numbers.map(\.text) == ["3,2", "10", "20", "10", "0"])
        #expect(try #require(rows.first { $0.id == "block" }).numbers.isEmpty, "a boolean step has no numbers of its own")
    }

    @Test func aFormulaShowsAsItWasTyped() throws {
        let bench = try Bench(features: [.box("body", size: ["wall * 6", 20, 10])])
        let body = try #require(bench.tree.rows(of: "block").first)
        #expect(body.numbers.first?.text == "wall * 6" && body.summary == "wall * 6 × 20 × 10 мм")
    }

    @Test func aSketchStepShowsItsPlaneOffsetAndDimensions() throws {
        let bench = try Bench(features: [.pad("plate", sketch: .rectangle(width: 20, height: 10), distance: 5)])
        let plate = try #require(bench.tree.rows(of: "block").first)
        #expect(plate.title == "Выдавливание" && plate.summary == "эскиз на XY, на 5 мм")
        // The rectangle fixes its corner on the origin (index 8), then its width and height: the two sizes are the numbers.
        #expect(plate.numbers.map(\.field) == [.distance, .offset, .dimension(9), .dimension(10)], "\(plate.numbers.map(\.field))")
        #expect(plate.numbers.map(\.text) == ["5", "0", "20", "10"])
        #expect(plate.numbers.map(\.label) == ["высота", "сдвиг плоскости", "длина 1", "длина 2"])
    }

    @Test func aLoftShowsItsSectionsAndTheNumbersOfEach() throws {
        let sections: [CADSketch] = [.circle(radius: 10), .rectangle(width: 20, height: 10, at: [-10, -5], plane: .xy, offset: 30)]
        let bench = try Bench(features: [.loft("smooth", sections: sections), .loft("straight", sections: sections, ruled: true)])
        let rows = bench.tree.rows(of: "block")
        #expect(rows.map(\.title) == ["По сечениям", "По сечениям"])
        #expect(rows.map(\.summary) == ["сечений: 2, плавно", "сечений: 2, прямыми линиями"])
        #expect(rows.map(\.hasSketch) == [false, false], "the sketch editor opens one sketch, and a loft has several")
        // The circle's constraints are its radius and the two distances of its centre; the rectangle's are eight of shape, the two
        // distances of its corner and its two sizes. Only those with a number are numbers.
        let numbers = try #require(rows.first).numbers
        #expect(
            numbers.map(\.field) == [
                .sectionOffset(0), .sectionDimension(0, 0), .sectionDimension(0, 1), .sectionDimension(0, 2),
                .sectionOffset(1), .sectionDimension(1, 8), .sectionDimension(1, 9), .sectionDimension(1, 10), .sectionDimension(1, 11),
            ], "\(numbers.map(\.field))")
        #expect(
            numbers.map(\.label) == [
                "сечение 1 · сдвиг плоскости", "сечение 1 · радиус", "сечение 1 · расстояние по x", "сечение 1 · расстояние по y",
                "сечение 2 · сдвиг плоскости", "сечение 2 · расстояние по x", "сечение 2 · расстояние по y", "сечение 2 · длина 1", "сечение 2 · длина 2",
            ], "\(numbers.map(\.label))")
        #expect(numbers.map(\.text) == ["0", "10", "0", "0", "30", "-10", "-5", "20", "10"])
    }

    @Test func aSweepShowsItsBendItsPointsAndItsOutline() throws {
        let bench = try Bench(features: [
            .sweep("rail", sketch: .circle(radius: 5), path: [[0, 0, 0], [0, 0, "wall"], [50, 0, 50]], radius: 20),
            .sweep("rod", sketch: .circle(radius: 5), path: [[0, 0, 0], [0, 0, 50]]),
        ])
        let rows = bench.tree.rows(of: "block")
        #expect(rows.map(\.title) == ["По траектории", "По траектории"])
        #expect(rows.map(\.summary) == ["эскиз на XY по пути из 3 точек, изгиб радиус 20 мм", "эскиз на XY по пути из 2 точек"])
        #expect(rows.map(\.hasSketch) == [true, true], "the outline can be drawn")
        let rail = try #require(rows.first)
        var fields: [FeatureTreeModel.Field] = [.radius]
        for point in 0..<3 { for axis in 0..<3 { fields.append(.pathPoint(point, axis)) } }
        fields += [.offset, .dimension(0), .dimension(1), .dimension(2)]
        #expect(rail.numbers.map(\.field) == fields, "\(rail.numbers.map(\.field))")
        #expect(rail.numbers.map(\.text) == ["20", "0", "0", "0", "0", "0", "wall", "50", "0", "50", "0", "5", "0", "0"], "\(rail.numbers.map(\.text))")
        #expect(rail.numbers.prefix(5).map(\.label) == ["радиус изгиба", "точка 1 · x", "точка 1 · y", "точка 1 · z", "точка 2 · x"])
        #expect(try #require(rows.last).numbers.first?.field == .pathPoint(0, 0), "a straight path has no bend")
    }

    @Test func aMoveShowsItsStepAndATurnItsAngleAndItsAxisThroughTheOriginByDefault() throws {
        let bench = try Bench(features: Bench.block + [
            .move("away", base: "block", step: [5, "wall", -2]), .rotate("tilt", base: "away", axis: "y", angle: 30),
            .rotate("far", base: "tilt", axis: "x", angle: "wall * 10", at: [0, 7, 8]),
        ])
        let rows = bench.tree.rows(of: "block")
        let away = try #require(rows.first { $0.id == "away" }), tilt = try #require(rows.first { $0.id == "tilt" }), far = try #require(rows.first { $0.id == "far" })
        #expect(away.title == "Перемещение" && away.summary == "«block» на 5; wall; -2 мм" && away.uses == ["block"])
        #expect(away.numbers.map(\.field) == [.step(0), .step(1), .step(2)] && away.numbers.map(\.label) == ["сдвиг x", "сдвиг y", "сдвиг z"])
        #expect(away.numbers.map(\.text) == ["5", "wall", "-2"])
        #expect(tilt.title == "Поворот" && tilt.summary == "«away» на 30° вокруг оси y")
        #expect(tilt.numbers.map(\.field) == [.angle, .at(0), .at(1), .at(2)] && tilt.numbers.map(\.text) == ["30", "0", "0", "0"], "the origin is the default, and is shown")
        #expect(tilt.numbers.map(\.label) == ["угол", "ось через x", "ось через y", "ось через z"])
        #expect(far.numbers.map(\.text) == ["wall * 10", "0", "7", "8"])
    }

    @Test func aFilletOrAChamferShowsTheCornersOfItsBoxOnlyWhenItHasOne() throws {
        let bench = try Bench(features: Bench.block + [
            CADFeature(kind: .chamfer, id: "rim", base: "block", distance: 1, edges: "top", within: [[14, 9, -1], ["wall", 21, 11]]),
            .fillet("every", base: "block", radius: 1),
        ])
        let rows = bench.tree.rows(of: "block")
        let rim = try #require(rows.first { $0.id == "rim" }), every = try #require(rows.first { $0.id == "every" })
        #expect(rim.summary == "«block», фаска 1 мм, рёбра: верхние в рамке" && every.summary == "«block», радиус 1 мм, рёбра: все")
        var fields: [FeatureTreeModel.Field] = [.distance]
        for corner in 0..<2 { for axis in 0..<3 { fields.append(.within(corner, axis)) } }
        #expect(rim.numbers.map(\.field) == fields, "\(rim.numbers.map(\.field))")
        #expect(rim.numbers.map(\.text) == ["1", "14", "9", "-1", "wall", "21", "11"], "\(rim.numbers.map(\.text))")
        #expect(rim.numbers.prefix(3).map(\.label) == ["размер фаски", "рамка · угол 1 · x", "рамка · угол 1 · y"])
        #expect(every.numbers.map(\.field) == [.radius], "no box, no corners")
    }

    @Test func aPadOrAPocketShowsItsTaperOnlyWhenItsWallsLean() throws {
        let bench = try Bench(features: [
            .pad("post", sketch: .rectangle(width: 20, height: 20), distance: 10, taper: "wall"),
            .pad("straight", sketch: .rectangle(width: 20, height: 20), distance: 10),
            .pocket("dimple", sketch: .circle(radius: 5), distance: -4, base: "post", taper: 10),
        ])
        let rows = bench.tree.rows(of: "block")
        let post = try #require(rows.first { $0.id == "post" }), straight = try #require(rows.first { $0.id == "straight" })
        let dimple = try #require(rows.first { $0.id == "dimple" })
        #expect(post.summary == "эскиз на XY, на 10 мм, уклон wall°" && straight.summary == "эскиз на XY, на 10 мм")
        #expect(dimple.summary == "эскиз на XY, на -4 мм, уклон 10° из «post»")
        #expect(post.numbers.prefix(2).map(\.field) == [.distance, .taper] && post.numbers.prefix(2).map(\.label) == ["высота", "уклон"])
        #expect(post.numbers.prefix(2).map(\.text) == ["10", "wall"])
        #expect(!straight.numbers.map(\.field).contains(.taper), "no taper, no number for it")
        #expect(dimple.numbers.prefix(2).map(\.label) == ["глубина", "уклон"])
    }

    @Test func aFlangeShowsItsHeightItsBendAndTheEndsOfItsLine() throws {
        let bench = try Bench(features: [
            .box("sheet", size: [100, 60, 2]),
            .flange("bent", base: "sheet", from: [0, 0, 0], to: ["wall", 0, 0], toward: "top", height: 20),
            .flange("hem", base: "bent", from: [0, 60, 0], to: [100, 60, 0], toward: "bottom", height: 10, radius: 3, angle: 135),
        ])
        let rows = bench.tree.rows(of: "block")
        let bent = try #require(rows.first { $0.id == "bent" }), hem = try #require(rows.first { $0.id == "hem" })
        #expect(bent.title == "Отгибка" && bent.uses == ["sheet"])
        #expect(bent.summary == "«sheet», вверх на 90°, стенка 20 мм" && hem.summary == "«bent», вниз на 135°, стенка 10 мм, радиус изгиба 3 мм")
        var lines: [FeatureTreeModel.Field] = []
        for end in 0..<2 { for axis in 0..<3 { lines.append(.line(end, axis)) } }
        #expect(bent.numbers.map(\.field) == [.height, .angle] + lines, "a flange has no radius number until it is given one: \(bent.numbers.map(\.field))")
        #expect(bent.numbers.map(\.text) == ["20", "90", "0", "0", "0", "wall", "0", "0"], "\(bent.numbers.map(\.text))")
        #expect(bent.numbers.prefix(3).map(\.label) == ["высота стенки", "угол", "линия · начало · x"])
        #expect(hem.numbers.map(\.field) == [.height, .radius, .angle] + lines && hem.numbers.prefix(3).map(\.label) == ["высота стенки", "радиус изгиба", "угол"])
        #expect(hem.numbers.map(\.text) == ["10", "3", "135", "0", "60", "0", "100", "60", "0"], "\(hem.numbers.map(\.text))")
    }

    @Test func onlyAStepWithASketchCanBeDrawnAndOnlyWhereFreeCADIs() throws {
        let features = Bench.block + [.pad("plate", sketch: .rectangle(width: 20, height: 10), distance: 5)]
        let bench = try Bench(features: features)
        #expect(bench.tree.rows(of: "block").map(\.hasSketch) == [false, false, false, true])
        #expect(bench.tree.canDraw)
        #expect(bench.tree.sketchSource(of: "plate", in: "block")?.sketch == .rectangle(width: 20, height: 10))
        #expect(bench.tree.sketchSource(of: "body", in: "block") == nil, "a box has no sketch")
        #expect(bench.tree.sketchSource(of: "gone", in: "block") == nil)
        let without = try Bench(features: features, builder: false)
        #expect(!without.tree.canDraw && without.tree.sketchSource(of: "plate", in: "block") == nil)
    }

    @Test func anArrayShowsItsCountAndItsStepOrItsCircle() throws {
        let bench = try Bench(features: Bench.block + [
            .linearArray("row", base: "bore", count: 4, step: [10, 0, "wall"]),
            .circularArray("ring", base: "bore", count: 6, axis: "z"),
            .circularArray("arc", base: "bore", count: 3, axis: "x", at: [1, 2, 3], angle: 180),
        ])
        let rows = bench.tree.rows(of: "block")
        let row = try #require(rows.first { $0.id == "row" }), ring = try #require(rows.first { $0.id == "ring" })
        let arc = try #require(rows.first { $0.id == "arc" })
        #expect([row.title, ring.title] == ["Линейный массив", "Круговой массив"])
        #expect(row.summary == "«bore» × 4, шаг 10; 0; wall мм" && row.uses == ["bore"])
        #expect(ring.summary == "«bore» × 6 вокруг z" && arc.summary == "«bore» × 3 вокруг x, 180°")
        #expect(row.numbers.map(\.field) == [.count, .step(0), .step(1), .step(2)])
        #expect(row.numbers.map(\.label) == ["число копий", "шаг x", "шаг y", "шаг z"])
        #expect(row.numbers.map(\.text) == ["4", "10", "0", "wall"])
        // The defaults of a circle are shown, so that they can be changed: a full circle about the axis through the origin.
        #expect(ring.numbers.map(\.field) == [.count, .angle, .at(0), .at(1), .at(2)])
        #expect(ring.numbers.map(\.label) == ["число копий", "угол", "ось через x", "ось через y", "ось через z"])
        #expect(ring.numbers.map(\.text) == ["6", "360", "0", "0", "0"] && arc.numbers.map(\.text) == ["3", "180", "1", "2", "3"])
    }

    @Test func aShellShowsItsWallAndTheFacesLeftOpen() throws {
        let bench = try Bench(features: Bench.block + [.shell("cup", base: "block", distance: "wall", faces: ["top", "front"])])
        let cup = try #require(bench.tree.rows(of: "block").first { $0.id == "cup" })
        #expect(cup.title == "Оболочка" && cup.summary == "«block», стенка wall мм, открыто: верх, перед" && cup.uses == ["block"])
        #expect(cup.numbers.map(\.field) == [.distance] && cup.numbers.map(\.label) == ["толщина стенки"] && cup.numbers.map(\.text) == ["wall"])
    }

    @Test func aMirrorShowsItsAxisAndTheDefaultsOfItsPlane() throws {
        let bench = try Bench(features: Bench.block + [.mirror("both", base: "block", axis: "y"), .mirror("far", base: "both", axis: "x", at: [4, "wall", 0])])
        let rows = bench.tree.rows(of: "block")
        let both = try #require(rows.first { $0.id == "both" }), far = try #require(rows.first { $0.id == "far" })
        #expect(both.title == "Зеркало" && both.summary == "«block» + отражение, плоскость ⟂ y" && both.uses == ["block"])
        #expect(both.numbers.map(\.field) == [.at(0), .at(1), .at(2)] && both.numbers.map(\.text) == ["0", "0", "0"], "the origin is the default, and is shown")
        #expect(both.numbers.map(\.label) == ["плоскость через x", "плоскость через y", "плоскость через z"])
        #expect(far.numbers.map(\.text) == ["4", "wall", "0"])
    }

    @Test func aHoleShowsItsSizeItsDepthAndItsHead() throws {
        let bench = try Bench(features: Bench.block + [
            .hole("plain", base: "block", at: [5, 5, 10], axis: "z", radius: 1, distance: -4),
            .hole("bored", base: "plain", at: [30, 10, 10], axis: "z", radius: 2, distance: "wall", headRadius: 4, height: 3),
            .hole("sunk", base: "bored", at: [35, 5, 10], axis: "x", radius: 1, distance: 5, headRadius: 2, angle: 90),
        ])
        let rows = bench.tree.rows(of: "block")
        let plain = try #require(rows.first { $0.id == "plain" }), bored = try #require(rows.first { $0.id == "bored" })
        let sunk = try #require(rows.first { $0.id == "sunk" })
        #expect([plain.title, bored.title, sunk.title] == ["Отверстие", "Отверстие", "Отверстие"] && plain.uses == ["block"])
        #expect(plain.summary == "«block», радиус 1, на -4 мм вдоль z")
        #expect(bored.summary == "«plain», радиус 2, на wall мм вдоль z, цековка радиус 4 на 3 мм")
        #expect(sunk.summary == "«bored», радиус 1, на 5 мм вдоль x, зенковка радиус 2, угол 90°")
        #expect(plain.numbers.map(\.field) == [.radius, .distance, .at(0), .at(1), .at(2)])
        #expect(plain.numbers.map(\.label) == ["радиус", "глубина", "положение x", "положение y", "положение z"])
        #expect(plain.numbers.map(\.text) == ["1", "-4", "5", "5", "10"])
        #expect(bored.numbers.map(\.field).suffix(2) == [.headRadius, .height] && bored.numbers.map(\.label).suffix(2) == ["радиус головки", "глубина цековки"])
        #expect(sunk.numbers.map(\.field).suffix(2) == [.headRadius, .angle] && sunk.numbers.map(\.label).last == "угол зенковки")
    }

    @Test func aHoleWithAThreadShowsItInPlaceOfItsRadius() throws {
        let tapped = CADFeature(kind: .hole, id: "tapped", at: [5, 5, 10], base: "block", distance: -4, axis: "z", thread: "M6")
        let clear = CADFeature(kind: .hole, id: "clear", at: [30, 10, 10], base: "tapped", distance: -4, axis: "z", thread: "M8", fit: "medium")
        let bench = try Bench(features: Bench.block + [tapped, clear, .hole("plain", base: "clear", at: [35, 5, 10], axis: "z", radius: 1, distance: -4)])
        let rows = bench.tree.rows(of: "block")
        let first = try #require(rows.first { $0.id == "tapped" }), second = try #require(rows.first { $0.id == "clear" })
        let plain = try #require(rows.first { $0.id == "plain" })
        #expect(first.summary == "«block», M6 под резьбу, на -4 мм вдоль z" && first.thread == "M6")
        #expect(second.summary == "«tapped», M8 под болт, зазор medium, на -4 мм вдоль z" && second.thread == "M8")
        #expect(first.numbers.map(\.field) == [.distance, .at(0), .at(1), .at(2)], "the thread gives the size: there is no radius to type")
        #expect(plain.thread == nil && plain.numbers.first?.field == .radius, "a hole sized by its radius has no thread to type")
    }

    @Test func aPartThatIsNotOneHasNoRows() throws {
        #expect(try Bench().tree.rows(of: "tunnel").isEmpty && Bench().tree.rows(of: "nowhere").isEmpty)
    }

    @Test func aStepOthersUseIsNotRemoved() async throws {
        let bench = try Bench()
        let before = bench.store.graph, journal = bench.store.journal.count
        #expect(await bench.tree.remove("body", in: "block") == .rejected("Шаг «body» нужен шагу «block»"))
        #expect(await bench.tree.remove("nothing", in: "block") == .rejected("Нет шага «nothing»"))
        #expect(bench.store.graph == before && bench.store.journal.count == journal)
    }

    @Test func aStepCannotComeBeforeWhatItBuildsOn() async throws {
        let bench = try Bench()
        let before = bench.store.graph
        #expect(await bench.tree.move("block", to: 0, in: "block") == .rejected("Шаг «block» строится на «body», а перед ним такого нет"))
        #expect(bench.store.graph == before)
    }

    @Test func withoutTheEngineNothingIsEdited() async throws {
        let bench = try Bench(builder: false)
        let before = bench.store.graph
        let why = "FreeCAD не найден: деталь не пересобрать"
        #expect(await bench.tree.edit(.size(0), of: "body", to: "50", in: "block") == .rejected(why))
        #expect(await bench.tree.remove("block", in: "block") == .rejected(why))
        #expect(await bench.tree.add(.box, to: "block") == .rejected(why))
        await bench.tree.buildAll()
        #expect(bench.tree.problem == why)
        #expect(bench.store.graph == before)
    }

    @Test func textBecomesANumberOrAFormula() {
        #expect(FeatureTreeModel.value(from: " 12,5 ") == .number(12.5))
        #expect(FeatureTreeModel.value(from: "= wall * 2") == .formula("wall * 2"))
        #expect(FeatureTreeModel.value(from: "wall*1,5") == .formula("wall*1.5"))
        #expect(FeatureTreeModel.value(from: "  ") == nil && FeatureTreeModel.value(from: "=") == nil)
    }
}

/// Edits that rebuild the solid with FreeCAD.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct FeatureTreeEditTests {
    private func volume(_ outcome: FeatureTreeModel.Outcome) -> Double {
        if case .applied(let volume) = outcome { return volume }
        Issue.record("not applied: \(outcome)")
        return .nan
    }

    @Test func anEditedNumberRebuildsTheSolidAndIsOneUndo() async throws {
        let bench = try Bench()
        await bench.tree.buildAll()
        #expect(bench.tree.problem == nil)
        let before = bench.store.graph, key = try #require(ShapeKinds.cadPartKey(of: "block", in: before, registry: bench.store.registry))
        let outcome = await bench.tree.edit(.size(0), of: "body", to: "50", in: "block")
        #expect(abs(volume(outcome) - (50 * 20 * 10 - Double.pi * 3.2 * 3.2 * 10) / 1e9) < 1e-12)
        #expect(try bench.step("body").size == [50, 20, 10])
        #expect(try #require(ShapeKinds.cadPartKey(of: "block", in: bench.store.graph, registry: bench.store.registry)) != key)

        bench.store.undo()
        #expect(bench.store.graph == before, "one undo takes the whole edit back")
        #expect(MeshStore.shared.report(key) != nil)
        await bench.builder.stop()
    }

    @Test func aFormulaStaysAFormula() async throws {
        let bench = try Bench()
        let outcome = await bench.tree.edit(.size(1), of: "body", to: "= wall * 6", in: "block")
        #expect(abs(volume(outcome) - (40 * 24 * 10 - Double.pi * 3.2 * 3.2 * 10) / 1e9) < 1e-12)
        #expect(try bench.step("body").size?[1] == .formula("wall * 6"))
        await bench.builder.stop()
    }

    @Test func aNumberTheStepsCannotUseLeavesThePartAsItWas() async throws {
        let bench = try Bench()
        let before = bench.store.graph, journal = bench.store.journal.count
        guard case .rejected(let why) = await bench.tree.edit(.size(0), of: "body", to: "nope * 2", in: "block") else {
            Issue.record("a formula with an unknown name was applied")
            return
        }
        #expect(why.contains("nope"), "\(why)")
        #expect(await bench.tree.edit(.radius, of: "body", to: "3", in: "block") == .rejected("У шага «body» нет такого числа"))
        #expect(await bench.tree.edit(.size(0), of: "gone", to: "3", in: "block") == .rejected("Нет шага «gone»"))
        #expect(await bench.tree.edit(.size(0), of: "body", to: " ", in: "block") == .rejected("Введите значение"))
        #expect(bench.store.graph == before && bench.store.journal.count == journal)
        await bench.builder.stop()
    }

    @Test func otherWordsRebuildTheLettersAndTheHeightOfTheCapitalsChangesThem() async throws {
        let bench = try Bench(features: [.text("mark", "I", capHeight: 8, height: 2)])
        let alone = volume(await bench.tree.edit(words: "II", of: "mark", in: "block"))
        #expect(try bench.step("mark").text == "II" && alone > 0)
        // Letters twice as tall are twice as wide and as long: four times the area, at the same thickness.
        let doubled = volume(await bench.tree.edit(.capHeight, of: "mark", to: "16", in: "block"))
        #expect(abs(doubled / alone - 4) < 1e-9, "\(doubled / alone)")
        await bench.builder.stop()
    }

    @Test func wordsTheFontCannotDrawAreRefusedAndLeaveThePartAsItWas() async throws {
        let bench = try Bench(features: [.text("mark", "Вал", capHeight: 8, height: 2)])
        let before = bench.store.graph, journal = bench.store.journal.count
        guard case .rejected(let why) = await bench.tree.edit(words: "A日", of: "mark", in: "block") else {
            Issue.record("a letter DejaVu Sans lacks was taken")
            return
        }
        #expect(why.contains("日"), "\(why)")
        guard case .rejected(let blank) = await bench.tree.edit(words: "  ", of: "mark", in: "block") else {
            Issue.record("blank words were taken")
            return
        }
        #expect(blank.contains("nothing to draw"), "\(blank)")
        #expect(await bench.tree.edit(words: "x", of: "gone", in: "block") == .rejected("Нет шага «gone»"))
        #expect(bench.store.graph == before && bench.store.journal.count == journal)
        await bench.builder.stop()
    }

    @Test func theWireAndTheTurnsOfASpringAreChangedInTheTreeAndTheWireItIsMadeOfFollows() async throws {
        // The wire is a tube along the helix, so its volume is its section times the length of the helix.
        func wire(outer: Double, wire: Double, height: Double, turns: Double) -> Double {
            let round = 2 * Double.pi * (outer - wire / 2), pitch = (height - wire) / turns
            return Double.pi * wire * wire / 4 * turns * (round * round + pitch * pitch).squareRoot() / 1e9
        }
        let bench = try Bench(features: [.spring("coil", radius: 10, wire: 2, height: 40, turns: 6)])
        let thinner = volume(await bench.tree.edit(.wire, of: "coil", to: "1.5", in: "block"))
        #expect(abs(thinner / wire(outer: 10, wire: 1.5, height: 40, turns: 6) - 1) < 1e-4, "\(thinner)")
        let longer = volume(await bench.tree.edit(.turns, of: "coil", to: "8", in: "block"))
        #expect(abs(longer / wire(outer: 10, wire: 1.5, height: 40, turns: 8) - 1) < 1e-4, "\(longer)")
        let before = bench.store.graph
        guard case .rejected(let why) = await bench.tree.edit(.turns, of: "coil", to: "40", in: "block") else {
            Issue.record("a coil of 40 turns was taken")
            return
        }
        #expect(why.contains("at most 30"), "\(why)")
        #expect(bench.store.graph == before)
        await bench.builder.stop()
    }

    @Test func anotherThreadResizesTheFastenerAndOneThatIsNotMadeIsRefused() async throws {
        let bench = try Bench(features: [.bolt("screw", thread: "M8", length: 30)])
        let small = volume(await bench.tree.edit(thread: "M6", of: "screw", in: "block"))
        #expect(try bench.step("screw").thread == "M6")
        // A head 10 across its flats and 4 high, a shank 6 thick and 30 long.
        #expect(abs(small - (3.0.squareRoot() / 2 * 100 * 4 + Double.pi * 9 * 30) / 1e9) < 1e-12, "\(small)")
        #expect(abs(volume(await bench.tree.edit(.length, of: "screw", to: "40", in: "block")) - (small * 1e9 + Double.pi * 9 * 10) / 1e9) < 1e-12)
        let before = bench.store.graph
        guard case .rejected(let why) = await bench.tree.edit(thread: "M7", of: "screw", in: "block") else {
            Issue.record("a thread that is not made was taken")
            return
        }
        #expect(why.contains("M7") && why.contains("M20"), "\(why)")
        #expect(bench.store.graph == before)
        await bench.builder.stop()
    }

    @Test func aBearingShowsItsNumberAsTypedAndAKeyItsShaftAndLengthAsNumbers() throws {
        let bench = try Bench(features: Bench.block + [.bearing("brg", designation: "6204", at: [0, 0, 20]), .key("k", shaft: 20, length: 30)])
        let rows = bench.tree.rows(of: "block")
        let bearing = try #require(rows.first { $0.id == "brg" }), key = try #require(rows.first { $0.id == "k" })
        #expect(bearing.title == "Подшипник" && bearing.summary == "6204" && bearing.designation == "6204" && bearing.numbers.map(\.field) == [.at(0), .at(1), .at(2)])
        #expect(key.title == "Шпонка" && key.summary == "для вала 20 мм × 30 мм" && key.designation == nil)
        #expect(key.numbers.map(\.field) == [.shaft, .length, .at(0), .at(1), .at(2)] && key.numbers.prefix(2).map(\.label) == ["диаметр вала", "длина"])
        #expect(rows.filter { $0.id != "brg" }.allSatisfy { $0.designation == nil }, "a step that is no bearing has no number")
    }

    @Test func aBoltShowsItsHeadAsTypedAndNothingElseHasOne() throws {
        let bench = try Bench(features: Bench.block + [.bolt("hexed", thread: "M8", length: 30), .bolt("capped", thread: "M8", length: 30, head: "socket"), .nut("nut", thread: "M8")])
        let rows = bench.tree.rows(of: "block")
        #expect(rows.first { $0.id == "hexed" }?.head == "hex" && rows.first { $0.id == "capped" }?.head == "socket", "a bolt that says nothing has the hexagon head")
        #expect(rows.filter { $0.id != "hexed" && $0.id != "capped" }.allSatisfy { $0.head == nil })
    }

    @Test func anotherBearingNumberReplacesTheBearingAndOneThatIsNotMadeIsRefused() async throws {
        let bench = try Bench(features: [.bearing("brg", designation: "6204")])
        let bigger = volume(await bench.tree.edit(designation: "6205", of: "brg", in: "block"))
        #expect(try bench.step("brg").designation == "6205")
        #expect(abs(bigger - Double.pi / 4 * (52 * 52 - 25 * 25) * 15 / 1e9) < 1e-12, "a 6205 is 25 inside, 52 outside and 15 wide: \(bigger)")
        let before = bench.store.graph
        guard case .rejected(let why) = await bench.tree.edit(designation: "7000", of: "brg", in: "block") else {
            Issue.record("a bearing that is not made was taken")
            return
        }
        #expect(why.contains("no bearing 7000"), "\(why)")
        #expect(bench.store.graph == before)
        await bench.builder.stop()
    }

    @Test func anotherHeadIsPutOnABoltAndAnyOtherWordIsRefused() async throws {
        let bench = try Bench(features: [.bolt("screw", thread: "M8", length: 30)])
        let capped = volume(await bench.tree.edit(head: "socket", of: "screw", in: "block"))
        #expect(try bench.step("screw").head == "socket")
        #expect(abs(capped - (Double.pi / 4 * 169 * 8 - 3.0.squareRoot() / 2 * 36 * 4 + Double.pi / 4 * 64 * 30) / 1e9) < 1e-12, "\(capped)")
        let before = bench.store.graph
        guard case .rejected(let why) = await bench.tree.edit(head: "round", of: "screw", in: "block") else {
            Issue.record("a head that is not made was taken")
            return
        }
        #expect(why.contains("head must be hex or socket"), "\(why)")
        #expect(bench.store.graph == before)
        await bench.builder.stop()
    }

    @Test func aBearingNumberAndABoltHeadBelongToTheirOwnSteps() async throws {
        let bench = try Bench(features: Bench.block + [.bolt("screw", thread: "M8", length: 30), .nut("nut", thread: "M8"), .bearing("brg", designation: "6204")])
        for other in ["body", "nut", "screw"] {
            #expect(await bench.tree.edit(designation: "6204", of: other, in: "block") == .rejected("Шаг «\(other)» — не подшипник"))
        }
        for other in ["body", "nut", "brg"] {
            #expect(await bench.tree.edit(head: "socket", of: other, in: "block") == .rejected("Шаг «\(other)» — не болт"))
        }
    }

    @Test func aThreadBelongsToAFastenerOnly() async throws {
        let bench = try Bench()
        #expect(await bench.tree.edit(thread: "M8", of: "body", in: "block") == .rejected("Шаг «body» — не болт, гайка, шайба или отверстие"))
        await bench.builder.stop()
    }

    @Test func aHolesThreadIsRetypedAndItsFitStays() async throws {
        let drill = CADFeature(kind: .hole, id: "drill", at: [8, 10, 10], base: "block", distance: -20, axis: "z", thread: "M6", fit: "medium")
        let bench = try Bench(features: Bench.block + [drill])
        let bigger = volume(await bench.tree.edit(thread: "M8", of: "drill", in: "block"))
        let step = try bench.step("drill")
        #expect(step.thread == "M8" && step.fit == "medium" && step.radius == nil)
        // A 9 mm hole through the 10 mm block, where the bore of the block already is.
        #expect(abs(bigger - (Bench.blockVolume * 1e9 - Double.pi * 4.5 * 4.5 * 10) / 1e9) < 1e-12, "\(bigger)")
        await bench.builder.stop()
    }

    @Test func aHoleSizedByItsRadiusTakesNoThreadBesideIt() async throws {
        let bench = try Bench(features: Bench.block + [.hole("plain", base: "block", at: [8, 10, 10], axis: "z", radius: 1, distance: -4)])
        let before = bench.store.graph
        guard case .rejected(let why) = await bench.tree.edit(thread: "M6", of: "plain", in: "block") else {
            Issue.record("a thread was put beside a radius")
            return
        }
        #expect(why.contains("a radius or a thread, not both"), "\(why)")
        #expect(bench.store.graph == before)
        await bench.builder.stop()
    }

    @Test func wordsBelongToATextStepOnly() async throws {
        let bench = try Bench()
        #expect(await bench.tree.edit(words: "x", of: "body", in: "block") == .rejected("Шаг «body» — не текст"))
        await bench.builder.stop()
    }

    @Test func aSketchDimensionChangesTheSolid() async throws {
        let bench = try Bench(features: [.pad("plate", sketch: .rectangle(width: 20, height: 10), distance: 5)])
        #expect(abs(volume(await bench.tree.edit(.dimension(9), of: "plate", to: "30", in: "block")) - 30 * 10 * 5 / 1e9) < 1e-12)
        #expect(abs(volume(await bench.tree.edit(.distance, of: "plate", to: "2", in: "block")) - 30 * 10 * 2 / 1e9) < 1e-12)
        // A constraint with no number to edit is not a dimension.
        #expect(await bench.tree.edit(.dimension(8), of: "plate", to: "1", in: "block") == .rejected("У шага «plate» нет такого числа"))
        await bench.builder.stop()
    }

    @Test func aNumberOfALoftSectionChangesTheSolid() async throws {
        let square: (Double) -> CADSketch = { .rectangle(width: 20, height: 20, at: [-10, -10], plane: .xy, offset: .number($0)) }
        let bench = try Bench(features: [.loft("body", sections: [square(0), square(30)])])
        #expect(abs(volume(await bench.tree.edit(.sectionOffset(1), of: "body", to: "40", in: "block")) - 20 * 20 * 40 / 1e9) < 1e-12)
        // The second section's width, 20 to 10 along x, 20 deep all through: the area falls from 400 to 200 in a straight line.
        #expect(abs(volume(await bench.tree.edit(.sectionDimension(1, 10), of: "body", to: "10", in: "block")) - 300 * 40 / 1e9) < 1e-12)
        #expect(try bench.step("body").sections?[1].offset == 40)
        // A section that is not there, a constraint that carries no number, and a step that has no sections are no numbers.
        let none = FeatureTreeModel.Outcome.rejected("У шага «body» нет такого числа")
        #expect(await bench.tree.edit(.sectionOffset(2), of: "body", to: "1", in: "block") == none)
        #expect(await bench.tree.edit(.sectionDimension(1, 0), of: "body", to: "1", in: "block") == none)
        await bench.builder.stop()
    }

    @Test func aPathPointAndTheBendChangeThePipe() async throws {
        let bench = try Bench(features: [.sweep("rail", sketch: .circle(radius: 5), path: [[0, 0, 0], [0, 0, 50], [50, 0, 50]], radius: 20)])
        // The centre line of a pipe is its straight parts and one quarter circle at the corner; the volume is the area times it.
        func pipe(along: Double, radius: Double) -> Double {
            Double.pi * 25 * ((50 - radius) + Double.pi / 2 * radius + (along - radius)) / 1e9
        }
        #expect(abs(volume(await bench.tree.edit(.pathPoint(2, 0), of: "rail", to: "60", in: "block")) - pipe(along: 60, radius: 20)) < 1e-11)
        #expect(abs(volume(await bench.tree.edit(.radius, of: "rail", to: "10", in: "block")) - pipe(along: 60, radius: 10)) < 1e-11)
        #expect(try bench.step("rail").path == [[0, 0, 0], [0, 0, 50], [60, 0, 50]] && bench.step("rail").radius == 10)
        let none = FeatureTreeModel.Outcome.rejected("У шага «rail» нет такого числа")
        #expect(await bench.tree.edit(.pathPoint(3, 0), of: "rail", to: "1", in: "block") == none)
        #expect(await bench.tree.edit(.pathPoint(0, 3), of: "rail", to: "1", in: "block") == none)
        // A bend too wide for the straight parts is refused in the words of the engine, and the pipe stays as it was.
        let before = bench.store.graph
        guard case .rejected(let why) = await bench.tree.edit(.radius, of: "rail", to: "80", in: "block") else {
            Issue.record("a bend wider than its segments was applied")
            return
        }
        #expect(why.contains("point 2") && why.contains("smaller radius") && bench.store.graph == before, "\(why)")
        await bench.builder.stop()
    }

    @Test func aTurnedPartIsEditedByItsAngleAndItsAxisPoint() async throws {
        let bench = try Bench(features: [.box("body", size: [40, 20, 10]), .rotate("turned", base: "body", axis: "z", angle: 90)])
        // The volume does not depend on the turn; the box does, and the part's own size shows it.
        let kept = 40.0 * 20 * 10 / 1e9
        #expect(abs(volume(await bench.tree.edit(.angle, of: "turned", to: "45", in: "block")) - kept) < 1e-12)
        #expect(abs(volume(await bench.tree.edit(.at(0), of: "turned", to: "100", in: "block")) - kept) < 1e-12)
        #expect(try bench.step("turned").angle == 45 && bench.step("turned").at == [100, 0, 0])
        #expect(await bench.tree.edit(.step(0), of: "turned", to: "1", in: "block") == .rejected("У шага «turned» нет такого числа"))
        await bench.builder.stop()
    }

    @Test func theBoxOfAChamferIsEditedByItsCornersAndTheChamferFollowsIt() async throws {
        let rim = CADFeature(kind: .chamfer, id: "rim", base: "block", distance: 1, edges: "top", within: [[14, 5, -1], [26, 15, 11]])
        let bench = try Bench(features: Bench.block + [rim])
        // At the bore's mouth a chamfer takes a ring of material: the area of its cut, 0.5 mm2, round the circle its centre makes.
        let rimOnly = Bench.blockVolume - 2 * Double.pi * (3.2 + 1.0 / 3) * 0.5 / 1e9
        #expect(abs(volume(await bench.tree.edit(.within(1, 0), of: "rim", to: "30", in: "block")) - rimOnly) < 1e-12)
        // A box over the whole top takes the four outer edges too, 60 - 4/3 mm3 of material between them.
        let widen: [(FeatureTreeModel.Field, String)] = [(.within(0, 0), "-1"), (.within(0, 1), "-1"), (.within(1, 0), "41"), (.within(1, 1), "21")]
        var last = FeatureTreeModel.Outcome.rejected("nothing was edited")
        for (field, text) in widen { last = await bench.tree.edit(field, of: "rim", to: text, in: "block") }
        #expect(abs(volume(last) - (rimOnly - (60 - 4.0 / 3) / 1e9)) < 1e-12, "\(volume(last))")
        #expect(try bench.step("rim").within == [[-1, -1, -1], [41, 21, 11]])
        // A box that holds no top edge is refused in the words of the engine, and the chamfer stays as it was.
        let before = bench.store.graph
        guard case .rejected(let why) = await bench.tree.edit(.within(1, 2), of: "rim", to: "-5", in: "block") else {
            Issue.record("a box without an edge was applied")
            return
        }
        #expect(why.contains("matches no edge") && bench.store.graph == before, "\(why)")
        let none = FeatureTreeModel.Outcome.rejected("У шага «rim» нет такого числа")
        #expect(await bench.tree.edit(.within(2, 0), of: "rim", to: "1", in: "block") == none)
        #expect(await bench.tree.edit(.within(0, 3), of: "rim", to: "1", in: "block") == none)
        await bench.builder.stop()
    }

    @Test func theTaperOfAPadIsEditedAndTheSolidFollowsIt() async throws {
        let bench = try Bench(features: [.pad("post", sketch: .rectangle(width: 20, height: 20), distance: 10, taper: 5)])
        func frustum(_ degrees: Double) -> Double {
            let top = 20 - 2 * 10 * tan(degrees * Double.pi / 180)
            return 10.0 / 3 * (400 + top * top + 20 * top) / 1e9
        }
        #expect(abs(volume(await bench.tree.edit(.taper, of: "post", to: "10", in: "block")) - frustum(10)) < 1e-12)
        #expect(try bench.step("post").taper == 10)
        // A taper that takes more than the outline has is refused in the words of the engine, and the pad stays as it was.
        let before = bench.store.graph
        guard case .rejected(let why) = await bench.tree.edit(.taper, of: "post", to: "80", in: "block") else {
            Issue.record("a taper that left nothing was applied")
            return
        }
        #expect(why.contains("more than the outline has") && bench.store.graph == before, "\(why)")
        await bench.builder.stop()
    }

    @Test func aPadWithoutATaperHasNoNumberForOne() async throws {
        let bench = try Bench(features: [.pad("post", sketch: .rectangle(width: 20, height: 20), distance: 10)])
        #expect(await bench.tree.edit(.taper, of: "post", to: "5", in: "block") == .rejected("У шага «post» нет такого числа"))
        await bench.builder.stop()
    }

    @Test func theHeightTheAngleAndTheLineOfAFlangeAreEditedAndTheBendFollows() async throws {
        let bench = try Bench(features: [
            .box("sheet", size: [100, 60, 2]), .flange("bent", base: "sheet", from: [0, 0, 0], to: [100, 0, 0], toward: "top", height: 20, radius: 2),
        ])
        // The sheet is 2 mm thick and the bend 2 mm in radius: a right-angled bend adds pi/4 x 12 mm2 along the line, the wall h x 2.
        func solid(height: Double, along length: Double, angle: Double = 90) -> Double {
            (12000 + (angle * Double.pi / 360 * 12 + height * 2) * length) / 1e9
        }
        #expect(abs(volume(await bench.tree.edit(.height, of: "bent", to: "30", in: "block")) - solid(height: 30, along: 100)) < 1e-12)
        #expect(abs(volume(await bench.tree.edit(.line(1, 0), of: "bent", to: "60", in: "block")) - solid(height: 30, along: 60)) < 1e-12)
        #expect(try bench.step("bent").to == [60, 0, 0] && bench.step("bent").height == 30)
        // The angle was left out; an edit writes it out as the right angle it was.
        #expect(try bench.step("bent").angle == 90)
        #expect(abs(volume(await bench.tree.edit(.angle, of: "bent", to: "45", in: "block")) - solid(height: 30, along: 60, angle: 45)) < 1e-12)
        #expect(try bench.step("bent").angle == 45)
        // A line that is not on an edge is refused in the words of the engine, and the flange stays as it was.
        let before = bench.store.graph
        guard case .rejected(let why) = await bench.tree.edit(.line(0, 1), of: "bent", to: "10", in: "block") else {
            Issue.record("a line across the sheet was applied")
            return
        }
        #expect(why.contains("not along an edge of the sheet") && bench.store.graph == before, "\(why)")
        #expect(await bench.tree.edit(.line(2, 0), of: "bent", to: "1", in: "block") == .rejected("У шага «bent» нет такого числа"))
        await bench.builder.stop()
    }

    @Test func aFlangeWithoutARadiusHasNoNumberForOne() async throws {
        let bench = try Bench(features: [
            .box("sheet", size: [100, 60, 2]), .flange("bent", base: "sheet", from: [0, 0, 0], to: [100, 0, 0], toward: "top", height: 20),
        ])
        #expect(await bench.tree.edit(.radius, of: "bent", to: "3", in: "block") == .rejected("У шага «bent» нет такого числа"))
        await bench.builder.stop()
    }

    @Test func aDrawnSketchGoesBackIntoItsStepAsOneUndo() async throws {
        let bench = try Bench(features: [.pad("plate", sketch: .rectangle(width: 20, height: 10), distance: 5)])
        await bench.tree.buildAll()
        let before = bench.store.graph
        let source = try #require(bench.tree.sketchSource(of: "plate", in: "block"))
        var drawn = source.sketch
        drawn.constraints[9].value = "wall * 6"  // the width, 24 mm with the part's wall of 4
        let solved = try await source.solver(drawn)
        #expect(solved.buildable && solved.freedom == 0, "the solver reads the part's own numbers")
        #expect(abs(volume(await bench.tree.edit(sketch: drawn, of: "plate", in: "block")) - 24 * 10 * 5 / 1e9) < 1e-12)
        #expect(try bench.step("plate").sketch == drawn)
        bench.store.undo()
        #expect(bench.store.graph == before)
        await bench.builder.stop()
    }

    @Test func aSketchThePartCannotBeBuiltWithIsRefusedAndTheStepKeepsItsSketch() async throws {
        let bench = try Bench(features: [.pad("plate", sketch: .rectangle(width: 20, height: 10), distance: 5)])
        let before = bench.store.graph
        var loose = try #require(bench.tree.sketchSource(of: "plate", in: "block")).sketch
        loose.elements.append(.line([50, 50], [60, 60]))
        guard case .rejected = await bench.tree.edit(sketch: loose, of: "plate", in: "block") else {
            Issue.record("a sketch with a loose line was applied")
            return
        }
        #expect(await bench.tree.edit(sketch: loose, of: "gone", in: "block") == .rejected("Нет шага «gone»"))
        #expect(bench.store.graph == before)
        await bench.builder.stop()
    }

    @Test func theNumbersOfAnArrayAreEditedLikeAnyOther() async throws {
        let bench = try Bench(features: [
            .box("body", size: [60, 30, 10]), .cylinder("hole", radius: 2, height: 10, at: [10, 15, 0]),
            .linearArray("row", base: "hole", count: 2, step: [10, 0, 0]), .cut("block", base: "body", tool: "row"),
        ])
        let five = (18000 - 5 * Double.pi * 4 * 10) / 1e9
        #expect(abs(volume(await bench.tree.edit(.count, of: "row", to: "5", in: "block")) - five) < 1e-12)
        #expect(abs(volume(await bench.tree.edit(.step(0), of: "row", to: "= wall * 2", in: "block")) - five) < 1e-12)
        #expect(try bench.step("row").step?[0] == .formula("wall * 2") && bench.step("row").count == 5)
        guard case .rejected(let why) = await bench.tree.edit(.count, of: "row", to: "2,5", in: "block") else {
            Issue.record("a count of 2.5 was built")
            return
        }
        #expect(why.contains("count must be a whole number"), "\(why)")
        #expect(try bench.step("row").count == 5, "and the part stays as it was")
        #expect(await bench.tree.edit(.angle, of: "row", to: "90", in: "block") == .rejected("У шага «row» нет такого числа"))
        await bench.builder.stop()
    }

    @Test func aCirclesDefaultsAreWrittenOutOnceANumberOfItIsSet() async throws {
        let bench = try Bench(features: [
            .box("body", size: [60, 30, 10]), .cylinder("hole", radius: 2, height: 10, at: [40, 15, 0]),
            .circularArray("ring", base: "hole", count: 6, axis: "z"), .cut("block", base: "body", tool: "ring"),
        ])
        let six = (18000 - 6 * Double.pi * 4 * 10) / 1e9
        // About the origin only the copy at (40, 15) is on the plate; with the axis through the middle all six are.
        let moved = await bench.tree.edit(.at(0), of: "ring", to: "30", in: "block")
        guard case .applied = moved else {
            Issue.record("not applied: \(moved)")
            return
        }
        #expect(abs(volume(await bench.tree.edit(.at(1), of: "ring", to: "15", in: "block")) - six) < 1e-12)
        #expect(try bench.step("ring").at == [30, 15, 0] && bench.step("ring").angle == 360)
        #expect(abs(volume(await bench.tree.edit(.angle, of: "ring", to: "180", in: "block")) - six) < 1e-12)
        await bench.builder.stop()
    }

    @Test func aStepMovesAndOneUndoPutsItBack() async throws {
        let bench = try Bench()
        let before = bench.store.graph
        #expect(abs(volume(await bench.tree.move("bore", to: 0, in: "block")) - Bench.blockVolume) < 1e-12)
        #expect(try bench.recipe().features.map(\.id) == ["bore", "body", "block"])
        bench.store.undo()
        #expect(bench.store.graph == before)
        await bench.builder.stop()
    }

    @Test func theLastStepGoesAndTheOneBeforeItIsTheResult() async throws {
        let bench = try Bench()
        let outcome = await bench.tree.remove("block", in: "block")
        #expect(abs(volume(outcome) - Double.pi * 3.2 * 3.2 * 10 / 1e9) < 1e-12, "the bore is the new result")
        #expect(try bench.recipe().features.map(\.id) == ["body", "bore"])
        await bench.builder.stop()
    }

    /// Two edits typed one after the other must not start from the same state, or the second would undo the first.
    @Test func onlyOneEditRunsAtATime() async throws {
        let bench = try Bench()
        async let first = bench.tree.edit(.size(0), of: "body", to: "50", in: "block")
        async let second = bench.tree.edit(.size(1), of: "body", to: "30", in: "block")
        let outcomes = await [first, second]
        let applied = outcomes.filter { if case .applied = $0 { true } else { false } }
        #expect(applied.count == 1, "\(outcomes)")
        #expect(outcomes.contains(.rejected("Деталь ещё пересобирается")), "\(outcomes)")
        await bench.builder.stop()
    }
}

/// The mass lines under the steps: read from the part as it is built, so they follow every change of the steps and the material.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct FeatureMassTests {
    private func ru(_ value: Double) -> String { value.formatted(.number.precision(.significantDigits(3)).locale(Locale(identifier: "ru_RU"))) }

    @Test func aPartWithoutAMaterialSaysWhereItsCentreIsAndWhatIsMissing() async throws {
        let bench = try Bench(features: [.box("body", size: [40, 20, 10])])
        #expect(await bench.tree.massLines(of: "block") == ["Центр масс \(ru(20)) · \(ru(10)) · \(ru(5)) мм", "Материал не выбран: с ним будут масса и моменты инерции"])
        await bench.builder.stop()
    }

    @Test func aPartOfSteelSaysItsMassAndMoments() async throws {
        let bench = try Bench(features: [.box("body", size: [100, 60, 40])])
        try bench.store.apply(.set("block", "material", .choice("steel")), origin: .user)
        // 7850 kg/m³ × 2.4e-4 m³; the moments are m (b² + c²) / 12 and so on, in g mm².
        #expect(await bench.tree.massLines(of: "block") == [
            "Сталь: масса \(ru(1.884)) кг", "Центр масс \(ru(50)) · \(ru(30)) · \(ru(20)) мм",
            "Моменты инерции \(ru(8.164e5)) · \(ru(1.8212e6)) · \(ru(2.1352e6)) г·мм²",
        ])
        await bench.builder.stop()
    }

    @Test func theLinesAreAskedAgainWhenTheMaterialOrTheStepsChange() async throws {
        let bench = try Bench(features: [.box("body", size: [40, 20, 10])])
        let first = try #require(bench.tree.massKey(of: "block"))
        try bench.store.apply(.set("block", "material", .choice("aluminium")), origin: .user)
        let withMaterial = try #require(bench.tree.massKey(of: "block"))
        #expect(withMaterial != first, "the material is part of what the lines say")
        _ = await bench.tree.add(.hole, to: "block")
        #expect(try #require(bench.tree.massKey(of: "block")) != withMaterial, "so are the steps")
        await bench.builder.stop()
    }

    @Test func withoutFreeCADThereAreNoLines() async throws {
        let bench = try Bench(builder: false)
        #expect(await bench.tree.massLines(of: "block").isEmpty)
    }
}

/// The one-click steps, worked out from the solid as it stands and built with FreeCAD. A block 40 × 20 × 10 mm.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct FeatureAdditionBuildTests {
    private static let plain: [CADFeature] = [.box("body", size: [40, 20, 10])]

    private func volume(_ outcome: FeatureTreeModel.Outcome) -> Double {
        if case .applied(let volume) = outcome { return volume }
        Issue.record("not applied: \(outcome)")
        return .nan
    }

    @Test func aHoleGoesThroughTheMiddleAndTheTwoStepsAreOneUndo() async throws {
        let bench = try Bench(features: Self.plain)
        let before = bench.store.graph
        #expect(abs(volume(await bench.tree.add(.hole, to: "block")) - (8000 - Double.pi * 3 * 3 * 10) / 1e9) < 1e-12)
        #expect(try bench.recipe().features.map(\.id) == ["body", "hole1", "drill1"])
        bench.store.undo()
        #expect(bench.store.graph == before)
        await bench.builder.stop()
    }

    @Test func extrudingRaisesAPatchOnTheTop() async throws {
        let bench = try Bench(features: Self.plain)
        #expect(abs(volume(await bench.tree.add(.extrude, to: "block")) - (8000 + 10 * 10 * 5) / 1e9) < 1e-12)
        await bench.builder.stop()
    }

    @Test func cuttingSinksAPocketFromTheTop() async throws {
        let bench = try Bench(features: Self.plain)
        #expect(abs(volume(await bench.tree.add(.cut, to: "block")) - (8000 - 10 * 10 * 5) / 1e9) < 1e-12)
        await bench.builder.stop()
    }

    @Test func aRowOfHolesCutsThreeAlongTheLongerSide() async throws {
        let bench = try Bench(features: Self.plain)
        #expect(abs(volume(await bench.tree.add(.holeRow, to: "block")) - (8000 - 3 * Double.pi * 2 * 2 * 10) / 1e9) < 1e-12)
        #expect(try bench.recipe().features.map(\.id) == ["body", "hole1", "row1", "drill1"])
        await bench.builder.stop()
    }

    @Test func sixHolesCutOnACircleAboutTheMiddle() async throws {
        let bench = try Bench(features: Self.plain)
        #expect(abs(volume(await bench.tree.add(.holeCircle, to: "block")) - (8000 - 6 * Double.pi * 1 * 1 * 10) / 1e9) < 1e-12)
        #expect(try bench.recipe().features.map(\.id) == ["body", "hole1", "ring1", "drill1"])
        await bench.builder.stop()
    }

    @Test func aBallSunkHalfwayIntoTheTopRaisesADome() async throws {
        let bench = try Bench(features: Self.plain)
        #expect(abs(volume(await bench.tree.add(.sphere, to: "block")) - (8000 + 2.0 / 3 * Double.pi * 125) / 1e9) < 1e-12)
        #expect(try bench.recipe().features.map(\.id) == ["body", "sphere1", "union1"])
        await bench.builder.stop()
    }

    @Test func aGearStandsOnTheTopAndAddsWhatTheGearIsAlone() async throws {
        let engine = CADEngine()
        let gear = try await engine.run(CADRecipe(features: [.gear("g", module: 0.7, teeth: 12, height: 5)])).volume
        await engine.stop()
        let bench = try Bench(features: Self.plain)
        #expect(abs(volume(await bench.tree.add(.gear, to: "block")) - (8000 / 1e9 + gear)) < 1e-12)
        #expect(try bench.recipe().features.map(\.id) == ["body", "gear1", "union1"])
        await bench.builder.stop()
    }

    @Test func aWordStandsOnTheTopAndAddsWhatTheLettersAreAlone() async throws {
        let engine = CADEngine()
        let letters = try await engine.run(CADRecipe(features: [.text("t", "Текст", capHeight: 5, height: 1)])).volume
        await engine.stop()
        let bench = try Bench(features: Self.plain)
        #expect(abs(volume(await bench.tree.add(.text, to: "block")) - (8000 / 1e9 + letters)) < 1e-12)
        #expect(try bench.recipe().features.map(\.id) == ["body", "text1", "union1"])
        await bench.builder.stop()
    }

    @Test func aBoxAndThenACylinderStandOnWhatIsThere() async throws {
        let bench = try Bench(features: Self.plain)
        #expect(abs(volume(await bench.tree.add(.box, to: "block")) - (8000 + 10 * 10 * 10) / 1e9) < 1e-12)
        // The box made the part taller, so the cylinder stands on the box.
        #expect(abs(volume(await bench.tree.add(.cylinder, to: "block")) - (9000 + Double.pi * 5 * 5 * 10) / 1e9) < 1e-12)
        #expect(try bench.recipe().features.map(\.id) == ["body", "box1", "union1", "cylinder1", "union2"])
        #expect(try bench.step("union2").base == "union1")
        await bench.builder.stop()
    }

    /// Every edge of the block 1 mm round: the core, the slabs of the faces, the quarters of the edges, the eighths of the corners.
    @Test func roundingTakesAMillimetreOffEveryEdge() async throws {
        let bench = try Bench(features: Self.plain)
        let rounded = 38 * 18 * 8 + 2 * (38 * 18 + 18 * 8 + 38 * 8) + Double.pi * (38 + 18 + 8) + 4 * Double.pi / 3
        #expect(abs(volume(await bench.tree.add(.fillet, to: "block")) - rounded / 1e9) < 1e-12)
        await bench.builder.stop()
    }

    /// The 12 chamfers cut prisms of 140 mm³ in all; they overlap at the 8 corners, where FreeCAD closes each with a small
    /// triangular face, and that gives 2/3 mm³ back at each (the same ratio to the cube of the chamfer at 0.5, 1 and 2 mm).
    @Test func bevelingTakesAMillimetreOffEveryEdge() async throws {
        let bench = try Bench(features: Self.plain)
        #expect(abs(volume(await bench.tree.add(.chamfer, to: "block")) - (8000 - 140 + 8 * 2.0 / 3) / 1e9) < 1e-12)
        await bench.builder.stop()
    }

    /// The block hollowed from the top by a wall of a tenth of its thinnest side: 38 × 18 × 9 mm taken out of 40 × 20 × 10.
    @Test func shellingHollowsTheBlockFromTheTop() async throws {
        let bench = try Bench(features: Self.plain)
        #expect(abs(volume(await bench.tree.add(.shell, to: "block")) - (8000 - 38 * 18 * 9) / 1e9) < 1e-12)
        await bench.builder.stop()
    }

    /// The block of 40 × 20 × 10 mm and its image across its right end: twice the volume.
    @Test func mirroringStandsACopyBesideTheBlockAtItsRightEnd() async throws {
        let bench = try Bench(features: Self.plain)
        #expect(abs(volume(await bench.tree.add(.mirror, to: "block")) - 16000 / 1e9) < 1e-12)
        await bench.builder.stop()
    }

    /// The head of a hole is edited like any number: a countersink 4 mm in radius on a hole of 1.5 mm, made wider.
    @Test func theHeadOfAHoleIsEditedAndRebuildsTheSolid() async throws {
        let bench = try Bench(features: Self.plain + [
            .hole("drill", base: "body", at: [20, 10, 10], axis: "z", radius: 1.5, distance: -10, headRadius: 4, angle: 90),
        ])
        func removed(_ outcome: FeatureTreeModel.Outcome) -> Double { 8000 - volume(outcome) * 1e9 }
        // A cone 2.5 mm deep (the radius grows 2.5 at 45 degrees), then the hole of 1.5 mm for the other 7.5 mm.
        let sunk = Double.pi / 3 * 2.5 * (16 + 6 + 2.25) + Double.pi * 2.25 * 7.5
        #expect(abs(removed(await bench.tree.edit(.headRadius, of: "drill", to: "4", in: "block")) - sunk) < 1e-3)
        let wider = Double.pi / 3 * 3.5 * (25 + 7.5 + 2.25) + Double.pi * 2.25 * 6.5
        #expect(abs(removed(await bench.tree.edit(.headRadius, of: "drill", to: "5", in: "block")) - wider) < 1e-3)
        #expect(try bench.step("drill").headRadius == 5)
        #expect(await bench.tree.edit(.headRadius, of: "body", to: "5", in: "block") == .rejected("У шага «body» нет такого числа"))
        await bench.builder.stop()
    }

    @Test func onlyACADPartTakesSteps() async throws {
        let bench = try Bench(features: Self.plain)
        let before = bench.store.graph
        guard case .rejected = await bench.tree.add(.box, to: "tunnel") else {
            Issue.record("a wind tunnel took a step")
            return
        }
        #expect(bench.store.graph == before)
        await bench.builder.stop()
    }
}

/// The steps drawn in the inspector, off screen; kept as PNG when CRUCIBLE_SNAPSHOT_DIR is set so that a person can look.
@MainActor @Suite struct FeatureTreeViewTests {
    private func bench() throws -> Bench {
        try Bench(features: Bench.block + [
            .pad("plate", sketch: .rectangle(width: 20, height: 10), distance: "wall"),
            CADFeature.fillet("rounded", base: "plate", radius: 1, edges: "vertical"),
        ])
    }

    @Test func theStepsAreDrawnWithTheirNumbers() throws {
        let bench = try bench()
        let view = FeatureTreeView(model: bench.tree, part: "block", expanded: ["bore", "plate"]).padding(12).background(.white)
        let image = try hostedSnapshot(view, size: CGSize(width: 340, height: 640), name: "feature-tree")
        #expect(image.darkPixels > 1500, "the picture has text on it: \(image.darkPixels)")
    }

    @Test func aTextIsDrawnWithItsWordsAndItsNumbers() throws {
        let bench = try Bench(features: Bench.block + [.text("mark", "Вал 8", capHeight: 5, height: 1, at: [20, 10, 10], centered: true)])
        let view = FeatureTreeView(model: bench.tree, part: "block", expanded: ["mark"]).padding(12).background(.white)
        let image = try hostedSnapshot(view, size: CGSize(width: 340, height: 520), name: "feature-tree-text")
        #expect(image.darkPixels > 1500, "\(image.darkPixels)")
    }

    @Test func aBoltIsDrawnWithItsThreadAndItsNumbers() throws {
        let bench = try Bench(features: Bench.block + [.bolt("screw", thread: "M8", length: 30, at: [20, 10, 10])])
        let view = FeatureTreeView(model: bench.tree, part: "block", expanded: ["screw"]).padding(12).background(.white)
        let image = try hostedSnapshot(view, size: CGSize(width: 340, height: 520), name: "feature-tree-bolt")
        #expect(image.darkPixels > 1500, "\(image.darkPixels)")
    }

    @Test func anArrayIsDrawnWithItsCountStepAndCircle() throws {
        let bench = try Bench(features: [
            .box("body", size: [60, 30, 10]), .cylinder("hole", radius: 2, height: 10, at: [10, 15, 0]),
            .linearArray("row", base: "hole", count: 4, step: [10, 0, 0]), .circularArray("ring", base: "hole", count: 6, axis: "z", at: [30, 15, 0]),
            .cut("block", base: "body", tool: "row"),
        ])
        let view = FeatureTreeView(model: bench.tree, part: "block", expanded: ["row", "ring"]).padding(12).background(.white)
        let image = try hostedSnapshot(view, size: CGSize(width: 340, height: 700), name: "feature-tree-arrays")
        #expect(image.darkPixels > 1500, "\(image.darkPixels)")
    }

    @Test func theInspectorHasASectionForTheSteps() throws {
        let bench = try bench()
        let model = InspectorModel(store: bench.store)
        let view = InspectorView(model: model, component: "block", level: .engineer, highlight: nil, features: bench.tree)
        let image = try hostedSnapshot(view.background(.white), size: CGSize(width: 340, height: 760), name: "inspector-cad")
        #expect(image.darkPixels > 3000, "\(image.darkPixels)")
    }
}
