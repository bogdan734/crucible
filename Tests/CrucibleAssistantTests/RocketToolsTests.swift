import CrucibleChem
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import CrucibleRocket
import Foundation
import Testing

@testable import CrucibleAssistant

/// `rocket_engine`, `rocket_motor` and `rocket_flight`: the rocket asked about in the chat, nothing in the project changed.
@MainActor @Suite struct RocketToolsTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let tools: ToolBox

    init() throws {
        tools = ToolBox(store: store, presets: ShapePresets.all, library: nil, runner: nil)
    }

    private func call(_ name: String, _ arguments: JSONValue) async -> JSONValue {
        await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID()).result
    }

    private func number(_ value: JSONValue?) -> Double { value?.number ?? .nan }

    @Test func aLiquidEngineIsAnsweredFromItsPropellants() async throws {
        // RP-1311's example 8: hydrogen and oxygen at 5.55157 and 53.3172 bar through an area ratio of 25, shifting: 4348.5 m/s in
        // vacuum, 443.4 s; frozen gives less; the built engine's band lies below both.
        let result = await call("rocket_engine", ["oxidizer": "LOX", "fuel": "LH2", "mixtureRatio": 5.55157, "chamberPressureBar": 53.3172, "areaRatio": 25])
        #expect(result["error"] == nil, "\(result)")
        let shifting = result["shifting"], frozen = result["frozen"]
        #expect(abs(number(shifting?["ispVacuumS"]) / (4348.51 / 9.80665) - 1) < 1e-3 && number(frozen?["ispVacuumS"]) < number(shifting?["ispVacuumS"]), "\(result)")
        #expect(abs(number(result["chamber"]?["temperatureK"]) - 3384) < 1 && number(shifting?["cStarMs"]) > 2330, "\(result["chamber"] ?? "none")")
        let delivered = result["deliveredIspVacuumS"]
        #expect(number(delivered?["low"]) < number(frozen?["ispVacuumS"]) && number(delivered?["high"]) < number(shifting?["ispVacuumS"]), "\(delivered ?? "none")")
        // The band's ends are frozen less the most of Sutton's losses and shifting less the least; at sea level the air presses on the
        // exit's 25 throats of area: p_a ε c* / (p_c g₀) less.
        #expect(abs(number(delivered?["low"]) / (number(frozen?["ispVacuumS"]) * 0.94 * 0.92) - 1) < 1e-3 && abs(number(delivered?["high"]) / (number(shifting?["ispVacuumS"]) * 0.99 * 0.99) - 1) < 1e-3)
        let pressing = 101_325 * 25 * number(shifting?["cStarMs"]) / (53.3172e5 * 9.80665)
        #expect(abs(number(shifting?["ispSeaLevelS"]) - (number(shifting?["ispVacuumS"]) - pressing)) < 0.1, "\(shifting ?? "none")")
        let wrong = await call("rocket_engine", ["oxidizer": "unobtainium", "fuel": "LH2", "mixtureRatio": 5, "chamberPressureBar": 50, "areaRatio": 25])
        #expect(wrong["error"]?.string?.contains("O2(L)") == true, "\(wrong)")
    }

    @Test func aSolidMotorIsFiredFromItsGrains() async throws {
        // Three BATES grains of a 54 mm motor on the tests' propellant, into the air at sea level: a K motor of about 1.8 kN·s.
        let result = await call("rocket_motor", [
            "grains": ["count": 3, "outerDiameterMm": 54, "lengthMm": 90, "port": ["shape": "circle", "diameterMm": 20], "burningEnds": 2],
            "propellant": ["densityKgM3": 1800, "burnRateMmS": 5, "exponent": 0.3, "temperatureK": 2000, "molarMassG": 25, "gamma": 1.2],
            "throatMm": 11.6, "areaRatio": 6, "efficiency": 0.9,
        ])
        #expect(result["error"] == nil, "\(result)")
        #expect(result["class"]?.string == "K" && (1500...1900).contains(number(result["totalImpulseNs"])) && (1.9...2.2).contains(number(result["burnTimeS"])), "\(result)")
        guard case .array(let curve)? = result["curve"] else {
            Issue.record("no curve: \(result)")
            return
        }
        #expect(curve.count >= 10 && number(result["peakPressureBar"]) > 30, "\(curve.count)")
    }

    @Test func aModelRocketIsFlown() async throws {
        // The model of the flight tests: 25 mm, 60 g dry, 15 N for 1.2 s on 12 g, a metre of rail, straight up, still air: 462 m.
        let result = await call("rocket_flight", [
            "airframe": [
                "noseShape": "ogive", "noseLengthMm": 70, "diameterMm": 25, "bodyLengthMm": 300,
                "fins": ["count": 3, "rootMm": 50, "tipMm": 25, "spanMm": 40, "sweepMm": 25, "thicknessMm": 2],
            ],
            "dryMassG": 60, "centreOfMassMm": 200, "motor": ["thrustN": 15, "burnTimeS": 1.2, "propellantG": 12, "positionMm": 330],
            "launch": ["railM": 1, "angleDeg": 90],
        ])
        #expect(result["error"] == nil, "\(result)")
        #expect(abs(number(result["apogeeM"]) / 462.2 - 1) < 0.01 && number(result["railExitSpeedMs"]) > 15, "\(result)")
        // The fins' root ends at the tube's end: the centre of pressure of the airframe tests, 305.0 mm; the margin is taken with the
        // propellant aboard, its centre (60·200 + 12·330)/72 = 221.7 mm.
        #expect(abs(number(result["centreOfPressureMm"]) - 305.03) < 0.05 && abs(number(result["stabilityMarginCal"]) - (305.03 - 221.67) / 25) < 0.01, "\(result)")
        guard case .array(let events)? = result["events"] else {
            Issue.record("no events: \(result)")
            return
        }
        #expect(events.compactMap { $0["name"]?.string } == ["liftoff", "burnout", "apogee", "landing"], "\(events)")
    }

    @Test func aCatalogMotorFliesItsCurveAndNamesTheDelay() async throws {
        // The same airframe on a C6 of the catalog, 38 g without it: the motor's impulse and class come back, and the delay from burnout
        // to apogee with the offered one nearest it.
        let airframe: JSONValue = [
            "noseShape": "ogive", "noseLengthMm": 70, "diameterMm": 25, "bodyLengthMm": 300,
            "fins": ["count": 3, "rootMm": 50, "tipMm": 25, "spanMm": 40, "sweepMm": 25, "thicknessMm": 2],
        ]
        let result = await call("rocket_flight", ["airframe": airframe, "dryMassG": 38, "centreOfMassMm": 200, "motor": ["name": "C6-5"], "launch": ["railM": 1]])
        #expect(result["error"] == nil, "\(result)")
        let motor = result["motor"]
        #expect(motor?["name"]?.string == "C6" && motor?["class"]?.string == "C" && abs(number(motor?["totalImpulseNs"]) - 8.82) < 0.01, "\(motor ?? "none")")
        let best = number(result["apogeeTimeS"]) - 1.86
        #expect(abs(number(result["bestDelayS"]) - best) < 0.01 && number(result["apogeeM"]) > 100, "\(result)")
        let nearest = [0.0, 3, 5, 7].min { abs($0 - best) < abs($1 - best) }
        #expect(number(result["nearestDelayS"]) == nearest, "\(result)")
        let unknown = await call("rocket_flight", ["airframe": airframe, "dryMassG": 38, "centreOfMassMm": 200, "motor": ["name": "Z9"]])
        #expect(unknown["error"]?.string?.contains("J285") == true, "\(unknown)")
        // Described in the call or kept in the project, the kind's own rocket on its C6, 40 g at 200 mm without it, flies the same.
        let chute: JSONValue = ["areaM2": 0.1, "dragCoefficient": 0.8, "delayS": 1]
        let described = await call(
            "rocket_flight", ["airframe": airframe, "dryMassG": 40, "centreOfMassMm": 200, "motor": ["name": "C6"], "parachute": chute, "launch": ["railM": 1]])
        let added = await call("add_component", ["kind": "rocket"])
        let kept = await call("rocket_flight", ["rocket": added["id"] ?? "none", "launch": ["railM": 1]])
        for key in ["apogeeM", "stabilityMarginCal", "landingTimeS", "bestDelayS"] {
            #expect(described[key] != nil && described[key] == kept[key], "\(key): \(described[key] ?? "none") against \(kept[key] ?? "none")")
        }
    }

    @Test func aRocketOfTheProjectIsFlown() async throws {
        // With no rocket in the project the call says how to add one; load_preset adds the model on a C6, and the flight without an
        // airframe flies it as RocketKinds makes it.
        let none = await call("rocket_flight", ["launch": ["railM": 1]])
        #expect(none["error"]?.string?.contains("model-c6") == true, "\(none)")
        let added = await call("load_preset", ["preset": "model-c6"])
        #expect(added["root"]?.string == "rocket1", "\(added)")
        let result = await call("rocket_flight", ["launch": ["railM": 1]])
        #expect(result["error"] == nil && result["motor"]?["name"]?.string == "C6", "\(result)")
        let vehicle = try RocketKinds.vehicle(of: "rocket1", in: store.graph, registry: store.registry)
        let flight = try RocketFlight.fly([vehicle.stage], launch: RocketLaunch(altitude: 0, elevation: .pi / 2, azimuth: .pi / 2, railLength: 1), duration: 1800)
        #expect(abs(number(result["apogeeM"]) / flight.apogee - 1) < 1e-3, "\(result["apogeeM"] ?? "none") against \(flight.apogee)")
        #expect(abs(number(result["stabilityMarginCal"]) - vehicle.stage.airframe.stabilityMargin(centreOfMass: vehicle.wetCentre)) < 0.01)
    }

    @Test func aSubstanceOfOnesOwnBurnsAsAPropellant() async throws {
        // n-Dodecane made with the substance tool burns with liquid oxygen within 2 % of rocket kerosene's impulse, with a band for
        // its estimated heat of formation; the table's kerosene has none.
        let made = await call("substance", ["smiles": "CCCCCCCCCCCC", "name": "Додекан"])
        let id = try #require(made["id"]?.string, "\(made)")
        let own = await call("rocket_engine", ["oxidizer": "LOX", "fuel": .string(id), "mixtureRatio": 2.6, "chamberPressureBar": 70, "areaRatio": 25])
        let kerosene = await call("rocket_engine", ["oxidizer": "LOX", "fuel": "RP-1", "mixtureRatio": 2.6, "chamberPressureBar": 70, "areaRatio": 25])
        let (ours, theirs) = (number(own["shifting"]?["ispVacuumS"]), number(kerosene["shifting"]?["ispVacuumS"]))
        #expect(abs(ours / theirs - 1) < 0.02, "\(ours) s against \(theirs) s")
        let band = number(own["ispVacuumSpreadS"])
        #expect(own["estimated"] == ["Додекан"] && band > 0.1 && band < 3 && kerosene["ispVacuumSpreadS"] == nil && kerosene["estimated"] == nil, "\(own)")
        // The same with its heat of formation typed: no band.
        _ = await call("substance", ["substance": .string(id), "typed": ["formationKJmol": -290.9]])
        let typed = await call("rocket_engine", ["oxidizer": "LOX", "fuel": .string(id), "mixtureRatio": 2.6, "chamberPressureBar": 70, "areaRatio": 25])
        #expect(typed["estimated"] == ["Додекан"] && number(typed["ispVacuumSpreadS"]) < band, "\(typed)")
        // The band is the chamber and the nozzle again at the two ends of the estimate, each propellant's half-width added in quadrature:
        // here an estimated oxidizer, nitromethane, with the estimated dodecane, ten to one so that no soot is left to form.
        let nitro = await call("substance", ["smiles": "C[N+](=O)[O-]", "name": "Нитрометан"])
        let both = await call("rocket_engine", ["oxidizer": .string(try #require(nitro["id"]?.string)), "fuel": .string(id), "mixtureRatio": 10, "chamberPressureBar": 70, "areaRatio": 25])
        let (oxidizer, fuel) = (
            try RocketPropellant(try ChemKinds.substance(of: ComponentID(try #require(nitro["id"]?.string)), in: store.graph, registry: store.registry)),
            try RocketPropellant(try ChemKinds.substance(of: ComponentID(id), in: store.graph, registry: store.registry)))
        func impulse(_ o: RocketPropellant, _ f: RocketPropellant) throws -> Double {
            try RocketNozzle.expand(try RocketChamber.burn(oxidizer: o, fuel: f, mixtureRatio: 10, pressure: 70e5), areaRatio: 25, ambient: 0, flow: .shifting).vacuumImpulse
        }
        func shifted(_ p: RocketPropellant, _ by: Double) -> RocketPropellant {
            var moved = p
            moved.enthalpy += by
            return moved
        }
        let halfO = (try impulse(shifted(oxidizer, oxidizer.enthalpySpread), fuel) - impulse(shifted(oxidizer, -oxidizer.enthalpySpread), fuel)) / 2
        let halfF = (try impulse(oxidizer, shifted(fuel, fuel.enthalpySpread)) - impulse(oxidizer, shifted(fuel, -fuel.enthalpySpread))) / 2
        let expected = (halfO * halfO + halfF * halfF).squareRoot() / RocketIdeal.standardGravity
        #expect(both["estimated"] == ["Нитрометан", "Додекан"] && abs(number(both["ispVacuumSpreadS"]) / expected - 1) < 1e-3, "\(both), \(expected)")
        // A gas of one's own burns as a gas, its density that of the gas at one atmosphere.
        let ether = await call("substance", ["smiles": "COC", "name": "Диметиловый эфир"])
        let gas = try ChemKinds.substance(of: ComponentID(try #require(ether["id"]?.string)), in: store.graph, registry: store.registry)
        let loaded = try RocketPropellant(gas)
        let formed = try gas.formationEnthalpy(asLiquid: false)
        #expect(abs(loaded.density - 101_325 * gas.molarMass / (8.314462618 * 298.15)) < 1e-9 && abs(loaded.enthalpy - formed / gas.molarMass) < 1e-6)
        let burnt = await call("rocket_engine", ["oxidizer": "LOX", "fuel": .string(try #require(ether["id"]?.string)), "mixtureRatio": 2, "chamberPressureBar": 70, "areaRatio": 25])
        #expect(burnt["error"] == nil && number(burnt["chamber"]?["temperatureK"]) > 3000, "\(burnt)")
        // A component of another kind is no propellant.
        _ = await call("load_preset", ["preset": "i4-1.8"])
        let engine = try #require(store.graph.components.values.first { $0.kind == "engine" })
        let notOne = await call("rocket_engine", ["oxidizer": "LOX", "fuel": .string(engine.id.raw), "mixtureRatio": 2.6, "chamberPressureBar": 70, "areaRatio": 25])
        #expect(notOne["error"]?.string?.hasPrefix("no propellant \(engine.id.raw)") == true, "\(notOne)")
        // Without a heat of formation (an N–N bond) it cannot be burnt, and the answer says what to type.
        let hydrazine = await call("substance", ["smiles": "CNN", "name": "Своя ММГ"])
        let refused = await call("rocket_engine", ["oxidizer": "N2O4", "fuel": .string(try #require(hydrazine["id"]?.string)), "mixtureRatio": 1.65, "chamberPressureBar": 10, "areaRatio": 50])
        #expect(refused["error"]?.string?.contains("no heat of formation") == true, "\(refused)")
    }
}
