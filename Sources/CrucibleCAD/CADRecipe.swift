import CryptoKit
import Foundation

/// One step of a solid's recipe. Lengths are millimetres, angles degrees; a number may be a formula.
public struct CADFeature: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case box, cylinder
        /// A ball of `radius` whose centre is `at` (the origin when not given).
        case sphere
        /// A coil spring of round wire, wound right-handed about the axis along z through `at`, the middle of its lower end: `radius`
        /// is the outer radius of the coil, `wire` the thickness of the wire, `height` the free length (the lowest point of the
        /// wire at one end to the highest at the other) and `turns` how many times the wire goes round, a fraction allowed, up
        /// to 30. The pitch is (height - wire) / turns, and it must be more than the wire, or the coils would meet. The ends are
        /// the wire cut off square: not closed or ground.
        case spring
        /// A spur gear with involute teeth: `module` mm, `count` teeth (6 to 200), `height` mm thick, the usual 20 degree pressure
        /// `angle` unless one is given (10 to 30). Its axis runs along z from `at`, the centre of its lower face, and a tooth
        /// points along +x. The teeth have the proportions of ISO 53: they reach one module beyond the pitch circle, whose
        /// radius is module × teeth / 2, and the roots lie 1.25 modules inside it. A `radius` cuts a bore through the middle.
        case gear
        /// The words `text` drawn in DejaVu Sans, FreeCAD's own font, `capHeight` mm tall in capitals and `height` mm thick along z
        /// from the plane z of `at`; the lower left corner of the box round the letters stands at `at`, or its middle when
        /// `centered`. Letters are joined to a part (raised) or cut out of it (engraved) by the step after it.
        case text
        /// A metric hexagon head screw (ISO 4017) of the coarse `thread` ("M3" to "M20"), `length` mm under its head; with a `head` of
        /// "socket" a socket head cap screw (ISO 4762) instead. It hangs from the head: the bearing face of the head on the plane z
        /// of `at`, the head above, the shank below. The thread is not drawn: the shank is as thick as the thread, and a corner of
        /// the hexagon points along +x.
        case bolt
        /// A metric hexagon nut (ISO 4032) of the coarse `thread`, with its bore as wide as the thread, standing on the plane z of
        /// `at` with a corner along +x.
        case nut
        /// A metric plain washer (ISO 7089) of the coarse `thread`, standing on the plane z of `at`.
        case washer
        /// A parallel key (DIN 6885-1, form A, with rounded ends) for a shaft `shaft` mm across, `length` mm long with its ends counted.
        /// Its width and height are the standard's for that shaft. It lies along +x from `at`: its width centred on y of `at`, its
        /// height standing on the plane z of `at`.
        case key
        /// A deep groove ball bearing of the number `designation` ("6204"; a suffix such as "-2RS" is left out), drawn as one ring of
        /// the bore, the outside diameter and the width the number gives (ISO 15), standing on the plane z of `at` with its axis
        /// along z.
        case bearing
        case cut, union, common
        /// Extrudes `sketch` by `distance` along its normal; joins `base` when one is named. With a `taper` the walls lean.
        case pad
        /// Cuts `base` with `sketch` extruded by `distance`; with a `taper` the walls of the cut lean.
        case pocket
        /// Turns `sketch` by `angle` degrees about its own `axis` ("x" or "y"); joins `base` when named.
        case revolve
        /// Rounds the `edges` of `base` with `radius`; only those inside the box `within` when one is given.
        case fillet
        /// Bevels the `edges` of `base` by `distance`; only those inside the box `within` when one is given.
        case chamfer
        /// The solid of a STEP file the project keeps, named by `file` (see `CADSources`), in the frame the file draws it in.
        /// `cad_import` makes it; nobody writes one, since nobody knows the hash.
        case `import`
        /// `count` copies of the solid `base`, each moved `step` (dx, dy, dz) further than the one before, merged into one solid.
        case linearArray = "linear_array"
        /// `count` copies of the solid `base`, turned about the axis `axis` (x, y or z) through `at` (the origin when not
        /// given): over `angle` degrees, the first at the start and the last at the end; a full circle (the default) is spaced
        /// round, the last one short of the first.
        case circularArray = "circular_array"
        /// Hollows `base` to a wall of `distance` mm that grows inward, so that the outside keeps its size. The `faces` named are
        /// left open: for each, every flat face that looks that way at the outermost level.
        case shell
        /// `base` joined to its mirror image in the plane through `at` (the origin when not given) that stands square to `axis`
        /// (x, y or z). A half modelled against the plane becomes the whole; a half that does not touch it leaves two solids.
        case mirror
        /// Drills `base` from the point `at`, the centre of the hole's mouth on a face, along `axis` (x, y or z) for `distance` mm: a
        /// cylinder of `radius`, going the other way when the distance is negative and through when it is more than the thickness.
        /// With `headRadius` the mouth is widened: to a counterbore of `height` mm, or to a countersink, a cone of the included
        /// `angle` degrees that narrows to the hole. In place of `radius` a `thread` ("M8") gives the size: the tap drill the thread
        /// is cut in (the thread is not drawn), or with a `fit` the clearance hole of that series for a bolt of the size.
        case hole
        /// The solid that runs through the outlines of `sections`, two or more, in the order given: each a closed outline on its own
        /// plane, so that stacking them along a plane's normal grows a body from its cross-sections. The surface between them is
        /// smooth, or made of straight lines when `ruled`.
        case loft
        /// Pushes the outline `sketch` along `path`, a line of points (x, y, z) that starts on the sketch's plane, square to it:
        /// the pipe, rail or handle that follows it. Each corner of the path is bent to `radius` mm, which a path with corners needs.
        case sweep
        /// `base` moved by `step` (dx, dy, dz) mm. The solid it names stays where it was for the steps that use it too.
        case move
        /// `base` turned by `angle` degrees about the axis `axis` (x, y or z) through `at` (the origin when not given),
        /// counterclockwise seen from the positive end of the axis. A part along an axis is turned to lie off it.
        case rotate
        /// Bends an edge of the sheet `base` up: the edge that the line `from` to `to` runs along, square to `toward`, the face the
        /// wall rises toward. A bend of `radius` mm (the thickness when not given) turns through `angle` degrees (90 when not
        /// given), then a straight wall of `height` mm follows, as thick as the sheet.
        case flange
    }

    public var kind: Kind
    public var id: String
    public var size: [CADValue]?
    public var radius: CADValue?
    public var height: CADValue?
    public var at: [CADValue]?
    public var base: String?
    public var tool: String?
    public var sketch: CADSketch?
    public var distance: CADValue?
    public var angle: CADValue?
    public var axis: String?
    /// "all", "vertical", "top", "bottom" or "parallel-x" / "-y" / "-z".
    public var edges: String?
    /// The content hash of the STEP file an `import` reads.
    public var file: String?
    /// How many copies an array makes: a whole number from 1 to 200.
    public var count: CADValue?
    /// The move from one copy of a linear array to the next, in mm.
    public var step: [CADValue]?
    /// The faces a shell leaves open, named as the faces of a mate are: `top`, `bottom`, `left`, `right`, `front`, `back`.
    public var faces: [String]?
    /// The radius of the counterbore or the countersink at the mouth of a hole.
    public var headRadius: CADValue?
    /// The outlines a loft runs through, in order.
    public var sections: [CADSketch]?
    /// A loft with straight lines between its sections instead of a smooth surface.
    public var ruled: Bool?
    /// The points a sweep follows, each [x, y, z].
    public var path: [[CADValue]]?
    /// Two opposite corners [x, y, z] of a box, in mm and in either order: a fillet or a chamfer then takes only the edges of
    /// the `edges` rule that lie wholly inside it. Without one it takes them all.
    public var within: [[CADValue]]?
    /// Degrees the walls of a pad or a pocket lean in along the push, from the sketch to the far end: the draft of a moulded or
    /// cast part. Outward when negative; none (a straight push) when absent or zero. The sketch is one outline without holes.
    public var taper: CADValue?
    /// The module of a gear: its pitch diameter in mm divided by its number of teeth.
    public var module: CADValue?
    /// The words of a text step, on one line.
    public var text: String?
    /// How tall the capitals of a text step are, in mm.
    public var capHeight: CADValue?
    /// A text step stands with the middle of its box at `at`, not its lower left corner.
    public var centered: Bool?
    /// The size of a bolt, a nut or a washer, or the thread a hole is for, as the thread is named: "M8".
    public var thread: String?
    /// What a hole with a `thread` is: "tap" (the default) for the tap drill, or "fine", "medium" or "coarse" for the clearance hole
    /// of that series of ISO 273, which a bolt of the thread goes through.
    public var fit: String?
    /// How long a bolt is under its head, in mm.
    public var length: CADValue?
    /// The head of a bolt: "hex", the hexagon head of ISO 4017 that a bolt has when none is given, or "socket", the round head with a
    /// hexagon socket of ISO 4762.
    public var head: String?
    /// The diameter of the shaft a key is for, in mm.
    public var shaft: CADValue?
    /// The number of a bearing, "6204".
    public var designation: String?
    /// The thickness of the wire of a spring, in mm.
    public var wire: CADValue?
    /// How many times the wire of a spring goes round its axis.
    public var turns: CADValue?
    /// The ends [x, y, z] of the line a flange bends along, in mm: along an edge of the sheet, and square to `toward`. Which way
    /// round they come does not matter, and neither does their height; the bend lands on the sheet's edge.
    public var from: [CADValue]?
    public var to: [CADValue]?
    /// The way a flange's wall rises, named as the faces of a mate are: `top`, `bottom`, `left`, `right`, `front`, `back`.
    public var toward: String?

    public init(
        kind: Kind, id: String, size: [CADValue]? = nil, radius: CADValue? = nil, height: CADValue? = nil,
        at: [CADValue]? = nil, base: String? = nil, tool: String? = nil, sketch: CADSketch? = nil,
        distance: CADValue? = nil, angle: CADValue? = nil, axis: String? = nil, edges: String? = nil, file: String? = nil,
        count: CADValue? = nil, step: [CADValue]? = nil, faces: [String]? = nil,
        headRadius: CADValue? = nil, sections: [CADSketch]? = nil, ruled: Bool? = nil, path: [[CADValue]]? = nil,
        within: [[CADValue]]? = nil, taper: CADValue? = nil, from: [CADValue]? = nil, to: [CADValue]? = nil, toward: String? = nil,
        module: CADValue? = nil, text: String? = nil, capHeight: CADValue? = nil, centered: Bool? = nil, thread: String? = nil,
        length: CADValue? = nil, fit: String? = nil, wire: CADValue? = nil, turns: CADValue? = nil, head: String? = nil,
        shaft: CADValue? = nil, designation: String? = nil
    ) {
        self.kind = kind
        self.id = id
        self.size = size
        self.radius = radius
        self.height = height
        self.at = at
        self.base = base
        self.tool = tool
        self.sketch = sketch
        self.distance = distance
        self.angle = angle
        self.axis = axis
        self.edges = edges
        self.file = file
        self.count = count
        self.step = step
        self.faces = faces
        self.headRadius = headRadius
        self.sections = sections
        self.ruled = ruled
        self.path = path
        self.within = within
        self.taper = taper
        self.from = from
        self.to = to
        self.toward = toward
        self.module = module
        self.text = text
        self.capHeight = capHeight
        self.centered = centered
        self.thread = thread
        self.length = length
        self.fit = fit
        self.wire = wire
        self.turns = turns
        self.head = head
        self.shaft = shaft
        self.designation = designation
    }

    public static func box(_ id: String, size: [CADValue], at: [CADValue] = [0, 0, 0]) -> CADFeature {
        CADFeature(kind: .box, id: id, size: size, at: at)
    }

    public static func cylinder(_ id: String, radius: CADValue, height: CADValue, at: [CADValue] = [0, 0, 0]) -> CADFeature {
        CADFeature(kind: .cylinder, id: id, radius: radius, height: height, at: at)
    }

    /// The ball of `radius` round the point `at`.
    public static func sphere(_ id: String, radius: CADValue, at: [CADValue] = [0, 0, 0]) -> CADFeature {
        CADFeature(kind: .sphere, id: id, radius: radius, at: at)
    }

    /// A coil spring of outer `radius`, `wire` thick, `height` long, wound `turns` times, its lower end on the plane z of `at`.
    public static func spring(
        _ id: String, radius: CADValue, wire: CADValue, height: CADValue, turns: CADValue, at: [CADValue] = [0, 0, 0]
    ) -> CADFeature {
        CADFeature(kind: .spring, id: id, radius: radius, height: height, at: at, wire: wire, turns: turns)
    }

    /// A spur gear of `module` mm and `teeth` teeth, `height` mm thick, with a bore of radius `radius` through it when one is given.
    public static func gear(
        _ id: String, module: CADValue, teeth: CADValue, height: CADValue, angle: CADValue? = nil, radius: CADValue? = nil,
        at: [CADValue] = [0, 0, 0]
    ) -> CADFeature {
        CADFeature(kind: .gear, id: id, radius: radius, height: height, at: at, angle: angle, count: teeth, module: module)
    }

    /// The words `words` in capitals `capHeight` mm tall and `height` mm thick, standing on the plane z of `at`.
    public static func text(
        _ id: String, _ words: String, capHeight: CADValue, height: CADValue, at: [CADValue] = [0, 0, 0], centered: Bool? = nil
    ) -> CADFeature {
        CADFeature(kind: .text, id: id, height: height, at: at, text: words, capHeight: capHeight, centered: centered)
    }

    /// A bolt of the thread `thread` ("M8"), `length` mm under its head (a `head` of "hex" or "socket"), hanging from the plane z of `at`.
    public static func bolt(_ id: String, thread: String, length: CADValue, head: String? = nil, at: [CADValue] = [0, 0, 0]) -> CADFeature {
        CADFeature(kind: .bolt, id: id, at: at, thread: thread, length: length, head: head)
    }

    /// The parallel key for a shaft of `shaft` mm across, `length` mm long, lying along x from the point `at`.
    public static func key(_ id: String, shaft: CADValue, length: CADValue, at: [CADValue] = [0, 0, 0]) -> CADFeature {
        CADFeature(kind: .key, id: id, at: at, length: length, shaft: shaft)
    }

    /// The bearing of the number `designation`, standing on the plane z of `at`.
    public static func bearing(_ id: String, designation: String, at: [CADValue] = [0, 0, 0]) -> CADFeature {
        CADFeature(kind: .bearing, id: id, at: at, designation: designation)
    }

    public static func nut(_ id: String, thread: String, at: [CADValue] = [0, 0, 0]) -> CADFeature {
        CADFeature(kind: .nut, id: id, at: at, thread: thread)
    }

    public static func washer(_ id: String, thread: String, at: [CADValue] = [0, 0, 0]) -> CADFeature {
        CADFeature(kind: .washer, id: id, at: at, thread: thread)
    }

    public static func cut(_ id: String, base: String, tool: String) -> CADFeature {
        CADFeature(kind: .cut, id: id, base: base, tool: tool)
    }

    public static func union(_ id: String, base: String, tool: String) -> CADFeature {
        CADFeature(kind: .union, id: id, base: base, tool: tool)
    }

    public static func pad(_ id: String, sketch: CADSketch, distance: CADValue, base: String? = nil, taper: CADValue? = nil) -> CADFeature {
        CADFeature(kind: .pad, id: id, base: base, sketch: sketch, distance: distance, taper: taper)
    }

    public static func pocket(_ id: String, sketch: CADSketch, distance: CADValue, base: String, taper: CADValue? = nil) -> CADFeature {
        CADFeature(kind: .pocket, id: id, base: base, sketch: sketch, distance: distance, taper: taper)
    }

    public static func fillet(_ id: String, base: String, radius: CADValue, edges: String = "all") -> CADFeature {
        CADFeature(kind: .fillet, id: id, radius: radius, base: base, edges: edges)
    }

    public static func imported(_ id: String, file: String) -> CADFeature {
        CADFeature(kind: .import, id: id, file: file)
    }

    public static func linearArray(_ id: String, base: String, count: CADValue, step: [CADValue]) -> CADFeature {
        CADFeature(kind: .linearArray, id: id, base: base, count: count, step: step)
    }

    public static func shell(_ id: String, base: String, distance: CADValue, faces: [String]) -> CADFeature {
        CADFeature(kind: .shell, id: id, base: base, distance: distance, faces: faces)
    }

    public static func hole(
        _ id: String, base: String, at: [CADValue], axis: String, radius: CADValue, distance: CADValue,
        headRadius: CADValue? = nil, height: CADValue? = nil, angle: CADValue? = nil
    ) -> CADFeature {
        CADFeature(
            kind: .hole, id: id, radius: radius, height: height, at: at, base: base, distance: distance, angle: angle, axis: axis,
            headRadius: headRadius)
    }

    public static func loft(_ id: String, sections: [CADSketch], ruled: Bool = false) -> CADFeature {
        CADFeature(kind: .loft, id: id, sections: sections, ruled: ruled ? true : nil)
    }

    public static func sweep(_ id: String, sketch: CADSketch, path: [[CADValue]], radius: CADValue? = nil) -> CADFeature {
        CADFeature(kind: .sweep, id: id, radius: radius, sketch: sketch, path: path)
    }

    public static func move(_ id: String, base: String, step: [CADValue]) -> CADFeature {
        CADFeature(kind: .move, id: id, base: base, step: step)
    }

    public static func rotate(_ id: String, base: String, axis: String, angle: CADValue, at: [CADValue]? = nil) -> CADFeature {
        CADFeature(kind: .rotate, id: id, at: at, base: base, angle: angle, axis: axis)
    }

    public static func mirror(_ id: String, base: String, axis: String, at: [CADValue]? = nil) -> CADFeature {
        CADFeature(kind: .mirror, id: id, at: at, base: base, axis: axis)
    }

    public static func circularArray(
        _ id: String, base: String, count: CADValue, axis: String, at: [CADValue]? = nil, angle: CADValue? = nil
    ) -> CADFeature {
        CADFeature(kind: .circularArray, id: id, at: at, base: base, angle: angle, axis: axis, count: count)
    }

    public static func flange(
        _ id: String, base: String, from: [CADValue], to: [CADValue], toward: String, height: CADValue, radius: CADValue? = nil,
        angle: CADValue? = nil
    ) -> CADFeature {
        CADFeature(kind: .flange, id: id, radius: radius, height: height, base: base, angle: angle, from: from, to: to, toward: toward)
    }
}

/// A solid described as steps. The result is the last step unless `result` names another.
public struct CADRecipe: Codable, Equatable, Sendable {
    public var parameters: [String: CADValue]
    public var features: [CADFeature]
    public var result: String?

    public init(parameters: [String: CADValue] = [:], features: [CADFeature], result: String? = nil) {
        self.parameters = parameters
        self.features = features
        self.result = result
    }

    /// The same recipe always has the same hash; the engine caches by it.
    public var hash: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(self)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined().prefix(24).description
    }

    /// The recipe as the engine reads it: every formula already a number.
    func resolvedJSON() throws -> Any {
        let encoder = JSONEncoder()
        encoder.userInfo[CADResolver.userInfoKey] = try CADResolver(parameters: parameters)
        return try JSONSerialization.jsonObject(with: encoder.encode(self))
    }
}
