import AppKit
import CrucibleCore
import CrucibleGeometry
import Foundation
import SwiftUI
import Testing
import simd

@testable import CrucibleUI

/// The standard views, zoom to fit and the view cube: where each puts the eye, and what a click on the cube means.
@MainActor @Suite struct ViewportNavigatorTests {
    /// The way from the target to the eye.
    private func toEye(_ camera: OrbitCamera) -> SIMD3<Float> { simd_normalize(camera.position - camera.target) }

    @Test func eachStandardViewLooksFromItsSideKeepingTheTargetAndTheDistance() {
        for view in ViewportNavigator.StandardView.allCases {
            let navigator = ViewportNavigator()
            let (target, distance) = (navigator.camera.target, navigator.camera.distance)
            navigator.show(view, animated: false)
            #expect(navigator.camera.target == target && navigator.camera.distance == distance)
            let wanted = view.normal ?? simd_normalize(SIMD3<Float>(1, -1, 1))
            // From above and below the eye is a hair off the pole, 0.01 rad.
            #expect(simd_length(toEye(navigator.camera) - wanted) < 0.02, "\(view): \(toEye(navigator.camera))")
        }
    }

    @Test func theScreensUpIsZInTheSideViewsAndYSeenFromAbove() {
        for view in [ViewportNavigator.StandardView.front, .back, .left, .right] {
            let navigator = ViewportNavigator()
            navigator.show(view, animated: false)
            #expect(navigator.camera.screenUp.z > 0.99, "\(view)")
        }
        let navigator = ViewportNavigator()
        navigator.show(.top, animated: false)
        #expect(navigator.camera.screenUp.y > 0.99 && navigator.camera.screenRight.x > 0.99)
    }

    @Test func showAllPutsEveryCornerOfTheBoxInThePictureAndLeavesTheSideLookedFrom() {
        let navigator = ViewportNavigator()
        let box = AABB(min: [1, 2, 0], max: [5, 4, 3])
        navigator.boundsProvider = { box }
        navigator.show(.front, animated: false)
        navigator.fit(animated: false)
        #expect(navigator.camera.target == [3, 3, 1.5] && simd_length(toEye(navigator.camera) - [0, -1, 0]) < 1e-3)
        let clip = navigator.camera.projection(aspect: 1) * navigator.camera.viewMatrix()
        for index in 0..<8 {
            let corner = SIMD3<Float>(index & 1 == 0 ? 1 : 5, index & 2 == 0 ? 2 : 4, index & 4 == 0 ? 0 : 3)
            let p = clip * SIMD4(corner, 1)
            #expect(abs(p.x / p.w) < 1 && abs(p.y / p.w) < 1, "corner \(corner) at \(p / p.w)")
        }
        // Close enough to fill a good part of it.
        #expect(navigator.camera.distance < 12, "\(navigator.camera.distance)")
    }

    @Test func showAllWithNothingDrawnDoesNothing() {
        let navigator = ViewportNavigator()
        let before = navigator.camera
        navigator.fit(animated: false)
        navigator.boundsProvider = { AABB.empty }
        navigator.fit(animated: false)
        #expect(navigator.camera == before)
    }

    @Test func anAnimatedMoveEndsWhereAnImmediateOneWouldAndThePointerStopsIt() async {
        let (animated, direct) = (ViewportNavigator(), ViewportNavigator())
        var redraws = 0
        animated.redraw = { redraws += 1 }
        animated.show(.right)
        direct.show(.right, animated: false)
        await animated.settle()
        #expect(simd_length(animated.camera.position - direct.camera.position) < 1e-4 && redraws >= 14, "\(redraws)")
        let stopped = ViewportNavigator()
        stopped.show(.back)
        stopped.userMoved()
        await stopped.settle()
        #expect(simd_length(stopped.camera.position - ViewportNavigator().camera.position) < simd_length(direct.camera.position) , "it did not arrive")
        #expect(stopped.camera.yaw != ViewportNavigator.StandardView.back.angles.yaw)
    }

    @Test func aTurnGoesTheShortWayRoundAndTheDistanceByItsLogarithm() {
        var from = OrbitCamera.initial, to = OrbitCamera.initial
        (from.yaw, to.yaw) = (3, -3)
        (from.distance, to.distance) = (1, 100)
        let half = from.blended(to: to, by: 0.5)
        #expect(abs(abs(half.yaw) - .pi) < 1e-5 && abs(half.distance - 10) < 1e-3, "\(half.yaw) \(half.distance)")
    }

    @Test func lookingFromACornerOrAnEdgeTurnsTheEyeThatWay() {
        let navigator = ViewportNavigator()
        navigator.look(from: [1, -1, 1], animated: false)
        #expect(simd_length(toEye(navigator.camera) - simd_normalize([1, -1, 1])) < 1e-5)
        navigator.look(from: [0, -1, -1], animated: false)
        #expect(simd_length(toEye(navigator.camera) - simd_normalize([0, -1, -1])) < 1e-5)
    }
}

@MainActor @Suite struct ViewCubeTests {
    private func camera(_ view: ViewportNavigator.StandardView) -> OrbitCamera {
        let navigator = ViewportNavigator()
        navigator.show(view, animated: false)
        return navigator.camera
    }

    @Test func straightOnOnlyThatFaceIsSeenUpright() throws {
        for view in [ViewportNavigator.StandardView.front, .back, .left, .right] {
            let faces = ViewCubeGeometry.faces(for: camera(view))
            #expect(faces.map(\.view) == [view], "\(view): \(faces.map(\.view))")
            let face = try #require(faces.first)
            #expect(simd_length(face.right - [1, 0]) < 1e-5 && simd_length(face.up - [0, 1]) < 1e-5 && abs(face.facing - 1) < 1e-5, "\(view): \(face.right) \(face.up)")
        }
    }

    @Test func fromAboveTheTopFaceReadsTheRightWayUp() throws {
        let top = try #require(ViewCubeGeometry.faces(for: camera(.top)).first { $0.view == .top })
        #expect(top.right.x > 0.99 && top.up.y > 0.99, "\(top.right) \(top.up)")
    }

    @Test func fromTheCornerThreeFacesAreSeenAndTheyShareThatCorner() {
        let faces = ViewCubeGeometry.faces(for: camera(.isometric))
        #expect(Set(faces.map(\.view)) == [.front, .right, .top], "\(faces.map(\.view))")
        #expect(faces.allSatisfy { $0.facing > 0.5 })
    }

    @Test func aClickInAFaceGivesItNearAnEdgeOrACornerGivesTheirDirectionAndOffTheCubeGivesNothing() {
        let front = camera(.front)
        #expect(ViewCubeGeometry.target(at: [0, 0], for: front) == .face(.front))
        #expect(ViewCubeGeometry.target(at: [0.47, 0.46], for: front) == .direction([1, -1, 1]))
        #expect(ViewCubeGeometry.target(at: [0.48, 0.02], for: front) == .direction([1, -1, 0]))
        #expect(ViewCubeGeometry.target(at: [-0.46, -0.5], for: front) == .direction([-1, -1, -1]))
        #expect(ViewCubeGeometry.target(at: [0.9, 0.9], for: front) == nil)
    }

    @Test func theCubeIsDrawnWithItsFacesAndLabels() throws {
        let navigator = ViewportNavigator()
        navigator.show(.isometric, animated: false)
        let image = try hostedSnapshot(
            ViewCubeView(navigator: navigator).padding(8).background(.white), size: CGSize(width: 112, height: 112), name: "view-cube")
        #expect(image.darkPixels > 150, "edges and labels: \(image.darkPixels) dark pixels")
    }
}

@MainActor @Suite struct ViewportChromeTests {
    @Test func theStatusBarNamesTheSelectionWithItsKindAndTheDistance() throws {
        let store = ProjectStore(registry: ShapeKinds.registry)
        try store.apply(.add(Component(id: "body", kind: "box", name: "Кузов")), origin: .user)
        #expect(ViewportStatusBar.selection(nil, in: store.graph, registry: store.registry) == "Ничего не выбрано")
        let chosen = ViewportStatusBar.selection("body", in: store.graph, registry: store.registry)
        #expect(chosen.hasPrefix("Выбрано: Кузов — ") && !chosen.hasSuffix("box"), "\(chosen)")
        #expect(ViewportStatusBar.distance(7) == "Камера: 7 м" && ViewportStatusBar.distance(12.345) == "Камера: 12,3 м")
        // Each style's hint names its own buttons and stays short enough for the bar of a window of the usual size.
        let (pans, turns) = (ViewportStatusBar.hint(.pans), ViewportStatusBar.hint(.turns))
        #expect(pans.contains("СКМ, ПКМ — сдвиг") && turns.contains("ЛКМ, СКМ — вращать") && max(pans.count, turns.count) <= 60)
    }

    @Test func theStripOverTheViewHasAButtonForShowAllTheIsometricViewAndEverySide() throws {
        let navigator = ViewportNavigator()
        let image = try hostedSnapshot(ViewToolbar(navigator: navigator).padding(8).background(.white), size: CGSize(width: 300, height: 48), name: "view-toolbar")
        #expect(image.darkPixels > 150, "\(image.darkPixels) dark pixels")
        #expect(ViewToolbar.sides.count == 6 && Set(ViewportNavigator.StandardView.allCases.map(\.key)).count == 7)
    }
}

@MainActor @Suite struct StandardViewIconTests {
    @Test func eachStandardViewHasItsOwnPicture() throws {
        let pictures = try ViewToolbar.sides.map { view in
            let image = try hostedSnapshot(StandardViewIcon(view: view).scaleEffect(3).frame(width: 60, height: 60).background(.white),
                size: CGSize(width: 60, height: 60), name: "icon-\(view.rawValue)")
            #expect(image.darkPixels > 40, "\(view): \(image.darkPixels)")
            return try #require(image.representation(using: .png, properties: [:]))
        }
        #expect(Set(pictures).count == 6)
    }
}

/// The middle button, which CAD users reach for first: what it does with and without the keys, and its double click.
@MainActor @Suite struct ViewportMiddleButtonTests {
    private func event(_ type: NSEvent.EventType, _ modifiers: NSEvent.ModifierFlags = [], clicks: Int = 1) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0,
            clickCount: clicks, pressure: 0))
    }

    @Test func eachStyleTurnsOrPansAsItsProgramsDo() {
        #expect(!MiddleButtonStyle.pans.turns([]) && MiddleButtonStyle.pans.turns(.shift) && !MiddleButtonStyle.pans.turns(.control))
        #expect(MiddleButtonStyle.turns.turns([]) && !MiddleButtonStyle.turns.turns(.control) && MiddleButtonStyle.turns.turns(.shift))
    }

    @Test func draggingWithTheMiddleButtonMovesTheViewByTheChosenStyle() throws {
        let view = ViewportMTKView()
        var done: [String] = []
        view.onOrbit = { _, _ in done.append("turn") }
        view.onPan = { _, _ in done.append("pan") }
        view.middleStyle = { .pans }
        view.otherMouseDragged(with: try event(.otherMouseDragged))
        view.otherMouseDragged(with: try event(.otherMouseDragged, .shift))
        view.middleStyle = { .turns }
        view.otherMouseDragged(with: try event(.otherMouseDragged))
        view.otherMouseDragged(with: try event(.otherMouseDragged, .control))
        #expect(done == ["pan", "turn", "turn", "pan"])
    }

    @Test func aDoubleClickOfTheMiddleButtonShowsAll() throws {
        let view = ViewportMTKView()
        var fitted = 0
        view.onFit = { fitted += 1 }
        view.otherMouseDown(with: try event(.otherMouseDown))
        view.otherMouseDown(with: try event(.otherMouseDown, clicks: 2))
        #expect(fitted == 1)
    }
}
