import CrucibleChem
import Foundation
import Testing

@testable import CrucibleEngine

/// The cooling circuit at steady state: where the coolant settles for the heat the engine gives it, the air outside and the car's speed.
@Suite struct EngineCoolingCircuitTests {
    /// A car's circuit: half ethylene glycol, 1.5 l/s at 3000 rpm, a thermostat from 88 to 100 °C, a radiator of 0.3 m² passing
    /// 1 kW/K at 5 m/s through its face, four tenths of the car's speed reaching it, a fan drawing 4 m/s from 100 °C on.
    private var circuit: EngineCoolingCircuit {
        EngineCoolingCircuit(
            coolant: ChemCoolant(glycol: .ethylene, share: 0.5), pumpFlow: 1.5e-3, pumpReference: 3000, thermostatOpens: 361.15, thermostatFull: 373.15,
            radiatorArea: 0.3, radiatorConductance: 1000, ratedAirSpeed: 5, ramShare: 0.4, fanSpeed: 4, fanOn: 373.15)
    }

    private let sea = (temperature: 293.15, pressure: 101_325.0)

    @Test func theThermostatHoldsItsBand() throws {
        // 20 kW at 3000 rpm and 20 m/s on a mild day: the coolant settles inside the thermostat's band and the radiator gives the air
        // what the engine gives the coolant.
        let state = try circuit.settle(heat: 20_000, rpm: 3000, vehicleSpeed: 20, ambient: sea)
        #expect((361.15...373.15).contains(state.coolantTemperature) && abs(state.rejected - 20_000) < 1e-3 && !state.fanRunning, "\(state)")
        #expect(state.thermostatOpening > 0 && state.thermostatOpening < 1, "\(state)")
    }

    @Test func aSmallRadiatorOverheats() throws {
        // A tenth of the radiator cannot shed 40 kW: wide open, the coolant climbs past what it boils at under one atmosphere.
        var small = circuit
        small.radiatorConductance = 100
        let state = try small.settle(heat: 40_000, rpm: 3000, vehicleSpeed: 20, ambient: sea)
        #expect(state.thermostatOpening == 1 && state.coolantTemperature > state.boilingPoint && state.overheated, "\(state)")
        // Without a fan it has only the road's air, and says no fan runs.
        small.fanSpeed = 0
        let fanless = try small.settle(heat: 40_000, rpm: 3000, vehicleSpeed: 20, ambient: sea)
        #expect(!fanless.fanRunning && fanless.airSpeed == 8 && fanless.coolantTemperature > state.coolantTemperature, "\(fanless)")
    }

    @Test func summerAndTheMountainsRunItHotter() throws {
        // With the thermostat wide open (half the radiator, 70 kW) the air sets the temperature: 35 °C outside instead of 20 runs it
        // hotter by about as much, and so does the thin air 2500 m up (74.7 kPa in the standard atmosphere), which carries less heat
        // for the same speed.
        var half = circuit
        half.radiatorConductance = 500
        let (heat, rpm, speed) = (70_000.0, 4000.0, 30.0)
        let mild = try half.settle(heat: heat, rpm: rpm, vehicleSpeed: speed, ambient: sea)
        let summer = try half.settle(heat: heat, rpm: rpm, vehicleSpeed: speed, ambient: (308.15, 101_325))
        let mountains = try half.settle(heat: heat, rpm: rpm, vehicleSpeed: speed, ambient: (293.15, 74_682))
        #expect(mild.thermostatOpening == 1 && summer.coolantTemperature > mild.coolantTemperature + 10, "\(mild), \(summer)")
        #expect(mountains.coolantTemperature > mild.coolantTemperature, "\(mountains) against \(mild)")
        // At the temperature found the radiator sheds the 70 kW: past the fan's switch, air of p/(287.05 T) through 0.3 m² at
        // √((0.4 · 30)² + 4²) m/s, conductance 500 (ṁ/ṁ_rated)^0.6, ε of the crossflow with neither mixed, the whole pump's coolant.
        #expect(mild.fanRunning && abs(mild.airSpeed - (12.0 * 12 + 16).squareRoot()) < 1e-12)
        let air = 101_325 / (287.05 * 293.15) * mild.airSpeed * 0.3, conductance = 500 * pow(air / (1.204 * 5 * 0.3), 0.6)
        let properties = try ChemCoolant(glycol: .ethylene, share: 0.5).properties(at: 373.15)
        let rates = (properties.density * 1.5e-3 * 4000 / 3000 * properties.heatCapacity, air * 1006)
        let (least, most) = (min(rates.0, rates.1), max(rates.0, rates.1))
        let effectiveness = EngineHeatExchanger.effectiveness(ntu: conductance / least, capacityRatio: least / most, arrangement: .crossflowUnmixed)
        #expect(abs(effectiveness * least * (mild.coolantTemperature - 293.15) / 70_000 - 1) < 1e-9, "\(mild)")
    }

    @Test func theFanKeepsAStandingCarCool() throws {
        // Idling in traffic, no air from the road: the fan comes on; without it nothing would carry the heat away.
        let idle = try circuit.settle(heat: 6000, rpm: 800, vehicleSpeed: 0, ambient: sea)
        #expect(idle.fanRunning && !idle.overheated && idle.coolantTemperature >= 373.15 - 1e-6, "\(idle)")
        var fanless = circuit
        fanless.fanSpeed = 0
        #expect(throws: EngineCoolingCircuit.Problem.noAir) { try fanless.settle(heat: 6000, rpm: 800, vehicleSpeed: 0, ambient: sea) }
    }
}
