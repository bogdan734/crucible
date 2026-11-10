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

/// A group of blocks, `inner` inside it with two blocks of its own, and a lone block at the top.
@MainActor private func assemblyGraph() throws -> ModelGraph {
    let registry = FlowKinds.registry
    var graph = ModelGraph()
    func add(_ id: ComponentID, _ kind: String, parent: ComponentID? = nil, _ values: [ParamKey: ParamValue] = [:]) throws {
        graph = try graph.applying(.add(Component(id: id, kind: kind, name: id.raw, parent: parent, values: values)), registry: registry).graph
    }
    let size: [ParamKey: ParamValue] = ["sizeX": .number(0.2), "sizeY": .number(0.2), "sizeZ": .number(0.2)]
    try add("unit", "group", ["z": .number(1)])
    for (id, y) in [("left", -0.2), ("middle", 0.0), ("right", 0.2)] {
        try add(ComponentID(id), "box", parent: "unit", size.merging(["y": .number(y)]) { $1 })
    }
    try add("inner", "group", parent: "unit", ["y": .number(0.6)])
    for (id, y) in [("pin", -0.1), ("cap", 0.1)] { try add(ComponentID(id), "box", parent: "inner", size.merging(["y": .number(y)]) { $1 }) }
    try add("lone", "box", ["x": .number(2)])
    return graph
}

/// The exploded view's switch and what it takes; no GPU.
@MainActor @Suite struct ExplodeToolsTests {
    private let registry = FlowKinds.registry

    @Test func theSwitchTakesTheSelectedGroupOrTheNearestOneAboveTheSelectedPart() throws {
        let graph = try assemblyGraph()
        func group(_ id: ComponentID?) -> ComponentID? { ViewportTools.group(for: id, in: graph, registry: registry) }
        #expect(group("unit") == "unit")
        #expect(group("left") == "unit", "a part of the group takes its group")
        #expect(group("inner") == "inner", "a group inside a group is itself the nearest")
        #expect(group("cap") == "inner")
        #expect(group("lone") == nil, "a block at the top has no group")
        #expect(group(nil) == nil)
    }

    @Test func theViewSwitchesOnAndOffAndKeepsTheCutAndTheRuler() {
        let tools = ViewportTools()
        tools.toggleExplosion(of: nil)
        #expect(tools.explosion == nil, "nothing to take, nothing is pulled apart")
        tools.toggleExplosion(of: "unit")
        #expect(tools.explosion == Explosion(group: "unit", axis: .x, factor: 0.5))

        tools.toggleRuler()
        tools.toggleSection(over: AABB(min: [0, 0, 0], max: [1, 1, 1]))
        tools.explosion?.axis = .y
        tools.explosion?.factor = 1
        #expect(tools.explosion == Explosion(group: "unit", axis: .y, factor: 1))
        #expect(tools.ruler != nil && tools.section != nil, "the three are switched apart")

        tools.toggleExplosion(of: "other")
        #expect(tools.explosion == nil, "a second press puts the group back, whichever is selected now")
        #expect(tools.ruler != nil && tools.section != nil)
    }

    @Test func theControlShowsASwitchThatNeedsAGroupThenTheAxisAndTheSlider() throws {
        let tools = ViewportTools()
        func picture(group: ComponentID?, _ name: String) throws -> NSBitmapImageRep {
            let control = ExplodeControl(tools: tools, group: group).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.white)
            return try hostedSnapshot(control, size: CGSize(width: 640, height: 56), name: name)
        }
        let nothing = try picture(group: nil, "explode-control-disabled")
        let ready = try picture(group: "unit", "explode-control-off")
        tools.toggleExplosion(of: "unit")
        let on = try picture(group: "unit", "explode-control-on")
        #expect(ready.darkPixels > 100 && ready.darkPixels > nothing.darkPixels + 50, "the switch is dimmed without a group: \(nothing.darkPixels) against \(ready.darkPixels)")
        #expect(on.darkPixels > ready.darkPixels + 300, "the axis, the slider and the percent are added: \(on.darkPixels) against \(ready.darkPixels)")
    }
}

/// The group drawn pulled apart in the off-screen viewport. Set CRUCIBLE_SNAPSHOT_DIR to keep the images.
@MainActor @Suite(.serialized) struct ExplodeViewportTests {
    private let width = 480
    private let height = 320
    private let registry = FlowKinds.registry
    private let context: GPUContext

    init() throws { context = try GPUContext() }

    private func renderer() throws -> ViewportRenderer {
        let renderer = try ViewportRenderer(context: context, view: MTKView(frame: CGRect(x: 0, y: 0, width: width, height: height)))
        // From +x, so that y runs across the picture.
        renderer.camera = OrbitCamera(target: [0, 0, 1], distance: 4, yaw: 0, pitch: 0)
        return renderer
    }

    /// How many separate stretches of the middle row differ from the empty picture.
    private func stretches(_ image: RenderedImage, empty: RenderedImage) -> Int {
        var count = 0, inside = false
        for x in 0..<width {
            let a = image.pixel(x, height / 2), b = empty.pixel(x, height / 2)
            let covered = abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b) > 30
            if covered && !inside { count += 1 }
            inside = covered
        }
        return count
    }

    @Test func theGroupGoesApartAlongTheAxisAndTheMiddleBlockStaysPut() throws {
        let renderer = try renderer()
        let graph = try assemblyGraph().applying(.batch([.remove("lone"), .remove("pin"), .remove("cap"), .remove("inner")]), registry: registry).graph
        let empty = try #require(renderer.snapshot(width: width, height: height))
        renderer.scene = ViewportScene(graph: graph, registry: registry, selection: nil)
        let together = try #require(renderer.snapshot(width: width, height: height))

        let moved = try Explosion(group: "unit", axis: .y, factor: 1).moved(graph, registry: registry)
        renderer.scene = ViewportScene(graph: moved, registry: registry, selection: nil, pulledApart: true)
        let apart = try #require(renderer.snapshot(width: width, height: height))
        dumpSnapshot(together, name: "explode-together")
        dumpSnapshot(apart, name: "explode-apart")

        #expect(stretches(together, empty: empty) == 1, "three blocks side by side are one stretch")
        #expect(stretches(apart, empty: empty) == 3, "pulled apart there is a gap between them")
        let before = together.pixel(width / 2, height / 2), after = apart.pixel(width / 2, height / 2)
        #expect(abs(before.r - after.r) + abs(before.g - after.g) + abs(before.b - after.b) < 18, "the middle block does not move: \(before) then \(after)")
    }

    @Test func theMoveArrowsAreHiddenWhileTheGroupIsPulledApart() throws {
        let graph = try assemblyGraph()
        #expect(ViewportScene(graph: graph, registry: registry, selection: "left").gizmo != nil)
        #expect(ViewportScene(graph: graph, registry: registry, selection: "left", pulledApart: true).gizmo == nil, "a drag would write where it is drawn into the model")
    }
}
