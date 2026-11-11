import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// Standard parts: a bolt, a nut and a washer of a metric thread, sized as the standards size them and drawn without the thread and
/// the chamfers.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADFastenerTests {
    /// Cubic metres to cubic millimetres.
    private func cubic(_ volume: Double) -> Double { volume * 1e9 }
    /// The area of a hexagon `flats` across its flat sides.
    private func hexagon(_ flats: Double) -> Double { 3.0.squareRoot() / 2 * flats * flats }
    private func disc(_ diameter: Double) -> Double { Double.pi * diameter * diameter / 4 }

    @Test func aBoltHangsFromTheBearingFaceOfItsHead() async throws {
        let engine = CADEngine()
        let result = try await engine.run(CADRecipe(features: [.bolt("b", thread: "M8", length: 30, at: [10, 20, 5])]))
        // An M8 head is 13 across its flats and 5.3 high; the shank is 8 thick and 30 long.
        #expect(abs(cubic(result.volume) - (hexagon(13) * 5.3 + disc(8) * 30)) < 1e-6, "\(cubic(result.volume)) mm3")
        let (low, high) = (result.bounds.min * 1000, result.bounds.max * 1000)
        let corner = 13 / 3.0.squareRoot()
        #expect(abs(low.x - (10 - corner)) < 1e-3 && abs(high.x - (10 + corner)) < 1e-3, "a corner of the head points along x: \(low.x) \(high.x)")
        #expect(abs(low.y - 13.5) < 1e-3 && abs(high.y - 26.5) < 1e-3, "and the flats face along y: \(low.y) \(high.y)")
        #expect(abs(low.z - (5 - 30)) < 1e-6 && abs(high.z - (5 + 5.3)) < 1e-6, "the shank below the plane of the head, the head above: \(low.z) \(high.z)")
        #expect(result.solids == 1 && result.valid)
        await engine.stop()
    }

    @Test func aSocketHeadBoltIsARoundHeadWithAHexagonSocketOnTheSameShank() async throws {
        let engine = CADEngine()
        let result = try await engine.run(CADRecipe(features: [.bolt("b", thread: "M8", length: 30, head: "socket", at: [10, 20, 5])]))
        // An M8 cap screw has a head 13 across and 8 high with a socket 6 across its flats and 4 deep; the shank is as before.
        #expect(abs(cubic(result.volume) - (disc(13) * 8 - hexagon(6) * 4 + disc(8) * 30)) < 1e-6, "\(cubic(result.volume)) mm3")
        let (low, high) = (result.bounds.min * 1000, result.bounds.max * 1000)
        #expect(abs(low.x - 3.5) < 1e-3 && abs(high.x - 16.5) < 1e-3 && abs(low.y - 13.5) < 1e-3 && abs(high.y - 26.5) < 1e-3, "round, 13 across: \(low) \(high)")
        #expect(abs(low.z - (5 - 30)) < 1e-6 && abs(high.z - (5 + 8)) < 1e-6, "the shank below the plane of the head, the head 8 above: \(low.z) \(high.z)")
        #expect(result.solids == 1 && result.valid)
        await engine.stop()
    }

    @Test func aBoltHasAHexagonHeadWhenNoOtherIsAsked() async throws {
        let engine = CADEngine()
        let plain = try await engine.run(CADRecipe(features: [.bolt("b", thread: "M8", length: 30)]))
        let hex = try await engine.run(CADRecipe(features: [.bolt("b", thread: "M8", length: 30, head: "hex")]))
        #expect(plain.volume == hex.volume, "\(cubic(plain.volume)) and \(cubic(hex.volume)) mm3")
        let said = try #require(await refused(.bolt("b", thread: "M8", length: 30, head: "round"), by: engine))
        #expect(said.contains("head must be hex or socket"), "\(said)")
        await engine.stop()
    }

    @Test func everySizeOfSocketHeadBoltBuildsWithItsSocketInsideTheHead() async throws {
        let engine = CADEngine()
        // The head, the socket and the depth of the socket, as the table of the bridge gives them; the rest is the shank.
        let heads: [String: (head: Double, high: Double, flats: Double, depth: Double)] = [
            "M3": (5.5, 3, 2.5, 1.3), "M4": (7, 4, 3, 2), "M5": (8.5, 5, 4, 2.5), "M6": (10, 6, 5, 3), "M8": (13, 8, 6, 4),
            "M10": (16, 10, 8, 5), "M12": (18, 12, 10, 6), "M16": (24, 16, 14, 8), "M20": (30, 20, 17, 10),
        ]
        for (size, found) in heads {
            let thickness = try #require(Double(size.dropFirst()))
            let result = try await engine.run(CADRecipe(features: [.bolt("b", thread: size, length: 25, head: "socket")]))
            let wanted = disc(found.head) * found.high - hexagon(found.flats) * found.depth + disc(thickness) * 25
            #expect(abs(cubic(result.volume) - wanted) < 1e-6 && result.valid && result.solids == 1, "\(size): \(cubic(result.volume)) against \(wanted) mm3")
        }
        await engine.stop()
    }

    @Test func aNutIsAHexagonWithABoreAsWideAsTheThread() async throws {
        let engine = CADEngine()
        let result = try await engine.run(CADRecipe(features: [.nut("n", thread: "M8", at: [0, 0, 2])]))
        #expect(abs(cubic(result.volume) - (hexagon(13) - disc(8)) * 6.8) < 1e-6, "\(cubic(result.volume)) mm3")
        #expect(abs(result.bounds.min.z * 1000 - 2) < 1e-6 && abs(result.bounds.max.z * 1000 - 8.8) < 1e-6, "it stands on the plane")
        await engine.stop()
    }

    @Test func aWasherIsARingOfTheStandardOutsideAndHole() async throws {
        let engine = CADEngine()
        let result = try await engine.run(CADRecipe(features: [.washer("w", thread: "M8")]))
        #expect(abs(cubic(result.volume) - (disc(16) - disc(8.4)) * 1.6) < 1e-6, "\(cubic(result.volume)) mm3")
        #expect(abs(result.bounds.max.x * 1000 - 8) < 1e-6 && abs(result.bounds.max.z * 1000 - 1.6) < 1e-6)
        await engine.stop()
    }

    @Test func everySizeBuildsAllThreeAndTheListIsTheOneTheToolDescriptionGives() async throws {
        let engine = CADEngine()
        let said = await refused(.nut("n", thread: "M7"), by: engine)
        let sizes = try #require(said?.components(separatedBy: "the sizes are ").last).components(separatedBy: ", ")
        // The description of cad_build lists these; change both together.
        #expect(sizes == ["M3", "M4", "M5", "M6", "M8", "M10", "M12", "M16", "M20"], "\(sizes)")
        var last = 0.0
        for size in sizes {
            for part in [CADFeature.bolt("p", thread: size, length: 20), .nut("p", thread: size), .washer("p", thread: size)] {
                let result = try await engine.run(CADRecipe(features: [part]))
                #expect(result.valid && result.solids == 1 && result.volume > 0, "\(part.kind) \(size)")
            }
            let volume = try await engine.run(CADRecipe(features: [.bolt("p", thread: size, length: 20)])).volume
            #expect(volume > last, "a bigger thread has a bigger bolt: \(size)")
            last = volume
        }
        await engine.stop()
    }

    @Test func aThreadThatIsNotMadeIsRefusedWithTheSizesThatAre() async throws {
        let engine = CADEngine()
        let said = try #require(await refused(.bolt("b", thread: "M7", length: 20), by: engine))
        #expect(said.contains("no thread M7") && said.contains("M8") && said.contains("M20"), "\(said)")
        #expect(await refused(.bolt("b", thread: "m8", length: 20), by: engine)?.contains("no thread m8") == true, "the name is written as the standards write it")
        await engine.stop()
    }

    @Test func aBoltNeedsALengthAbove0() async throws {
        let engine = CADEngine()
        #expect(await refused(.bolt("b", thread: "M8", length: 0), by: engine)?.contains("length must be above 0") == true)
        #expect(await refused(.bolt("b", thread: "M8", length: -5), by: engine)?.contains("length must be above 0") == true)
        await engine.stop()
    }

    private func refused(_ feature: CADFeature, by engine: CADEngine) async -> String? {
        do {
            _ = try await engine.run(CADRecipe(features: [feature]))
            return nil
        } catch let CADError.feature(_, _, message) {
            return message
        } catch {
            return "\(error)"
        }
    }
}
