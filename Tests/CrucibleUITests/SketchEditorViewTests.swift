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
}
