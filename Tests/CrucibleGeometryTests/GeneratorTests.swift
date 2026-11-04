import CrucibleCore
import CrucibleGPU
import Foundation
import Testing
import simd

@testable import CrucibleGeometry

@Suite(.serialized) struct GeneratorTests {
    let registry = ShapeKinds.registry

    @Test func naca0012MaxThickness() {
        #expect(abs(NACA.halfThickness(0.3, thickness: 0.12) - 0.06) < 1e-4)
        let section = NACA.section(.fourDigit(camber: 0, position: 0.4), thickness: 0.12, points: 128)
        #expect(section.count == 128)
        let thickest = section.map(\.y).max()! - section.map(\.y).min()!
        #expect(abs(thickest - 0.12) < 1e-3)
        #expect(section.allSatisfy { $0.x >= -1e-12 && $0.x <= 1 + 1e-12 })
    }

    @Test func naca2412CamberAt40Percent() {
        let line = NACA.MeanLine.fourDigit(camber: 0.02, position: 0.4)
        let peak = NACA.meanLine(0.4, line)
        #expect(abs(peak.height - 0.02) < 1e-12 && abs(peak.slope) < 1e-12)
        #expect(NACA.meanLine(0, line).height == 0 && abs(NACA.meanLine(1, line).height) < 1e-12)
    }

    @Test func naca23012MeanLine() {
        let line = NACA.MeanLine.fiveDigit(line: 230, designLift: 0.3)
        let samples = (0...1000).map { Double($0) / 1000 }.map { ($0, NACA.meanLine($0, line).height) }
        let peak = samples.max { $0.1 < $1.1 }!
        #expect(abs(peak.0 - 0.15) < 0.01, "largest camber at \(peak.0)")
        #expect(abs(peak.1 - 0.0184) < 5e-4, "largest camber \(peak.1)")
        #expect(abs(NACA.meanLine(1, line).height) < 1e-12)
    }

    @Test func ahmedBaseHeightAt25() throws {
        let angle = 25 * Double.pi / 180
        #expect(abs(Generators.ahmedBaseHeight(height: 0.288, slantLength: 0.222, slantAngle: angle) - 0.19418) < 1e-5)
        var graph = ModelGraph()
        graph = try graph.applying(.add(Component(id: "ahmed", kind: "ahmed_body", name: "A")), registry: registry).graph
        let program = try ShapeCompiler.compile(graph, bodies: ["ahmed"], registry: registry)
        let base = Float(1.044 - 0.222 + 0.222 * cos(angle))
        let distances = try ShapeSampler(context: GPUContext(), program: program).distances([
            [base - 0.003, 0, 0.19418 - 0.003], [base - 0.003, 0, 0.19418 + 0.003], [base + 0.01, 0, 0.1], [0.5, 0, 0.144],
            [0, 0, 0.144], [0.01, 0.1945 - 0.01, 0.288 - 0.01], [0.095, 0.1895, 0.283], [0.5, 0.1945 - 0.002, 0.288 - 0.002],
        ])
        #expect(distances[0] < 0 && distances[1] > 0, "the base ends at 194.2 mm: \(distances)")
        #expect(abs(distances[2] - 0.01) < 1e-4)
        #expect(abs(distances[3] + 0.144) < 1e-4)
        #expect(abs(distances[4]) < 1e-4, "the nose touches x = 0")
        #expect(abs(distances[5] - Float(0.09 * 2.0.squareRoot() - 0.1)) < 1e-3, "the front corner follows both roundings: \(distances[5])")
        #expect(distances[6] < 0, "no step where the nose rounding ends: \(distances[6])")
        #expect(abs(distances[7] + 0.002) < 1e-4, "the edges along the body are sharp: \(distances[7])")
        #expect(abs(program.bodies[0].bounds.max.x - 1.044) < 1e-12)
    }

    @Test func carStylesDifferOnlyBehindRoof() throws {
        var graph = ModelGraph()
        for style in ["hatch", "sedan"] {
            let car = Component(id: ComponentID(style), kind: "car_body", name: style, values: ["style": .choice(style)])
            graph = try graph.applying(.add(car), registry: registry).graph
        }
        let hatch = Generators.carProfile(ShapeValues(graph: graph, registry: registry, id: "hatch"))
        let sedan = Generators.carProfile(ShapeValues(graph: graph, registry: registry, id: "sedan"))
        let windshieldTop = 1.15 + (1.45 - 0.98) / tan(28 * Double.pi / 180)
        let front = { (outline: [SIMD2<Double>]) in outline.filter { $0.x <= windshieldTop + 1e-9 } }
        #expect(front(hatch) == front(sedan))
        #expect(hatch != sedan && sedan.count == hatch.count + 1)
    }

    @Test func wheelsTouchRoadAndFollowTheBody() throws {
        let preset = try #require(ShapePresets.all.first { $0.id == "hatch" })
        var graph = ModelGraph()
        let (command, root) = preset.make(nil, graph)
        graph = try graph.applying(command, registry: registry).graph
        let wheels = graph.components.values.filter { $0.kind == "wheel" }.map(\.id).sorted()
        #expect(wheels.count == 4 && root == "car_body1")
        var program = try ShapeCompiler.compile(graph, bodies: wheels, registry: registry)
        #expect(program.bodies.allSatisfy { abs($0.bounds.min.z + 0.01) < 1e-9 }, "every tyre stands on the road, its patch 1 cm into it")
        #expect(Set(program.bodies.map { ($0.bounds.center.x * 1000).rounded() }) == [850, 3500])
        graph = try graph.applying(.set(root, "wheelbase", .number(2.8)), registry: registry).graph
        program = try ShapeCompiler.compile(graph, bodies: wheels, registry: registry)
        #expect(Set(program.bodies.map { ($0.bounds.center.x * 1000).rounded() }) == [850, 3650])
    }
}
