import Foundation
import Testing

@testable import CrucibleFlow

/// A converging-diverging nozzle fed from a tank, its exit twice its throat, in air: what flows in it as the pressure behind it falls.
@Suite struct GasNozzleTests {
    private func nozzle(_ back: Double) throws -> GasNozzle { try GasNozzle.flow(areaRatio: 2, backPressure: back, gamma: 1.4) }

    @Test func thePressureBehindSetsTheFlow() throws {
        // The three pressures that part the flows, over the tank's: 0.9372 chokes the throat, at 0.5134 a normal shock stands in the
        // exit, 0.0939 is the pressure the nozzle was drawn for. The choked flow carries ṁ √(R T0) / (p0 A) = 0.6847 through the throat.
        let design = try nozzle(0.0939326457)
        #expect(abs(design.criticals.choked - 0.937163) < 1e-6 && abs(design.criticals.shockAtExit - 0.513401) < 1e-6 && abs(design.criticals.design - 0.093933) < 1e-6)
        #expect(design.regime == .design && abs(design.exitMach - 2.197198) < 1e-6 && abs(design.flowFunction - 0.684731) < 1e-6 && design.shock == nil)
        // Above the first the nozzle is a venturi: at 0.96 the exit is at M 0.2422 by the pressure, the throat under Mach 1, and less
        // flows: on the throat's area √γ M (1 + 0.2 M²)^−3 of the exit, twice as wide, 0.5534.
        let venturi = try nozzle(0.96)
        #expect(venturi.regime == .subsonic && abs(venturi.exitMach - 0.242195) < 1e-6 && venturi.exitPressure == 0.96 && venturi.shock == nil, "\(venturi)")
        #expect(venturi.flowFunction < design.flowFunction && abs(venturi.flowFunction - 0.553431) < 1e-6)
        // Between the first and the second a shock stands in the widening part: at 0.7, where the area is 1.510 throats and the
        // stream at M 1.863; behind it the gas leaves at M 0.4067 and the pressure behind.
        let shocked = try nozzle(0.7)
        #expect(shocked.regime == .shockInside && abs(shocked.exitMach - 0.406688) < 1e-5 && abs(shocked.exitPressure - 0.7) < 1e-9, "\(shocked)")
        #expect(abs((shocked.shock?.mach ?? 0) - 1.862713) < 1e-5 && abs((shocked.shock?.areaRatio ?? 0) - 1.510095) < 1e-5 && shocked.flowFunction == design.flowFunction)
        // Below the second the nozzle flows as drawn and the jet settles outside: squeezed by shocks at 0.3, spreading at 0.05.
        let over = try nozzle(0.3), under = try nozzle(0.05)
        #expect(over.regime == .overexpanded && under.regime == .underexpanded && over.exitMach == design.exitMach && under.exitMach == design.exitMach)
        #expect(abs(over.exitPressure - 0.093933) < 1e-6 && abs(under.exitPressure - 0.093933) < 1e-6 && over.shock == nil)
        // At the second itself the shock is in the exit.
        let edge = try nozzle(0.5134007280)
        #expect(edge.regime == .shockInside && abs((edge.shock?.areaRatio ?? 0) - 2) < 1e-6)
    }

    @Test func aNozzleThatIsNoneIsRefused() {
        #expect(throws: GasDynamics.Problem("a nozzle's exit is no narrower than its throat: the area ratio 0.8 is under 1")) {
            try GasNozzle.flow(areaRatio: 0.8, backPressure: 0.5, gamma: 1.4)
        }
        #expect(throws: GasDynamics.Problem("the pressure behind the nozzle is between nought and the tank's: 1.2 of it")) {
            try GasNozzle.flow(areaRatio: 2, backPressure: 1.2, gamma: 1.4)
        }
        #expect(throws: GasDynamics.Problem("the pressure behind the nozzle is between nought and the tank's: 0 of it")) {
            try GasNozzle.flow(areaRatio: 2, backPressure: 0, gamma: 1.4)
        }
    }
}
