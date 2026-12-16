import AppKit
import CrucibleCore
import CrucibleFlow
import Foundation
import SwiftUI
import Testing

@testable import CrucibleUI

/// The tree of the model, read back from the table AppKit draws it in.
@MainActor @Suite struct ComponentTreeViewTests {
    private func graph() throws -> ModelGraph {
        var graph = try ModelGraph().applying(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), registry: FlowKinds.registry).graph
        graph = try graph.applying(.add(Component(id: "body", kind: "box", name: "Кузов", parent: "tunnel")), registry: FlowKinds.registry).graph
        return try graph.applying(.add(Component(id: "wheel", kind: "wheel", name: "Колесо", parent: "body")), registry: FlowKinds.registry).graph
    }

    private func table(_ selection: ComponentID?) throws -> (NSTableView, NSWindow) {
        try table(.constant(selection))
    }

    private func table(_ selection: Binding<ComponentID?>) throws -> (NSTableView, NSWindow) {
        let tree = ComponentTreeView(nodes: ComponentTree.nodes(graph: try graph()), selection: selection, onMove: { _, _ in })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: tree)
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        func find(_ view: NSView) -> NSTableView? {
            (view as? NSTableView) ?? view.subviews.lazy.compactMap(find).first
        }
        return (try #require(window.contentView.flatMap(find)), window)
    }

    @Test func thePathToAPartNamesTheNodesAboveIt() throws {
        let nodes = ComponentTree.nodes(graph: try graph())
        #expect(ComponentTree.path(to: "wheel", in: nodes) == ["tunnel", "body"])
        #expect(ComponentTree.path(to: "tunnel", in: nodes) == [] && ComponentTree.path(to: "nothing", in: nodes) == nil)
    }

    @Test func choosingARowChoosesItsComponent() throws {
        final class Chosen { var id: ComponentID? }
        let chosen = Chosen()
        let (table, window) = try table(Binding(get: { chosen.id }, set: { chosen.id = $0 }))
        defer { window.close() }
        for (row, id) in [(1, "body"), (0, "tunnel"), (2, "wheel")] {
            table.selectRowIndexes([row], byExtendingSelection: false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            #expect(chosen.id == ComponentID(id), "row \(row): \(chosen.id?.raw ?? "nil")")
        }
    }

    @Test func theTreeShowsEveryPartAndMarksTheChosenOne() throws {
        let (table, window) = try table("wheel")
        defer { window.close() }
        #expect(table.numberOfRows == 3, "\(table.numberOfRows)")
        #expect(table.selectedRow == 2, "\(table.selectedRow)")
    }
}
