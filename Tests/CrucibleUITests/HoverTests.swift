import AppKit
import CrucibleCore
import CrucibleFlow
import CrucibleGPU
import CrucibleGeometry
import MetalKit
import SwiftUI
import Testing
import simd

@testable import CrucibleUI

/// The part under the pointer: what the view tints, what the caption says, and how the pointer's events get there. Set
/// CRUCIBLE_SNAPSHOT_DIR to keep the images.
@MainActor @Suite(.serialized) struct HoverTests {
    private let width = 480
    private let height = 320
    private let aspect: Float = 480.0 / 320.0
    private let registry = FlowKinds.registry
    private let context: GPUContext

    init() throws { context = try GPUContext() }

    private func renderer() throws -> ViewportRenderer {
        let renderer = try ViewportRenderer(context: context, view: MTKView(frame: CGRect(x: 0, y: 0, width: width, height: height)))
        renderer.camera = OrbitCamera(target: [0, 0, 1], distance: 3, yaw: 0, pitch: 0)
        return renderer
    }

    /// One block 0.6 m on a side at (0, 0, 1), with the name «Блок».
    private func block() throws -> ModelGraph {
        let values: [ParamKey: ParamValue] = ["z": .number(1), "sizeX": .number(0.6), "sizeY": .number(0.6), "sizeZ": .number(0.6)]
        return try ModelGraph().applying(.add(Component(id: "block", kind: "box", name: "Блок", values: values)), registry: registry).graph
    }

    private func scene(selection: ComponentID? = nil) throws -> ViewportScene {
        ViewportScene(graph: try block(), registry: registry, selection: selection)
    }

    @Test func theCaptionNamesThePartAndTheSidesOfItsBoxInMillimetres() throws {
        let scene = try scene()
        #expect(HoverCaption.text(of: "block", name: "Блок", in: scene) == "Блок  ·  600 × 600 × 600 мм")
        #expect(HoverCaption.text(of: "nothing", name: "Нет", in: scene) == nil, "a part that is not in the scene has no caption")
        #expect(HoverCaption.text(of: "block", name: "Блок", in: ViewportScene()) == nil, "nor does an empty scene")
    }

    @Test func theCaptionIsDrawnOnlyWhileAPartIsUnderThePointer() throws {
        let hover = ViewportHover()
        let scene = try scene()
        let graph = try block()
        func picture(_ name: String) throws -> NSBitmapImageRep {
            let caption = HoverCaptionView(hover: hover, scene: scene, graph: graph).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.white)
            return try hostedSnapshot(caption, size: CGSize(width: 480, height: 48), name: name)
        }
        let empty = try picture("hover-caption-none")
        hover.part = "block"
        let named = try picture("hover-caption-block")
        hover.part = "gone"
        let missing = try picture("hover-caption-gone")
        #expect(empty.darkPixels == missing.darkPixels && empty.darkPixels < 50, "nothing under the pointer, or a part that is not there: no caption")
        #expect(named.darkPixels > empty.darkPixels + 300, "the name and the sizes: \(named.darkPixels) against \(empty.darkPixels)")
    }

    @Test func aHoveredPartIsTintedBluerThanItWas() throws {
        let renderer = try renderer()
        renderer.scene = try scene()
        let plain = try #require(renderer.snapshot(width: width, height: height))
        renderer.hovered = "block"
        let hovered = try #require(renderer.snapshot(width: width, height: height))
        dumpSnapshot(hovered, name: "hover-tint")
        let before = plain.pixel(width / 2, height / 2), after = hovered.pixel(width / 2, height / 2)
        #expect((after.b - after.r) > (before.b - before.r) + 20, "bluer: \(before) then \(after)")
        let corner = (x: 8, y: 8)
        #expect(plain.pixel(corner.x, corner.y) == hovered.pixel(corner.x, corner.y), "and only the part, not the space round it")
    }

    @Test func theSelectionKeepsItsAmberWhenThePointerIsOverIt() throws {
        let renderer = try renderer()
        renderer.scene = try scene(selection: "block")
        let selected = try #require(renderer.snapshot(width: width, height: height))
        renderer.hovered = "block"
        let hovered = try #require(renderer.snapshot(width: width, height: height))
        #expect(selected.bgra == hovered.bgra)
    }

    @Test func thePointerNamesThePartUnderItAndAsksForAPictureOnlyWhenThatChanges() throws {
        let renderer = try renderer()
        renderer.scene = try scene()
        let hover = ViewportHover()
        let coordinator = ViewportView.Coordinator()
        #expect(coordinator.pointer(at: [0, 0], aspect: aspect) == false, "with no renderer there is nothing to tint")
        coordinator.renderer = renderer
        #expect(coordinator.pointer(at: [0, 0], aspect: aspect) == false, "and with no hover model, nothing to tell")
        coordinator.hover = hover

        #expect(coordinator.pointer(at: [0, 0], aspect: aspect) == true)
        #expect(hover.part == "block" && renderer.hovered == "block")
        #expect(coordinator.pointer(at: [0.05, 0.05], aspect: aspect) == false, "still over the same part: the picture stands")
        #expect(coordinator.pointer(at: [0.95, 0.95], aspect: aspect) == true, "over empty space")
        #expect(hover.part == nil && renderer.hovered == nil)
        #expect(coordinator.pointer(at: [0, 0], aspect: aspect) == true)
        #expect(coordinator.pointer(at: nil, aspect: aspect) == true, "the pointer left the view")
        #expect(hover.part == nil && renderer.hovered == nil)
    }

    @Test func theViewReportsWhereThePointerIsAndWhenItLeavesOrPresses() throws {
        let view = ViewportMTKView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = view
        var seen: [SIMD2<Float>?] = []
        view.onHover = { seen.append($0) }
        func event(_ type: NSEvent.EventType, _ x: Double, _ y: Double) throws -> NSEvent {
            try #require(
                NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 0))
        }
        view.mouseMoved(with: try event(.mouseMoved, 120, 80))
        view.mouseExited(with: try event(.mouseMoved, 0, 0))
        view.mouseDown(with: try event(.leftMouseDown, 240, 160))
        #expect(seen.count == 3 && seen[0] == [-0.5, -0.5] && seen[1] == nil && seen[2] == nil, "\(seen)")

        view.updateTrackingAreas()
        view.updateTrackingAreas()
        #expect(view.trackingAreas.count == 1, "the area is replaced, not added again")
        #expect(view.trackingAreas.first?.options.contains(.mouseMoved) == true)
    }
}
