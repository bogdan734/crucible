import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

/// `drone_fly`: a drone of the project flown in the chat — a quadcopter's hover against its sheet and its mission, a wing's
/// heading, speed and height.
@MainActor @Suite(.serialized) struct DroneFlyToolTests {
    private let store = ProjectStore(registry: FlowKinds.registry)

    private func call(_ name: String, _ arguments: JSONValue) async -> JSONValue {
        let tools = ToolBox(store: store, presets: ShapePresets.all, library: nil, runner: nil)
        return await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID()).result
    }

    private func number(_ value: JSONValue?) -> Double { value?.number ?? .nan }

    private func numbers(_ value: JSONValue?) -> [Double] {
        guard case .array(let items)? = value else { return [] }
        return items.compactMap(\.number)
    }

    @Test func aQuadcopterIsToldHowLongItHoversAgainstItsSheet() async {
        // The IRIS+ by its sheet, 1282 g and up to 22 minutes: it hovers 23.7 to 85 % of its battery. The five-inch one, by DJI
        // FPV's sheet, 16 minutes: it hovers 21, and says why it is longer.
        #expect(await call("drone_fly", [:])["error"]?.string == "there is no drone: add one with add_component kind drone (model camera_quad, fpv_quad or trainer)")
        _ = await call("add_component", ["kind": "drone", "name": "IRIS+"])
        let iris = await call("drone_fly", [:])
        #expect(iris["model"] == "camera_quad" && iris["massKg"] == 1.282 && iris["sheetMinutes"] == 22 && abs(number(iris["hoverMinutes"]) - 23.7) < 0.1, "\(iris)")
        #expect(iris["legsDone"] == nil && iris["trust"]?.string?.hasPrefix("Hovers within 8 % of the IRIS+'s sheet") == true)
        _ = await call("add_component", ["kind": "drone", "name": "FPV", "values": ["model": "fpv_quad"]])
        let fpv = try? #require(store.graph.components.values.first { $0.name == "FPV" })
        let five = await call("drone_fly", ["drone": .string(fpv?.id.raw ?? "")])
        #expect(five["model"] == "fpv_quad" && five["sheetMinutes"] == 16 && abs(number(five["hoverMinutes"]) - 21) < 0.1, "\(five)")
        #expect(five["trust"]?.string?.hasPrefix("Hovers about 31 % longer than DJI's sheet says") == true)
    }

    @Test func aMissionIsFlownLegByLegAndLandsWhereItTookOff() async {
        // Up to 5 m, 10 m east, a hold, home at 5 m and down: four legs done in order, landed within a metre of where it took
        // off, a sliver of its battery drawn.
        _ = await call("add_component", ["kind": "drone", "name": "IRIS+"])
        let flown = await call("drone_fly", ["mission": "goto 0 0 5; goto 10 0 5; hold 2; home 5; land", "seconds": 90])
        let done = numbers(flown["legsDone"])
        #expect(done.count == 5 && zip(done, done.dropFirst()).allSatisfy { $0 < $1 } && done[2] - done[1] >= 2 && flown["legs"] == 5, "\(flown)")
        #expect(number(flown["landed"]?["fromStartM"]) < 1 && number(flown["drawnShare"]) > 0.001 && number(flown["drawnShare"]) < 0.1, "\(flown)")
        #expect(flown["trust"]?.string?.contains("Flown by its own instruments") == true)
        // Holding at 5 m in a wind of 8 m/s, its gusts move it elsewhere than the steady wind alone does.
        let hold: JSONValue = ["mission": "goto 0 0 5; hold 10", "seconds": 20, "windMs": 8]
        var gusty = hold
        if case .object(var members) = gusty { members["gusts"] = true; gusty = .object(members) }
        let (steady, gusted) = (await call("drone_fly", hold), await call("drone_fly", gusty))
        #expect(steady["at"] != nil && steady["at"] != gusted["at"] && gusted["error"] == nil, "\(steady) \(gusted)")
    }

    @Test func theWindBlowsFromWhereItIsSaidToBlowFrom() {
        // From the east, towards the west: along −x in a quadcopter's world (x east), along −y in a wing's (y east); from the
        // north, towards the south.
        let quadEast = ToolBox.wind(5, from: 90, northFirst: false), wingEast = ToolBox.wind(5, from: 90, northFirst: true), quadNorth = ToolBox.wind(5, from: 0, northFirst: false)
        #expect(abs(quadEast.x + 5) < 1e-12 && abs(quadEast.y) < 1e-12 && abs(wingEast.y + 5) < 1e-12 && abs(wingEast.x) < 1e-12)
        #expect(abs(quadNorth.y + 5) < 1e-12 && abs(quadNorth.x) < 1e-12 && quadNorth.z == 0)
    }

    @Test func aWingFliesTheHeadingSpeedAndHeightAsked() async {
        // The trainer asked east at 15 m/s and 50 m: within a degree, a metre and a half and half a metre a second after 20 s;
        // its stall speed √(2W / ρSC_Lmax) is 8.27 m/s. Into a wind of 5 m/s from the east it makes 10 m/s over the ground.
        _ = await call("add_component", ["kind": "drone", "name": "Крыло", "values": ["model": "trainer"]])
        let east = await call("drone_fly", ["heading": 90, "speedMs": 15, "heightM": 50, "seconds": 20])
        #expect(abs(number(east["headingDeg"]) - 90) < 1 && abs(number(east["at"]?["heightM"]) - 50) < 1.5 && abs(number(east["airspeedMs"]) - 15) < 0.5, "\(east)")
        #expect(abs(number(east["stallMs"]) - 8.27) < 0.01 && number(east["cruiseMinutes"]) > 10 && number(east["drawnAh"]) > 0, "\(east)")
        // It starts at the height asked for, already flying there: five seconds on at 120 m it is still at 120.
        let high = await call("drone_fly", ["heightM": 120, "seconds": 5])
        #expect(abs(number(high["at"]?["heightM"]) - 120) < 1.5 && abs(number(high["at"]?["northM"]) - 75) < 2, "\(high)")
        let into = await call("drone_fly", ["heading": 90, "seconds": 30, "windMs": 5, "windFromDeg": 90])
        #expect(abs(number(into["groundSpeedMs"]) - 10) < 0.5 && abs(number(into["airspeedMs"]) - 15) < 0.5, "\(into)")
    }

    @Test func whatCannotBeFlownIsSaidPlainly() async {
        _ = await call("add_component", ["kind": "drone", "name": "IRIS+"])
        #expect(await call("drone_fly", ["mission": "goto 1 2"])["error"]?.string == "a leg is \"goto x y z\", \"hold s\", \"home h\" (h above 0) or \"land\", not \"goto 1 2\"")
        #expect(await call("drone_fly", ["mission": "goto 1 2 -3"])["error"]?.string == "\"goto 1 2 -3\": z is the height above the ground, 0 or more")
        #expect(await call("drone_fly", ["mission": " ; "])["error"]?.string == "a mission is legs parted by \";\": goto x y z, hold s, home h, land")
        #expect(await call("drone_fly", ["heading": 90])["error"]?.string == "a quadcopter flies a mission: heading, speedMs and heightM are a wing's")
        #expect(await call("drone_fly", ["mission": "land", "gusts": true])["error"]?.string == "gusts are as strong as the wind: give windMs")
        #expect(await call("drone_fly", ["seconds": 601])["error"]?.string == "seconds is how long to fly, above 0 and 600 at most")
        _ = await call("add_component", ["kind": "circuit", "name": "Схема"])
        let circuit = store.graph.components.values.first { $0.kind == "circuit" }?.id.raw ?? ""
        #expect(await call("drone_fly", ["drone": .string(circuit)])["error"]?.string == "\(circuit) is no drone")
        _ = await call("add_component", ["kind": "drone", "name": "Крыло", "values": ["model": "trainer"]])
        let wing = try? #require(store.graph.components.values.first { $0.name == "Крыло" })
        let id = JSONValue.string(wing?.id.raw ?? "")
        #expect(await call("drone_fly", ["drone": id, "mission": "land"])["error"]?.string == "a wing flies heading, speedMs and heightM: mission and gusts are a quadcopter's")
        let slow = await call("drone_fly", ["drone": id, "speedMs": 8])["error"]?.string
        #expect(slow == "speedMs is the wing's airspeed, from 1.1 times its stall speed, 9.099 m/s, to 30, where its propeller's map ends", "\(slow ?? "")")
        #expect(await call("drone_fly", ["drone": id, "heightM": 5])["error"]?.string == "heightM is the wing's height, from 20 m to 3000 (it has no ground to meet)")
    }
}
