import Foundation
import Testing

@testable import CrucibleCAD

/// A mate as a model writes it, and what is said when it is written wrong; none of it needs FreeCAD.
@Suite struct CADMateReaderTests {
    private func read(_ json: String) throws -> CADMate {
        let object = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        return try CADMateReader.mate(from: object, path: "mates[0]")
    }

    private func said(_ json: String) -> String? {
        do {
            _ = try read(json)
            return nil
        } catch {
            return "\(error)"
        }
    }

    @Test func readsThePinInTheHole() throws {
        let concentric = try read(#"{"kind": "concentric", "a": {"part": "block", "axis": "z", "near": [20, 10, 0]}, "b": {"part": "pin", "axis": "z", "radius": 3}}"#)
        #expect(concentric == CADMate(.concentric, .init(part: "block", axis: "z", near: [20, 10, 0]), .init(part: "pin", axis: "z", radius: 3)))

        let level = try read(#"{"kind": "coincident", "a": {"part": "block", "face": "bottom"}, "b": {"part": "pin", "face": "bottom"}, "flush": true}"#)
        #expect(level == CADMate(.coincident, .init(part: "block", face: "bottom"), .init(part: "pin", face: "bottom"), flush: true))

        let gap = try read(#"{"kind": "distance", "a": {"part": "block", "face": "top"}, "b": {"part": "cap", "face": "bottom"}, "value": 3}"#)
        #expect(gap == CADMate(.distance, .init(part: "block", face: "top"), .init(part: "cap", face: "bottom"), value: 3))

        let held = try read(#"{"kind": "fixed", "a": {"part": "plate"}, "b": {"part": "cap"}}"#)
        #expect(held == CADMate(.fixed, .init(part: "plate"), .init(part: "cap")))
    }

    @Test func namesWhatIsWrong() {
        let top = #"{"part": "block", "face": "top"}"#
        #expect(said(#"{"kind": "glue", "a": \#(top), "b": \#(top)}"#) == "mates[0].kind must be one of fixed, coincident, concentric, distance, angle")
        #expect(said(#"{"kind": "coincident", "from": 1, "a": \#(top), "b": \#(top)}"#) == "mates[0].from is no member of a mate; the members are kind, a, b, value, flush")
        #expect(
            said(#"{"kind": "coincident", "a": \#(top)}"#)
                == "mates[0].b is required: an end like {\"part\": \"block\", \"face\": \"top\"} or {\"part\": \"pin\", \"axis\": \"z\"}")
        #expect(said(#"{"kind": "coincident", "a": {"face": "top"}, "b": \#(top)}"#) == "mates[0].a.part is required: the id of a part of the assembly")
        #expect(
            said(#"{"kind": "coincident", "a": {"part": "block", "side": "top"}, "b": \#(top)}"#)
                == "mates[0].a.side is no member of an end; the members are part, face, axis, near, radius")
        #expect(said(#"{"kind": "distance", "a": \#(top), "b": {"part": "cap", "face": "bottom"}, "value": "3 mm"}"#) == "mates[0].value must be a number")
        #expect(said(#"{"kind": "coincident", "a": \#(top), "b": {"part": "cap", "face": "bottom"}, "flush": "yes"}"#) == "mates[0].flush must be true or false")
        #expect(said(#"{"kind": "concentric", "a": {"part": "block", "axis": "z", "near": "middle"}, "b": {"part": "pin", "axis": "z"}}"#) == "mates[0].a.near must be a list of numbers, a point [x, y, z] in mm")
    }

    @Test func aMateTheSolverWouldRefuseIsNamedHere() {
        #expect(
            said(#"{"kind": "distance", "a": {"part": "block", "face": "top"}, "b": {"part": "cap", "face": "bottom"}}"#)
                == "mates[0]: distance needs its value in mm")
        #expect(
            said(#"{"kind": "coincident", "a": {"part": "block", "face": "top"}, "b": {"part": "block", "face": "bottom"}}"#)
                == "mates[0]: coincident joins block to itself; name two parts")
    }
}
