import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

private let engineIsThere = CADEngine.isAvailable()

/// `cad_print` builds a CAD part with FreeCAD and reads its mesh the way a printer's slicer would: how thin its walls are and where it
/// hangs out over nothing. The tests that build wait for `vendor/FreeCAD.app`.
@MainActor @Suite(.serialized) struct CADPrintToolTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let builder = CADPartBuilder()
    private let tools: ToolBox

    init() throws {
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .user)
        tools = ToolBox(store: store, presets: [], library: nil, runner: nil, scene: try SceneProbe(), cad: builder)
    }

    private func call(_ arguments: JSONValue) async -> ToolOutcome {
        await tools.call(ToolCall(id: "call", name: "cad_print", arguments: arguments), turn: UUID())
    }

    private func build(_ part: JSONValue) async {
        let outcome = await tools.call(ToolCall(id: "call", name: "cad_build", arguments: ["parts": [part]]), turn: UUID())
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
    }

    /// An open box 40 × 30 × 20 mm with walls of 1.5 mm: a block with the pocket cut from its top face.
    private func buildTheTray() async {
        await build([
            "id": "tray", "name": "Tray",
            "features": [
                ["kind": "box", "id": "block", "size": [40, 30, 20]],
                ["kind": "shell", "id": "cup", "base": "block", "distance": 1.5, "faces": ["top"]],
            ],
        ])
    }

    @Test(.enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) func aTrayHasWallsAndNothingHangsOverWhenItStandsOnItsBottom() async throws {
        await buildTheTray()
        let before = store.graph
        let outcome = await call(["part": "tray"])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        let thinnest = outcome.result["thinnestWall"]?["mm"]?.number ?? 0
        #expect(abs(thinnest - 1.5) < 0.05, "1.5 mm walls, read off a mesh within 0.05 mm of the solid: \(outcome.result)")
        #expect(outcome.result["thinWalls"]?["areaMm2"]?.number == 0, "1.5 mm is above the 1.2 mm limit: \(outcome.result)")
        #expect(outcome.result["thinWalls"]?["limitMm"]?.number == 1.2)
        #expect(outcome.result["overhang"]?["up"]?.string == "+z")
        #expect(outcome.result["overhang"]?["limitDegrees"]?.number == 45)
        #expect(outcome.result["overhang"]?["areaMm2"]?.number == 0, "the open side is up and the floor is on the bed: \(outcome.result)")
        #expect(outcome.result["verdict"]?.string?.hasPrefix("prints as it is") == true, "\(outcome.result["verdict"] ?? "")")
        #expect(store.graph == before, "the model is not changed")
        await builder.stop()
    }

    @Test(.enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) func theWallLimitIsTheUsersAndTheThinWallsAreCounted() async throws {
        await buildTheTray()
        let outcome = await call(["part": "tray", "minWall": 2])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(outcome.result["thinWalls"]?["limitMm"]?.number == 2)
        let area = outcome.result["thinWalls"]?["areaMm2"]?.number ?? 0
        // The walls are 1.5 mm all round: every face of the tray stands on a wall under 2 mm but the 201 mm² rim of the open top,
        // which stands on the 20 mm of the wall below it.
        let surface = outcome.result["surfaceMm2"]?.number ?? 0
        #expect(area > 0.9 * surface, "nearly the whole surface is on thin walls: \(area) of \(surface)")
        #expect(outcome.result["verdict"]?.string?.hasPrefix("thin walls") == true, "\(outcome.result["verdict"] ?? "")")
        await builder.stop()
    }

    @Test(.enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) func aTrayUpsideDownHangsItsFloorOverNothingAndTheAnswerSaysWhichWayIsBest() async throws {
        await buildTheTray()
        let outcome = await call(["part": "tray", "up": "-z"])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(outcome.result["overhang"]?["up"]?.string == "-z")
        // Open side down: the floor is a ceiling over the cavity, 37 × 27 mm.
        let area = outcome.result["overhang"]?["areaMm2"]?.number ?? 0
        #expect(abs(area - 37 * 27) < 15, "the floor is a roof over the open cavity: \(area) mm²")
        #expect(outcome.result["bestUp"]?.string == "+z", "\(outcome.result)")
        let ways = outcome.result["ways"]
        guard case .array(let list)? = ways else {
            Issue.record("ways is not a list: \(ways.map { "\($0)" } ?? "nil")")
            return
        }
        #expect(list.count == 6)
        #expect(list.first?["up"]?.string == "+z" && list.first?["overhangMm2"]?.number == 0, "the best way first: \(list)")
        #expect(outcome.result["verdict"]?.string?.contains("+z up") == true, "the verdict names the better way: \(outcome.result["verdict"] ?? "")")
        await builder.stop()
    }

    @Test(.enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) func aRoundBarIsAsThickAsItsDiameter() async throws {
        await build(["id": "bar", "name": "Bar", "features": [["kind": "cylinder", "id": "bar", "radius": 5, "height": 30]]])
        let outcome = await call(["part": "bar"])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        let thinnest = outcome.result["thinnestWall"]?["mm"]?.number ?? 0
        #expect(abs(thinnest - 10) < 0.2, "a solid bar of 10 mm: \(outcome.result)")
        await builder.stop()
    }

    @Test func wrongArgumentsAreNamedBeforeTheEngineWorks() async throws {
        func message(_ arguments: JSONValue) async -> String { await call(arguments).result["error"]?.string ?? "" }
        #expect(await message(["part": "tunnel", "minWall": "thin"]).contains("minWall"))
        #expect(await message(["part": "tunnel", "minWall": 0]).contains("minWall"))
        #expect(await message(["part": "tunnel", "minWall": -1]).contains("minWall"))
        #expect(await message(["part": "tunnel", "overhangAngle": 0]).contains("overhangAngle"))
        #expect(await message(["part": "tunnel", "overhangAngle": 90]).contains("overhangAngle"))
        #expect(await message(["part": "tunnel", "up": "sideways"]).contains("+z"), "the answer lists the ways up")
        #expect(await message(["part": "tunnel"]).contains("wind_tunnel"), "only a CAD part is checked")
    }
}
