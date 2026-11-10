import AppKit
import CrucibleGeometry
import SwiftUI
import Testing
import simd

@testable import CrucibleUI

/// The ruler's points, what it says, and how it sits next to the section; no GPU.
@MainActor @Suite struct RulerTests {
    private func ruler(_ points: [SIMD3<Float>]) -> Ruler {
        var ruler = Ruler()
        for point in points { ruler.place(point) }
        return ruler
    }

    @Test func aRulerTakesTwoPointsAndTheThirdStartsOver() {
        var ruler = Ruler()
        #expect(ruler.points.isEmpty && ruler.delta == nil && ruler.distance == nil)
        ruler.place([1, 2, 3])
        #expect(ruler.points == [[1, 2, 3]] && ruler.distance == nil, "one point measures nothing")
        ruler.place([4, 6, 3])
        #expect(ruler.points.count == 2 && ruler.delta == [3, 4, 0] && ruler.distance == 5)
        ruler.place([7, 7, 7])
        #expect(ruler.points == [[7, 7, 7]] && ruler.distance == nil, "the third click is the first point of a new measurement")
    }

    @Test func theDeltaRunsFromTheFirstPointToTheSecond() {
        let there = ruler([[0, 0, 0], [0.3, -0.4, 0]])
        let back = ruler([[0.3, -0.4, 0], [0, 0, 0]])
        #expect(there.delta == [Double(Float(0.3)), Double(Float(-0.4)), 0])
        #expect(back.delta == -there.delta!)
        #expect(there.distance == back.distance)
    }

    @Test func itAsksForTheFirstPointThenTheSecond() {
        #expect(RulerControl.text(for: ruler([])) == "Нажмите на первую точку")
        #expect(RulerControl.text(for: ruler([[0, 0, 0]])) == "Нажмите на вторую точку")
    }

    @Test func itWritesTheDistanceAndItsPartsInMillimetres() {
        #expect(RulerControl.text(for: ruler([[0, 0, 0], [0.03, 0.04, 0]])) == "50 мм  ·  Δx 30  Δy 40  Δz 0")
        #expect(RulerControl.text(for: ruler([[0, 0, 0], [-0.03, 0, 0.004]])) == "30,27 мм  ·  Δx -30  Δy 0  Δz 4")
    }

    @Test func aPartTooSmallToSeeIsWrittenAsNothingAndNotAsAMinusSign() {
        // 1e-9 m is a millionth of a millimetre: far below the hundredth that is kept.
        let text = RulerControl.text(for: ruler([[0, 0, 0], [0.01, 0, -1e-9]]))
        #expect(text == "10 мм  ·  Δx 10  Δy 0  Δz 0", "\(text)")
    }

    @Test func theRulerAndTheSectionAreSwitchedOnAndOffApart() {
        let bounds = AABB(min: [1, 1, 0], max: [3, 5, 6])
        let tools = ViewportTools()
        tools.place([1, 1, 1])
        #expect(tools.ruler == nil, "a click with the ruler off measures nothing")

        tools.toggleRuler()
        #expect(tools.ruler?.points == [])
        tools.place([1, 1, 1])
        tools.toggleSection(over: bounds)
        #expect(tools.ruler?.points == [[1, 1, 1]] && tools.section != nil, "cutting the model does not lose the first point")

        tools.restartRuler()
        #expect(tools.ruler?.points == [] && tools.section != nil, "start again leaves the ruler on and the cut where it was")
        tools.toggleRuler()
        #expect(tools.ruler == nil && tools.section != nil)
        tools.restartRuler()
        #expect(tools.ruler == nil, "start again does not switch the ruler on")
    }

    @Test func theControlShowsASwitchThenWhatToClickThenTheNumbers() throws {
        let tools = ViewportTools()
        func picture(_ name: String) throws -> NSBitmapImageRep {
            let control = RulerControl(tools: tools).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.white)
            return try hostedSnapshot(control, size: CGSize(width: 640, height: 56), name: name)
        }
        let off = try picture("ruler-control-off")
        tools.toggleRuler()
        let waiting = try picture("ruler-control-waiting")
        tools.place([0, 0, 0])
        tools.place([0.03, 0.04, 0.012])
        let measured = try picture("ruler-control-measured")
        #expect(off.darkPixels > 100, "the switch has its name on it: \(off.darkPixels)")
        #expect(waiting.darkPixels > off.darkPixels + 200, "it says what to click: \(waiting.darkPixels) against \(off.darkPixels)")
        #expect(measured.darkPixels > off.darkPixels + 200, "the numbers and the button to start again: \(measured.darkPixels) against \(off.darkPixels)")
    }
}

/// What the ruler draws over the picture, worked out without a GPU.
@MainActor @Suite struct RulerOverlayTests {
    private static let height: Float = 320
    private let camera = OrbitCamera(target: [0, 0, 1], distance: 5, yaw: 0.6, pitch: 0.4)

    private func vertices(_ points: [SIMD3<Float>]) -> [ViewportRenderer.OverlayVertex] {
        var ruler = Ruler()
        for point in points { ruler.place(point) }
        return RulerOverlay.vertices(ruler, camera: camera, aspect: 1.5, height: Self.height)
    }

    @Test func nothingIsDrawnBeforeTheFirstPoint() {
        #expect(vertices([]).isEmpty)
    }

    @Test func aLoneFirstPointIsASquareInsideASquare() {
        #expect(vertices([[0.3, 0, 1]]).count == 12, "two squares of two triangles each")
    }

    @Test func twoPointsAddTheLineAndTheThreeLegsOfTheBoxBetweenThem() {
        // two markers of 12, the line of 6, three legs of 6
        #expect(vertices([[0.3, -0.2, 0.8], [0.1, 0.2, 1.2]]).count == 24 + 6 + 18)
    }

    @Test func aLegOfNoLengthIsLeftOut() {
        // Only y differs, so the legs along x and along z have nothing to draw.
        #expect(vertices([[0.3, -0.2, 1], [0.3, 0.2, 1]]).count == 24 + 6 + 6)
    }

    @Test func theLegsTakeTheColoursOfTheAxesAndTheLineIsAmber() {
        let drawn = vertices([[0.3, -0.2, 0.8], [0.1, 0.2, 1.2]])
        for axis in 0..<3 {
            let colour = drawn[axis * 6].color
            #expect(SIMD3(colour.x, colour.y, colour.z) == SIMD3(MoveGizmo.colors[axis].x, MoveGizmo.colors[axis].y, MoveGizmo.colors[axis].z))
        }
        #expect(drawn[18].color == RulerOverlay.line, "after the legs comes the line between the points")
        #expect(drawn.last?.color == RulerOverlay.line, "and the last square is the amber one on top")
    }

    @Test func theMarkerSitsWhereThePointIsSeenAndIsElevenPixelsAcross() {
        // The camera looks at (0, 0, 1), so that point is the middle of the picture.
        let marker = vertices([[0, 0, 1]])
        let xs = marker.map(\.position.x), ys = marker.map(\.position.y)
        #expect(abs(xs.max()! + xs.min()!) < 1e-5 && abs(ys.max()! + ys.min()!) < 1e-5)
        #expect(abs((ys.max()! - ys.min()!) - 11 * 2 / Self.height) < 1e-5, "11 pixels of a picture 320 high")
        #expect(abs((xs.max()! - xs.min()!) * 1.5 - 11 * 2 / Self.height) < 1e-5, "and as wide: the aspect is taken out")
    }

    @Test func aPointBehindTheCameraDrawsNothing() {
        let behind = camera.position + (camera.position - camera.target)
        #expect(vertices([behind]).isEmpty)
    }
}
