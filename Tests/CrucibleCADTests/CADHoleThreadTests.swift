import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A hole that takes its size from a thread: the tap drill, or with a `fit` the clearance hole for a bolt of that size. The plate is
/// 40 × 40 × 10 mm with its top at z = 10 and a hole starts at the middle of the top, going down through it.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADHoleThreadTests {
    private static let plate = 40.0 * 40 * 10  // mm³
    private static let sizes = ["M3", "M4", "M5", "M6", "M8", "M10", "M12", "M16", "M20"]
    /// The diameters the bridge has to give, in mm, for each fit and each of `sizes`: the tap drills (the drill the thread is cut
    /// in), and the three series of ISO 273 for the clearance holes. They come from suppliers' tables: not checked against the
    /// standards.
    private static let diameters: [String: [Double]] = [
        "tap": [2.5, 3.3, 4.2, 5, 6.8, 8.5, 10.2, 14, 17.5],
        "fine": [3.2, 4.3, 5.3, 6.4, 8.4, 10.5, 13, 17, 21],
        "medium": [3.4, 4.5, 5.5, 6.6, 9, 11, 13.5, 17.5, 22],
        "coarse": [3.6, 4.8, 5.8, 7, 10, 12, 14.5, 18.5, 24],
    ]

    private func drilled(_ thread: String?, fit: String? = nil, radius: CADValue? = nil, head: CADValue? = nil, height: CADValue? = nil) -> CADRecipe {
        let hole = CADFeature(
            kind: .hole, id: "drill", radius: radius, height: height, at: [20, 20, 10], base: "plate", distance: -20, axis: "z",
            headRadius: head, thread: thread, fit: fit)
        return CADRecipe(features: [.box("plate", size: [40, 40, 10]), hole])
    }

    /// The diameter of a hole that went through the plate, from the volume it took out.
    private func diameter(of result: CADResult) -> Double {
        (4 * (Self.plate - result.volume * 1e9) / (10 * Double.pi)).squareRoot()
    }

    @Test func aThreadWithoutAFitIsTheTapDrillOfIt() async throws {
        let engine = CADEngine()
        let result = try await engine.run(drilled("M8"))
        #expect(abs(diameter(of: result) - 6.8) < 1e-6, "\(diameter(of: result)) mm")
        #expect(abs(diameter(of: try await engine.run(drilled("M8", fit: "tap"))) - 6.8) < 1e-6)
        await engine.stop()
    }

    @Test func aFitMakesTheClearanceHoleOfThatSeries() async throws {
        let engine = CADEngine()
        for (fit, wanted) in [("fine", 8.4), ("medium", 9), ("coarse", 10)] {
            let result = try await engine.run(drilled("M8", fit: fit))
            #expect(abs(diameter(of: result) - wanted) < 1e-6, "\(fit): \(diameter(of: result)) mm")
        }
        await engine.stop()
    }

    @Test func everySizeAndFitGivesTheDiameterTheTableHas() async throws {
        let engine = CADEngine()
        for (fit, wanted) in Self.diameters {
            for (index, size) in Self.sizes.enumerated() {
                let result = try await engine.run(drilled(size, fit: fit))
                #expect(abs(diameter(of: result) - wanted[index]) < 1e-6, "\(size) \(fit): \(diameter(of: result)) mm, wanted \(wanted[index])")
            }
        }
        // The sizes are the ones the bolts, nuts and washers come in.
        let said = try #require(await refused(drilled("M7"), by: engine))
        #expect(try #require(said.components(separatedBy: "the sizes are ").last).components(separatedBy: ", ") == Self.sizes, "\(said)")
        await engine.stop()
    }

    @Test func aThreadedHoleCanHaveACounterbore() async throws {
        let engine = CADEngine()
        // A socket head of M6 sinks 6 mm into a 11 mm wide pocket above a 6.6 mm clearance hole.
        let result = try await engine.run(drilled("M6", fit: "medium", head: 5.5, height: 6))
        let wanted = Self.plate - Double.pi * 3.3 * 3.3 * 10 - Double.pi * (5.5 * 5.5 - 3.3 * 3.3) * 6
        #expect(abs(result.volume * 1e9 - wanted) < 1e-3, "\(result.volume * 1e9) mm3, wanted \(wanted)")
        // A head that is not wider than the hole the thread makes is refused with the radius of that hole.
        let said = await refused(drilled("M6", fit: "medium", head: 3, height: 6), by: engine)
        #expect(said?.contains("headRadius must be wider than the hole, which is 3.3 mm") == true, "\(said ?? "")")
        await engine.stop()
    }

    @Test func aSizeOrAFitThatIsNotThereIsRefusedWithWhatIs() async throws {
        let engine = CADEngine()
        let size = try #require(await refused(drilled("M7"), by: engine))
        #expect(size.contains("no thread M7") && size.contains("M8"), "\(size)")
        let fit = try #require(await refused(drilled("M8", fit: "snug"), by: engine))
        #expect(fit.contains("no fit snug") && fit.contains("tap, fine, medium, coarse"), "\(fit)")
        await engine.stop()
    }

    @Test func aRadiusAndAThreadAreNotGivenTogetherAndAFitNeedsAThread() async throws {
        let engine = CADEngine()
        let both = await refused(drilled("M8", radius: 3), by: engine)
        #expect(both?.contains("a radius or a thread, not both") == true, "\(both ?? "")")
        let bare = await refused(drilled(nil, fit: "medium", radius: 3), by: engine)
        #expect(bare?.contains("a fit goes with a thread") == true, "\(bare ?? "")")
        await engine.stop()
    }

    private func refused(_ recipe: CADRecipe, by engine: CADEngine) async -> String? {
        do {
            _ = try await engine.run(recipe)
            return nil
        } catch {
            return "\(error)"
        }
    }
}
