import CrucibleCore
import CrucibleFlow
import CrucibleGas
import CrucibleRocket
import Foundation

/// The tool that finds a rocket's pressure drag above the speed of sound with a flow solver and keeps it with the rocket.
extension ToolBox {
    static let rocketWaveDragTool = Tool(
        spec: ToolSpec(
            name: "rocket_wave_drag",
            description: """
                Work out the pressure drag of a rocket's nose above Mach 1 with a flow solver (OpenFOAM rhoCentralFoam: nose-on, without \
                viscosity, the nose and a caliber of the body behind it) and keep it with the rocket as its waveDrag, so rocket_flight \
                uses it in place of the cone's that stands for any nose until then. rocket: its id, the first rocket when left out. \
                machs: the Mach numbers, 1.5, 2 and 3 when left out (1.2 to 6, six at most; each takes a minute or two). \
                cellsPerCaliber: 16 when left out (8 to 32; finer is slower as its cube). The answer, per Mach number: the coefficient \
                on the nose's base and, beside it, that of the cone of the nose's length and diameter by Taylor and Maccoll's solution.
                """,
            parameters: schema(
                ["rocket": "id of a rocket component; the first rocket when left out"], required: [],
                extra: [
                    "machs": ["type": "array", "items": ["type": "number"], "description": "Mach numbers, 1.2 to 6; 1.5, 2 and 3 when left out"],
                    "cellsPerCaliber": ["type": "integer", "description": "cells to the body's diameter, 8 to 32; 16 when left out"],
                ]))
    ) { box, arguments, turn in
        try await box.rocketWaveDrag(arguments, turn: turn)
    }

    func rocketWaveDrag(_ arguments: JSONValue, turn: UUID) async throws -> JSONValue {
        let rocket: Component
        if arguments["rocket"]?.string != nil {
            rocket = try component(arguments, "rocket")
        } else if let first = store.graph.components.values.filter({ $0.kind == RocketKinds.rocket.kind }).min(by: { $0.id.raw < $1.id.raw }) {
            rocket = first
        } else {
            throw Failure("there is no rocket: add one with load_preset (\(RocketPresets.all.map(\.id).joined(separator: ", ")))")
        }
        var machs = [1.5, 2, 3]
        if case .array(let given)? = arguments["machs"] { machs = given.compactMap(\.number).sorted() }
        guard !machs.isEmpty, machs.count <= 6, machs.allSatisfy({ (1.2...6).contains($0) }), Set(machs).count == machs.count else {
            throw Failure("machs are one to six different Mach numbers from 1.2 to 6")
        }
        let cells = arguments["cellsPerCaliber"]?.number.map { Int($0) } ?? 16
        guard (8...32).contains(cells) else { throw Failure("cellsPerCaliber lies between 8 and 32") }
        guard FoamEngine.isAvailable() else { throw Failure("OpenFOAM is not installed here (vendor/openfoam)") }
        let frame: RocketAirframe
        do { frame = try RocketKinds.vehicle(of: rocket.id, in: store.graph, registry: store.registry).stage.airframe } catch { throw Failure("\(error)") }
        // The nose and a caliber of the tube behind it: nothing farther back reaches the nose in a stream faster than sound.
        let (caliber, length) = (frame.nose.diameter, frame.nose.length + frame.nose.diameter)
        let columns = Int((length / caliber * Double(cells)).rounded(.up))
        let stations = (0...columns).map { length * Double($0) / Double(columns) }
        let radii = stations.map { frame.radius(at: $0) }
        report("Считаю обтекание носа «\(rocket.name)» на \(machs.count) числах Маха")
        var points: [RocketAirframe.WavePoint] = [], rows: [JSONValue] = []
        let started = Date()
        for mach in machs {
            let body = FoamAxialBody(
                .init(stations: stations, radii: radii, mach: mach, ahead: caliber, reach: 4 * caliber, aheadCells: cells, radialCells: 4 * cells, iterations: 500 * cells))
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-rocket-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let found: FoamAxialBody.Result
            do { found = try await body.solve(engine: FoamEngine(), in: directory, timeout: 3600) } catch let failure as FoamEngine.Failure {
                throw Failure("the run at Mach \(mach) failed: \(failure.description)")
            }
            points.append(.init(mach: mach, coefficient: found.pressureDrag))
            var row: [String: JSONValue] = ["mach": .number(mach), "coefficient": .number(Digits.significant(found.pressureDrag))]
            if let cone = try? GasDynamics.cone(mach: mach, halfAngle: atan(caliber / 2 / frame.nose.length), gamma: 1.4) {
                row["coneOfItsLength"] = .number(Digits.significant((cone.surfacePressure - 1) / (0.7 * mach * mach)))
            }
            rows.append(.object(row))
        }
        try apply(.set(rocket.id, "waveDrag", .text(RocketKinds.waveText(points))), turn: turn, component: rocket.id, key: "waveDrag")
        return [
            "rocket": .string(rocket.id.raw), "waveDrag": .array(rows), "seconds": .number(Digits.significant(Date().timeIntervalSince(started))),
            "trust": .string(
                "Without viscosity and nose-on: the pressure on the nose alone; friction, the base and the fins stay the build-up's. On this solver a "
                    + "cone's pressure drag came within 1.5 % of Taylor and Maccoll's exact solution. Kept with the rocket as waveDrag: rocket_flight "
                    + "now uses it; between its Mach numbers by straight lines, from the nose's drag below sound at Mach 1."),
        ]
    }
}
