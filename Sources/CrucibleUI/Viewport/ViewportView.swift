import AppKit
import CrucibleGPU
import MetalKit
import SwiftUI

/// The 3D view. Drag to orbit, right-drag or shift-scroll to pan, scroll or pinch to zoom.
public struct ViewportView: NSViewRepresentable {
    public let scene: ViewportScene
    public let overlay: FlowOverlay?

    public init(scene: ViewportScene, overlay: FlowOverlay? = nil) {
        self.scene = scene
        self.overlay = overlay
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> MTKView {
        let view = ViewportMTKView(frame: .zero)
        guard let gpu = try? GPUContext(), let renderer = try? ViewportRenderer(context: gpu, view: view) else { return view }
        context.coordinator.renderer = renderer
        renderer.scene = scene
        renderer.overlay = overlay
        view.onOrbit = { [weak renderer, weak view] dx, dy in
            renderer?.camera.orbit(deltaYaw: -dx * 0.008, deltaPitch: dy * 0.008)
            view?.needsDisplay = true
        }
        view.onPan = { [weak renderer, weak view] dx, dy in
            renderer?.camera.pan(dx: dx, dy: -dy)
            view?.needsDisplay = true
        }
        view.onZoom = { [weak renderer, weak view] factor in
            renderer?.camera.zoom(factor: factor)
            view?.needsDisplay = true
        }
        return view
    }

    public func updateNSView(_ view: MTKView, context: Context) {
        context.coordinator.renderer?.scene = scene
        context.coordinator.renderer?.overlay = overlay
        view.needsDisplay = true
    }

    @MainActor public final class Coordinator {
        fileprivate var renderer: ViewportRenderer?
    }
}

final class ViewportMTKView: MTKView {
    /// Pointer movement in points.
    var onOrbit: (@MainActor (Float, Float) -> Void)?
    /// Pointer movement as a fraction of the view height.
    var onPan: (@MainActor (Float, Float) -> Void)?
    var onZoom: (@MainActor (Float) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func mouseDragged(with event: NSEvent) {
        onOrbit?(Float(event.deltaX), Float(event.deltaY))
    }

    override func rightMouseDragged(with event: NSEvent) {
        pan(Float(event.deltaX), Float(event.deltaY))
    }

    override func otherMouseDragged(with event: NSEvent) {
        pan(Float(event.deltaX), Float(event.deltaY))
    }

    override func scrollWheel(with event: NSEvent) {
        let dx = Float(event.scrollingDeltaX)
        let dy = Float(event.scrollingDeltaY)
        if !event.hasPreciseScrollingDeltas {
            onZoom?(pow(0.9, dy))
        } else if event.modifierFlags.contains(.shift) {
            pan(dx, -dy)
        } else {
            onOrbit?(dx, -dy)
        }
    }

    override func magnify(with event: NSEvent) {
        onZoom?(max(0.05, 1 - Float(event.magnification)))
    }

    private func pan(_ dx: Float, _ dy: Float) {
        let height = Float(max(bounds.height, 1))
        onPan?(dx / height, dy / height)
    }
}
