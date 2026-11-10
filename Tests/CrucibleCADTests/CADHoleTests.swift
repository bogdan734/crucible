import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A hole drilled by one step, built with FreeCAD. The plate is 40 × 40 × 10 mm with its top at z = 10, and a hole starts at
/// the middle of the top unless a test moves it; a negative distance goes down.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADHoleTests {
    private static let plate = 40.0 * 40 * 10  // mm³

    private func drilled(
        _ distance: CADValue, radius: CADValue = 3, at: [CADValue] = [20, 20, 10], axis: String = "z", head: CADValue? = nil,
        height: CADValue? = nil, angle: CADValue? = nil, parameters: [String: CADValue] = [:]
    ) -> CADRecipe {
        CADRecipe(
            parameters: parameters,
            features: [
                .box("plate", size: [40, 40, 10]),
                .hole("drill", base: "plate", at: at, axis: axis, radius: radius, distance: distance, headRadius: head, height: height, angle: angle),
            ])
    }

    private func removed(_ result: CADResult) -> Double { Self.plate - result.volume * 1e9 }

    @Test func aBlindHoleGoesTheWayOfTheSignOfItsDistance() async throws {
        let engine = CADEngine()
        let down = try await engine.run(drilled(-6))
        #expect(abs(removed(down) - Double.pi * 9 * 6) < 1e-3, "\(removed(down)) mm3")
        #expect(down.faces == 6 + 2, "the wall and the floor of the hole")
        // From the underside the hole goes up, the other way.
        let up = try await engine.run(drilled(6, at: [20, 20, 0]))
        #expect(abs(removed(up) - Double.pi * 9 * 6) < 1e-3, "\(removed(up)) mm3")
        // A hole that starts on the top and points up is in the air.
        let air = try await engine.run(drilled(6))
        #expect(abs(removed(air)) < 1e-3, "\(removed(air)) mm3")
        await engine.stop()
    }

    @Test func aHoleLongerThanThePlateGoesThrough() async throws {
        let engine = CADEngine()
        let through = try await engine.run(drilled(-20))
        #expect(abs(removed(through) - Double.pi * 9 * 10) < 1e-3, "\(removed(through)) mm3")
        #expect(through.faces == 6 + 1, "only the wall of the hole is new")
        await engine.stop()
    }

    @Test func aHoleStartsFromAFaceOfAnyAxis() async throws {
        let engine = CADEngine()
        let alongX = try await engine.run(drilled(10, radius: 2, at: [0, 20, 5], axis: "x"))
        #expect(abs(removed(alongX) - Double.pi * 4 * 10) < 1e-3, "\(removed(alongX)) mm3")
        let alongY = try await engine.run(drilled(-10, radius: 2, at: [20, 40, 5], axis: "y"))
        #expect(abs(removed(alongY) - Double.pi * 4 * 10) < 1e-3, "\(removed(alongY)) mm3")
        await engine.stop()
    }

    @Test func aCounterboreIsAWiderHoleToItsDepth() async throws {
        let engine = CADEngine()
        let result = try await engine.run(drilled(-10, head: 6, height: 4))
        #expect(abs(removed(result) - (Double.pi * 36 * 4 + Double.pi * 9 * 6)) < 1e-3, "\(removed(result)) mm3")
        #expect(result.faces == 6 + 3, "the wide wall, its floor and the narrow wall")
        await engine.stop()
    }

    @Test func aCountersinkIsAConeOfItsAngleDownToTheHole() async throws {
        let engine = CADEngine()
        // 90 degrees across: the cone is as deep as the radius grows, 3 mm. 120: 3 / tan 60 = sqrt(3) mm.
        for (angle, depth) in [(90.0, 3.0), (120.0, 3 / tan(Double.pi / 3))] {
            let result = try await engine.run(drilled(-10, head: 6, angle: .number(angle)))
            let cone = Double.pi / 3 * depth * (36 + 18 + 9)
            #expect(abs(removed(result) - (cone + Double.pi * 9 * (10 - depth))) < 1e-3, "\(angle): \(removed(result)) mm3")
            #expect(result.faces == 6 + 2, "\(angle): the cone and the wall")
        }
        await engine.stop()
    }

    @Test func formulasSetTheSizes() async throws {
        let engine = CADEngine()
        let result = try await engine.run(drilled(-10, radius: .formula("d / 2"), head: .formula("d"), height: .formula("d / 2"), parameters: ["d": 6]))
        #expect(abs(removed(result) - (Double.pi * 36 * 3 + Double.pi * 9 * 7)) < 1e-3, "\(removed(result)) mm3")
        await engine.stop()
    }

    @Test func aHeadTheHoleCannotHaveIsRefusedAtItsStep() async throws {
        let engine = CADEngine()
        func message(_ recipe: CADRecipe) async -> String? {
            do {
                _ = try await engine.run(recipe)
                return nil
            } catch let CADError.feature(_, name, message) {
                return name == "drill" ? message : "step \(name): \(message)"
            } catch {
                return "\(error)"
            }
        }
        #expect(await message(drilled(-10, head: 2, height: 4))?.contains("wider than the hole") == true)
        #expect(await message(drilled(-10, head: 6, height: 10))?.contains("shallower than the hole") == true)
        #expect(await message(drilled(-10, head: 6, angle: 30))?.contains("shallower than the hole") == true, "a narrow cone is 3 / tan 15 = 11 mm deep")
        #expect(await message(drilled(-10, head: 6))?.contains("needs a height or an angle") == true)
        #expect(await message(drilled(-10, head: 6, angle: 180))?.contains("between 0 and 180") == true)
        #expect(await message(drilled(0))?.contains("distance must not be 0") == true)
        #expect(await message(drilled(-10, axis: "q"))?.contains("axis must be x, y or z") == true)
        await engine.stop()
    }
}
