import CrucibleGeometry
import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// Parts mated by FreeCAD's assembly solver; the suite waits for `vendor/FreeCAD.app`.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADAssemblyTests {
    private let engine = CADEngine()

    /// A block 40 x 20 x 10 mm with a 6.4 mm hole through it at (20, 10).
    private static let block = CADRecipe(features: [
        .box("body", size: [40, 20, 10]), .cylinder("bore", radius: 3.2, height: 10, at: [20, 10, 0]), .cut("block", base: "body", tool: "bore"),
    ])
    /// The same block with a second hole at (30, 10).
    private static let twoHoles = CADRecipe(features: [
        .box("body", size: [40, 20, 10]), .cylinder("first", radius: 3.2, height: 10, at: [10, 10, 0]), .cylinder("second", radius: 3.2, height: 10, at: [30, 10, 0]),
        .cut("one", base: "body", tool: "first"), .cut("block", base: "one", tool: "second"),
    ])
    private static let pin = CADRecipe(features: [.cylinder("pin", radius: 3, height: 30)])
    private static let plate = CADRecipe(features: [.box("plate", size: [20, 20, 2])])
    private static let cube = CADRecipe(features: [.box("cube", size: [10, 10, 10])])

    private func part(_ name: String, _ recipe: CADRecipe, at position: SIMD3<Double> = .zero, turned rotation: SIMD3<Double> = .zero) async throws -> CADAssemblyPart {
        CADAssemblyPart(name: name, step: try await engine.run(recipe).step, pose: CADPose(position: position, rotation: rotation))
    }

    private func close(_ a: SIMD3<Double>, _ b: SIMD3<Double>, within tolerance: Double = 1e-5) -> Bool { simd_length(a - b) < tolerance }

    private func turn(of pose: CADPose) -> simd_double3x3 { ShapeFrame.rotation(rx: pose.rotation.x, ry: pose.rotation.y, rz: pose.rotation.z) }

    private func failure(_ work: () async throws -> Void) async -> String? {
        do {
            try await work()
            return nil
        } catch let CADError.failed(message) {
            return message
        } catch {
            return "\(error)"
        }
    }

    @Test func matesPlaceTheParts() async throws {
        let block = try await part("block", Self.block, at: [0.1, 0, 0])
        let pin = try await part("pin", Self.pin, at: [0.007, 0.008, 0.009], turned: [0.3, 0.2, 0.5])
        let solution = try await engine.assemble([block, pin], mates: [
            CADMate(.concentric, .init(part: "block", axis: "z"), .init(part: "pin", axis: "z")),
            CADMate(.coincident, .init(part: "block", face: "bottom"), .init(part: "pin", face: "bottom"), flush: true),
        ])
        #expect(solution.poses["block"] == block.pose, "the first part stays where it is")
        let box = try #require(solution.bounds["pin"])
        // The pin stands in the hole (x 100 + 20, y 10 mm), straight, its bottom level with the block's.
        #expect(close(box.min, [0.117, 0.007, 0]) && close(box.max, [0.123, 0.013, 0.030]), "\(box)")
        #expect(solution.interferences.isEmpty, "a 6 mm pin in a 6.4 mm hole")
        await engine.stop()
    }

    @Test func aPartThatStartsFarAwayStillGoesToItsMates() async throws {
        // The solver iterates from where the parts are. A pin that is exactly upright, level with its hole across the
        // block and half a metre away along it gave the solver nowhere to go (code -1) before the parts were brought near.
        let block = try await part("block", Self.block)
        let pin = try await part("pin", Self.pin, at: [0.5, 0.01, 0.3])
        let solution = try await engine.assemble([block, pin], mates: [
            CADMate(.concentric, .init(part: "block", axis: "z"), .init(part: "pin", axis: "z")),
            CADMate(.coincident, .init(part: "block", face: "bottom"), .init(part: "pin", face: "bottom"), flush: true),
        ])
        let box = try #require(solution.bounds["pin"])
        #expect(close(box.min, [0.017, 0.007, 0]) && close(box.max, [0.023, 0.013, 0.030]), "\(box)")
        await engine.stop()
    }

    @Test func facesLieAgainstEachOtherWhicheverWayTheyStart() async throws {
        let block = try await part("block", Self.block)
        let flipped = try await part("plate", Self.plate, at: [0.05, 0.05, 0.2], turned: [.pi, 0, 0])
        let upright = try await part("plate", Self.plate, at: [0.05, 0.05, 0.2])
        for plate in [flipped, upright] {
            let on = try await engine.assemble([block, plate], mates: [CADMate(.coincident, .init(part: "block", face: "top"), .init(part: "plate", face: "bottom"))])
            let box = try #require(on.bounds["plate"])
            #expect(abs(box.min.z - 0.010) < 1e-6 && abs(box.max.z - 0.012) < 1e-6, "the plate lies on the block: \(box)")
        }
        let gap = try await engine.assemble([block, flipped], mates: [CADMate(.distance, .init(part: "block", face: "top"), .init(part: "plate", face: "bottom"), value: 3)])
        #expect(abs(try #require(gap.bounds["plate"]).min.z - 0.013) < 1e-6, "3 mm above the face it faces")
        let level = try await engine.assemble([block, upright], mates: [CADMate(.coincident, .init(part: "block", face: "top"), .init(part: "plate", face: "top"), flush: true)])
        let box = try #require(level.bounds["plate"])
        #expect(abs(box.max.z - 0.010) < 1e-6 && abs(box.min.z - 0.008) < 1e-6, "flush: the tops on one plane \(box)")
        await engine.stop()
    }

    @Test func anAngleLeansAFaceAgainstAnother() async throws {
        let block = try await part("block", Self.block)
        let plate = try await part("plate", Self.plate, at: [0.01, 0, 0.0105])
        let leaning = try await engine.assemble([block, plate], mates: [CADMate(.angle, .init(part: "block", face: "top"), .init(part: "plate", face: "bottom"), value: 30)])
        let underside = turn(of: try #require(leaning.poses["plate"])) * SIMD3<Double>(0, 0, -1)
        #expect(abs(acos(-underside.z) * 180 / .pi - 30) < 1e-3, "30 degrees from lying flat: \(underside)")
        await engine.stop()
    }

    @Test func aFixedMateCarriesAPartWithTheOneItIsFixedTo() async throws {
        let block = try await part("block", Self.block)
        let plate = try await part("plate", Self.plate, at: [0.1, 0.1, 0.5])
        let cap = try await part("cap", Self.cube, at: [0.105, 0.102, 0.502], turned: [0, 0, 0.4])
        let solution = try await engine.assemble([block, plate, cap], mates: [
            CADMate(.coincident, .init(part: "block", face: "top"), .init(part: "plate", face: "bottom")),
            CADMate(.fixed, .init(part: "plate"), .init(part: "cap")),
        ])
        let (onBlock, carried) = (try #require(solution.poses["plate"]), try #require(solution.poses["cap"]))
        #expect(abs(onBlock.position.z - 0.010) < 1e-6)
        #expect(close(carried.position - onBlock.position, [0.005, 0.002, 0.002]), "the cap keeps its place on the plate: \(solution.poses)")
        #expect(close(carried.rotation, [0, 0, 0.4]))
        await engine.stop()
    }

    @Test func matesThatContradictEachOtherAreNamed() async throws {
        let block = try await part("block", Self.block)
        let plate = try await part("plate", Self.plate, at: [0.05, 0.05, 0.2])
        let message = await failure {
            _ = try await engine.assemble([block, plate], mates: [
                CADMate(.distance, .init(part: "block", face: "top"), .init(part: "plate", face: "bottom"), value: 0),
                CADMate(.distance, .init(part: "block", face: "top"), .init(part: "plate", face: "bottom"), value: 5),
            ])
        }
        let said = try #require(message)
        #expect(said.hasPrefix("mate 1 (distance block to plate): the faces are 0 mm apart, asked 5"), "\(said)")
        await engine.stop()
    }

    @Test func aReferenceThatIsNotThereIsNamed() async throws {
        let block = try await part("block", Self.block)
        let pin = try await part("pin", Self.pin)
        let twin = try await part("twin", Self.twoHoles)
        func problem(_ parts: [CADAssemblyPart], _ mate: CADMate) async -> String? { await failure { _ = try await engine.assemble(parts, mates: [mate]) } }
        #expect(await problem([block, pin], CADMate(.concentric, .init(part: "block", axis: "x"), .init(part: "pin", axis: "z"))) == "mate 0 (concentric): a of block has no hole or shaft along x")
        let several = await problem([twin, pin], CADMate(.concentric, .init(part: "twin", axis: "z"), .init(part: "pin", axis: "z")))
        #expect(several?.hasPrefix("mate 0 (concentric): a of twin has 2 round features along z (radius 3.2 at") == true, "\(several ?? "nil")")
        #expect(await problem([block, pin], CADMate(.concentric, .init(part: "block", axis: "z"), .init(part: "ghost", axis: "z"))) == "mate 0 (concentric): ghost is not a part of the assembly (the parts are block, pin)")

        // `near` says which of two holes; the pin goes into the second.
        let into = try await engine.assemble([twin, pin], mates: [CADMate(.concentric, .init(part: "twin", axis: "z", near: [30, 10, 0]), .init(part: "pin", axis: "z"))])
        #expect(abs(try #require(into.bounds["pin"]).center.x - 0.030) < 1e-6)
        await engine.stop()
    }

    @Test func interferenceIsFound() async throws {
        let a = try await part("a", Self.cube)
        let b = try await part("b", Self.cube, at: [0.005, 0, 0])
        let c = try await part("c", Self.cube, at: [0.010, 0, 0])
        let solution = try await engine.assemble([a, b, c], mates: [])
        let found = solution.interferences.sorted { ($0.a, $0.b) < ($1.a, $1.b) }
        #expect(found.map { "\($0.a)\($0.b)" } == ["ab", "bc"], "a and c only touch: \(found)")
        #expect(found.allSatisfy { abs($0.volume - 5e-7) < 1e-12 }, "5 x 10 x 10 mm each: \(found)")
        await engine.stop()
    }

    @Test func aPartTurnsInTheOrderTheModelUses() async throws {
        let angles: SIMD3<Double> = [0.3, 0.2, 0.5]
        let position: SIMD3<Double> = [0.01, 0.02, 0.03]
        let solution = try await engine.assemble([try await part("block", Self.block, at: position, turned: angles)], mates: [])
        let turn = ShapeFrame.rotation(rx: angles.x, ry: angles.y, rz: angles.z)
        var expected = AABB.empty
        for x in [0.0, 0.04] {
            for y in [0.0, 0.02] {
                for z in [0.0, 0.01] {
                    let corner = turn * SIMD3<Double>(x, y, z) + position
                    expected = expected.union(AABB(min: corner, max: corner))
                }
            }
        }
        let box = try #require(solution.bounds["block"])
        #expect(close(box.min, expected.min) && close(box.max, expected.max), "\(box) against \(expected)")
        #expect(close(try #require(solution.poses["block"]).rotation, angles, within: 1e-9))
        await engine.stop()
    }

    @Test func stepRoundTripKeepsVolumes() async throws {
        let block = try await part("block", Self.block, at: [0.1, 0, 0])
        let pin = try await part("pin", Self.pin, at: [0.007, 0.008, 0.009], turned: [0.3, 0.2, 0.5])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-assembly-\(UUID().uuidString).step")
        defer { try? FileManager.default.removeItem(at: file) }
        let solution = try await engine.assemble(
            [block, pin], mates: [CADMate(.concentric, .init(part: "block", axis: "z"), .init(part: "pin", axis: "z"))], export: file)
        let back = try await engine.inspectSTEP(file)
        #expect(back.map(\.name).sorted() == ["block", "pin"])
        let built = ["block": try await engine.run(Self.block).volume, "pin": try await engine.run(Self.pin).volume]
        for part in back {
            let solved = try #require(solution.poses[part.name])
            #expect(abs(part.volume - built[part.name]!) < 1e-9 * built[part.name]!, "\(part.name): \(part.volume)")
            #expect(close(part.pose.position, solved.position, within: 1e-6), "\(part.name) stands where it was solved")
            let read = turn(of: part.pose), made = turn(of: solved)
            let apart: Double = [0, 1, 2].map { simd_length(read[$0] - made[$0]) }.reduce(0, +)
            #expect(apart < 1e-6, "\(part.name) is turned as it was solved")
        }
        await engine.stop()
    }
}
