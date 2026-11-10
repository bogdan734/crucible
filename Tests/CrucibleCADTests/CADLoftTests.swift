import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A solid run through outlines, built with FreeCAD and measured against the volumes the shapes have by formula.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADLoftTests {
    private func square(_ side: Double, at height: Double, plane: CADSketch.Plane = .xy) -> CADSketch {
        .rectangle(width: .number(side), height: .number(side), at: [.number(-side / 2), .number(-side / 2)], plane: plane, offset: .number(height))
    }

    private func disc(_ radius: Double, at height: Double, plane: CADSketch.Plane = .xy) -> CADSketch {
        .circle(radius: .number(radius), plane: plane, offset: .number(height))
    }

    private func loft(_ sections: [CADSketch], ruled: Bool = false) -> CADRecipe {
        CADRecipe(features: [.loft("body", sections: sections, ruled: ruled)])
    }

    private func cubicMillimetres(_ result: CADResult) -> Double { result.volume * 1e9 }

    @Test func twoSquaresOfOneSizeMakeAPrism() async throws {
        let engine = CADEngine()
        let result = try await engine.run(loft([square(20, at: 0), square(20, at: 30)]))
        #expect(abs(cubicMillimetres(result) - 12000) < 1e-3 && result.solids == 1 && result.faces == 6, "\(cubicMillimetres(result)) mm3, \(result.faces) faces")
        let size = (result.bounds.max - result.bounds.min) * 1000
        #expect(abs(size.x - 20) < 1e-6 && abs(size.y - 20) < 1e-6 && abs(size.z - 30) < 1e-6, "\(size)")
        let step = try #require(result.steps.last)
        #expect(step.kind == "loft" && step.base == nil && abs(step.volume * 1e9 - 12000) < 1e-3)
        await engine.stop()
    }

    @Test func aSmallerSquareOnTopMakesAFrustumOfAPyramid() async throws {
        let engine = CADEngine()
        // h/3 (A1 + A2 + sqrt(A1 A2)) = 10 (400 + 100 + 200)
        let result = try await engine.run(loft([square(20, at: 0), square(10, at: 30)]))
        #expect(abs(cubicMillimetres(result) - 7000) < 7, "\(cubicMillimetres(result)) mm3")
        await engine.stop()
    }

    @Test func twoCirclesMakeAFrustumOfACone() async throws {
        let engine = CADEngine()
        // pi h/3 (R2 + R r + r2) = pi 20/3 (100 + 50 + 25)
        let result = try await engine.run(loft([disc(10, at: 0), disc(5, at: 20)]))
        let want = Double.pi * 20 / 3 * 175
        #expect(abs(cubicMillimetres(result) - want) < want * 1e-3, "\(cubicMillimetres(result)) mm3, want \(want)")
        await engine.stop()
    }

    @Test func aCircleAndASquareMakeOneSolidWhoseBoxIsTheBoxOfItsSections() async throws {
        let engine = CADEngine()
        let result = try await engine.run(loft([disc(10, at: 0), square(20, at: 30)]))
        // The solid fills less than the prism and more than the cylinder; the surface between is a spline, whose own box would
        // say 20.45 by 20.91 mm, and the engine reports the box of the solid, which is the 20 by 20 of the sections.
        #expect(cubicMillimetres(result) > Double.pi * 100 * 30 && cubicMillimetres(result) < 12000 && result.solids == 1, "\(cubicMillimetres(result)) mm3")
        let size = (result.bounds.max - result.bounds.min) * 1000
        #expect(abs(size.x - 20) < 1e-3 && abs(size.y - 20) < 1e-3 && abs(size.z - 30) < 1e-3, "\(size)")
        await engine.stop()
    }

    @Test func threeSectionsAreSmoothUnlessRuled() async throws {
        let engine = CADEngine()
        let sections = [square(20, at: 0), square(10, at: 20), square(20, at: 40)]
        // Smooth, the width follows a parabola through 20, 10, 20: the integral of (10 + 10 u2)2 over 40 mm, 7466.7 mm3; ruled, two
        // frusta of 4666.7 mm3 each.
        let smooth = try await engine.run(loft(sections))
        let ruled = try await engine.run(loft(sections, ruled: true))
        #expect(abs(cubicMillimetres(smooth) - 7466.67) < 7.5, "smooth \(cubicMillimetres(smooth)) mm3")
        #expect(abs(cubicMillimetres(ruled) - 9333.33) < 9.5, "ruled \(cubicMillimetres(ruled)) mm3")
        await engine.stop()
    }

    @Test func outlinesDrawnTheOtherWayRoundOrFromAnotherCornerStillMakeAPrism() async throws {
        let engine = CADEngine()
        let around: [[CADValue]] = [[-10, -10], [10, -10], [10, 10], [-10, 10]]
        // A section drawn clockwise, and one that starts at the opposite corner: a twisted loft would be a bow tie, not 12000 mm3.
        for (name, points) in [("clockwise", Array(around.reversed())), ("from the far corner", Array(around[2...] + around[..<2]))] {
            let top = CADSketch.polygon(points, plane: .xy, offset: 30)
            let result = try await engine.run(loft([.polygon(around, plane: .xy, offset: 0), top]))
            #expect(abs(cubicMillimetres(result) - 12000) < 1e-3 && result.solids == 1, "\(name): \(cubicMillimetres(result)) mm3")
        }
        await engine.stop()
    }

    @Test func sectionsMayStandOnAnyPlaneAndTheLoftFollowsTheirNormal() async throws {
        let engine = CADEngine()
        // Planes yz: the normal is +X, so the offsets run along x.
        let result = try await engine.run(loft([disc(10, at: 5, plane: .yz), disc(10, at: 45, plane: .yz)]))
        #expect(abs(result.bounds.min.x - 0.005) < 1e-9 && abs(result.bounds.max.x - 0.045) < 1e-9, "\(result.bounds)")
        #expect(abs(cubicMillimetres(result) - Double.pi * 100 * 40) < 1, "\(cubicMillimetres(result)) mm3")
        await engine.stop()
    }

    @Test func aFormulaMayPlaceASection() async throws {
        let engine = CADEngine()
        var recipe = loft([square(20, at: 0), square(20, at: 0)])
        recipe.parameters = ["h": 30]
        recipe.features[0].sections?[1].offset = "h"
        let result = try await engine.run(recipe)
        #expect(abs(cubicMillimetres(result) - 12000) < 1e-3, "\(cubicMillimetres(result)) mm3")
        await engine.stop()
    }

    @Test func aSectionThatIsNotOneClosedOutlineIsRefusedByNumber() async throws {
        let engine = CADEngine()
        let ring = CADSketch(offset: 30, elements: [.circle(center: [0, 0], radius: 10), .circle(center: [0, 0], radius: 5)])
        let open = CADSketch(offset: 30, elements: [.line([0, 0], [10, 0]), .line([10, 0], [10, 10])])
        for (name, section) in [("a ring", ring), ("an open line", open)] {
            do {
                _ = try await engine.run(loft([disc(10, at: 0), section]))
                Issue.record("\(name) is no section")
            } catch let CADError.feature(_, step, message) {
                #expect(step == "body" && message.contains("section 2 must be one closed outline"), "\(name): \(message)")
            }
        }
        await engine.stop()
    }

    @Test func aLoftOfOneSectionIsRefused() async throws {
        let engine = CADEngine()
        do {
            _ = try await engine.run(loft([disc(10, at: 0)]))
            Issue.record("one section is no loft")
        } catch let CADError.feature(_, _, message) {
            #expect(message.contains("at least two sections"), "\(message)")
        }
        await engine.stop()
    }
}
