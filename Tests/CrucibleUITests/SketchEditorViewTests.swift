import AppKit
import SwiftUI
import Testing

@testable import CrucibleCAD
@testable import CrucibleUI

/// The sketch editor drawn off screen with a solver that leaves everything where it was drawn; kept as PNG when
/// CRUCIBLE_SNAPSHOT_DIR is set so that a person can look.
@MainActor @Suite struct SketchEditorViewTests {
    /// A plate 60 × 30 mm at (5, 5) with a hole of 8 mm across, fully dimensioned.
    private var plate: CADSketch {
        var sketch = CADSketch.rectangle(width: 60, height: 30, at: [5, 5])
        sketch.elements = [
            .line([5, 5], [65, 5]), .line([65, 5], [65, 35]), .line([65, 35], [5, 35]), .line([5, 35], [5, 5]),
            .circle(center: [35, 20], radius: 4),
        ]
        sketch.constraints += [.init(.radius, .init(4), value: 4)]
        return sketch
    }

    private func editor(conflicting: [Int] = []) async -> SketchEditorModel {
        let model = SketchEditorModel(sketch: plate) { sketch in
            CADSketchSolution(elements: sketch.elements, freedom: 0, conflicting: conflicting, redundant: [], solved: conflicting.isEmpty, closed: true)
        }
        await model.start()
        return model
    }

    /// Pixels that are the colour the editor draws its lines in.
    private func lineColoured(_ image: NSBitmapImageRep) -> Int {
        var count = 0
        for y in 0..<image.pixelsHigh {
            for x in 0..<image.pixelsWide {
                guard let colour = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if colour.blueComponent > 0.9, colour.redComponent < 0.7, colour.blueComponent - colour.redComponent > 0.3 { count += 1 }
            }
        }
        return count
    }

    @Test func theSketchIsDrawnWithItsLinesAndTheConstraintsOfWhatIsPicked() async throws {
        let model = await editor()
        await model.click(at: [35, 5.1], within: 1)
        #expect(model.selection == [.init(0, 0)])
        let view = SketchEditor(title: "Эскиз шага «plate»", editor: model, commit: { _ in .rejected("нет") }, close: {})
        let image = try hostedSnapshot(view.background(.white), size: CGSize(width: 900, height: 640), name: "sketch-editor")
        #expect(lineColoured(image) > 400, "the outline and the circle are drawn: \(lineColoured(image))")
    }

    @Test func aContradictionIsMarkedInTheListAndInThePicture() async throws {
        let model = await editor(conflicting: [10])
        let view = SketchEditor(title: "Эскиз шага «plate»", editor: model, commit: { _ in .rejected("нет") }, close: {})
        let image = try hostedSnapshot(view.background(.white), size: CGSize(width: 900, height: 640), name: "sketch-editor-conflict")
        #expect(image.darkPixels > 3000)
        #expect(!model.canFinish && model.constraintRows[10].trouble == .conflicting)
        #expect(model.troubledElements == [0], "the length 10 holds the first line")
    }

    @Test func aSlotIsDrawnWithItsHalfRoundEndsAndAnArcCanBePicked() async throws {
        // 30 by 10 at the origin, as the slot is first drawn before the solver sizes it.
        let slot = CADSketch.slot(length: 30, width: 10)
        let model = SketchEditorModel(sketch: slot) { sketch in
            CADSketchSolution(elements: sketch.elements, freedom: 0, conflicting: [], redundant: [], solved: true, closed: true)
        }
        await model.start()
        await model.click(at: [30, 5], within: 1)
        #expect(model.selection == [.init(1, 0)], "the right end, picked by its curve")
        let view = SketchEditor(title: "Эскиз шага «slot»", editor: model, commit: { _ in .rejected("нет") }, close: {})
        let image = try hostedSnapshot(view.background(.white), size: CGSize(width: 900, height: 640), name: "sketch-editor-slot")
        #expect(lineColoured(image) > 400, "the bar and its two round ends are drawn: \(lineColoured(image))")
    }

    @Test func aHalfDrawnArcIsPreviewedFromItsStartToWhereThePointerPoints() throws {
        let frame = SketchFrame(centre: [10, 10], pixelsPerUnit: 15)
        let size = CGSize(width: 400, height: 400)
        // The centre at (10, 10), the start at (20, 10) and the pointer straight above the centre: a quarter of a circle.
        let picture = SketchPicture(
            frame: frame, geometry: SketchGeometry([]), troubled: [], picked: [], constraints: [], tool: .arc,
            anchor: .init(point: [10, 10], start: [20, 10]), pointer: [10, 30], joinTarget: nil)
        let image = try hostedSnapshot(
            Canvas { context, size in picture.draw(in: &context, size: size) }.background(.black), size: size, name: "sketch-arc-preview")
        let scale = Double(image.pixelsWide) / size.width
        /// Whether something bright is drawn within 6 pixels of the point, which a dash of the preview is and the grid is not.
        func lit(near point: SIMD2<Double>) -> Bool {
            let at = frame.location(point, size: size)
            for dy in -6...6 {
                for dx in -6...6 {
                    guard let colour = image.colorAt(x: Int(at.x * scale) + dx, y: Int(at.y * scale) + dy)?.usingColorSpace(.sRGB) else { continue }
                    if colour.redComponent + colour.greenComponent + colour.blueComponent > 1.2 { return true }
                }
            }
            return false
        }
        let diagonal = 10 / 2.0.squareRoot()
        #expect(lit(near: SIMD2(10 + diagonal, 10 + diagonal)), "the middle of the quarter, up and to the right of the centre")
        #expect(!lit(near: SIMD2(10 - diagonal, 10 - diagonal)), "and not the opposite side of the circle")
    }
}
