import Foundation
import Testing

@testable import CrucibleCAD

@Suite struct CADFeatureReaderTests {
    private func object(_ json: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    private func read(_ json: String) throws -> CADFeature {
        try CADFeatureReader.feature(from: try object(json), path: "f")
    }

    /// What the reader says is wrong with a feature; nil when it reads it.
    private func problem(_ json: String) throws -> String? {
        let given = try object(json)
        do {
            _ = try CADFeatureReader.feature(from: given, path: "f")
            return nil
        } catch let failure as CADFeatureReader.Failure {
            return failure.description
        }
    }

    @Test func aShortRectangleIsADimensionedSketch() throws {
        let step = try read(#"{"kind": "pad", "id": "base", "distance": 5, "sketch": {"rect": [80, "h"], "at": [5, 6], "plane": "xz", "offset": 2}}"#)
        let sketch = try #require(step.sketch)
        #expect(sketch.plane == .xz && sketch.offset == 2 && sketch.elements.count == 4)
        #expect(sketch.constraints.contains { $0.kind == .distance && $0.value == 80 })
        #expect(sketch.constraints.contains { $0.kind == .distance && $0.value == "h" })
        #expect(sketch.constraints.contains { $0.kind == .distanceX && $0.value == 5 } && sketch.constraints.contains { $0.kind == .distanceY && $0.value == 6 })
        let atTheOrigin = try #require(try read(#"{"kind": "pad", "id": "b", "distance": 1, "sketch": {"rect": [2, 3]}}"#).sketch)
        #expect(atTheOrigin.constraints.contains { $0.kind == .coincident && $0.second?.element == -1 })
    }

    @Test func aShortCircleTakesARadiusOrADiameter() throws {
        let radius = try #require(try read(#"{"kind": "pocket", "id": "p", "base": "b", "distance": 5, "sketch": {"circle": 3, "at": [10, 20]}}"#).sketch)
        #expect(radius.constraints.contains { $0.kind == .radius && $0.value == 3 })
        #expect(radius.constraints.contains { $0.kind == .distanceX && $0.value == 10 } && radius.constraints.contains { $0.kind == .distanceY && $0.value == 20 })
        let diameter = try #require(try read(#"{"kind": "pocket", "id": "p", "base": "b", "distance": 5, "sketch": {"diameter": 6}}"#).sketch)
        #expect(diameter.constraints.contains { $0.kind == .radius && $0.value == 3 })
        let formula = try #require(try read(#"{"kind": "pocket", "id": "p", "base": "b", "distance": 5, "sketch": {"diameter": "d"}}"#).sketch)
        #expect(formula.constraints.contains { $0.kind == .radius && $0.value == "(d) / 2" })
    }

    @Test func aSlotIsALengthAWidthAndAPlace() throws {
        let step = try read(#"{"kind": "pad", "id": "s", "distance": 4, "sketch": {"slot": [30, "w"], "at": [5, 2], "plane": "xz", "offset": 1}}"#)
        let sketch = try #require(step.sketch)
        #expect(sketch == .slot(length: 30, width: "w", at: [5, 2], plane: .xz, offset: 1))
        #expect(sketch.elements.map(\.kind) == [.line, .arc, .line, .arc], "two flat sides and two round ends")
        let around = #"{"kind": "pad", "id": "s", "distance": 4, "sketch": {"slot": "#
        #expect(try problem(around + #"[30]}}"#) == "f.sketch.slot must be [length, width]")
        #expect(try problem(around + #"[10, 10]}}"#) == "f.sketch.slot: the length must be more than the width; a slot as long as it is wide is a circle")
        #expect(try problem(around + #"[30, 0]}}"#) == "f.sketch.slot: the width must be above 0")
        #expect(try read(#"{"kind": "loft", "id": "l", "sections": [{"slot": [20, 8]}, {"slot": [10, 4], "offset": 10}]}"#).sections?.count == 2)
    }

    @Test func aRectangleMayHaveRoundCorners() throws {
        let step = try read(#"{"kind": "pad", "id": "r", "distance": 4, "sketch": {"rect": [60, "h"], "round": 6, "at": [5, 2], "plane": "xz", "offset": 1}}"#)
        let sketch = try #require(step.sketch)
        #expect(sketch == .roundedRectangle(width: 60, height: "h", radius: 6, at: [5, 2], plane: .xz, offset: 1))
        #expect(sketch.elements.map(\.kind) == [.line, .arc, .line, .arc, .line, .arc, .line, .arc], "four flat sides and four round corners")
        let around = #"{"kind": "pad", "id": "r", "distance": 4, "sketch": {"rect": [60, 40], "round": "#
        #expect(try problem(around + #"0}}"#) == "f.sketch.round: the radius must be above 0")
        #expect(try problem(around + #"20}}"#) == "f.sketch.round: the radius must be less than half of the smaller side; a round of half the side is a slot or a circle")
        #expect(try problem(around + #"[3]}}"#)?.hasPrefix("f.sketch.round: a number or a formula text was expected here") == true)
        #expect(try problem(#"{"kind": "pad", "id": "r", "distance": 4, "sketch": {"circle": 5, "round": 1}}"#) == "f.sketch.round goes with rect only")
        #expect(try read(#"{"kind": "loft", "id": "l", "sections": [{"rect": [20, 20], "round": 3}, {"rect": [10, 10], "round": 2, "offset": 10}]}"#).sections?.count == 2)
    }

    @Test func aSketchWrittenOutMayHaveArcsAndEachHasItsThreePoints() throws {
        let arc = try #require(try read(#"{"kind": "pad", "id": "p", "distance": 2, "sketch": {"elements": [{"kind": "arc", "points": [[0, 0], [10, 0], [0, 10]]}]}}"#).sketch)
        #expect(arc.elements == [.arc(center: [0, 0], start: [10, 0], end: [0, 10])])
        #expect(
            try problem(#"{"kind": "pad", "id": "p", "distance": 2, "sketch": {"elements": [{"kind": "arc", "points": [[0, 0], [10, 0]]}]}}"#)
                == "f.sketch.elements[0]: an arc has three points [x, y]: its centre, its start and its end")
        #expect(
            try problem(#"{"kind": "loft", "id": "l", "sections": [{"circle": 3}, {"elements": [{"kind": "arc", "points": [[0, 0]]}], "offset": 5}]}"#)
                == "f.sections[1].elements[0]: an arc has three points [x, y]: its centre, its start and its end")
    }

    @Test func aPolygonFixesEachOfItsPoints() throws {
        let sketch = try #require(try read(#"{"kind": "pad", "id": "p", "distance": 2, "sketch": {"polygon": [[0, 0], [30, 0], [30, 10], [10, "w"]]}}"#).sketch)
        #expect(sketch.elements.count == 4 && sketch.constraints.filter { $0.kind == .coincident }.count == 4)
        let xs = sketch.constraints.filter { $0.kind == .distanceX }.map(\.value)
        #expect(xs == [0, 30, 30, 10])
        #expect(sketch.constraints.filter { $0.kind == .distanceY }.map(\.value) == [0, 0, 10, "w"])
    }

    @Test func aCylinderMayGiveItsDiameter() throws {
        #expect(try read(#"{"kind": "cylinder", "id": "c", "diameter": 10, "height": 20}"#).radius == 5)
        #expect(try read(#"{"kind": "cylinder", "id": "c", "diameter": "d", "height": 20}"#).radius == "(d) / 2")
    }

    @Test func aSphereTakesARadiusOrADiameterAndAPlaceForItsCentre() throws {
        let ball = try read(#"{"kind": "sphere", "id": "s", "radius": 5, "at": [1, 2, 3]}"#)
        #expect(ball.kind == .sphere && ball.radius == 5 && ball.at == [1, 2, 3])
        #expect(try read(#"{"kind": "sphere", "id": "s", "diameter": 10}"#).radius == 5)
        #expect(try read(#"{"kind": "sphere", "id": "s", "diameter": "d"}"#).radius == "(d) / 2")
        #expect(try problem(#"{"kind": "sphere", "id": "s"}"#) == "f.radius is required for a sphere")
        #expect(try problem(#"{"kind": "sphere", "id": "s", "radius": 5, "at": [1, 2]}"#) == "f.at must be three lengths [x, y, z]")
        #expect(try problem(#"{"kind": "sphere", "id": "s", "radius": 5, "diameter": 10}"#)?.contains("not beside radius") == true)
    }

    @Test func aGearTakesAModuleATeethCountAThicknessAndAnOptionalBore() throws {
        let gear = try read(#"{"kind": "gear", "id": "g", "module": 2, "count": 20, "height": 10}"#)
        #expect(gear.kind == .gear && gear.module == 2 && gear.count == 20 && gear.height == 10 && gear.radius == nil && gear.angle == nil)
        let bored = try read(#"{"kind": "gear", "id": "g", "module": "m", "count": "z", "height": 10, "diameter": 8, "angle": 25, "at": [1, 2, 3]}"#)
        #expect(bored.module == "m" && bored.count == "z" && bored.radius == 4 && bored.angle == 25 && bored.at == [1, 2, 3])
        for missing in ["module", "count", "height"] {
            let members = ["module": "2", "count": "20", "height": "10"].filter { $0.key != missing }
            let text = members.map { "\"\($0.key)\": \($0.value)" }.joined(separator: ", ")
            #expect(try problem("{\"kind\": \"gear\", \"id\": \"g\", \(text)}") == "f.\(missing) is required for a gear", "\(missing)")
        }
        #expect(try problem(#"{"kind": "cylinder", "id": "c", "radius": 5, "height": 2, "module": 2}"#) == "f.module belongs to a gear, not a cylinder")
    }

    @Test func aSpringTakesAnOuterRadiusAWireAHeightAndTurns() throws {
        let spring = try read(#"{"kind": "spring", "id": "s", "radius": 10, "wire": 2, "height": 40, "turns": 6}"#)
        #expect(spring.kind == .spring && spring.radius == 10 && spring.wire == 2 && spring.height == 40 && spring.turns == 6 && spring.at == nil)
        let wide = try read(#"{"kind": "spring", "id": "s", "diameter": "d", "wire": "w", "height": 40, "turns": 5.5, "at": [1, 2, 3]}"#)
        #expect(wide.radius == "(d) / 2" && wide.wire == "w" && wide.turns == 5.5 && wide.at == [1, 2, 3])
        for missing in ["radius", "wire", "height", "turns"] {
            let members = ["radius": "10", "wire": "2", "height": "40", "turns": "6"].filter { $0.key != missing }
            let text = members.map { "\"\($0.key)\": \($0.value)" }.joined(separator: ", ")
            #expect(try problem("{\"kind\": \"spring\", \"id\": \"s\", \(text)}") == "f.\(missing) is required for a spring", "\(missing)")
        }
        #expect(try problem(#"{"kind": "cylinder", "id": "c", "radius": 5, "height": 2, "wire": 1}"#) == "f.wire and f.turns belong to a spring, not a cylinder")
        #expect(try problem(#"{"kind": "box", "id": "b", "size": [1, 2, 3], "turns": 4}"#) == "f.wire and f.turns belong to a spring, not a box")
    }

    @Test func aTextTakesItsWordsALetterHeightAThicknessAndAPlace() throws {
        let word = try read(#"{"kind": "text", "id": "t", "text": "Hi", "capHeight": 8, "height": 1}"#)
        #expect(word.kind == .text && word.text == "Hi" && word.capHeight == 8 && word.height == 1 && word.at == nil && word.centered == nil)
        let placed = try read(#"{"kind": "text", "id": "t", "text": "Привіт", "capHeight": "k", "height": 1, "at": [1, 2, 3], "centered": true}"#)
        #expect(placed.text == "Привіт" && placed.capHeight == "k" && placed.at == [1, 2, 3] && placed.centered == true)
        for missing in ["text", "capHeight", "height"] {
            let members = ["text": "\"Hi\"", "capHeight": "8", "height": "1"].filter { $0.key != missing }
            let text = members.map { "\"\($0.key)\": \($0.value)" }.joined(separator: ", ")
            #expect(try problem("{\"kind\": \"text\", \"id\": \"t\", \(text)}") == "f.\(missing) is required for a text", "\(missing)")
        }
        #expect(try problem(#"{"kind": "box", "id": "b", "size": [1, 2, 3], "capHeight": 4}"#) == "f.text, f.capHeight and f.centered belong to a text step, not a box")
        #expect(try problem(#"{"kind": "text", "id": "t", "text": "  ", "capHeight": 8, "height": 1}"#) == "f.text must be the words to draw, on one line")
        #expect(try problem(#"{"kind": "text", "id": "t", "text": 5, "capHeight": 8, "height": 1}"#) == "f.text must be the words to draw, on one line")
        #expect(try problem(#"{"kind": "text", "id": "t", "text": "a\nb", "capHeight": 8, "height": 1}"#) == "f.text is one line: make a text step for each line")
        #expect(try problem(#"{"kind": "text", "id": "t", "text": "Hi", "capHeight": 8, "height": 1, "centered": "yes"}"#) == "f.centered must be true or false")
    }

    @Test func aBoltANutAndAWasherTakeAThreadAndTheBoltALength() throws {
        let bolt = try read(#"{"kind": "bolt", "id": "b", "thread": "M8", "length": 30, "at": [1, 2, 3]}"#)
        #expect(bolt.kind == .bolt && bolt.thread == "M8" && bolt.length == 30 && bolt.at == [1, 2, 3])
        #expect(try read(#"{"kind": "nut", "id": "n", "thread": "M10"}"#).thread == "M10")
        #expect(try read(#"{"kind": "washer", "id": "w", "thread": "M6", "at": [0, 0, 5]}"#).kind == .washer)
        #expect(try problem(#"{"kind": "bolt", "id": "b", "length": 30}"#) == "f.thread is required for a bolt")
        #expect(try problem(#"{"kind": "bolt", "id": "b", "thread": "M8"}"#) == "f.length is required for a bolt")
        #expect(try problem(#"{"kind": "nut", "id": "n", "thread": "M8", "length": 6}"#) == "f.length belongs to a bolt or a key, not a nut")
        #expect(try problem(#"{"kind": "box", "id": "b", "size": [1, 2, 3], "thread": "M8"}"#) == "f.thread belongs to a bolt, a nut, a washer or a hole, not a box")
        #expect(try problem(#"{"kind": "nut", "id": "n", "thread": ""}"#) == "f.thread must be the size of the thread, like \"M8\"")
        #expect(try problem(#"{"kind": "nut", "id": "n", "thread": 8}"#) == "f.thread must be the size of the thread, like \"M8\"")
    }

    @Test func aBoltMayAskForASocketHeadAndNothingElseHasAHead() throws {
        #expect(try read(#"{"kind": "bolt", "id": "b", "thread": "M8", "length": 30, "head": "socket"}"#).head == "socket")
        #expect(try read(#"{"kind": "bolt", "id": "b", "thread": "M8", "length": 30, "head": "hex"}"#).head == "hex")
        #expect(try read(#"{"kind": "bolt", "id": "b", "thread": "M8", "length": 30}"#).head == nil)
        #expect(try problem(#"{"kind": "bolt", "id": "b", "thread": "M8", "length": 30, "head": "round"}"#) == "f.head must be hex or socket")
        #expect(try problem(#"{"kind": "bolt", "id": "b", "thread": "M8", "length": 30, "head": 5}"#) == "f.head must be hex or socket")
        #expect(try problem(#"{"kind": "nut", "id": "n", "thread": "M8", "head": "socket"}"#) == "f.head belongs to a bolt, not a nut")
    }

    @Test func aKeyTakesTheShaftAndALengthAndABearingItsNumber() throws {
        let key = try read(#"{"kind": "key", "id": "k", "shaft": 20, "length": 30, "at": [1, 2, 3]}"#)
        #expect(key.kind == .key && key.shaft == 20 && key.length == 30 && key.at == [1, 2, 3])
        let bearing = try read(#"{"kind": "bearing", "id": "b", "designation": "6204", "at": [0, 0, 5]}"#)
        #expect(bearing.kind == .bearing && bearing.designation == "6204" && bearing.at == [0, 0, 5])
        #expect(try problem(#"{"kind": "key", "id": "k", "length": 30}"#) == "f.shaft is required for a key")
        #expect(try problem(#"{"kind": "key", "id": "k", "shaft": 20}"#) == "f.length is required for a key")
        #expect(try problem(#"{"kind": "bearing", "id": "b"}"#) == "f.designation is required for a bearing")
        #expect(try problem(#"{"kind": "bearing", "id": "b", "designation": ""}"#) == "f.designation must be the number of the bearing, like \"6204\"")
        #expect(try problem(#"{"kind": "bearing", "id": "b", "designation": 6204}"#) == "f.designation must be the number of the bearing, like \"6204\"")
        #expect(try problem(#"{"kind": "box", "id": "b", "size": [1, 2, 3], "shaft": 20}"#) == "f.shaft belongs to a key, not a box")
        #expect(try problem(#"{"kind": "box", "id": "b", "size": [1, 2, 3], "designation": "6204"}"#) == "f.designation belongs to a bearing, not a box")
    }

    @Test func aHoleTakesAThreadInPlaceOfARadiusAndAFitGoesWithTheThread() throws {
        let tapped = try read(#"{"kind": "hole", "id": "h", "base": "p", "at": [0, 0, 0], "axis": "z", "thread": "M6", "distance": -5}"#)
        #expect(tapped == CADFeature(kind: .hole, id: "h", at: [0, 0, 0], base: "p", distance: -5, axis: "z", thread: "M6"))
        let clear = try read(#"{"kind": "hole", "id": "h", "base": "p", "at": [0, 0, 0], "axis": "z", "thread": "M6", "fit": "medium", "distance": -5}"#)
        #expect(clear.thread == "M6" && clear.fit == "medium" && clear.radius == nil)
        let wide = #"{"kind": "hole", "id": "h", "base": "p", "at": [0, 0, 0], "axis": "z", "distance": -5, "#
        #expect(try problem(wide + #""thread": "M6", "radius": 3}"#) == "f.thread gives the size of a hole: leave out radius and diameter, or leave out the thread")
        #expect(try problem(wide + #""thread": "M6", "diameter": 6}"#) == "f.thread gives the size of a hole: leave out radius and diameter, or leave out the thread")
        #expect(try problem(wide + #""thread": ""}"#) == "f.thread must be the size of the thread, like \"M8\"")
        #expect(try problem(wide + #""fit": "medium", "radius": 3}"#) == "f.fit belongs to a hole that has a thread")
        #expect(try problem(wide + #""thread": "M6", "fit": 9}"#) == "f.fit must be text: tap, fine, medium or coarse")
        #expect(try problem(#"{"kind": "box", "id": "b", "size": [1, 2, 3], "fit": "medium"}"#) == "f.fit belongs to a hole that has a thread")
        // Without a thread the radius is still needed.
        #expect(try problem(#"{"kind": "hole", "id": "h", "base": "p", "at": [0, 0, 0], "axis": "z", "distance": -5}"#) == "f.radius is required for a hole")
    }

    @Test func aSketchWrittenOutMayLeaveOutItsDefaults() throws {
        let sketch = try #require(try read(#"{"kind": "pocket", "id": "p", "base": "b", "distance": 5, "sketch": {"elements": [{"kind": "circle", "points": [[1, 2]], "radius": 3}]}}"#).sketch)
        #expect(sketch.plane == .xy && sketch.offset == 0 && sketch.constraints.isEmpty && sketch.elements[0].construction == false)
    }

    @Test func anArrayIsReadWithItsCountAndItsStepOrItsAxis() throws {
        let row = try read(#"{"kind": "linear_array", "id": "row", "base": "hole", "count": 4, "step": [10, 0, "p"]}"#)
        #expect(row.kind == .linearArray && row.base == "hole" && row.count == 4 && row.step == [10, 0, "p"])
        let ring = try read(#"{"kind": "circular_array", "id": "ring", "base": "hole", "count": "n", "axis": "z", "at": [5, 5, 0], "angle": 180}"#)
        #expect(ring.kind == .circularArray && ring.count == "n" && ring.axis == "z" && ring.at == [5, 5, 0] && ring.angle == 180)
        #expect(try read(#"{"kind": "circular_array", "id": "r", "base": "h", "count": 3, "axis": "x"}"#).angle == nil, "a full circle is the default")
    }

    @Test func anArrayThatLacksSomethingIsNamed() throws {
        #expect(try problem(#"{"kind": "linear_array", "id": "r", "count": 3, "step": [1, 0, 0]}"#) == "f.base is required for a linear_array")
        #expect(try problem(#"{"kind": "linear_array", "id": "r", "base": "h", "step": [1, 0, 0]}"#) == "f.count is required for a linear_array")
        #expect(try problem(#"{"kind": "linear_array", "id": "r", "base": "h", "count": 3}"#) == "f.step is required for a linear_array")
        #expect(try problem(#"{"kind": "linear_array", "id": "r", "base": "h", "count": 3, "step": [1, 0]}"#) == "f.step must be three lengths [dx, dy, dz]")
        #expect(try problem(#"{"kind": "circular_array", "id": "r", "base": "h", "count": 3}"#) == "f.axis is required for a circular_array")
        #expect(try problem(#"{"kind": "circular_array", "id": "r", "base": "h", "count": 3, "axis": "q"}"#) == "f.axis must be x, y or z for a circular_array")
    }

    @Test func aShellIsReadWithItsWallAndTheFacesItLeavesOpen() throws {
        let cup = try read(#"{"kind": "shell", "id": "cup", "base": "can", "distance": "wall", "faces": ["top"]}"#)
        #expect(cup == .shell("cup", base: "can", distance: "wall", faces: ["top"]))
    }

    @Test func aShellThatLacksSomethingOrNamesNoFaceIsNamed() throws {
        #expect(try problem(#"{"kind": "shell", "id": "s", "distance": 2, "faces": ["top"]}"#) == "f.base is required for a shell")
        #expect(try problem(#"{"kind": "shell", "id": "s", "base": "b", "faces": ["top"]}"#) == "f.distance is required for a shell")
        #expect(try problem(#"{"kind": "shell", "id": "s", "base": "b", "distance": 2}"#) == "f.faces is required for a shell")
        #expect(try problem(#"{"kind": "shell", "id": "s", "base": "b", "distance": 2, "faces": []}"#) == "f.faces must name at least one face to leave open")
        let wrong = try problem(#"{"kind": "shell", "id": "s", "base": "b", "distance": 2, "faces": ["roof"]}"#)
        #expect(wrong?.hasPrefix("f.faces[0]: roof is no face; the faces are top, bottom, left, right, front, back") == true, "\(wrong ?? "read")")
        #expect(try problem(#"{"kind": "shell", "id": "s", "base": "b", "distance": 2, "faces": "top"}"#)?.hasPrefix("f.faces must be a list") == true)
    }

    @Test func aMirrorIsReadWithItsAxisAndItsPlane() throws {
        let whole = try read(#"{"kind": "mirror", "id": "whole", "base": "half", "axis": "x", "at": [5, 0, "w"]}"#)
        #expect(whole == .mirror("whole", base: "half", axis: "x", at: [5, 0, "w"]))
        #expect(try read(#"{"kind": "mirror", "id": "m", "base": "h", "axis": "z"}"#).at == nil, "the plane through the origin is the default")
        #expect(try problem(#"{"kind": "mirror", "id": "m", "axis": "x"}"#) == "f.base is required for a mirror")
        #expect(try problem(#"{"kind": "mirror", "id": "m", "base": "h"}"#) == "f.axis is required for a mirror")
        #expect(try problem(#"{"kind": "mirror", "id": "m", "base": "h", "axis": "q"}"#) == "f.axis must be x, y or z for a mirror")
    }

    @Test func aHoleIsReadWithItsMouthItsAxisItsSizeAndItsHead() throws {
        let plain = try read(#"{"kind": "hole", "id": "h", "base": "plate", "at": [20, 20, 10], "axis": "z", "diameter": 6, "distance": -10}"#)
        #expect(plain == .hole("h", base: "plate", at: [20, 20, 10], axis: "z", radius: 3, distance: -10))
        let bored = try read(#"{"kind": "hole", "id": "h", "base": "p", "at": [0, 0, "t"], "axis": "z", "radius": "r", "distance": -10, "headDiameter": "d", "height": 4}"#)
        #expect(bored == .hole("h", base: "p", at: [0, 0, "t"], axis: "z", radius: "r", distance: -10, headRadius: "(d) / 2", height: 4))
        let sunk = try read(#"{"kind": "hole", "id": "h", "base": "p", "at": [0, 0, 5], "axis": "z", "radius": 3, "distance": -10, "headRadius": 6, "angle": 90}"#)
        #expect(sunk.headRadius == 6 && sunk.angle == 90 && sunk.height == nil)
    }

    @Test func aHoleThatLacksSomethingOrHasAHeadItCannotHaveIsNamed() throws {
        #expect(try problem(#"{"kind": "hole", "id": "h", "at": [0, 0, 0], "axis": "z", "radius": 3, "distance": -5}"#) == "f.base is required for a hole")
        #expect(try problem(#"{"kind": "hole", "id": "h", "base": "p", "axis": "z", "radius": 3, "distance": -5}"#) == "f.at is required for a hole")
        #expect(try problem(#"{"kind": "hole", "id": "h", "base": "p", "at": [0, 0, 0], "radius": 3, "distance": -5}"#) == "f.axis is required for a hole")
        #expect(try problem(#"{"kind": "hole", "id": "h", "base": "p", "at": [0, 0, 0], "axis": "z", "distance": -5}"#) == "f.radius is required for a hole")
        #expect(try problem(#"{"kind": "hole", "id": "h", "base": "p", "at": [0, 0, 0], "axis": "z", "radius": 3}"#) == "f.distance is required for a hole")
        #expect(try problem(#"{"kind": "hole", "id": "h", "base": "p", "at": [0, 0, 0], "axis": "q", "radius": 3, "distance": -5}"#) == "f.axis must be x, y or z for a hole")
        let head = #""kind": "hole", "id": "h", "base": "p", "at": [0, 0, 0], "axis": "z", "radius": 3, "distance": -5"#
        #expect(try problem("{\(head), \"headRadius\": 6}") == "f.headRadius needs a height (a counterbore) or an angle (a countersink)")
        #expect(try problem("{\(head), \"headRadius\": 6, \"height\": 2, \"angle\": 90}") == "f.headRadius takes a height or an angle, not both")
        #expect(try problem("{\(head), \"height\": 2}") == "f.height and f.angle belong to the head of a hole: give headRadius too")
        #expect(try problem(#"{"kind": "box", "id": "b", "size": [1, 2, 3], "headRadius": 6}"#) == "f.headRadius belongs to a hole, not a box")
        #expect(try problem("{\(head), \"diameter\": 6}")?.contains("not beside radius") == true)
        #expect(try problem(#"{"kind": "box", "id": "b", "size": [1, 2, 3], "headDiameter": 6}"#)?.contains("only a hole takes headDiameter") == true)
    }

    @Test func aLoftIsReadFromItsSectionsShortOrFull() throws {
        let body = try read(
            #"{"kind": "loft", "id": "body", "ruled": true, "sections": [{"circle": 10}, {"rect": [20, 10], "at": [-10, -5], "offset": "h"}, {"diameter": 8, "plane": "yz", "offset": 60}]}"#)
        #expect(
            body == .loft(
                "body",
                sections: [
                    .circle(radius: 10), .rectangle(width: 20, height: 10, at: [-10, -5], plane: .xy, offset: "h"),
                    .circle(radius: 4, plane: .yz, offset: 60),
                ], ruled: true))
        let full = try read(#"{"kind": "loft", "id": "l", "sections": [{"circle": 3}, {"offset": 5, "elements": [{"kind": "circle", "points": [[0, 0]], "radius": 4}]}]}"#)
        #expect(full.sections?.last == CADSketch(offset: 5, elements: [.circle(center: [0, 0], radius: 4)]) && full.ruled == nil, "smooth is the default")
    }

    @Test func aLoftThatCannotBeReadIsToldWhatItNeeds() throws {
        #expect(try problem(#"{"kind": "loft", "id": "l"}"#) == "f.sections is required for a loft")
        #expect(try problem(#"{"kind": "loft", "id": "l", "sections": {"circle": 3}}"#)?.hasPrefix("f.sections must be a list of at least two outlines") == true)
        #expect(try problem(#"{"kind": "loft", "id": "l", "sections": [{"circle": 3}]}"#) == "f.sections must hold at least two outlines, not 1")
        #expect(try problem(#"{"kind": "loft", "id": "l", "sections": [{"circle": 3}, 7]}"#)?.hasPrefix("f.sections[1] must be an object like") == true)
        #expect(try problem(#"{"kind": "loft", "id": "l", "sections": [{"circle": 3}, {"circle": 3, "rect": [1, 2]}]}"#)?.hasPrefix("f.sections[1]: draw one of rect, circle, diameter, slot or polygon") == true)
        #expect(try problem(#"{"kind": "loft", "id": "l", "ruled": "yes", "sections": [{"circle": 3}, {"circle": 2, "offset": 5}]}"#) == "f.ruled must be true or false")
        #expect(try problem(#"{"kind": "box", "id": "b", "size": [1, 2, 3], "ruled": true}"#) == "f.sections and f.ruled belong to a loft, not a box")
    }

    @Test func aSweepIsReadWithItsOutlineItsPathAndItsBend() throws {
        let bent = try read(#"{"kind": "sweep", "id": "rail", "sketch": {"diameter": 10}, "path": [[0, 0, 0], [0, 0, "h"], [50, 0, "h"]], "radius": 20}"#)
        #expect(bent == .sweep("rail", sketch: .circle(radius: 5), path: [[0, 0, 0], [0, 0, "h"], [50, 0, "h"]], radius: 20))
        let straight = try read(#"{"kind": "sweep", "id": "rod", "sketch": {"rect": [4, 6], "plane": "xz"}, "path": [[0, 0, 0], [0, 30, 0]]}"#)
        #expect(straight.radius == nil && straight.path?.count == 2 && straight.sketch?.plane == .xz, "no bend radius when the path has no corner")
    }

    @Test func aSweepThatLacksSomethingIsToldWhatItNeeds() throws {
        #expect(try problem(#"{"kind": "sweep", "id": "s", "path": [[0, 0, 0], [0, 0, 5]]}"#) == "f.sketch is required for a sweep")
        #expect(try problem(#"{"kind": "sweep", "id": "s", "sketch": {"circle": 2}}"#) == "f.path is required for a sweep")
        #expect(try problem(#"{"kind": "sweep", "id": "s", "sketch": {"circle": 2}, "path": {"to": 5}}"#)?.hasPrefix("f.path must be a list of at least two points") == true)
        #expect(try problem(#"{"kind": "sweep", "id": "s", "sketch": {"circle": 2}, "path": [0, 0, 5]}"#) == "f.path[0] must be three lengths [x, y, z]", "a list of numbers is not a list of points")
        #expect(try problem(#"{"kind": "sweep", "id": "s", "sketch": {"circle": 2}, "path": [[0, 0, 0]]}"#)?.hasPrefix("f.path must be a list of at least two points") == true)
        #expect(try problem(#"{"kind": "sweep", "id": "s", "sketch": {"circle": 2}, "path": [[0, 0, 0], [0, 5]]}"#) == "f.path[1] must be three lengths [x, y, z]")
        #expect(try problem(#"{"kind": "sweep", "id": "s", "sketch": {"circle": 2}, "path": [[0, 0, 0], [0, 5, true]]}"#)?.hasPrefix("f.path[1][2]") == true)
        #expect(try problem(#"{"kind": "box", "id": "b", "size": [1, 2, 3], "path": [[0, 0, 0], [0, 0, 5]]}"#) == "f.path belongs to a sweep, not a box")
    }

    @Test func aFilletOrAChamferMayBeLimitedToABoxOfItsEdges() throws {
        let step = try read(#"{"kind": "chamfer", "id": "c", "base": "b", "distance": 1, "edges": "top", "within": [[14, 9, -1], ["x", 21, 11]]}"#)
        #expect(step == CADFeature(kind: .chamfer, id: "c", base: "b", distance: 1, edges: "top", within: [[14, 9, -1], ["x", 21, 11]]))
        let round = try read(#"{"kind": "fillet", "id": "f", "base": "b", "radius": 2, "within": [[0, 0, 0], [5, 5, 5]]}"#)
        #expect(round.within?.count == 2 && round.edges == nil, "a box needs no rule beside it")
        #expect(try read(#"{"kind": "fillet", "id": "f", "base": "b", "radius": 2}"#).within == nil)
    }

    @Test func aBoxThatIsNotTwoCornersIsToldWhatItNeeds() throws {
        let corners = "f.within must be two opposite corners of a box"
        #expect(try problem(#"{"kind": "fillet", "id": "f", "base": "b", "radius": 2, "within": {"x": 1}}"#)?.hasPrefix(corners) == true)
        #expect(try problem(#"{"kind": "fillet", "id": "f", "base": "b", "radius": 2, "within": [[0, 0, 0]]}"#)?.hasPrefix(corners) == true)
        #expect(try problem(#"{"kind": "fillet", "id": "f", "base": "b", "radius": 2, "within": [[0, 0, 0], [5, 5]]}"#) == "f.within[1] must be three lengths [x, y, z]")
        #expect(try problem(#"{"kind": "chamfer", "id": "c", "base": "b", "distance": 1, "within": [[0, 0, 0], [5, 5, true]]}"#)?.hasPrefix("f.within[1][2]") == true)
        #expect(try problem(#"{"kind": "box", "id": "b", "size": [1, 2, 3], "within": [[0, 0, 0], [1, 1, 1]]}"#) == "f.within belongs to a fillet or a chamfer, not a box")
    }

    @Test func aPadOrAPocketMayLeanItsWalls() throws {
        let pad = try read(#"{"kind": "pad", "id": "p", "distance": 10, "taper": 5, "sketch": {"rect": [20, 20]}}"#)
        #expect(pad.taper == 5 && pad.kind == .pad)
        let pocket = try read(#"{"kind": "pocket", "id": "p", "base": "b", "distance": -15, "taper": "a * 2", "sketch": {"circle": 5}}"#)
        #expect(pocket.taper == "a * 2")
        #expect(try read(#"{"kind": "pad", "id": "p", "distance": 10, "sketch": {"rect": [20, 20]}}"#).taper == nil, "a straight pad has none")
        #expect(try problem(#"{"kind": "box", "id": "b", "size": [1, 2, 3], "taper": 5}"#) == "f.taper belongs to a pad or a pocket, not a box")
        #expect(try problem(#"{"kind": "pad", "id": "p", "distance": 10, "taper": [5], "sketch": {"rect": [20, 20]}}"#)?.hasPrefix("f.taper") == true)
    }

    @Test func aFlangeIsReadWithItsLineItsWayAndItsBend() throws {
        let bent = try read(#"{"kind": "flange", "id": "f", "base": "s", "from": [0, 0, 0], "to": ["w", 0, 0], "toward": "top", "height": 20, "radius": 2, "angle": 45}"#)
        #expect(bent == .flange("f", base: "s", from: [0, 0, 0], to: ["w", 0, 0], toward: "top", height: 20, radius: 2, angle: 45))
        let plain = try read(#"{"kind": "flange", "id": "f", "base": "s", "from": [0, 0, 0], "to": [100, 0, 0], "toward": "-z", "height": 20}"#)
        #expect(plain.radius == nil && plain.angle == nil && plain.toward == "-z", "the thickness and a right angle are what a flange does without them")
    }

    @Test func aFlangeThatLacksSomethingOrHasItWrongIsToldWhatItNeeds() throws {
        let line = #""from": [0, 0, 0], "to": [1, 0, 0]"#
        #expect(try problem(#"{"kind": "flange", "id": "f", \#(line), "toward": "top", "height": 5}"#) == "f.base is required for a flange")
        #expect(try problem(#"{"kind": "flange", "id": "f", "base": "s", "to": [1, 0, 0], "toward": "top", "height": 5}"#) == "f.from is required for a flange")
        #expect(try problem(#"{"kind": "flange", "id": "f", "base": "s", "from": [0, 0, 0], "toward": "top", "height": 5}"#) == "f.to is required for a flange")
        #expect(try problem(#"{"kind": "flange", "id": "f", "base": "s", \#(line), "height": 5}"#) == "f.toward is required for a flange")
        #expect(try problem(#"{"kind": "flange", "id": "f", "base": "s", \#(line), "toward": "top"}"#) == "f.height is required for a flange")
        #expect(try problem(#"{"kind": "flange", "id": "f", "base": "s", "from": [0, 0], "to": [1, 0, 0], "toward": "top", "height": 5}"#) == "f.from must be three lengths [x, y, z]")
        #expect(try problem(#"{"kind": "flange", "id": "f", "base": "s", "from": [0, 0, 0], "to": 5, "toward": "top", "height": 5}"#) == "f.to must be three lengths [x, y, z]")
        #expect(try problem(#"{"kind": "flange", "id": "f", "base": "s", \#(line), "toward": "up", "height": 5}"#)?.hasPrefix("f.toward must be the face the wall rises toward") == true)
        #expect(try problem(#"{"kind": "box", "id": "b", "size": [1, 2, 3], "toward": "top"}"#) == "f.from, f.to and f.toward belong to a flange, not a box")
    }

    @Test func aMoveAndATurnAreReadWithTheirStepOrTheirAxis() throws {
        #expect(try read(#"{"kind": "move", "id": "m", "base": "b", "step": [5, "w", -2]}"#) == .move("m", base: "b", step: [5, "w", -2]))
        #expect(try read(#"{"kind": "rotate", "id": "r", "base": "b", "axis": "y", "angle": 30, "at": [1, 2, 3]}"#) == .rotate("r", base: "b", axis: "y", angle: 30, at: [1, 2, 3]))
        #expect(try read(#"{"kind": "rotate", "id": "r", "base": "b", "axis": "z", "angle": "a"}"#).at == nil, "the axis through the origin is the default")
        #expect(try problem(#"{"kind": "move", "id": "m", "base": "b"}"#) == "f.step is required for a move")
        #expect(try problem(#"{"kind": "move", "id": "m", "base": "b", "step": [1, 2]}"#) == "f.step must be three lengths [dx, dy, dz]")
        #expect(try problem(#"{"kind": "rotate", "id": "r", "base": "b", "angle": 30}"#) == "f.axis is required for a rotate")
        #expect(try problem(#"{"kind": "rotate", "id": "r", "base": "b", "axis": "w", "angle": 30}"#) == "f.axis must be x, y or z for a rotate")
        #expect(try problem(#"{"kind": "rotate", "id": "r", "base": "b", "axis": "x"}"#) == "f.angle is required for a rotate")
    }

    @Test func anImportIsMadeByTheImportToolAndNeverWrittenByHand() throws {
        // The step holds the hash of a file in the project, which only the import knows; writing one would be inventing it.
        #expect(
            try problem(#"{"kind": "import", "id": "body", "file": "abc"}"#)
                == "f.kind: import is made by cad_import from a STEP file and is not written by hand; write the steps after it")
        #expect(try problem(#"{"kind": "weld", "id": "x"}"#)?.contains("import") == false, "the kinds a person may write do not list it")
    }

    @Test func mistakesAreNamedWhereTheyAre() throws {
        #expect(try problem(#"{"kind": "pad", "id": "base", "sketch": {"rect": [80, 40]}}"#) == "f.distance is required for a pad")
        #expect(try problem(#"{"kind": "weld", "id": "x"}"#)?.hasPrefix("f.kind must be one of box, cylinder, sphere, spring, gear, text, bolt, nut, washer, key, bearing, cut") == true)
        #expect(try problem(#"{"kind": "box", "id": "x", "size": [1, 2]}"#) == "f.size must be three lengths [x, y, z]")
        #expect(try problem(#"{"kind": "box", "id": "x", "size": [1, 2, 3], "width": 4}"#)?.hasPrefix("f.width is no member of a feature; the members are kind, id") == true)
        #expect(try problem(#"{"kind": "box", "size": [1, 2, 3]}"#)?.hasPrefix("f.id is required") == true)
        #expect(try problem(#"{"kind": "pad", "id": "b", "distance": 5, "sketch": {"rect": [1, 2], "circle": 3}}"#) == "f.sketch: draw one of rect, circle, diameter, slot or polygon, not 2")
        #expect(try problem(#"{"kind": "pad", "id": "b", "distance": 5, "sketch": {"rect": [1], "at": [0, 0]}}"#) == "f.sketch.rect must be [width, height]")
        #expect(try problem(#"{"kind": "pad", "id": "b", "distance": 5, "sketch": {"polygon": [[0, 0], [1, 1]]}}"#) == "f.sketch.polygon must be at least three points [[x, y], …]")
        #expect(try problem(#"{"kind": "pad", "id": "b", "distance": 5, "sketch": {"circle": 3, "elements": []}}"#)?.contains("give either a short form or elements") == true)
        #expect(try problem(#"{"kind": "cylinder", "id": "c", "radius": 5, "diameter": 10, "height": 2}"#)?.contains("not beside radius") == true)
        #expect(try problem(#"{"kind": "pad", "id": "b", "distance": [1], "sketch": {"rect": [1, 2]}}"#)?.hasPrefix("f.distance") == true)
    }
}
