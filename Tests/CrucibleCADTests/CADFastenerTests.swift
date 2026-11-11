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

    @Test func aKeyIsAPrismWithRoundedEndsOfTheSizeItsShaftTakes() async throws {
        let engine = CADEngine()
        let result = try await engine.run(CADRecipe(features: [.key("k", shaft: 20, length: 30, at: [10, 20, 5])]))
        // A shaft of 20 mm takes a key of 6 wide and 6 high; the ends are half circles of the width, and the length counts them.
        let area = 6 * (30 - 6) + Double.pi * 6 * 6 / 4
        #expect(abs(cubic(result.volume) - area * 6) < 1e-6, "\(cubic(result.volume)) mm3")
        let (low, high) = (result.bounds.min * 1000, result.bounds.max * 1000)
        #expect(abs(low.x - 10) < 1e-6 && abs(high.x - 40) < 1e-6, "30 long along x from the point: \(low.x) \(high.x)")
        #expect(abs(low.y - 17) < 1e-6 && abs(high.y - 23) < 1e-6, "its width centred on the point: \(low.y) \(high.y)")
        #expect(abs(low.z - 5) < 1e-6 && abs(high.z - 11) < 1e-6, "its height standing on the plane: \(low.z) \(high.z)")
        #expect(result.solids == 1 && result.valid)
        #expect(result.faces == 6, "the top, the bottom, the two sides and the two ends, each one face: \(result.faces)")
        await engine.stop()
    }

    @Test func theKeyOfEveryRangeOfShaftsHasTheWidthAndHeightOfTheTable() async throws {
        let engine = CADEngine()
        // DIN 6885-1 form A: for a shaft over the one diameter and up to the next, width by height.
        let table: [(shaft: Double, width: Double, height: Double)] = [
            (7, 2, 2), (8, 2, 2), (9, 3, 3), (10, 3, 3), (12, 4, 4), (15, 5, 5), (17, 5, 5), (20, 6, 6), (22, 6, 6), (25, 8, 7), (30, 8, 7),
            (35, 10, 8), (38, 10, 8), (40, 12, 8), (44, 12, 8), (48, 14, 9), (50, 14, 9), (55, 16, 10), (58, 16, 10), (60, 18, 11),
            (65, 18, 11), (70, 20, 12), (75, 20, 12), (80, 22, 14), (85, 22, 14), (90, 25, 14), (95, 25, 14), (100, 28, 16), (110, 28, 16),
        ]
        for row in table {
            let size = try await engine.run(CADRecipe(features: [.key("k", shaft: .number(row.shaft), length: 120)])).bounds
            let (width, height) = ((size.max.y - size.min.y) * 1000, (size.max.z - size.min.z) * 1000)
            #expect(abs(width - row.width) < 1e-6 && abs(height - row.height) < 1e-6, "shaft \(row.shaft): \(width) x \(height)")
        }
        await engine.stop()
    }

    @Test func aKeyForAShaftThatNoKeyFitsOrTooShortToHaveItsEndsIsRefused() async throws {
        let engine = CADEngine()
        #expect(await refused(.key("k", shaft: 6, length: 20), by: engine)?.contains("no key for a shaft of 6 mm") == true)
        #expect(await refused(.key("k", shaft: 111, length: 20), by: engine)?.contains("no key for a shaft of 111 mm") == true)
        #expect(await refused(.key("k", shaft: 20, length: 6), by: engine)?.contains("length must be above the width of the key, 6 mm") == true)
        await engine.stop()
    }

    @Test func aBearingIsARingOfTheOutsideBoreAndWidthItsNumberGives() async throws {
        let engine = CADEngine()
        let result = try await engine.run(CADRecipe(features: [.bearing("b", designation: "6204", at: [0, 0, 2])]))
        #expect(abs(cubic(result.volume) - (disc(47) - disc(20)) * 14) < 1e-6, "\(cubic(result.volume)) mm3")
        #expect(abs(result.bounds.max.x * 1000 - 23.5) < 1e-6 && abs(result.bounds.min.z * 1000 - 2) < 1e-6 && abs(result.bounds.max.z * 1000 - 16) < 1e-6)
        #expect(result.faces == 4, "two faces and two cylinders: \(result.faces)")
        let sealed = try await engine.run(CADRecipe(features: [.bearing("b", designation: "6204-2RS", at: [0, 0, 2])]))
        #expect(sealed.volume == result.volume, "a suffix after the number does not change the size")
        #expect(await refused(.bearing("b", designation: "6211"), by: engine)?.contains("no bearing 6211") == true)
        await engine.stop()
    }

    @Test func theBearingsOfTheTableAllBuildAndTheSizesAreThoseOfTheSeries() async throws {
        let engine = CADEngine()
        let said = await refused(.bearing("b", designation: "1"), by: engine)
        let numbers = try #require(said?.components(separatedBy: "the bearings are ").last).components(separatedBy: ", ")
        // The tool description of cad_build names the series; change both together.
        #expect(numbers.count == 40, "\(numbers)")
        // ISO 15: inside diameter, outside diameter and width of the deep groove bearings of series 60, 62 and 63.
        let sizes: [String: (Double, Double, Double)] = [
            "6000": (10, 26, 8), "6001": (12, 28, 8), "6002": (15, 32, 9), "6003": (17, 35, 10), "6004": (20, 42, 12), "6005": (25, 47, 12),
            "6006": (30, 55, 13), "6007": (35, 62, 14), "6008": (40, 68, 15), "6009": (45, 75, 16), "6010": (50, 80, 16),
            "6200": (10, 30, 9), "6201": (12, 32, 10), "6202": (15, 35, 11), "6203": (17, 40, 12), "6204": (20, 47, 14), "6205": (25, 52, 15),
            "6206": (30, 62, 16), "6207": (35, 72, 17), "6208": (40, 80, 18), "6209": (45, 85, 19), "6210": (50, 90, 20),
            "6300": (10, 35, 11), "6301": (12, 37, 12), "6302": (15, 42, 13), "6303": (17, 47, 14), "6304": (20, 52, 15), "6305": (25, 62, 17),
            "6306": (30, 72, 19), "6307": (35, 80, 21), "6308": (40, 90, 23), "6309": (45, 100, 25), "6310": (50, 110, 27),
            "623": (3, 10, 4), "624": (4, 13, 5), "625": (5, 16, 5), "626": (6, 19, 6), "607": (7, 19, 6), "608": (8, 22, 7), "609": (9, 24, 7),
        ]
        #expect(Set(numbers) == Set(sizes.keys), "\(numbers)")
        for (number, (bore, outside, width)) in sizes {
            let result = try await engine.run(CADRecipe(features: [.bearing("b", designation: number)]))
            #expect(abs(cubic(result.volume) - (disc(outside) - disc(bore)) * width) < 1e-6 && result.valid && result.solids == 1, "\(number): \(cubic(result.volume)) mm3")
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
