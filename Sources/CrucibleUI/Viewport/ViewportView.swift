import AppKit
import CrucibleCore
import CrucibleGPU
import MetalKit
import SwiftUI

/// The 3D view. Drag to orbit, right-drag or shift-scroll to pan, scroll or pinch to zoom. A click selects, or with a ruler in the
/// scene measures.
public struct ViewportView: NSViewRepresentable {
    public let scene: ViewportScene
    public let overlay: FlowOverlay?
    /// A click picks the shape node under the pointer, or nil over empty space.
    public let onSelect: (ComponentID?) -> Void
    /// While an arrow is dragged: the command the gesture would apply, nil when it ends.
    public let onPreview: (Command?) -> Void
    /// The gesture's command when the arrow is released.
    public let onCommit: (Command) -> Void
    /// While the scene has a ruler, a click gives the point of the model's surface it met, world metres.
    public let onMeasure: (SIMD3<Float>) -> Void
    /// Names the part under the pointer; nil keeps the view from tinting parts, as while the flow runs and the GPU is busy.
    public let hover: ViewportHover?
    /// While it is on, the view shows the world round the project's place and the camera is its own.
    private(set) var world: WorldModeModel?
    /// Where the view looks from, shared with the view cube and the standard views; without it the view keeps its own.
    private(set) var navigator: ViewportNavigator?

    public init(
        scene: ViewportScene, overlay: FlowOverlay? = nil, onSelect: @escaping (ComponentID?) -> Void = { _ in },
        onPreview: @escaping (Command?) -> Void = { _ in }, onCommit: @escaping (Command) -> Void = { _ in },
        onMeasure: @escaping (SIMD3<Float>) -> Void = { _ in }, hover: ViewportHover? = nil
    ) {
        self.scene = scene
        self.overlay = overlay
        self.onSelect = onSelect
        self.onPreview = onPreview
        self.onCommit = onCommit
        self.onMeasure = onMeasure
        self.hover = hover
    }

    /// The same view with the world of `model` in it. The window that makes the view reads the model's revision here, so that it makes
    /// the view again, and the view is drawn again, when the picture changes by anything but a drag or a zoom.
    func showing(_ model: WorldModeModel) -> ViewportView {
        _ = model.revision
        var shown = self
        shown.world = model
        return shown
    }

    /// The same view looking from where `navigator` says, and moved by the pointer through it.
    func navigating(_ navigator: ViewportNavigator) -> ViewportView {
        var shown = self
        shown.navigator = navigator
        return shown
    }

    /// Gives the renderer the shared navigator, which draws the view again when a control moves it.
    private func adopt(_ renderer: ViewportRenderer, _ view: MTKView) {
        guard let navigator else { return }
        if renderer.navigator !== navigator { renderer.navigator = navigator }
        navigator.redraw = { [weak view] in view?.needsDisplay = true }
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> MTKView {
        let view = ViewportMTKView(frame: .zero)
        guard let gpu = try? GPUContext(), let renderer = try? ViewportRenderer(context: gpu, view: view) else { return view }
        context.coordinator.renderer = renderer
        renderer.scene = scene
        renderer.overlay = overlay
        renderer.world = world
        adopt(renderer, view)
        view.onOrbit = { [weak renderer, weak view] dx, dy in
            if let world = renderer?.world, renderer?.showsWorld == true {
                world.orbit(dx: dx, dy: dy)
            } else {
                renderer?.navigator.userMoved()
                renderer?.camera.orbit(deltaYaw: -dx * 0.008, deltaPitch: dy * 0.008)
            }
            view?.needsDisplay = true
        }
        view.onPan = { [weak renderer, weak view] dx, dy in
            // The world's camera circles the place; it is not moved off it.
            if renderer?.showsWorld != true {
                renderer?.navigator.userMoved()
                renderer?.camera.pan(dx: dx, dy: -dy)
            }
            view?.needsDisplay = true
        }
        view.onFit = { [weak renderer] in
            if renderer?.showsWorld != true { renderer?.navigator.fit() }
        }
        view.onZoom = { [weak renderer, weak view] factor in
            if let world = renderer?.world, renderer?.showsWorld == true {
                world.zoom(factor: factor)
            } else {
                renderer?.navigator.userMoved()
                renderer?.camera.zoom(factor: factor)
            }
            view?.needsDisplay = true
        }
        let coordinator = context.coordinator
        view.onClick = { [weak renderer, weak view] ndc in
            guard let renderer, let view else { return }
            if renderer.scene.ruler != nil {
                if let hit = renderer.hit(ndc: ndc, aspect: view.aspect) { coordinator.callbacks.measure(hit.point) }
            } else {
                coordinator.onSelect(renderer.pick(ndc: ndc, aspect: view.aspect))
            }
        }
        view.onHover = { [weak view] ndc in
            guard let view else { return }
            if coordinator.pointer(at: ndc, aspect: view.aspect) { view.needsDisplay = true }
        }
        view.onPress = { [weak view] ndc in
            guard let view else { return false }
            return coordinator.press(ndc, aspect: view.aspect)
        }
        view.onDragTo = { [weak view] ndc in
            guard let view else { return }
            coordinator.drag(to: ndc, aspect: view.aspect)
            view.needsDisplay = true
        }
        view.onRelease = { [weak view] in
            coordinator.release()
            view?.needsDisplay = true
        }
        coordinator.callbacks = (onSelect, onPreview, onCommit, onMeasure)
        coordinator.hover = hover
        return view
    }

    public func updateNSView(_ view: MTKView, context: Context) {
        context.coordinator.renderer?.scene = scene
        context.coordinator.renderer?.overlay = overlay
        context.coordinator.renderer?.world = world
        if let renderer = context.coordinator.renderer { adopt(renderer, view) }
        context.coordinator.callbacks = (onSelect, onPreview, onCommit, onMeasure)
        context.coordinator.hover = hover
        if hover == nil { context.coordinator.renderer?.hovered = nil }
        view.needsDisplay = true
    }

    /// Turns pointer gestures on the arrows into commands; the gizmo is the one shown when the press began.
    @MainActor public final class Coordinator {
        var renderer: ViewportRenderer?
        var hover: ViewportHover?
        fileprivate var callbacks:
            (select: (ComponentID?) -> Void, preview: (Command?) -> Void, commit: (Command) -> Void, measure: (SIMD3<Float>) -> Void) =
                ({ _ in }, { _ in }, { _ in }, { _ in })
        private var drag: (gizmo: MoveGizmo, axis: Int, start: SIMD2<Float>, command: Command?)?

        fileprivate func onSelect(_ id: ComponentID?) { callbacks.select(id) }

        /// The pointer is over `ndc`, or has left the view when nil: the part under it is tinted and named. True when that changed, so
        /// the view needs a new picture.
        func pointer(at ndc: SIMD2<Float>?, aspect: Float) -> Bool {
            guard let renderer, let hover else { return false }
            let part = ndc.flatMap { renderer.pick(ndc: $0, aspect: aspect) }
            guard part != renderer.hovered else { return false }
            renderer.hovered = part
            hover.part = part
            return true
        }

        fileprivate func press(_ ndc: SIMD2<Float>, aspect: Float) -> Bool {
            guard let renderer, let gizmo = renderer.scene.gizmo,
                let axis = gizmo.handle(at: ndc, camera: renderer.camera, aspect: aspect)
            else { return false }
            drag = (gizmo, axis, ndc, nil)
            renderer.activeHandle = axis
            return true
        }

        fileprivate func drag(to ndc: SIMD2<Float>, aspect: Float) {
            guard let renderer, var current = drag else { return }
            current.command = current.gizmo.command(axis: current.axis, from: current.start, to: ndc, camera: renderer.camera, aspect: aspect)
            drag = current
            callbacks.preview(current.command)
        }

        fileprivate func release() {
            let command = drag?.command
            drag = nil
            renderer?.activeHandle = nil
            callbacks.preview(nil)
            if let command { callbacks.commit(command) }
        }
    }
}

final class ViewportMTKView: MTKView {
    /// Pointer movement in points.
    var onOrbit: (@MainActor (Float, Float) -> Void)?
    /// Pointer movement as a fraction of the view height.
    var onPan: (@MainActor (Float, Float) -> Void)?
    var onZoom: (@MainActor (Float) -> Void)?
    /// A double click of the middle button, which CAD programs take for "show all".
    var onFit: (@MainActor () -> Void)?
    /// What the middle button does, read at each drag so a change in the menu applies at once.
    var middleStyle: @MainActor () -> MiddleButtonStyle = { MiddleButtonStyle.chosen() }
    /// A press and release without dragging, at normalized device coordinates.
    var onClick: (@MainActor (SIMD2<Float>) -> Void)?
    /// A press; true when it grabbed a handle, so the drag moves it instead of the camera.
    var onPress: (@MainActor (SIMD2<Float>) -> Bool)?
    var onDragTo: (@MainActor (SIMD2<Float>) -> Void)?
    var onRelease: (@MainActor () -> Void)?
    /// The pointer over the view at normalized device coordinates, or nil when it leaves or presses.
    var onHover: (@MainActor (SIMD2<Float>?) -> Void)?

    private var dragged: Float = 0
    private var grabbed = false

    var aspect: Float { Float(bounds.width / max(bounds.height, 1)) }

    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        onHover?(ndc(event))
    }

    override func mouseExited(with event: NSEvent) {
        onHover?(nil)
    }

    override func mouseDown(with event: NSEvent) {
        onHover?(nil)
        dragged = 0
        grabbed = onPress?(ndc(event)) ?? false
    }

    override func mouseUp(with event: NSEvent) {
        if grabbed {
            grabbed = false
            onRelease?()
            return
        }
        guard dragged < 3, bounds.width > 0, bounds.height > 0 else { return }
        onClick?(ndc(event))
    }

    override func mouseDragged(with event: NSEvent) {
        dragged += abs(Float(event.deltaX)) + abs(Float(event.deltaY))
        if grabbed {
            onDragTo?(ndc(event))
        } else {
            onOrbit?(Float(event.deltaX), Float(event.deltaY))
        }
    }

    private func ndc(_ event: NSEvent) -> SIMD2<Float> {
        let point = convert(event.locationInWindow, from: nil)
        return [Float(2 * point.x / max(bounds.width, 1) - 1), Float(2 * point.y / max(bounds.height, 1) - 1)]
    }

    override func rightMouseDragged(with event: NSEvent) {
        pan(Float(event.deltaX), Float(event.deltaY))
    }

    override func otherMouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onFit?() }
    }

    override func otherMouseDragged(with event: NSEvent) {
        if middleStyle().turns(event.modifierFlags) {
            onOrbit?(Float(event.deltaX), Float(event.deltaY))
        } else {
            pan(Float(event.deltaX), Float(event.deltaY))
        }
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
