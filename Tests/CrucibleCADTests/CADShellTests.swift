import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A solid hollowed to a wall, built with FreeCAD. The wall grows inward, so the outside keeps its size, and the faces named
/// are left open.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADShellTests {
    private static let block = CADFeature.box("block", size: [40, 40, 40])

    private func shelled(_ solid: CADFeature = block, wall: CADValue = 2, open faces: [String]) -> CADRecipe {
        CADRecipe(features: [solid, .shell("shell", base: solid.id, distance: wall, faces: faces)])
    }

    @Test func aBlockOpenAtTheTopIsABoxWithAFloorAndKeepsItsSize() async throws {
        let engine = CADEngine()
        let result = try await engine.run(shelled(open: ["top"]))
        #expect(abs(result.volume * 1e9 - (64000 - 36 * 36 * 38)) < 1e-3, "\(result.volume * 1e9) mm3")
        let size = result.bounds.max - result.bounds.min
        #expect(abs(size.x - 0.04) < 1e-9 && abs(size.y - 0.04) < 1e-9 && abs(size.z - 0.04) < 1e-9, "\(size)")
        #expect(result.valid && result.solids == 1 && result.faces == 11, "five outside, five inside and the rim: \(result.faces)")
        await engine.stop()
    }

    @Test func twoOpenFacesMakeATube() async throws {
        let engine = CADEngine()
        let result = try await engine.run(shelled(open: ["top", "bottom"]))
        #expect(abs(result.volume * 1e9 - (64000 - 36 * 36 * 40)) < 1e-3, "\(result.volume * 1e9) mm3")
        #expect(result.solids == 1)
        await engine.stop()
    }

    @Test func twoNamesForOneDirectionOpenItOnce() async throws {
        let engine = CADEngine()
        let result = try await engine.run(shelled(open: ["top", "+z"]))
        #expect(abs(result.volume * 1e9 - (64000 - 36 * 36 * 38)) < 1e-3, "\(result.volume * 1e9) mm3")
        await engine.stop()
    }

    @Test func aCylinderOpenAtTheTopIsACup() async throws {
        let engine = CADEngine()
        let result = try await engine.run(shelled(.cylinder("can", radius: 20, height: 40), open: ["top"]))
        #expect(abs(result.volume * 1e9 - Double.pi * (20 * 20 * 40 - 18 * 18 * 38)) < 1e-3, "\(result.volume * 1e9) mm3")
        await engine.stop()
    }

    @Test func everyFaceAtTheOutermostLevelOpens() async throws {
        // Two pillars on a plate: both tops are at 30 mm, and both open; the plate between them (at 10 mm) stays closed.
        let engine = CADEngine()
        let result = try await engine.run(
            CADRecipe(features: [
                .box("plate", size: [60, 20, 10]), .box("left", size: [10, 20, 20], at: [0, 0, 10]),
                .box("right", size: [10, 20, 20], at: [50, 0, 10]), .union("pillars", base: "plate", tool: "left"),
                .union("u", base: "pillars", tool: "right"), .shell("shell", base: "u", distance: 2, faces: ["top"]),
            ]))
        // 20 000 mm³ less the cavity of 9 600; each of the two inside corners where a pillar meets the plate is rounded by the wall,
        // which leaves 4 - pi mm² of material over its 16 mm.
        let expected = 20000 - 9600 - 2 * 16 * (4 - Double.pi)
        #expect(abs(result.volume * 1e9 - expected) < 1e-3, "\(result.volume * 1e9) mm3, not \(expected)")
        await engine.stop()
    }

    @Test func aWallTooThickForTheSolidIsRefusedAtItsStep() async throws {
        let engine = CADEngine()
        do {
            _ = try await engine.run(shelled(wall: 25, open: ["top"]))
            Issue.record("a wall of 25 mm cannot fit in a block of 40 mm")
        } catch let CADError.feature(index, name, message) {
            #expect(index == 1 && name == "shell" && message.contains("less than 20 mm") && message.contains("thinner wall"), "\(message)")
        }
        // FreeCAD answers a wall of 31 mm in a can 60 mm across with a solid that is valid and wrong; it is refused before.
        do {
            _ = try await engine.run(shelled(.cylinder("can", radius: 30, height: 80), wall: 31, open: ["top"]))
            Issue.record("a wall of 31 mm cannot fit in a can 60 mm across")
        } catch let CADError.feature(_, _, message) {
            #expect(message.contains("less than 30 mm"), "\(message)")
        }
        // Open at both ends, the length is no limit: a tube 40 mm long can have a wall of 19 mm.
        let tube = try await engine.run(shelled(wall: 19, open: ["top", "bottom"]))
        #expect(abs(tube.volume * 1e9 - (64000 - 2 * 2 * 40)) < 1e-3, "\(tube.volume * 1e9) mm3")
        await engine.stop()
    }

    @Test func aFaceTheSolidDoesNotHaveIsRefusedByItsName() async throws {
        let engine = CADEngine()
        do {
            _ = try await engine.run(shelled(.cylinder("can", radius: 20, height: 40), open: ["left"]))
            Issue.record("a cylinder has no flat face looking left")
        } catch let CADError.feature(_, name, message) {
            #expect(name == "shell" && message.contains("no flat face looking left"), "\(message)")
        }
        await engine.stop()
    }
}
