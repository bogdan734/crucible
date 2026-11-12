import CrucibleCAD
import Foundation

extension ToolBox {
    /// Whether a part lasts the loads that come and go, in words and numbers: Goodman's margin at the worst point away from the
    /// supports, the life on Basquin's line, and what the count takes for granted.
    static func fatigueAnswer(_ found: CADFatigue, cycle: CADCycle, data: CADFatigueData) -> JSONValue {
        func count(_ cycles: Double) -> String { String(format: "%.2g", cycles) }
        let margin = "Goodman margin " + String(format: "%.3g", found.safety)
        var verdict: String
        switch (found.life, cycle.cycles) {
        case (nil, _):
            verdict = "lasts for ever: the cycle stays under the endurance limit; \(margin) against it"
        case (let life?, _) where life < 1e3:
            verdict = "fails within a thousand cycles: past where this stress-life count holds (low-cycle fatigue)"
        case (let life?, let asked?):
            let against = "\(margin) against the fatigue strength at \(count(asked)) cycles"
            verdict =
                life >= asked
                ? "lasts the \(count(asked)) cycles asked and fails after about \(count(life)); \(against)"
                : "fails after about \(count(life)) cycles, before the \(count(asked)) asked; \(against)"
        case (let life?, nil) where data.limit:
            verdict = "fails after about \(count(life)) cycles: the cycle is above the endurance limit; \(margin) against it"
        case (let life?, nil):
            verdict =
                "fails after about \(count(life)) cycles: the material has no endurance limit and every cycle wears it; "
                + "\(margin) against the fatigue strength at \(count(data.enduranceCycles)) cycles"
        }
        if found.yieldSafety < 1 {
            verdict += "; the largest stress of the cycle passes the yield strength, so the first cycles bend it for good and this count, "
                + "made for stresses under the yield, says too little"
        }
        func megapascals(_ pascals: Double) -> JSONValue { .number(Digits.significant(pascals / 1e6)) }
        var answer: [String: JSONValue] = [
            "verdict": .string(verdict), "safetyFactor": .number(Digits.significant(found.safety)), "atMm": millimetres(found.at),
            "amplitudeMPa": megapascals(found.amplitude), "meanMPa": megapascals(found.mean), "strengthMPa": megapascals(found.strength),
            "factors": [
                "surface": .number(Digits.significant(found.surface)), "sizeAndLoading": .number(Digits.significant(found.sizeAndLoading)),
                "reliability": .number(found.reliability),
            ],
            "firstCycleYieldSafety": .number(Digits.significant(found.yieldSafety)),
            "assumptions": .string(assumptions(cycle)), "source": .string(data.source),
        ]
        answer["lifeCycles"] = found.life.map { .number(Digits.significant($0)) }
        return .object(answer)
    }

    /// What a fatigue count takes for granted, said with every answer so that the person can see what it does not cover.
    private static func assumptions(_ cycle: CADCycle) -> String {
        let surface = cycle.roughness.map { "a surface of Rz \(String(format: "%.3g", $0)) µm" } ?? "a \(cycle.finish.rawValue) surface"
        let loading = cycle.loading.map { "\($0.rawValue) loading" } ?? "pulled or bent, whichever counts worse for its size"
        var said =
            "the loads not marked steady rise and fall together, between \(String(format: "%.3g", cycle.ratio)) times themselves and "
            + "themselves, and the steady ones and gravity stay; \(surface); \(loading); \(String(format: "%g", cycle.reliability)) % of "
            + "parts last; the stress at a notch is counted whole, with no credit for notch sensitivity, which errs safe; the worst point is "
            + "two element sizes or more from every support"
        if cycle.residual != 0 { said += "; a residual stress of \(String(format: "%.3g", cycle.residual / 1e6)) MPa at the surface adds to the mean" }
        return said
    }
}
