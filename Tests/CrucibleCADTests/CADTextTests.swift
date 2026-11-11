import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// Letters as solids: a `text` step draws words in DejaVu Sans, FreeCAD's own font, as tall in capitals as asked and as thick as
/// asked along z, to be joined to a part (raised) or cut out of it (engraved).
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADTextTests {
    /// Cubic metres to cubic millimetres.
    private func cubic(_ volume: Double) -> Double { volume * 1e9 }

    @Test func aCapitalIsAsTallAsAskedAndStartsAtThePoint() async throws {
        let engine = CADEngine()
        let result = try await engine.run(CADRecipe(features: [.text("h", "H", capHeight: 10, height: 2, at: [5, 7, 3])]))
        let (low, high) = (result.bounds.min * 1000, result.bounds.max * 1000)
        #expect(abs(low.x - 5) < 1e-3 && abs(low.y - 7) < 1e-3 && abs(low.z - 3) < 1e-6, "\(low)")
        #expect(abs(high.y - low.y - 10) < 1e-3 && abs(high.z - 5) < 1e-6, "\(high)")
        #expect(high.x - low.x > 4 && high.x - low.x < 9, "the width of an H: \(high.x - low.x) mm")
        await engine.stop()
    }

    @Test func centredTextHasItsMiddleAtThePoint() async throws {
        let engine = CADEngine()
        let result = try await engine.run(CADRecipe(features: [.text("t", "HEL", capHeight: 8, height: 1, at: [50, 20, 0], centered: true)]))
        let middle = (result.bounds.min + result.bounds.max) * 500
        #expect(abs(middle.x - 50) < 1e-3 && abs(middle.y - 20) < 1e-3, "\(middle)")
        await engine.stop()
    }

    @Test func raisedLettersAddTheirOwnVolumeToAPlate() async throws {
        let engine = CADEngine()
        let word = CADFeature.text("word", "HI", capHeight: 8, height: 1, at: [5, 5, 4])
        let alone = try await engine.run(CADRecipe(features: [word]))
        let raised = try await engine.run(
            CADRecipe(features: [
                .box("plate", size: [60, 20, 4]), word, .union("raised", base: "plate", tool: "word"),
            ]))
        let plate = 60.0 * 20 * 4
        #expect(abs(cubic(raised.volume) - plate - cubic(alone.volume)) < 1e-6, "\(cubic(raised.volume)) \(cubic(alone.volume))")
        #expect(alone.volume > 0 && alone.solids == 2, "an H and an I are two solids: \(alone.solids)")
        await engine.stop()
    }

    @Test func engravedLettersTakeOutTheShareOfThemInsideThePlate() async throws {
        // The letters stand from z = 3 to 5 and the plate's top is at z = 4: half of each letter, a prism, is inside it.
        let engine = CADEngine()
        let word = CADFeature.text("word", "HI", capHeight: 8, height: 2, at: [5, 5, 3])
        let alone = try await engine.run(CADRecipe(features: [word]))
        let engraved = try await engine.run(
            CADRecipe(features: [
                .box("plate", size: [60, 20, 4]), word, .cut("engraved", base: "plate", tool: "word"),
            ]))
        #expect(abs(cubic(engraved.volume) - (60.0 * 20 * 4 - cubic(alone.volume) / 2)) < 1e-6, "\(cubic(engraved.volume)) mm3")
        await engine.stop()
    }

    @Test func cyrillicAndGreekLettersAreDrawnToo() async throws {
        let engine = CADEngine()
        for words in ["Привіт", "αβγ", "Ø8 – M6"] {
            let result = try await engine.run(CADRecipe(features: [.text("t", words, capHeight: 6, height: 1)]))
            #expect(result.volume > 0 && result.valid, "\(words)")
        }
        await engine.stop()
    }

    @Test func aLetterTheFontLacksIsRefusedByNameAndNotDrawnAsABox() async throws {
        let engine = CADEngine()
        do {
            _ = try await engine.run(CADRecipe(features: [.text("t", "A日本", capHeight: 6, height: 1)]))
            Issue.record("DejaVu Sans has no Japanese letters")
        } catch let CADError.feature(index, name, message) {
            #expect(index == 0 && name == "t" && message.contains("no letters for") && message.contains("日") && message.contains("本"), "\(message)")
        }
        await engine.stop()
    }

    @Test func textThatCannotBeDrawnIsRefusedWithTheReason() async throws {
        let engine = CADEngine()
        func said(_ feature: CADFeature) async -> String? {
            do {
                _ = try await engine.run(CADRecipe(features: [feature]))
                return nil
            } catch let CADError.feature(_, _, message) {
                return message
            } catch {
                return "\(error)"
            }
        }
        #expect(await said(.text("t", "   ", capHeight: 6, height: 1))?.contains("nothing to draw") == true)
        #expect(await said(.text("t", "A", capHeight: 0, height: 1))?.contains("capHeight") == true)
        #expect(await said(.text("t", "A", capHeight: 6, height: 0))?.contains("height") == true)
        #expect(await said(.text("t", String(repeating: "A", count: 201), capHeight: 6, height: 1))?.contains("200 characters") == true)
        await engine.stop()
    }
}
