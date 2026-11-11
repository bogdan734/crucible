import Foundation

/// Reads a feature the way a person or a model writes it, and names what is wrong with it. A sketch may be short, with
/// `plane` and `offset` beside it: `{"rect": [w, h], "at": [x, y]}`, `{"circle": radius, "at": [x, y]}`,
/// `{"diameter": d, "at": [x, y]}`, `{"slot": [length, width], "at": [x, y]}` or `{"polygon": [[x, y], …]}`, and a `rect` may have
/// `"round": r` for rounded corners; it becomes the elements and constraints the engine
/// solves. A cylinder, a hole, a sphere, a spring or a gear (its bore) may give `diameter` for `radius`.
public enum CADFeatureReader {
    public struct Failure: Error, Equatable, CustomStringConvertible {
        public let description: String
    }

    private static let members = [
        "kind", "id", "size", "radius", "diameter", "height", "at", "base", "tool", "sketch", "distance", "angle", "axis", "edges",
        "count", "step", "faces", "headRadius", "headDiameter", "sections", "ruled", "path", "within", "taper", "from", "to", "toward",
        "module", "text", "capHeight", "centered", "thread", "length", "fit", "wire", "turns", "head",
        "shaft", "designation",
    ]
    private static let sketchShapes = ["rect", "circle", "diameter", "slot", "polygon"]
    private static let required: [CADFeature.Kind: [String]] = [
        .box: ["size"], .cylinder: ["radius", "height"], .sphere: ["radius"], .spring: ["radius", "wire", "height", "turns"], .gear: ["module", "count", "height"], .text: ["text", "capHeight", "height"],
        .bolt: ["thread", "length"], .nut: ["thread"], .washer: ["thread"], .key: ["shaft", "length"], .bearing: ["designation"], .cut: ["base", "tool"], .union: ["base", "tool"], .common: ["base", "tool"],
        .pad: ["sketch", "distance"], .pocket: ["sketch", "distance", "base"], .revolve: ["sketch", "angle", "axis"],
        .fillet: ["base", "radius"], .chamfer: ["base", "distance"],
        .linearArray: ["base", "count", "step"], .circularArray: ["base", "count", "axis"],
        .shell: ["base", "distance", "faces"], .mirror: ["base", "axis"],
        .hole: ["base", "at", "axis", "radius", "distance"], .loft: ["sections"], .sweep: ["sketch", "path"],
        .move: ["base", "step"], .rotate: ["base", "axis", "angle"], .flange: ["base", "from", "to", "toward", "height"],
    ]

    /// The feature `object` says; `path` names it in a failure.
    public static func feature(from object: [String: Any], path: String) throws(Failure) -> CADFeature {
        // The step holds the hash of a file in the project, which only the import knows; writing one would be inventing it.
        if object["kind"] as? String == CADFeature.Kind.import.rawValue {
            throw Failure(description: "\(path).kind: import is made by cad_import from a STEP file and is not written by hand; write the steps after it")
        }
        for member in object.keys.sorted() where !members.contains(member) {
            throw Failure(description: "\(path).\(member) is no member of a feature; the members are \(members.joined(separator: ", "))")
        }
        guard let name = object["kind"] as? String, let kind = CADFeature.Kind(rawValue: name) else {
            let kinds = CADFeature.Kind.allCases.filter { $0 != .import }.map(\.rawValue).joined(separator: ", ")
            throw Failure(description: "\(path).kind must be one of \(kinds)")
        }
        guard let id = object["id"] as? String, !id.isEmpty else { throw Failure(description: "\(path).id is required: a short name later features can use") }
        var object = object
        let diameters: [(diameter: String, radius: String, takers: [CADFeature.Kind])] = [
            ("diameter", "radius", [.cylinder, .sphere, .spring, .hole, .gear]), ("headDiameter", "headRadius", [.hole]),
        ]
        for (diameter, radius, takers) in diameters {
            guard let value = object[diameter] else { continue }
            guard takers.contains(kind), object[radius] == nil else {
                let who = takers.map { "a \($0.rawValue)" }.joined(separator: " or ")
                throw Failure(description: "\(path).\(diameter): give the \(radius) of a \(kind.rawValue); only \(who) takes \(diameter), and not beside \(radius)")
            }
            switch try decode(CADValue.self, value, path: "\(path).\(diameter)") {
            case .number(let number): object[radius] = number / 2
            case .formula(let text): object[radius] = "(\(text)) / 2"
            }
            object[diameter] = nil
        }
        // A hole's size is its radius or its thread's.
        let sized = kind == .hole && object["thread"] != nil
        for member in required[kind] ?? [] where object[member] == nil && !(sized && member == "radius") {
            throw Failure(description: "\(path).\(member) is required for a \(kind.rawValue)")
        }
        if kind == .box, (object["size"] as? [Any])?.count != 3 { throw Failure(description: "\(path).size must be three lengths [x, y, z]") }
        if let at = object["at"], (at as? [Any])?.count != 3 { throw Failure(description: "\(path).at must be three lengths [x, y, z]") }
        if let step = object["step"], (step as? [Any])?.count != 3 { throw Failure(description: "\(path).step must be three lengths [dx, dy, dz]") }
        if kind == .circularArray || kind == .mirror || kind == .hole || kind == .rotate, let axis = object["axis"] as? String, !CADMate.axes.contains(axis) {
            throw Failure(description: "\(path).axis must be x, y or z for a \(kind.rawValue)")
        }
        if object["headRadius"] != nil, kind != .hole {
            throw Failure(description: "\(path).headRadius belongs to a hole, not a \(kind.rawValue)")
        }
        if kind == .hole {
            let head = object["headRadius"] != nil, height = object["height"] != nil, angle = object["angle"] != nil
            if !head, height || angle {
                throw Failure(description: "\(path).height and \(path).angle belong to the head of a hole: give headRadius too")
            }
            if head, !height, !angle {
                throw Failure(description: "\(path).headRadius needs a height (a counterbore) or an angle (a countersink)")
            }
            if head, height, angle { throw Failure(description: "\(path).headRadius takes a height or an angle, not both") }
        }
        if let faces = object["faces"] {
            guard let names = faces as? [Any] else { throw Failure(description: "\(path).faces must be a list of the faces to leave open, like [\"top\"]") }
            guard !names.isEmpty else { throw Failure(description: "\(path).faces must name at least one face to leave open") }
            if let wrong = names.enumerated().first(where: { !CADMate.facings.contains($0.element as? String ?? "") }) {
                throw Failure(description: "\(path).faces[\(wrong.offset)]: \(wrong.element) is no face; the faces are \(CADMate.facings.joined(separator: ", "))")
            }
        }

        if kind != .loft, object["sections"] != nil || object["ruled"] != nil {
            throw Failure(description: "\(path).sections and \(path).ruled belong to a loft, not a \(kind.rawValue)")
        }
        if let ruled = object["ruled"], ruled as? Bool == nil { throw Failure(description: "\(path).ruled must be true or false") }
        if kind != .sweep, object["path"] != nil { throw Failure(description: "\(path).path belongs to a sweep, not a \(kind.rawValue)") }
        if kind == .sweep { try points(of: object["path"], path: "\(path).path") }
        if kind != .fillet, kind != .chamfer, object["within"] != nil {
            throw Failure(description: "\(path).within belongs to a fillet or a chamfer, not a \(kind.rawValue)")
        }
        try box(of: object["within"], path: "\(path).within")
        if kind != .gear, object["module"] != nil {
            throw Failure(description: "\(path).module belongs to a gear, not a \(kind.rawValue)")
        }
        if kind != .spring, object["wire"] != nil || object["turns"] != nil {
            throw Failure(description: "\(path).wire and \(path).turns belong to a spring, not a \(kind.rawValue)")
        }
        if kind != .text, ["text", "capHeight", "centered"].contains(where: { object[$0] != nil }) {
            throw Failure(description: "\(path).text, \(path).capHeight and \(path).centered belong to a text step, not a \(kind.rawValue)")
        }
        if kind == .text {
            guard let words = object["text"] as? String, !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw Failure(description: "\(path).text must be the words to draw, on one line")
            }
            if words.contains(where: \.isNewline) { throw Failure(description: "\(path).text is one line: make a text step for each line") }
            if let centered = object["centered"], centered as? Bool == nil { throw Failure(description: "\(path).centered must be true or false") }
        }
        let threaded: [CADFeature.Kind] = [.bolt, .nut, .washer, .hole]
        if !threaded.contains(kind), object["thread"] != nil {
            throw Failure(description: "\(path).thread belongs to a bolt, a nut, a washer or a hole, not a \(kind.rawValue)")
        }
        if kind != .bolt, kind != .key, object["length"] != nil {
            throw Failure(description: "\(path).length belongs to a bolt or a key, not a \(kind.rawValue)")
        }
        if kind != .key, object["shaft"] != nil { throw Failure(description: "\(path).shaft belongs to a key, not a \(kind.rawValue)") }
        if kind != .bearing, object["designation"] != nil {
            throw Failure(description: "\(path).designation belongs to a bearing, not a \(kind.rawValue)")
        }
        if kind == .bearing, (object["designation"] as? String)?.isEmpty != false {
            throw Failure(description: "\(path).designation must be the number of the bearing, like \"6204\"")
        }
        if kind != .bolt, object["head"] != nil { throw Failure(description: "\(path).head belongs to a bolt, not a \(kind.rawValue)") }
        if let head = object["head"], !["hex", "socket"].contains(head as? String ?? "") { throw Failure(description: "\(path).head must be hex or socket") }
        if threaded.contains(kind), kind != .hole || object["thread"] != nil, (object["thread"] as? String)?.isEmpty != false {
            throw Failure(description: "\(path).thread must be the size of the thread, like \"M8\"")
        }
        if sized, object["radius"] != nil {
            throw Failure(description: "\(path).thread gives the size of a hole: leave out radius and diameter, or leave out the thread")
        }
        if object["fit"] != nil {
            guard sized else { throw Failure(description: "\(path).fit belongs to a hole that has a thread") }
            guard object["fit"] is String else { throw Failure(description: "\(path).fit must be text: tap, fine, medium or coarse") }
        }
        if kind != .pad, kind != .pocket, object["taper"] != nil {
            throw Failure(description: "\(path).taper belongs to a pad or a pocket, not a \(kind.rawValue)")
        }
        if kind != .flange, ["from", "to", "toward"].contains(where: { object[$0] != nil }) {
            throw Failure(description: "\(path).from, \(path).to and \(path).toward belong to a flange, not a \(kind.rawValue)")
        }
        if kind == .flange {
            for end in ["from", "to"] where (object[end] as? [Any])?.count != 3 {
                throw Failure(description: "\(path).\(end) must be three lengths [x, y, z]")
            }
            guard let toward = object["toward"] as? String, CADMate.facings.contains(toward) else {
                throw Failure(description: "\(path).toward must be the face the wall rises toward, one of \(CADMate.facings.joined(separator: ", "))")
            }
        }
        var outlines: [CADSketch]?
        if kind == .loft {
            outlines = try sections(object["sections"], path: "\(path).sections")
            object["sections"] = nil
        }

        var drawn: CADSketch?
        if let sketch = object["sketch"] {
            guard let given = sketch as? [String: Any] else { throw Failure(description: "\(path).sketch must be an object like {\"rect\": [80, 40]}") }
            if sketchShapes.contains(where: { given[$0] != nil }) {
                drawn = try shorthand(given, path: "\(path).sketch")
                object["sketch"] = nil
            }
        }
        var step = try decode(CADFeature.self, object, path: path)
        if let drawn { step.sketch = drawn }
        if let outlines { step.sections = outlines }
        try arcs(in: step.sketch, path: "\(path).sketch")
        for (number, outline) in (step.sections ?? []).enumerated() { try arcs(in: outline, path: "\(path).sections[\(number)]") }
        return step
    }

    /// Checks that each arc of a written-out sketch has its three points: the centre, the start and the end.
    private static func arcs(in sketch: CADSketch?, path: String) throws(Failure) {
        for (index, element) in (sketch?.elements ?? []).enumerated() where element.kind == .arc {
            if element.points.count != 3 || element.points.contains(where: { $0.count != 2 }) {
                throw Failure(description: "\(path).elements[\(index)]: an arc has three points [x, y]: its centre, its start and its end")
            }
        }
    }

    /// Checks that `value` is the path of a sweep: two or more points, each three lengths.
    private static func points(of value: Any?, path: String) throws(Failure) {
        guard let given = value as? [Any], given.count >= 2 else {
            throw Failure(description: "\(path) must be a list of at least two points like [[0, 0, 0], [0, 0, 50]]")
        }
        try threeLengths(given, path: path)
    }

    /// Checks that `value`, when there is one, is the box a fillet or a chamfer is limited to: two corners, each three lengths.
    private static func box(of value: Any?, path: String) throws(Failure) {
        guard let value else { return }
        guard let given = value as? [Any], given.count == 2 else {
            throw Failure(description: "\(path) must be two opposite corners of a box like [[0, 0, 0], [10, 10, 10]]")
        }
        try threeLengths(given, path: path)
    }

    private static func threeLengths(_ points: [Any], path: String) throws(Failure) {
        for (index, point) in points.enumerated() where (point as? [Any])?.count != 3 {
            throw Failure(description: "\(path)[\(index)] must be three lengths [x, y, z]")
        }
    }

    /// The outlines a loft runs through, each short or in full.
    private static func sections(_ value: Any?, path: String) throws(Failure) -> [CADSketch] {
        guard let given = value as? [Any] else {
            throw Failure(description: "\(path) must be a list of at least two outlines like [{\"circle\": 10}, {\"rect\": [20, 20], \"offset\": 30}]")
        }
        guard given.count >= 2 else { throw Failure(description: "\(path) must hold at least two outlines, not \(given.count)") }
        var outlines: [CADSketch] = []
        for (index, item) in given.enumerated() {
            let place = "\(path)[\(index)]"
            guard let outline = item as? [String: Any] else {
                throw Failure(description: "\(place) must be an object like {\"circle\": 10, \"offset\": 30}")
            }
            outlines.append(sketchShapes.contains(where: { outline[$0] != nil }) ? try shorthand(outline, path: place) : try decode(CADSketch.self, outline, path: place))
        }
        return outlines
    }

    private static func shorthand(_ given: [String: Any], path: String) throws(Failure) -> CADSketch {
        let allowed = Set(["plane", "offset", "at", "round"]).union(sketchShapes)
        if let stray = given.keys.sorted().first(where: { !allowed.contains($0) }) {
            let hint = stray == "elements" || stray == "constraints" ? ": give either a short form or elements, not both" : ""
            throw Failure(description: "\(path).\(stray) does not go with a short sketch; the members are \(allowed.sorted().joined(separator: ", "))\(hint)")
        }
        let shapes = sketchShapes.filter { given[$0] != nil }
        guard shapes.count == 1 else { throw Failure(description: "\(path): draw one of rect, circle, diameter, slot or polygon, not \(shapes.count)") }
        let plane = try optional(CADSketch.Plane.self, given["plane"], path: "\(path).plane") ?? .xy
        let offset = try optional(CADValue.self, given["offset"], path: "\(path).offset") ?? 0
        let at = try optional([CADValue].self, given["at"], path: "\(path).at") ?? [0, 0]
        guard at.count == 2 else { throw Failure(description: "\(path).at must be two lengths [x, y] in the sketch's plane") }
        if given["round"] != nil, shapes[0] != "rect" { throw Failure(description: "\(path).round goes with rect only") }
        switch shapes[0] {
        case "rect":
            let size = try decode([CADValue].self, given["rect"] ?? [], path: "\(path).rect")
            guard size.count == 2 else { throw Failure(description: "\(path).rect must be [width, height]") }
            guard let corner = given["round"] else { return .rectangle(width: size[0], height: size[1], at: at, plane: plane, offset: offset) }
            let radius = try decode(CADValue.self, corner, path: "\(path).round")
            // Numbers can be judged here; a formula is judged by the solver when it has its number.
            if let round = radius.plain, round <= 0 { throw Failure(description: "\(path).round: the radius must be above 0") }
            if let round = radius.plain, let width = size[0].plain, let height = size[1].plain, round >= min(width, height) / 2 {
                throw Failure(description: "\(path).round: the radius must be less than half of the smaller side; a round of half the side is a slot or a circle")
            }
            return .roundedRectangle(width: size[0], height: size[1], radius: radius, at: at, plane: plane, offset: offset)
        case "slot":
            let size = try decode([CADValue].self, given["slot"] ?? [], path: "\(path).slot")
            guard size.count == 2 else { throw Failure(description: "\(path).slot must be [length, width]") }
            // Numbers can be judged here; a formula is judged by the solver when it has its number.
            if let width = size[1].plain, width <= 0 { throw Failure(description: "\(path).slot: the width must be above 0") }
            if let length = size[0].plain, let width = size[1].plain, length <= width {
                throw Failure(description: "\(path).slot: the length must be more than the width; a slot as long as it is wide is a circle")
            }
            return .slot(length: size[0], width: size[1], at: at, plane: plane, offset: offset)
        case "polygon":
            let points = try decode([[CADValue]].self, given["polygon"] ?? [], path: "\(path).polygon")
            guard points.count >= 3, points.allSatisfy({ $0.count == 2 }) else {
                throw Failure(description: "\(path).polygon must be at least three points [[x, y], …]")
            }
            return .polygon(points, plane: plane, offset: offset)
        default:
            let circle = shapes[0] == "circle"
            var radius = try decode(CADValue.self, given[shapes[0]] ?? 0, path: "\(path).\(shapes[0])")
            if !circle { radius = radius.halved }
            return .circle(radius: radius, at: at, plane: plane, offset: offset)
        }
    }

    private static func optional<T: Decodable>(_ type: T.Type, _ value: Any?, path: String) throws(Failure) -> T? {
        guard let value else { return nil }
        return try decode(type, value, path: path)
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ value: Any, path: String) throws(Failure) -> T {
        do {
            let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
            return try JSONDecoder().decode(type, from: data)
        } catch let error as DecodingError {
            let context: DecodingError.Context
            switch error {
            case .typeMismatch(_, let found), .valueNotFound(_, let found), .keyNotFound(_, let found), .dataCorrupted(let found): context = found
            @unknown default: throw Failure(description: "\(path) cannot be read")
            }
            let place = context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined()
            throw Failure(description: "\(path)\(place): a number or a formula text was expected here (\(context.debugDescription))")
        } catch {
            throw Failure(description: "\(path) cannot be read: \(error)")
        }
    }
}
