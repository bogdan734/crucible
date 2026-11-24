import Testing

@testable import CrucibleFlow

/// The checks against measurement, suite by suite, and how one of them is picked to run alone.
@Suite struct ValidationSuiteTests {
    @Test func aSuitesCasesArePickedByName() {
        // `--only WATER` of the fluids suite: the water column and the ball in water, whatever the letters' case; no text, all the
        // cases; a name none has, none.
        let fluids = ValidationSuite.foamFluids
        #expect(fluids.cases(named: "WATER").map(\.name) == ["OpenFOAM collapsing water column", "OpenFOAM heated ball in the tunnel's water"])
        #expect(fluids.cases(named: nil).map(\.name) == fluids.cases.map(\.name) && fluids.cases(named: "no such case").isEmpty)
    }
}
