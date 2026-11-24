import CrucibleCore
import CrucibleEngine
import CrucibleGPU
import CrucibleGeometry
import Foundation
import Testing
import simd

@testable import CrucibleFlow

/// What fills the tunnel: air as before, or a liquid with the density, the viscosity and the heat properties its sources give.
@Suite struct TunnelMediumTests {
    @Test func waterIsTheLiquidOfItsRelease() throws {
        // IAPWS's release on liquid water at 0.1 MPa (SR6-08, 2011): at 260 K, supercooled, 997.0684 kg/m³, the number the `iapws`
        // package prints for the same formulas. At 25 °C the tables have 997.05 kg/m³, 4181 J/(kg K), 890 µPa s and 0.6065 W/(m K),
        // at 20 °C 1.0016 mPa s; and water is densest near 4 °C.
        #expect(abs(LiquidWater.density(at: 260) - 997.068360) < 1e-5, "\(LiquidWater.density(at: 260))")
        let warm = try TunnelMedium.water.fluid(temperature: 298.15, pressure: 101_325)
        #expect(abs(warm.density - 997.047) < 0.001 && abs(warm.heatCapacity - 4181.45) < 0.01, "\(warm)")
        #expect(abs(warm.dynamicViscosity / 889.997e-6 - 1) < 1e-5 && abs(warm.conductivity - 0.606502) < 1e-6, "\(warm)")
        #expect(abs(warm.prandtl - 6.136) < 0.001 && warm.soundSpeed == .infinity, "\(warm.prandtl)")
        let room = try TunnelMedium.water.fluid(temperature: 293.15, pressure: 101_325)
        #expect(abs(room.dynamicViscosity / 1.001567e-3 - 1) < 1e-5 && abs(room.kinematicViscosity / 1.00337e-6 - 1) < 1e-5, "\(room)")
        let densest = LiquidWater.density(at: 277.13)
        #expect(abs(densest - 999.9742) < 1e-4 && densest > LiquidWater.density(at: 276.13) && densest > LiquidWater.density(at: 278.13))
        // The pressure is nothing to a liquid.
        #expect(try TunnelMedium.water.fluid(temperature: 298.15, pressure: 50_000) == warm)
    }

    @Test func glycerinFlowsAsChengFittedIt() throws {
        // Cheng 2008: 12.1 exp((t − 1233) t / (9900 + 70 t)) Pa s at t °C — 1.414 Pa s at 20 °C, where Segur and Oberstar measured
        // 1.41; the density by Volk and Kähler 2018, 1273 − 0.612 t; heat by Incropera's table A.5 at 300 K, where the Prandtl number
        // comes to 6570 against the table's 6780 (its viscosity is 3 % above Cheng's).
        let room = try TunnelMedium.glycerin.fluid(temperature: 293.15, pressure: 101_325)
        #expect(abs(room.dynamicViscosity / 1.413831 - 1) < 1e-6 && abs(room.density - 1260.76) < 1e-9, "\(room)")
        #expect(room.heatCapacity == 2427 && room.conductivity == 0.286 && room.soundSpeed == .infinity)
        let table = try TunnelMedium.glycerin.fluid(temperature: 300, pressure: 101_325)
        #expect(abs(table.prandtl / 6568.9 - 1) < 1e-4 && abs(table.density / 1259.9 - 1) < 0.003, "\(table)")
        // A hundred times thinner at 100 °C.
        let hot = try TunnelMedium.glycerin.fluid(temperature: 373.15, pressure: 101_325)
        #expect(abs(hot.dynamicViscosity / 0.01483247 - 1) < 1e-6, "\(hot.dynamicViscosity)")
    }

    @Test func anOilIsTheEnginesByItsGrade() throws {
        // 5W-30 at 40 °C: the grade's own 62.4 mm²/s; its density 860 kg/m³ at 15 °C less 0.065 % a kelvin; the heat capacity the
        // engine's oil has, the conductivity 0.145 W/(m K) of unused engine oil at 20 °C (Holman's table, as Engineers Edge prints it).
        let oil = try #require(EngineOil.named("5W-30"))
        let warm = try TunnelMedium.oil(oil).fluid(temperature: 313.15, pressure: 101_325)
        #expect(abs(warm.kinematicViscosity / 62.4e-6 - 1) < 1e-9 && abs(warm.density - 860 * (1 - 6.5e-4 * 25)) < 1e-9, "\(warm)")
        #expect(warm.heatCapacity == oil.heatCapacity && warm.conductivity == 0.145 && warm.soundSpeed == .infinity)
        // Thicker cold: Walther's line through the grade's two points.
        let cold = try TunnelMedium.oil(oil).fluid(temperature: 273.15, pressure: 101_325)
        #expect(abs(cold.kinematicViscosity / oil.kinematic(at: 273.15) - 1) < 1e-12 && cold.kinematicViscosity > 5 * warm.kinematicViscosity)
    }

    @Test func airIsTheGasItWas() throws {
        let air = try TunnelMedium.air.fluid(temperature: 300, pressure: 90_000), gas = Air(temperature: 300, pressure: 90_000)
        #expect(air.density == gas.density && air.dynamicViscosity == gas.dynamicViscosity && air.conductivity == gas.conductivity)
        #expect(air.heatCapacity == Air.heatCapacity && air.soundSpeed == gas.soundSpeed && air.prandtl == gas.prandtl)
        #expect(air.kinematicViscosity == gas.kinematicViscosity)
    }

    @Test func aLiquidThatWouldFreezeOrBoilIsRefused() throws {
        // Water and glycerin have their numbers from 0 to 100 °C; air and oil at any temperature of the tunnel.
        for (medium, name) in [(TunnelMedium.water, "water"), (.glycerin, "glycerin")] {
            #expect(throws: TunnelError.notLiquid(medium: name, from: 273.15, to: 373.15)) { try medium.fluid(temperature: 268.15, pressure: 101_325) }
            #expect(throws: TunnelError.notLiquid(medium: name, from: 273.15, to: 373.15)) { try medium.fluid(temperature: 373.16, pressure: 101_325) }
            _ = try medium.fluid(temperature: 273.15, pressure: 101_325)
            _ = try medium.fluid(temperature: 373.15, pressure: 101_325)
        }
        _ = try TunnelMedium.air.fluid(temperature: 233.15, pressure: 101_325)
        _ = try TunnelMedium.oil(try #require(EngineOil.named("0W-20"))).fluid(temperature: 233.15, pressure: 101_325)
    }

    @Test func aTunnelOfIceDoesNotRun() async throws {
        // Water at −5 °C: neither the lattice run nor the reference run starts; both say between which temperatures water flows. The
        // reference run is given no OpenFOAM, so one that went on to mesh would fail at once.
        var graph = FlowKinds.starterGraph()
        for (key, value) in [("medium", ParamValue.choice("water")), ("temperature", .number(268.15))] {
            graph = try graph.applying(.set("tunnel", ParamKey(key), value), registry: FlowKinds.registry).graph
        }
        let frozen = TunnelError.notLiquid(medium: "water", from: 273.15, to: 373.15), context = try GPUContext()
        await #expect(throws: frozen) { try await TunnelSimulation(context: context, cells: [.look: 150_000]).run(graph, target: "tunnel", fidelity: .look) { _ in } }
        let reference = FoamTunnelSimulation(context: context, engine: FoamEngine(app: URL(fileURLWithPath: "/no/openfoam")), processes: 1)
        await #expect(throws: frozen) { try await reference.run(graph, target: "tunnel", fidelity: .reference) { _ in } }
    }

    @Test func theTunnelIsFilledWithAirUnlessTold() throws {
        // The tunnel's `medium`: air by default, water, glycerin or an engine oil by its grade; the rig reads it with the rest.
        let spec = try #require(FlowKinds.windTunnel.parameters.first { $0.key == "medium" })
        guard case .choice(let options) = spec.domain else {
            Issue.record("the medium is a choice")
            return
        }
        #expect(spec.defaultValue == .choice("air"))
        #expect(options.map(\.id) == ["air", "water", "glycerin", "oil_0w20", "oil_5w30", "oil_5w40", "oil_10w40", "oil_15w40", "oil_20w50"])
        #expect(options.allSatisfy { TunnelMedium(id: $0.id)?.id == $0.id } && TunnelMedium(id: "honey") == nil)
        #expect(TunnelMedium(id: "oil_10w40") == .oil(try #require(EngineOil.named("10W-40"))))
        #expect(options.first { $0.id == "water" }?.names[.ru]?.contains("вода") == true && options.first { $0.id == "oil_5w30" }?.names[.ru]?.contains("масло 5W-30") == true)
        var graph = ModelGraph()
        graph = try graph.applying(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "tunnel")), registry: FlowKinds.registry).graph
        #expect(TunnelRig.conditions(graph, "tunnel").medium == .air)
        graph = try graph.applying(.set("tunnel", "medium", .choice("water")), registry: FlowKinds.registry).graph
        #expect(TunnelRig.conditions(graph, "tunnel").medium == .water)
    }

    @Test func aThickLiquidSlowsTheLatticeUntilItRelaxesInAStep() throws {
        // Glycerin at 20 °C, 1.12e-3 m²/s, creeping at 1 mm/s past a ball of 2 cm: at the slowest lattice speed the tunnel takes, 0.02,
        // the relaxation time would be 3 ν u / (U dx) + ½ in the hundreds, where the lattice no longer relaxes; the lattice speed
        // goes down to U dx / (6 ν), where it is one step. Water at 1 m/s, and air, keep the speed their Mach number gives.
        let ball = AABB(min: [-0.01, -0.01, -0.01], max: [0.01, 0.01, 0.01]), budget = GPUBudget(capBytes: 17_000_000_000)
        let thick = try TunnelSizing.setup(body: ball, speed: 0.001, kinematicViscosity: 1.1214e-3, soundSpeed: .infinity, cells: 150_000, budget: budget, road: .none)
        #expect(abs(thick.units.tau - 1) < 1e-12 && abs(thick.units.uLattice - 0.001 * thick.units.dx / (6 * 1.1214e-3)) < 1e-15, "\(thick.units)")
        let water = try TunnelSizing.setup(body: ball, speed: 1, kinematicViscosity: 1.0034e-6, soundSpeed: .infinity, cells: 150_000, budget: budget, road: .none)
        #expect(water.units.uLattice == 0.02 && water.units.tau < 0.51)
        let air = try TunnelSizing.setup(body: ball, speed: 30, kinematicViscosity: 1.5e-5, soundSpeed: 340, cells: 150_000, budget: budget, road: .none)
        #expect(abs(air.units.uLattice - 30 / 340 / 3.0.squareRoot()) < 1e-12)
    }

    @Test func aBallInWaterIsWeighedInWater() async throws {
        // The lattice run of the starter ball in water at 20 °C and 0.5 m/s: the Reynolds number by water's 1.0034e-6 m²/s, and
        // the drag in newtons Cd on the shadow at water's dynamic pressure, ½ · 998.2 · 0.5².
        var graph = FlowKinds.starterGraph()
        for (key, value) in [("medium", ParamValue.choice("water")), ("temperature", .number(293.15)), ("speed", .number(0.5))] {
            graph = try graph.applying(.set("tunnel", ParamKey(key), value), registry: FlowKinds.registry).graph
        }
        let result = try await TunnelSimulation(context: try GPUContext(), cells: [.look: 150_000]).run(graph, target: "tunnel", fidelity: .look) { _ in }
        let reynolds = try #require(result.metrics["reynolds"]?.value), cd = try #require(result.metrics["cd"]?.value)
        let drag = try #require(result.metrics["drag"]?.value), area = try #require(result.metrics["frontalArea"]?.value)
        #expect(abs(reynolds / (0.5 * 1 / 1.00337e-6) - 1) < 1e-4, "\(reynolds)")
        #expect(abs(drag / (cd * 0.5 * 998.2065 * 0.25 * area) - 1) < 1e-3, "\(drag) N for Cd \(cd) on \(area) m²")
    }
}
