import Foundation
import Testing

@testable import CrucibleCAD

@Suite struct CADMateTests {
    private func mate(_ json: String) throws -> CADMate {
        try JSONDecoder().decode(CADMate.self, from: Data(json.utf8))
    }

    @Test func aMateReadsFromTheTextTheChatWrites() throws {
        let read = try mate(#"{"kind": "concentric", "a": {"part": "block", "axis": "z", "near": [20, 10, 0]}, "b": {"part": "pin", "axis": "z"}}"#)
        #expect(read == CADMate(.concentric, .init(part: "block", axis: "z", near: [20, 10, 0]), .init(part: "pin", axis: "z")))
        #expect(read.problem() == nil)
        let again = try JSONDecoder().decode(CADMate.self, from: JSONEncoder().encode(read))
        #expect(again == read)
    }

    @Test func mistakesAreNamedBeforeAnySolverIsAsked() throws {
        func problem(_ json: String) throws -> String? { try mate(json).problem() }
        #expect(try problem(#"{"kind": "concentric", "a": {"part": "p", "axis": "z"}, "b": {"part": "p", "axis": "z"}}"#) == "concentric joins p to itself; name two parts")
        #expect(try problem(#"{"kind": "concentric", "a": {"part": "p", "face": "top"}, "b": {"part": "q", "axis": "z"}}"#) == "a: a concentric mate holds on an axis, like {\"axis\": \"z\"}")
        #expect(try problem(#"{"kind": "coincident", "a": {"part": "p", "face": "up"}, "b": {"part": "q", "face": "top"}}"#)?.hasPrefix("a: face must be one of top, bottom") == true)
        #expect(try problem(#"{"kind": "coincident", "a": {"part": "p", "face": "top"}, "b": {"part": "q", "axis": "z"}}"#) == "b: coincident holds on a flat face, like {\"face\": \"top\"}")
        #expect(try problem(#"{"kind": "distance", "a": {"part": "p", "face": "top"}, "b": {"part": "q", "face": "bottom"}}"#) == "distance needs its value in mm")
        #expect(try problem(#"{"kind": "angle", "a": {"part": "p", "face": "top"}, "b": {"part": "q", "face": "bottom"}, "value": 30, "flush": true}"#) == "angle takes no flush")
        #expect(try problem(#"{"kind": "coincident", "a": {"part": "p", "face": "top"}, "b": {"part": "q", "face": "bottom"}, "value": 2}"#) == "coincident takes no value; use distance to leave a gap")
        #expect(try problem(#"{"kind": "fixed", "a": {"part": "p", "face": "top"}, "b": {"part": "q"}}"#)?.hasPrefix("a: a fixed mate holds the parts as they are now") == true)
        #expect(try problem(#"{"kind": "concentric", "a": {"part": "p", "axis": "z", "near": [1, 2]}, "b": {"part": "q", "axis": "z"}}"#) == "a: near must be a point [x, y, z] in mm")
        #expect(try problem(#"{"kind": "fixed", "a": {"part": "p"}, "b": {"part": "q"}}"#) == nil)
    }
}
