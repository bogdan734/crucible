import CrucibleCore
import Foundation

/// The model as it stands after a tool changed it, for that tool's answer: where its parts are and what is wrong.
@MainActor
struct Standing {
    /// Parts one answer lists; the rest the model reads with `scene`.
    static let listedAtMost = 40

    let box: ToolBox
    let report: SceneReport?
    /// Why the parts could not be measured; nil when they were.
    let warning: String?

    /// `verb` opens the warning: "built, but …".
    init(_ box: ToolBox, after verb: String) async {
        self.box = box
        var measured: SceneReport?
        var reason: String?
        do {
            measured = try await box.measuredScene()
            if measured == nil { reason = "\(verb), but measuring is not available here" }
        } catch let failure as ToolBox.Failure {
            reason = "\(verb), but \(failure.message)"
        } catch {
            reason = "\(verb), but could not measure: \(error)"
        }
        (report, warning) = (measured, reason)
    }

    /// One part as the tools tell it: measured where it can be, else what it is and under what.
    func row(_ id: ComponentID) -> [String: JSONValue] {
        if let row = report?.partRow(id) { return row }
        guard let component = box.store.graph.components[id] else { return ["id": .string(id.raw)] }
        var row: [String: JSONValue] = ["id": .string(id.raw), "kind": .string(component.kind), "name": .string(component.name)]
        if let parent = component.parent { row["parent"] = .string(parent.raw) }
        return row
    }

    /// Rows for the parts that still exist, at most `listedAtMost`; `extra` adds members to a row; the count left out.
    func rows(_ ids: [ComponentID], extra: (ComponentID) -> [String: JSONValue] = { _ in [:] }) -> (rows: [JSONValue], leftOut: Int) {
        let present = ids.filter { box.store.graph.components[$0] != nil }
        let rows = present.prefix(Self.listedAtMost).map { id in
            JSONValue.object(row(id).merging(extra(id)) { _, new in new })
        }
        return (rows, present.count - rows.count)
    }

    /// Adds what is wrong with the model, or the reason it could not be told.
    func add(to answer: inout [String: JSONValue]) {
        if let report { answer["problems"] = .array(report.problemList) }
        if let warning { answer["warning"] = .string(warning) }
    }
}
