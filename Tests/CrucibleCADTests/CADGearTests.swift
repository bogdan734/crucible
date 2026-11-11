import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// Spur gears with involute teeth, built with FreeCAD (the profile is the one its PartDesign draws). There is no closed formula for
/// the volume of a gear, so the tests ask what a gear is for: its size is the tip circle's, its teeth fill about half the ring
/// between the root and the tip, and two of them at the distance of their pitch circles turn against each other without one
/// biting into the other, which no gear off its distance or its phase does.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADGearTests {
    private func cubicMillimetres(_ volume: Double) -> Double { volume * 1e9 }

    private func millimetres(_ point: SIMD3<Double>) -> SIMD3<Double> { point * 1000 }

    @Test func aGearIsAsWideAsItsTipCircleAndAsThickAsAsked() async throws {
        // Module 2, 20 teeth: the pitch circle has radius 20, the tips are one module beyond it.
        let engine = CADEngine()
        let result = try await engine.run(CADRecipe(features: [.gear("wheel", module: 2, teeth: 20, height: 10)]))
        let size = millimetres(result.bounds.max - result.bounds.min)
        // The curves that stand for the flanks reach a few thousandths of a millimetre past the tip circle: 2.2 µm in 44 mm.
        #expect(abs(size.x - 44) < 0.01 && abs(size.y - 44) < 0.01 && abs(size.z - 10) < 1e-6, "\(size)")
        #expect(result.solids == 1 && result.valid)
        let pitchDisc = Double.pi * 20 * 20 * 10
        let ratio = cubicMillimetres(result.volume) / pitchDisc
        #expect(ratio > 0.97 && ratio < 1.0, "teeth and gaps are as wide as each other on the pitch circle, so the gear is a little under the disc: \(ratio)")
        let low = millimetres(result.bounds.min)
        #expect(abs(low.z) < 1e-6, "the gear stands on the xy plane")
        await engine.stop()
    }

    @Test func theCentreIsAtTheGivenPointAndTheBoreIsCutThroughIt() async throws {
        let engine = CADEngine()
        let solid = try await engine.run(CADRecipe(features: [.gear("wheel", module: 2, teeth: 20, height: 10)]))
        let bored = try await engine.run(
            CADRecipe(features: [.gear("wheel", module: 2, teeth: 20, height: 10, radius: 5, at: [30, 40, 7])]))
        #expect(abs(cubicMillimetres(solid.volume - bored.volume) - Double.pi * 25 * 10) < 1e-3, "a bore of radius 5 through 10 mm")
        #expect(bored.faces == solid.faces + 1, "the wall of the bore")
        let low = millimetres(bored.bounds.min), high = millimetres(bored.bounds.max)
        #expect(abs((low.x + high.x) / 2 - 30) < 2e-3 && abs((low.y + high.y) / 2 - 40) < 2e-3, "\(low) \(high)")
        #expect(abs(low.z - 7) < 1e-6 && abs(high.z - 17) < 1e-6, "from the height it is put at, up")
        await engine.stop()
    }

    /// The volume two gears share, mm³: what each has, less what the two make joined. The second turns about its own axis by `turn`.
    private func overlap(_ first: (teeth: Double, at: Double), _ second: (teeth: Double, at: Double), turn: Double) async throws -> Double {
        let engine = CADEngine()
        let result = try await engine.run(
            CADRecipe(features: [
                .gear("a", module: 2, teeth: .number(first.teeth), height: 10, at: [.number(first.at), 0, 0]),
                .gear("b", module: 2, teeth: .number(second.teeth), height: 10, at: [.number(second.at), 0, 0]),
                .rotate("b-turned", base: "b", axis: "z", angle: .number(turn), at: [.number(second.at), 0, 0]),
                .union("both", base: "a", tool: "b-turned"),
            ]))
        await engine.stop()
        var volumes: [String: Double] = [:]
        for step in result.steps { volumes[step.id] = step.volume }
        let each = try #require(volumes["a"]), other = try #require(volumes["b-turned"]), joined = try #require(volumes["both"])
        return cubicMillimetres(each + other - joined)
    }

    @Test func twoGearsAtTheDistanceOfTheirPitchCirclesTurnAgainstEachOtherWithoutBitingIn() async throws {
        // 20 and 30 teeth of module 2: the axes are (20 + 30) / 2 × 2 = 50 mm apart. The second has an even number of teeth, so a
        // tooth of it looks at the first from the start; turned half a pitch, 180 / 30 = 6 degrees, a gap does.
        let meshed = try await overlap((20, 0), (30, 50), turn: 6)
        #expect(abs(meshed) < 0.05, "\(meshed) mm3 shared")
        let tooClose = try await overlap((20, 0), (30, 49.8), turn: 6)
        #expect(tooClose > 1, "0.2 mm too close they bite into each other: \(tooClose) mm3 shared")
        let tooFar = try await overlap((20, 0), (30, 50.5), turn: 6)
        #expect(abs(tooFar) < 0.05, "a little too far apart they only have play: \(tooFar) mm3 shared")
        let tooth = try await overlap((20, 0), (30, 50), turn: 0)
        #expect(tooth > 100, "tooth against tooth, not tooth into gap: \(tooth) mm3 shared")
    }

    @Test func twoGearsOfAnOddNumberOfTeethNeedNoTurn() async throws {
        // With an odd number of teeth a gap already faces the other gear: 17 and 25 teeth are 42 mm apart. Flanks that touch along
        // their whole length make a join FreeCAD calls invalid, so the pair stands 0.02 mm farther apart than it runs.
        let meshed = try await overlap((17, 0), (25, 42.02), turn: 0)
        #expect(abs(meshed) < 0.05, "\(meshed) mm3 shared")
        let tooClose = try await overlap((17, 0), (25, 41.8), turn: 0)
        #expect(tooClose > 1, "0.2 mm too close they bite into each other: \(tooClose) mm3 shared")
    }

    private func refused(_ feature: CADFeature, _ engine: CADEngine) async throws -> String {
        do {
            _ = try await engine.run(CADRecipe(features: [feature]))
        } catch let CADError.feature(_, _, message) {
            return message
        }
        Issue.record("the gear was built")
        return ""
    }

    @Test func aGearThatCannotBeMadeIsRefusedInWordsThatSayWhy() async throws {
        let engine = CADEngine()
        let few = try await refused(.gear("g", module: 2, teeth: 4, height: 10), engine)
        #expect(few.contains("whole number of teeth from 6 to 200"), "\(few)")
        let half = try await refused(.gear("g", module: 2, teeth: 20.5, height: 10), engine)
        #expect(half.contains("whole number of teeth"), "\(half)")
        let many = try await refused(.gear("g", module: 2, teeth: 201, height: 10), engine)
        #expect(many.contains("from 6 to 200"), "\(many)")
        let flat = try await refused(.gear("g", module: 0, teeth: 20, height: 10), engine)
        #expect(flat.contains("module and the thickness must be above 0"), "\(flat)")
        let thin = try await refused(.gear("g", module: 2, teeth: 20, height: -1), engine)
        #expect(thin.contains("module and the thickness must be above 0"), "\(thin)")
        let steep = try await refused(.gear("g", module: 2, teeth: 20, height: 10, angle: 45), engine)
        #expect(steep.contains("pressure angle") && steep.contains("10 to 30"), "\(steep)")
        // The roots of the teeth lie at 20 - 2.5 = 17.5 mm from the axis, and a bore wider than that cuts them away.
        let wide = try await refused(.gear("g", module: 2, teeth: 20, height: 10, radius: 18), engine)
        #expect(wide.contains("roots of the teeth") && wide.contains("17.5"), "\(wide)")
        await engine.stop()
    }

    @Test func theUsualPressureAnglesAreAllBuilt() async throws {
        let engine = CADEngine()
        for angle in [14.5, 20, 25] as [Double] {
            let result = try await engine.run(CADRecipe(features: [.gear("g", module: 1, teeth: 24, height: 5, angle: .number(angle))]))
            #expect(result.valid && result.solids == 1, "\(angle)")
        }
        await engine.stop()
    }
}
