import CrucibleCore
import Observation
import SwiftUI

/// The part under the pointer in the 3D view, which the view tints and the caption names. A model of its own and not a state of
/// the window, so that a pointer moving over the parts does not draw the whole window again.
@MainActor @Observable
public final class ViewportHover {
    public internal(set) var part: ComponentID?

    public init() {}
}

/// What the caption says of a part: its name and the sides of the box round it in millimetres.
@MainActor enum HoverCaption {
    static func text(of part: ComponentID, name: String, in scene: ViewportScene) -> String? {
        guard let shapes = scene.shapes, let index = shapes.nodes.firstIndex(of: part), !shapes.nodeBounds[index].isEmpty else { return nil }
        let size = shapes.nodeBounds[index].size
        let sides = (0..<3).map { ViewportTools.millimetres(size[$0]) }
        return "\(name)  ·  " + sides.joined(separator: " × ") + " мм"
    }
}

/// The caption over the 3D view; it takes no clicks, so the view under it still gets them.
struct HoverCaptionView: View {
    let hover: ViewportHover
    let scene: ViewportScene
    let graph: ModelGraph

    var body: some View {
        if let part = hover.part, let name = graph.components[part]?.name, let text = HoverCaption.text(of: part, name: name, in: scene) {
            Text(text)
                .font(.caption.monospacedDigit())
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.thinMaterial, in: .rect(cornerRadius: 8))
                .allowsHitTesting(false)
        }
    }
}
