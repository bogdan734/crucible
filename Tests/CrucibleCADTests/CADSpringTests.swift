import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// Coil springs built with FreeCAD and measured against the wire they are made of: a tube of thickness `wire` along a helix has
/// the volume of its section times the length of the helix, however tightly the helix bends.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADSpringTests {
    private func cubicMillimetres(_ result: CADResult) -> Double { result.volume * 1e9 }

    private func millimetres(_ point: SIMD3<Double>) -> SIMD3<Double> { point * 1000 }

    /// The volume of the wire of a spring of outer radius `outer`: it winds about a coil of radius outer - wire / 2, and each turn
    /// rises (height - wire) / turns.
    private func wireVolume(outer: Double, wire: Double, height: Double, turns: Double) -> Double {
        let round = 2 * Double.pi * (outer - wire / 2), pitch = (height - wire) / turns
        return Double.pi * wire * wire / 4 * turns * (round * round + pitch * pitch).squareRoot()
    }

    @Test func aSpringIsAWireWoundAboutTheAxisAndItsBoxIsTheCylinderItFitsIn() async throws {
        let engine = CADEngine()
        let result = try await engine.run(CADRecipe(features: [.spring("s", radius: 10, wire: 2, height: 40, turns: 6, at: [5, 6, 7])]))
        let expected = wireVolume(outer: 10, wire: 2, height: 40, turns: 6)
        #expect(abs(cubicMillimetres(result) / expected - 1) < 1e-4, "\(cubicMillimetres(result)) mm3, expected \(expected)")
        #expect(result.solids == 1 && result.valid, "\(result.solids) solids")
        let low = millimetres(result.bounds.min), high = millimetres(result.bounds.max)
        #expect(abs(low.x + 5) < 1e-3 && abs(low.y + 4) < 1e-3 && abs(high.x - 15) < 1e-3 && abs(high.y - 16) < 1e-3, "\(low) \(high)")
        // The wire starts on the plane of `at` and ends one wire's thickness below the free length: a hair less, since the
        // wire leans along its helix and is a little less thick, seen straight up, than it is.
        #expect(abs(low.z - 7) < 0.02 && abs(high.z - 47) < 0.02, "\(low.z) \(high.z)")
        await engine.stop()
    }

    @Test func aSpringOfWholeAndHalfTurnsKeepsTheVolumeOfItsWire() async throws {
        let engine = CADEngine()
        for (radius, wire, height, turns) in [(8.0, 1.5, 30.0, 10.5), (20.0, 4.0, 60.0, 4.0), (5.0, 1.0, 20.0, 12.0), (10.0, 1.0, 121.0, 30.0)] {
            let result = try await engine.run(CADRecipe(features: [.spring("s", radius: .number(radius), wire: .number(wire), height: .number(height), turns: .number(turns))]))
            let expected = wireVolume(outer: radius, wire: wire, height: height, turns: turns)
            #expect(abs(cubicMillimetres(result) / expected - 1) < 1e-4, "\(turns) turns: \(cubicMillimetres(result)) mm3, expected \(expected)")
            #expect(result.solids == 1 && result.valid, "\(turns) turns")
        }
        await engine.stop()
    }

    @Test func aSpringCutAtTheMiddleOfItsLengthLeavesHalfOfItsWire() async throws {
        // A right-hand coil turns into itself when it is turned half a revolution about a level line through its middle, so the
        // part above the middle is as large as the part below it.
        let engine = CADEngine()
        let result = try await engine.run(
            CADRecipe(features: [
                .spring("s", radius: 10, wire: 2, height: 40, turns: 6),
                .box("above", size: [40, 40, 30], at: [-20, -20, 20]),
                CADFeature(kind: .common, id: "top", base: "s", tool: "above"),
            ]))
        // FreeCAD integrates a solid's volume over its faces, and over the cut faces of a spline surface that is good to about
        // 0.2 % (the two halves of this spring come out 0.24 % and 0.12 % short of half, and a mesh of each says they are equal),
        // where the whole wire is exact to a millionth: so this is held to 1 %.
        let half = wireVolume(outer: 10, wire: 2, height: 40, turns: 6) / 2
        #expect(abs(cubicMillimetres(result) / half - 1) < 1e-2, "\(cubicMillimetres(result)) mm3, expected \(half)")
        #expect(result.valid)
        await engine.stop()
    }

    private func refused(_ feature: CADFeature, _ engine: CADEngine) async throws -> String {
        do {
            _ = try await engine.run(CADRecipe(features: [feature]))
        } catch let CADError.feature(_, _, message) {
            return message
        }
        Issue.record("the spring was built")
        return ""
    }

    @Test func aSpringThatCannotBeWoundIsRefusedInWordsThatSayWhy() async throws {
        let engine = CADEngine()
        let thick = try await refused(.spring("s", radius: 1, wire: 2, height: 40, turns: 6), engine)
        #expect(thick.contains("thinner than the radius of the coil") && thick.contains("2 mm") && thick.contains("1 mm"), "\(thick)")
        // Six turns of 2 mm wire need 7 x 2 = 14 mm, at the very least, and then the coils touch; 10 mm leaves a pitch of 1.33 mm.
        let crowded = try await refused(.spring("s", radius: 10, wire: 2, height: 10, turns: 6), engine)
        #expect(crowded.contains("pitch") && crowded.contains("1.33") && crowded.contains("overlap"), "\(crowded)")
        #expect(crowded.contains("more than 14 mm") && crowded.contains("at most 4 turns"), "\(crowded)")
        let touching = try await refused(.spring("s", radius: 10, wire: 2, height: 14, turns: 6), engine)
        #expect(touching.contains("pitch") && touching.contains("overlap"), "\(touching)")
        let flat = try await refused(.spring("s", radius: 10, wire: 2, height: 2, turns: 6), engine)
        #expect(flat.contains("height") && flat.contains("more than the wire"), "\(flat)")
        let none = try await refused(.spring("s", radius: 10, wire: 2, height: 40, turns: 0), engine)
        #expect(none.contains("turns must be above 0 and at most 30"), "\(none)")
        // FreeCAD's helix, which the wire follows, drifts off its cylinder beyond about 35 turns without saying so (the volume of
        // 40 turns is 14 % short), so a longer coil is refused and wound in two parts.
        let many = try await refused(.spring("s", radius: 10, wire: 0.2, height: 400, turns: 31), engine)
        #expect(many.contains("at most 30") && many.contains("two springs"), "\(many)")
        let wireless = try await refused(.spring("s", radius: 10, wire: 0, height: 40, turns: 6), engine)
        #expect(wireless.contains("radius, the wire and the height must be above 0"), "\(wireless)")
        await engine.stop()
    }
}
