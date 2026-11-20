import CrucibleCore
import Foundation
import Testing

@testable import CrucibleUI

/// The run card says how far a run's numbers hold, and an OpenFOAM run's mesh, residuals and time.
@Suite struct FlowHUDTests {
    @Test func theCardSaysHowFarTheNumbersHold() {
        #expect(FlowHUD.trust(.look).contains("2–3 раза") && FlowHUD.trust(.fine).contains("Эталон (OpenFOAM)"))
        #expect(FlowHUD.trust(.reference).contains("OpenFOAM") && FlowHUD.trust(.reference).contains("19 %"))
        #expect(FlowHUD.trust(.reference).contains("Yuge"), "the heat's check is told too")
    }

    @Test func anOpenFOAMRunShowsItsMeshResidualsAndTime() {
        let metrics: [String: Measured] = [
            "cd": Measured(1.09, "1"), "cells": Measured(109_811, "1"), "residualP": Measured(2.44e-7, "1"), "residualU": Measured(9.46e-7, "1"),
            "seconds": Measured(24.4, "s"),
        ]
        let solved = FlowHUD.solved(RunResult(kind: "tunnel", fidelity: .reference, metrics: metrics, series: [:]))
        #expect(solved == "110 тыс. ячеек · остатки p 2.4e-07, U 9.5e-07 · 24 с", "\(solved ?? "nil")")
        #expect(FlowHUD.solved(RunResult(kind: "tunnel", fidelity: .look, metrics: ["cd": Measured(0.7, "1")], series: [:])) == nil)
    }
}
