import CrucibleChem
import CrucibleCore
import Foundation

extension EngineKinds {
    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    /// What the bench needs of an engine component: the spec, the fuel, the layout of its cylinders, the speeds to run (25 from its
    /// lowest bench speed to its redline, rpm), and the mass each piston throws up and down, kg.
    public struct Bench: Sendable {
        public var spec: EngineSpec
        public var fuel: ChemFuel
        public var layout: EngineLayout
        public var speeds: [Double]
        public var reciprocatingMass: Double
        public var coolant: ChemCoolant
        /// K.
        public var coolantTemperature: Double
        /// The cooling circuit and the oil's cooling, for settling the engine's temperatures.
        public var cooling: EngineCoolingCircuit
        public var oilCooling: EngineOilCooling
    }

    /// The bench of the engine `id`: its own values, formulas worked out, and the fuel of one's own under it if there is one, else the
    /// preset its `fuel` names.
    public static func bench(of id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry) throws -> Bench {
        guard let component = graph.components[id] else { throw Problem("there is no component \(id.raw)") }
        guard component.kind == engine.kind else { throw Problem("\(id.raw) is a \(component.kind); the bench runs an engine") }
        let read = Values(graph: graph, registry: registry, id: id)
        let geometry = EngineGeometry(bore: read.number("bore"), stroke: read.number("stroke"), rod: read.number("rod"), compressionRatio: read.number("compressionRatio"))
        if let problem = geometry.problem() { throw Problem(problem) }
        guard let kind = EngineLayout.Kind(rawValue: read.choice("layout")) else { throw Problem("layout is inline, vee or boxer") }
        let layout: EngineLayout
        do {
            layout = try EngineLayout.standard(kind, cylinders: read.integer("cylinders"), bankAngle: read.number("bankAngle"), spacing: read.number("cylinderSpacing"))
        } catch {
            throw Problem(error.description)
        }
        var valves = EngineValves(
            intakeOpensBeforeTop: read.number("intakeOpens"), intakeClosesAfterBottom: read.number("intakeCloses"),
            exhaustOpensBeforeBottom: read.number("exhaustOpens"), exhaustClosesAfterTop: read.number("exhaustCloses"),
            intakeDiameter: read.number("intakeValve"), exhaustDiameter: read.number("exhaustValve"), intakeLift: read.number("intakeLift"),
            exhaustLift: read.number("exhaustLift"), perCylinder: read.integer("valvesPerCylinder"), discharge: read.number("valveDischarge"))
        (valves.intakeShift, valves.exhaustShift) = (read.number("intakeShift"), read.number("exhaustShift"))
        // A phaser turns its cam either way from where the shift sets it.
        func phaser(_ key: String, around shift: Double) -> ClosedRange<Double>? {
            read.number(key) > 0 ? (shift - read.number(key))...(shift + read.number(key)) : nil
        }
        (valves.intakeRange, valves.exhaustRange) = (phaser("intakePhaser", around: valves.intakeShift), phaser("exhaustPhaser", around: valves.exhaustShift))
        var spec = EngineSpec(
            geometry: geometry, cylinders: layout.cylinders.count, valves: valves, intakePressure: read.number("intakePressure"),
            intakeTemperature: read.number("intakeTemperature"), exhaustPressure: read.number("exhaustPressure"), lambda: read.number("lambda"),
            delivery: EngineDelivery(rawValue: read.choice("delivery")) ?? .port, portCooling: read.number("portCooling"),
            burnDuration: read.number("burnDuration"), combustionEfficiency: read.number("combustionEfficiency"),
            wallTemperature: read.number("wallTemperature"), frictionScale: read.number("frictionScale"), pressureLimit: read.number("pressureLimit"),
            knockK: read.number("knockK"), ignition: EngineIgnition(rawValue: read.choice("ignition")) ?? .spark, injectionTiming: read.number("injectionTiming"),
            oil: EngineOil.named(read.choice("oilGrade")) ?? EngineOil.reference.oil, oilTemperature: read.number("oilTemperature"))
        if read.choice("ducts") == "tuned" {
            spec.intakeDucts = EngineDucts(
                runnerLength: read.number("intakeRunnerLength"), runnerDiameter: read.number("intakeRunnerDiameter"), volume: read.number("plenumVolume"),
                pipeLength: read.number("intakePipeLength"), pipeDiameter: read.number("intakePipeDiameter"), wallTemperature: read.number("intakeWallTemperature"))
            spec.exhaustDucts = EngineDucts(
                runnerLength: read.number("exhaustRunnerLength"), runnerDiameter: read.number("exhaustRunnerDiameter"), volume: read.number("collectorVolume"),
                pipeLength: read.number("tailPipeLength"), pipeDiameter: read.number("tailPipeDiameter"), wallTemperature: read.number("exhaustWallTemperature"))
        }
        let intercooler = read.number("intercoolerEffectiveness") > 0
            ? EngineIntercooler(effectiveness: read.number("intercoolerEffectiveness"), loss: read.number("intercoolerDrop") / 0.01) : nil
        switch read.choice("charger") {
        case "turbo":
            spec.boost = .turbo(
                EngineTurbo(
                    boost: read.number("boostPressure"), compressorEfficiency: read.number("compressorEfficiency"),
                    turbineEfficiency: read.number("turbineEfficiency"), turbineArea: .pi / 4 * pow(read.number("turbineThroat"), 2),
                    mechanicalEfficiency: read.number("turboMechanicalEfficiency"), intercooler: intercooler, choke: read.number("compressorChoke")))
        case "supercharger":
            spec.boost = .supercharger(
                EngineSupercharger(
                    displacement: read.number("superchargerDisplacement"), ratio: read.number("superchargerRatio"),
                    volumetricEfficiency: read.number("superchargerFilling"), efficiency: read.number("superchargerEfficiency"),
                    boost: read.number("boostPressure"), intercooler: intercooler))
        default: break
        }
        let fuel: ChemFuel
        if let own = graph.components.values.filter({ $0.parent == id && $0.kind == Self.fuel.kind }).min(by: { $0.id.raw < $1.id.raw }) {
            fuel = try Self.ownFuel(own, graph: graph, registry: registry)
        } else {
            guard let preset = ChemFuels.named(read.choice("fuel")) else { throw Problem("no fuel \(read.choice("fuel")) among the presets") }
            fuel = preset
        }
        let (idle, redline) = (read.number("idle") * 30 / .pi, read.number("redline") * 30 / .pi)
        guard redline > idle else { throw Problem("the redline must be above the lowest bench speed") }
        let speeds = (0..<25).map { idle + (redline - idle) * Double($0) / 24 }
        let coolant = ChemCoolant(glycol: read.choice("coolant") == "propylene" ? .propylene : .ethylene, share: read.choice("coolant") == "water" ? 0 : read.number("glycolShare"))
        let reference = read.number("pumpReference") * 30 / .pi
        let cooling = EngineCoolingCircuit(
            coolant: coolant, pumpFlow: read.number("pumpFlow"), pumpReference: reference, thermostatOpens: read.number("thermostatOpens"),
            thermostatFull: read.number("thermostatFull"), radiatorArea: read.number("radiatorArea"), radiatorConductance: read.number("radiatorConductance"),
            ratedAirSpeed: read.number("ratedAirSpeed"), ramShare: read.number("ramShare"), fanSpeed: read.number("fanSpeed"), fanOn: read.number("fanOn"))
        guard cooling.thermostatFull > cooling.thermostatOpens else { throw Problem("the thermostat must be fully open above where it starts to open") }
        let oilCooling = EngineOilCooling(
            share: read.number("oilShare"), coolerConductance: read.number("oilCoolerConductance"), sumpConductance: read.number("sumpConductance"),
            flow: read.number("oilFlow"), pumpReference: reference)
        return Bench(
            spec: spec, fuel: fuel, layout: layout, speeds: speeds, reciprocatingMass: read.number("reciprocatingMass"), coolant: coolant,
            coolantTemperature: read.number("coolantTemperature"), cooling: cooling, oilCooling: oilCooling)
    }

    /// The fuel a `fuel` component makes: up to four substances with their shares, as a liquid or a gas, with what is typed of its ratings.
    static func ownFuel(_ component: Component, graph: ModelGraph, registry: ComponentRegistry) throws -> ChemFuel {
        let read = Values(graph: graph, registry: registry, id: component.id)
        var parts: [(ChemSubstance, Double)] = []
        for index in 1...4 where read.choice("part\(index)") != "none" && read.number("share\(index)") > 0 {
            guard let substance = ChemSubstances.named(read.choice("part\(index)")) else { throw Problem("no substance \(read.choice("part\(index)")) in the table") }
            parts.append((substance, read.number("share\(index)")))
        }
        guard !parts.isEmpty else { throw Problem("fuel \(component.id.raw) has no substance with a share above 0") }
        func rating(_ key: String) -> Double? { read.number(key) > 0 ? read.number(key) : nil }
        return ChemFuel(
            name: component.name, mixture: ChemMixture(parts, basis: ChemMixture.Basis(rawValue: read.choice("basis")) ?? .mass),
            state: ChemFuel.State(rawValue: read.choice("state")) ?? .liquid,
            ratings: .init(ron: rating("ron"), mon: rating("mon"), cetane: rating("cetane"), methane: rating("methaneNumber")),
            source: "the fuel of one's own \(component.id.raw): its ratings as typed, not estimated")
    }

    /// A component's values as the bench reads them: the formula's result, else the stored value, else the kind's default.
    private struct Values {
        let graph: ModelGraph
        let registry: ComponentRegistry
        let id: ComponentID

        func number(_ key: String) -> Double {
            switch graph.value(of: id, key: ParamKey(key), registry: registry) {
            case .number(let value): value
            case .integer(let value): Double(value)
            default: .nan
            }
        }

        func integer(_ key: String) -> Int {
            if case .integer(let value) = graph.value(of: id, key: ParamKey(key), registry: registry) { return value }
            return 0
        }

        func choice(_ key: String) -> String {
            if case .choice(let value) = graph.value(of: id, key: ParamKey(key), registry: registry) { return value }
            return ""
        }
    }
}
