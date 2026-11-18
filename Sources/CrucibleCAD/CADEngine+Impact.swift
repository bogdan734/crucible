import Foundation
import simd

extension CADEngine {
    /// How many steps the push is read in when the study does not say.
    static let strikeSteps = 8

    /// How a body of `strike`'s mass, arriving at its speed, is stopped by the parts of an assembly as the study sets them: the energy
    /// method, on the force against the way that the contact solve reads while the study's one load moves its face (`CADImpactResult`).
    /// That load is how far the struck face may go and in which direction, the support is where the parts rest. Throws when the study is
    /// not one of a strike (it needs one load that moves a face), when the contact fails, or when the push is too short to stop the body.
    public func impact(_ strike: CADImpact, placing parts: [CADAssemblyPart], study: CADContactStudy) async throws -> CADImpactResult {
        if let problem = strike.problem() { throw CADError.failed(problem) }
        guard study.loads.count == 1, let push = study.loads[0].load.displacement else {
            throw CADError.failed("a strike is read from one load that moves a face: the way the struck face goes, and how far it may")
        }
        var ramp = study
        ramp.increments = study.increments ?? Self.strikeSteps
        let found = try await contact(placing: parts, study: ramp)
        guard let first = found.contacts.first else { throw CADError.failed("the engine's contact reply lacks a contact") }
        return try CADImpactResult(of: strike, travel: SIMD3(push[0], push[1], push[2]) / 1000, clearance: first.clearance, steps: found.steps)
    }
}
