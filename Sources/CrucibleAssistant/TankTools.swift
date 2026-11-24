import CrucibleCore
import CrucibleFlow
import Foundation

/// The tool that lets a tank's liquid go and tells how it sloshes.
extension ToolBox {
    static let tankTestTool = Tool(
        spec: ToolSpec(
            name: "tank_test",
            description: """
                Let the liquid of a tank go and follow it: a component of kind tank (length, height, width, liquid: water, glycerin or \
                an engine oil such as oil_5w30, temperature, level, a column of liquid against its left wall with columnWidth and \
                columnHeight, motion: rest, brake with deceleration, or shake with shakeAmplitude and shakeFrequency, duration). \
                tank: its id, the first tank when left out. cells: how many cells along its length, 100 when left out (40 to 400; \
                the time grows as their cube). OpenFOAM follows the liquid and the air above it in a slice along the tank. The \
                answer: the liquid and its mass, how high it climbed each end wall and when, the first wave's period as it swung and \
                as the linear theory has it, the strongest push along the tank on its walls and when, the mean push, the share \
                that left over the top, when a falling column's front reached the far wall.
                """,
            parameters: schema(
                ["tank": "id of a tank component; the first tank when left out"], required: [],
                extra: ["cells": ["type": "integer", "description": "cells along the tank's length, 40 to 400; 100 when left out"]]))
    ) { box, arguments, _ in
        try await box.tankTest(arguments)
    }

    func tankTest(_ arguments: JSONValue) async throws -> JSONValue {
        let tank: Component
        if arguments["tank"]?.string != nil {
            tank = try component(arguments, "tank")
        } else if let first = store.graph.components.values.filter({ $0.kind == TankKinds.tank.kind }).min(by: { $0.id.raw < $1.id.raw }) {
            tank = first
        } else {
            throw Failure("there is no tank: add one with add_component kind tank")
        }
        let cells = arguments["cells"]?.number.map { Int($0) } ?? 100
        guard (40...400).contains(cells) else { throw Failure("cells must lie between 40 and 400") }
        guard FoamEngine.isAvailable() else { throw Failure("OpenFOAM is not installed here (vendor/openfoam)") }
        let setup: FoamTank.Setup, width: Double
        do { (setup, width) = try TankKinds.setup(of: tank.id, in: store.graph, cells: cells) } catch { throw Failure(error.description) }
        report("Отпускаю жидкость в баке «\(tank.name)»: \(String(format: "%.3g", setup.duration)) с")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-tank-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let started = Date(), found: FoamTank.Result
        do { found = try await FoamTank(setup).solve(engine: FoamEngine(), in: directory, timeout: 3600) } catch let failure as FoamEngine.Failure {
            throw Failure("the tank's run failed: \(failure.description)")
        }
        return Self.tankAnswer(TankReport(setup: setup, width: width, result: found), liquid: tank, seconds: Date().timeIntervalSince(started))
    }

    static func tankAnswer(_ report: TankReport, liquid tank: Component, seconds: Double) -> JSONValue {
        func rounded(_ value: Double) -> JSONValue { .number(Digits.significant(value)) }
        var fields: [String: JSONValue] = [
            "tank": .string(tank.id.raw), "liquidMassKg": rounded(report.mass), "densityKgM3": rounded(report.setup.liquid.density),
            "viscosityMm2S": rounded(report.setup.liquid.viscosity * 1e6), "cells": .number(Double(report.setup.cells)), "seconds": rounded(seconds),
            "leftWall": ["highestM": rounded(report.left.depth), "atS": rounded(report.left.time)],
            "rightWall": ["highestM": rounded(report.right.depth), "atS": rounded(report.right.time)],
            "strongestPush": ["newtons": rounded(report.strongest.value), "atS": rounded(report.strongest.time)], "meanPushN": rounded(report.meanPush),
            "firstWaveTheoryS": rounded(report.theoryPeriod),
            "trust": .string(
                "A slice along the tank (two-dimensional), laminar, no surface tension, the tank open above; OpenFOAM interFoam. Checked: a "
                    + "braked tank's first wave takes the linear theory's time within 2 % and the mean push is the liquid's mass times the "
                    + "braking within 3 %; a falling column's front runs as Martin and Moyce measured within 5 %."),
        ]
        if let period = report.period { fields["firstWavePeriodS"] = rounded(period) }
        if report.spilled > 1e-3 { fields["spilledShare"] = rounded(report.spilled) }
        if let arrival = report.arrival { fields["frontAtFarWallS"] = rounded(arrival) }
        return .object(fields)
    }
}
