"""Crucible's CAD bridge: runs inside FreeCAD's `freecadcmd`, one JSON request per line on stdin.

FreeCAD prints its own progress to stdout, so every reply is one line of its own that starts with MARK.
The bridge keeps no state between requests: a recipe in, a solid (STEP, STL, numbers) out.
"""
import collections
import itertools
import json
import math
import os
import re
import shutil
import sys
import tempfile
import time
import traceback

import FreeCAD
import Part
import MeshPart
import Sketcher

MARK = "@@CAD "


def vec(point):
    return FreeCAD.Vector(*(point or (0, 0, 0)))


def tight_box(shape):
    """The box round a solid as small as it goes. `BoundBox` reaches out to the control points of a spline surface, so for a
    lofted or swept body it is wider than the body (20.45 mm for 20, in a probe)."""
    return shape.optimalBoundingBox(False, False)


PLANES = {
    "xy": FreeCAD.Rotation(),
    "xz": FreeCAD.Rotation(FreeCAD.Vector(1, 0, 0), 90),
    "yz": FreeCAD.Rotation(FreeCAD.Vector(1, 1, 1), 120),
}
POINT_KINDS = {"coincident", "distanceX", "distanceY"}


def arc_of(center, start, end):
    """The arc about `center` that runs counter-clockwise from `start` to `end`: the radius is the distance to `start`, and `end`
    only gives the direction in which the arc stops."""
    radius = (start - center).Length
    if radius < 1e-9:
        raise ValueError("an arc must start away from its centre")
    first = math.atan2(start.y - center.y, start.x - center.x)
    last = math.atan2(end.y - center.y, end.x - center.x)
    if last <= first:
        last += 2 * math.pi
    return Part.ArcOfCircle(Part.Circle(center, FreeCAD.Vector(0, 0, 1), radius), first, last)


class Sketches:
    """One scratch document holds every sketch of a request; the solver lives in its objects."""

    def __init__(self):
        self.doc = FreeCAD.newDocument("crucible")
        self.loose = []

    def close(self):
        FreeCAD.closeDocument(self.doc.Name)

    def make(self, spec):
        """The sketch object with its elements and constraints in, not solved yet."""
        sketch = self.doc.addObject("Sketcher::SketchObject", "S%d" % len(self.doc.Objects))
        rotation = PLANES[spec["plane"]]
        normal = rotation.multVec(FreeCAD.Vector(0, 0, 1))
        sketch.Placement = FreeCAD.Placement(normal * spec["offset"], rotation)
        for element in spec["elements"]:
            points = [FreeCAD.Vector(x, y, 0) for x, y in element["points"]]
            if element["kind"] == "line":
                geometry = Part.LineSegment(*points)
            elif element["kind"] == "arc":
                geometry = arc_of(*points)
            else:
                geometry = Part.Circle(points[0], FreeCAD.Vector(0, 0, 1), element["radius"])
            sketch.addGeometry(geometry, element["construction"])
        for constraint in spec["constraints"]:
            sketch.addConstraint(constraint_of(constraint))
        return sketch, normal

    def solve(self, feature_id, spec):
        sketch, normal = self.make(spec)
        code = sketch.solve()
        if code != 0:
            raise ValueError(
                "sketch is over-constrained or contradictory (solver code %d, conflicting constraints %s, redundant %s)"
                % (code, list(sketch.ConflictingConstraints), list(sketch.RedundantConstraints))
            )
        self.doc.recompute()
        if sketch.DoF > 0:
            self.loose.append({"feature": feature_id, "freedom": sketch.DoF})
        return sketch, normal

    def face_of(self, feature, shapes):
        sketch, normal = self.solve(feature["id"], feature["sketch"])
        wires = sketch.Shape.Wires
        if not wires:
            raise ValueError("the sketch has no closed outline")
        face = Part.makeFace(wires, "Part::FaceMakerBullseye")
        return face, normal


def constraint_of(c):
    kind = c["kind"]
    first, second, value = c.get("first"), c.get("second"), c.get("value")
    a = (first["element"], first["point"]) if first else None
    b = (second["element"], second["point"]) if second else None
    if kind == "coincident":
        return Sketcher.Constraint("Coincident", *a, *b)
    if kind in ("horizontal", "vertical"):
        name = kind.capitalize()
        return Sketcher.Constraint(name, *a, *b) if b else Sketcher.Constraint(name, a[0])
    if kind == "tangent" and first["point"] and second["point"]:
        return Sketcher.Constraint("Tangent", *a, *b)  # two ends that meet and run on smoothly
    if kind in ("parallel", "perpendicular", "equal", "tangent"):
        return Sketcher.Constraint(kind.capitalize(), a[0], b[0])
    if kind in ("radius", "diameter"):
        return Sketcher.Constraint(kind.capitalize(), a[0], value)
    if kind in ("distance", "distanceX", "distanceY"):
        name = {"distance": "Distance", "distanceX": "DistanceX", "distanceY": "DistanceY"}[kind]
        if b:
            return Sketcher.Constraint(name, *a, *b, value)
        if a[1] == 0:
            return Sketcher.Constraint(name, a[0], value)  # the length of one line
        return Sketcher.Constraint(name, -1, 1, *a, value)  # from the origin to a point
    raise ValueError("unknown constraint %r" % kind)


def pick_edges(shape, rule, within=None):
    """The edges the word `rule` names; of those, the ones lying wholly inside the box between two corners `within` when one is given."""
    box = tight_box(shape)
    tol = 1e-6

    def axis_parallel(edge, axis):
        if edge.Curve.TypeId != "Part::GeomLine":
            return False
        d = edge.Vertexes[-1].Point - edge.Vertexes[0].Point
        return d.Length > tol and all(abs(d[i]) < tol for i in range(3) if i != axis)

    def flat_at(edge, z):
        return all(abs(v.Point.z - z) < tol for v in edge.Vertexes)

    tests = {
        "all": lambda e: True,
        "vertical": lambda e: axis_parallel(e, 2),
        "top": lambda e: flat_at(e, box.ZMax),
        "bottom": lambda e: flat_at(e, box.ZMin),
        "parallel-x": lambda e: axis_parallel(e, 0),
        "parallel-y": lambda e: axis_parallel(e, 1),
        "parallel-z": lambda e: axis_parallel(e, 2),
    }
    if rule not in tests:
        raise ValueError("unknown edge rule %r" % rule)
    picked = [e for e in shape.Edges if tests[rule](e)]
    where = ""
    if within is not None:
        if len(within) != 2 or any(len(corner) != 3 for corner in within):
            raise ValueError("within must be two opposite corners [x, y, z] of a box")
        low = [min(a, b) for a, b in zip(*within)]
        high = [max(a, b) for a, b in zip(*within)]
        picked = [e for e in picked if edge_inside(e, low, high, tol)]
        where = " within the box from %s to %s" % (low, high)
    if not picked:
        raise ValueError("edge rule %r matches no edge%s" % (rule, where))
    return picked


def edge_inside(edge, low, high, tol):
    box = edge.optimalBoundingBox(False, False)
    near, far = (box.XMin, box.YMin, box.ZMin), (box.XMax, box.YMax, box.ZMax)
    return all(low[i] - tol <= near[i] and far[i] <= high[i] + tol for i in range(3))


def tapered(face, normal, distance, angle):
    """`face` pushed out by `distance` along `normal` with its walls leaning in by `angle` degrees (out when negative): the far end
    is the outline moved in by distance x tan(angle) on each side, and the walls run straight between the two."""
    if abs(angle) >= 90:
        raise ValueError("taper must be between -90 and 90 degrees, not %g" % angle)
    if len(face.Wires) != 1:
        raise ValueError("a taper needs one closed outline, not %d outlines: taper the outline and cut the hole in another step" % len(face.Wires))
    shrink = abs(distance) * math.tan(math.radians(angle))
    try:
        far = face.makeOffset2D(-shrink, 2)
    except Exception as err:  # the kernel's words for an outline with nothing left are "offset result has no wires"
        raise ValueError("a taper of %g degrees over %g mm takes %.4g mm off each side, more than the outline has (%s)" % (angle, abs(distance), shrink, err)) from None
    if len(far.Faces) != 1 or len(far.Wires) != 1:
        raise ValueError("a taper of %g degrees over %g mm breaks the outline into pieces: use a smaller taper or distance" % (angle, abs(distance)))
    far.translate(normal * distance)
    return Part.makeLoft([face.OuterWire, far.Wires[0]], True, True)


MAX_COPIES = 200
GEAR_TEETH = (6, 200)
GEAR_ANGLE = (10, 30)
# FreeCAD's helix drifts off its cylinder past about 35 turns, silently (40 turns come out 14 % short in volume).
SPRING_TURNS = 30


def array_of(feature, source):
    """The copies of `source` merged into one solid: a row along `step`, or a ring about an axis through `at`."""
    count = feature["count"]
    if abs(count - round(count)) > 1e-9 or not 1 <= round(count) <= MAX_COPIES:
        raise ValueError("count must be a whole number from 1 to %d, not %s" % (MAX_COPIES, count))
    count = int(round(count))
    circular = feature["kind"] == "circular_array"
    if circular and feature["axis"] not in AXES:
        raise ValueError("axis must be x, y or z, not %r" % feature["axis"])
    # A full circle is spaced round, so that the last copy stops one step short of the first; a part of one runs from the
    # first copy to the last.
    angle = feature.get("angle", 360)
    each = angle / count if abs(angle - 360) < 1e-9 else angle / max(count - 1, 1)
    copies = [source]
    for index in range(1, count):
        copy = source.copy()
        if circular:
            copy.rotate(vec(feature.get("at")), FreeCAD.Vector(*AXES[feature["axis"]]), each * index)
        else:
            copy.translate(vec(feature["step"]) * index)
        copies.append(copy)
    return copies[0].multiFuse(copies[1:]).removeSplitter() if count > 1 else source


def open_faces(shape, names):
    """The flat faces a shell leaves open: for each name, every face that looks that way at the outermost level."""
    opened = {}  # by face number, so that two names for one direction (top and +z) open a face once
    for name in names:
        if name not in FACINGS:
            raise ValueError("unknown face %r" % name)
        direction = FreeCAD.Vector(*FACINGS[name])
        faces = flat_faces(shape, direction)
        if not faces:
            raise Refused("the solid has no flat face looking %s" % name)
        outermost = max(face.CenterOfMass.dot(direction) for _, face, _ in faces)
        opened.update({index: face for index, face, _ in faces if abs(face.CenterOfMass.dot(direction) - outermost) < 1e-6})
    return list(opened.values())


def widest_wall(shape, names):
    """The wall at which no cavity is left: half of each side of the box round the solid, the whole of a side that is open at one
    end, nothing of a side that is open at both. Past it FreeCAD may answer with a solid that is wrong and yet valid."""
    box = tight_box(shape)
    ends = {}
    for name in names:
        direction = FACINGS[name]
        axis = max(range(3), key=lambda index: abs(direction[index]))
        ends.setdefault(axis, set()).add(direction[axis] > 0)
    limit = math.inf
    for axis, extent in enumerate((box.XLength, box.YLength, box.ZLength)):
        open_ends = len(ends.get(axis, ()))
        if open_ends < 2:
            limit = min(limit, extent if open_ends == 1 else extent / 2)
    return limit


def shell_of(feature, base):
    """`base` hollowed to a wall that grows inward, with the faces named left open."""
    wall = feature["distance"]
    if wall <= 0:
        raise ValueError("the wall must be thicker than nothing, not %.4g mm" % wall)
    opened = open_faces(base, feature["faces"])
    limit = widest_wall(base, feature["faces"])
    if wall >= limit:
        raise ValueError("a wall of %.4g mm does not fit in the solid, which has room for less than %.4g mm; use a thinner wall" % (wall, limit))
    try:
        shell = base.makeThickness(opened, -wall, 1e-3)
    except Exception as error:
        raise ValueError("a wall of %.4g mm cannot be made in the solid (%s); use a thinner wall" % (wall, str(error) or "no reason given"))
    # A wall that is too thick for a part of the solid comes back as the solid it started from, or as nonsense.
    if not shell.isValid() or not 0 < shell.Volume < base.Volume * (1 - 1e-9):
        raise ValueError("a wall of %.4g mm does not fit in the solid; use a thinner wall" % wall)
    return shell


def hole_radius(feature):
    """The radius of a hole: the one given, or the one of its thread: the tap drill, and with a `fit` the clearance hole of that
    series for a bolt of the size."""
    thread, fit = feature.get("thread"), feature.get("fit")
    if thread is None:
        if fit is not None:
            raise ValueError("a fit goes with a thread")
        return feature["radius"]
    if feature.get("radius") is not None:
        raise ValueError("give a radius or a thread, not both")
    fit = fit or "tap"
    if fit not in HOLE_FITS:
        raise ValueError("no fit %s: the fits are %s" % (fit, ", ".join(HOLE_FITS)))
    return getattr(sized(thread), fit) / 2


def hole_of(feature, base):
    """`base` with a hole drilled from `at` along `axis`, and at its mouth a counterbore (a wider hole to `height`) or a
    countersink (a cone of the included `angle`, narrowing to the hole)."""
    if feature["axis"] not in AXES:
        raise ValueError("axis must be x, y or z, not %r" % feature["axis"])
    if feature["distance"] == 0:
        raise ValueError("distance must not be 0")
    direction = FreeCAD.Vector(*AXES[feature["axis"]]) * (1 if feature["distance"] > 0 else -1)
    depth, radius, mouth = abs(feature["distance"]), hole_radius(feature), vec(feature.get("at"))
    tool = Part.makeCylinder(radius, depth, mouth, direction)
    head = feature.get("headRadius")
    if head is not None:
        if head <= radius:
            raise ValueError("headRadius must be wider than the hole, which is %.4g mm in radius" % radius)
        if feature.get("height") is not None:
            name, sink = "counterbore", feature["height"]
            widening = Part.makeCylinder(head, sink, mouth, direction)
        elif feature.get("angle") is not None:
            if not 0 < feature["angle"] < 180:
                raise ValueError("the angle of a countersink must be between 0 and 180 degrees, not %.4g" % feature["angle"])
            name, sink = "countersink", (head - radius) / math.tan(math.radians(feature["angle"] / 2))
            widening = Part.makeCone(head, radius, sink, mouth, direction)
        else:
            raise ValueError("a headRadius needs a height or an angle")
        if sink >= depth:
            raise ValueError("the %s must be shallower than the hole, which is %.4g mm deep" % (name, depth))
        tool = tool.fuse(widening)
    return base.cut(tool)


def spring_of(feature):
    """A coil spring: a round wire swept along a right-handed helix about the z axis. `radius` is the outer radius of the coil, so the
    wire winds about radius - wire / 2; each of the `turns` rises (height - wire) / turns, and the wire starts at (middle, 0), its
    lowest point a hair above the plane z of `at`. The volume of a tube along a curve is its section times the curve's length."""
    radius, wire, height, turns = feature["radius"], feature["wire"], feature["height"], feature["turns"]
    if not (radius > 0 and wire > 0 and height > 0):
        raise ValueError("the radius, the wire and the height must be above 0, not %s, %s and %s" % (radius, wire, height))
    if not 0 < turns <= SPRING_TURNS:
        raise ValueError("turns must be above 0 and at most %d (a longer coil is wound in parts: make two springs and join them), not %s" % (SPRING_TURNS, turns))
    if wire >= radius:
        raise ValueError("the wire (%g mm) must be thinner than the radius of the coil (%g mm), or the coil has no hole through it" % (wire, radius))
    if height <= wire:
        raise ValueError("the height (%g mm) must be more than the wire (%g mm) it is wound of" % (height, wire))
    pitch = (height - wire) / turns
    if pitch <= wire:
        raise ValueError(
            "the pitch, %.3g mm a turn, is not more than the wire, %g mm, so the coils would overlap: make the height more than %.4g mm or take at most %.4g turns"
            % (pitch, wire, wire * (turns + 1), (height - wire) / wire))
    middle = radius - wire / 2
    helix = Part.makeHelix(pitch, pitch * turns, middle)
    helix.translate(FreeCAD.Vector(0, 0, wire / 2))
    # The wire's section is a circle square to the helix at its start, where it runs along (0, 2 pi middle, pitch).
    section = Part.Wire(Part.makeCircle(wire / 2, FreeCAD.Vector(middle, 0, wire / 2), FreeCAD.Vector(0, 2 * math.pi * middle, pitch)))
    body = Part.Wire(helix).makePipeShell([section], True, True)
    body.translate(vec(feature.get("at")))
    return body


def gear_of(feature):
    """A spur gear: the involute outline FreeCAD's PartDesign draws for `module` and the number of teeth (`count`), pushed `height`
    along z, with a bore of `radius` cut through when there is one, then moved to `at`. A tooth points along +x."""
    teeth, module, height = feature["count"], feature["module"], feature["height"]
    if abs(teeth - round(teeth)) > 1e-9 or not GEAR_TEETH[0] <= round(teeth) <= GEAR_TEETH[1]:
        raise ValueError("a gear needs a whole number of teeth from %d to %d, not %s" % (GEAR_TEETH + (teeth,)))
    if not (module > 0 and height > 0):
        raise ValueError("the module and the thickness must be above 0, not %s and %s" % (module, height))
    angle = feature.get("angle", 20)
    if not GEAR_ANGLE[0] <= angle <= GEAR_ANGLE[1]:
        raise ValueError("the pressure angle must be %g to %g degrees (14.5, 20 and 25 are the usual ones), not %s" % (GEAR_ANGLE + (angle,)))
    teeth = int(round(teeth))
    bore = feature.get("radius")
    roots = module * (teeth / 2.0 - 1.25)
    if bore is not None and not 0 < bore < roots:
        raise ValueError("the bore must have a radius above 0 and below the roots of the teeth, %.4g mm from the axis, not %s" % (roots, bore))
    from fcgear import fcgear, involute
    outline = fcgear.FCWireBuilder()
    involute.CreateExternalGear(outline, module, teeth, angle)
    body = Part.Face(Part.Wire([edge.toShape() for edge in outline.wire])).extrude(FreeCAD.Vector(0, 0, height))
    if bore is not None:
        body = body.cut(Part.makeCylinder(bore, height + 2, FreeCAD.Vector(0, 0, -1)))
    body.translate(vec(feature.get("at")))
    return body


FONT_DIR = os.path.normpath(os.path.join(FreeCAD.getResourceDir(), "..", "fonts")) + "/"
FONT_FILE = "DejaVuSans.ttf"
TEXT_LONGEST = 200


def letter_faces(letters, size):
    """The face of each character of `letters` drawn in DejaVu Sans at a font size, None for a space. A letter made of several
    outlines (an i, a letter with a counter) is a compound of faces, the counters left open."""
    drawn = Part.makeWireString(letters, FONT_DIR, FONT_FILE, size, 0)
    return [Part.makeFace(wires, "Part::FaceMakerBullseye") if wires else None for wires in drawn]


def text_of(feature):
    """Words as solids: DejaVu Sans, FreeCAD's own font, with capitals `capHeight` tall and `height` thick along z from the plane z
    of `at`. The lower left corner of the box round the letters stands at `at`, or its middle when `centered`."""
    words, cap, thickness = feature["text"], feature["capHeight"], feature["height"]
    if not words.strip():
        raise ValueError("the text has nothing to draw")
    if len(words) > TEXT_LONGEST:
        raise ValueError("the text is longer than %d characters, %d" % (TEXT_LONGEST, len(words)))
    if not cap > 0:
        raise ValueError("capHeight must be above 0 mm, not %s" % cap)
    if thickness == 0:
        raise ValueError("height must not be 0 mm")
    # The font size is not the height of a capital: measure an H, so that the capHeight is the one asked for.
    size = cap / letter_faces("H", 1)[0].BoundBox.YMax
    # A letter the font lacks is drawn as the same empty box whatever it is; that is no letter, so it is refused.
    empty = letter_faces("\uffff", size)[0].Area
    faces = letter_faces(words, size)
    lacking = sorted({char for char, face in zip(words, faces) if face is not None and abs(face.Area - empty) < 1e-6 * empty})
    if lacking:
        raise ValueError("the font, DejaVu Sans, has no letters for %s" % ", ".join(lacking))
    shape = Part.makeCompound([face.extrude(FreeCAD.Vector(0, 0, thickness)) for face in faces if face is not None])
    box = tight_box(shape)
    centre = bool(feature.get("centered"))
    at = vec(feature.get("at"))
    shape.translate(FreeCAD.Vector(
        at.x - ((box.XMin + box.XMax) / 2 if centre else box.XMin), at.y - ((box.YMin + box.YMax) / 2 if centre else box.YMin), at.z))
    return shape


# The metric sizes of the coarse thread, in mm: the thread's diameter; the width across flats of the hexagon head screw (ISO 4017)
# and of the hexagon nut (ISO 4032), and the screw's head height and the nut's thickness; the clearance holes of the three series
# of ISO 273 (the fine one is also the hole of the plain washer, ISO 7089); the tap drill, which the thread is cut in; and the
# outside diameter and the thickness of the washer. They come from tables of suppliers (Boellhoff, boltsparts, McMaster-Carr),
# not from the standards; the head height of M20 is not checked.
Fastener = collections.namedtuple("Fastener", "diameter flats head nut fine medium coarse tap outside washer")
FASTENERS = {
    "M3": Fastener(3, 5.5, 2.0, 2.4, 3.2, 3.4, 3.6, 2.5, 7, 0.5),
    "M4": Fastener(4, 7, 2.8, 3.2, 4.3, 4.5, 4.8, 3.3, 9, 0.8),
    "M5": Fastener(5, 8, 3.5, 4.7, 5.3, 5.5, 5.8, 4.2, 10, 1.0),
    "M6": Fastener(6, 10, 4.0, 5.2, 6.4, 6.6, 7, 5.0, 12, 1.6),
    "M8": Fastener(8, 13, 5.3, 6.8, 8.4, 9, 10, 6.8, 16, 1.6),
    "M10": Fastener(10, 16, 6.4, 8.4, 10.5, 11, 12, 8.5, 20, 2.0),
    "M12": Fastener(12, 18, 7.5, 10.8, 13, 13.5, 14.5, 10.2, 24, 2.5),
    "M16": Fastener(16, 24, 10.0, 14.8, 17, 17.5, 18.5, 14, 30, 3.0),
    "M20": Fastener(20, 30, 12.5, 18.0, 21, 22, 24, 17.5, 37, 3.0),
}
HOLE_FITS = ("tap", "fine", "medium", "coarse")
# The head of a socket head cap screw (ISO 4762) by thread, in mm: its diameter and height, the width across flats of the hexagon
# socket and the depth of the socket. As suppliers print them (boltsparts, McMaster-Carr); not checked against the standard.
SOCKET_HEADS = {
    "M3": (5.5, 3, 2.5, 1.3), "M4": (7, 4, 3, 2), "M5": (8.5, 5, 4, 2.5), "M6": (10, 6, 5, 3), "M8": (13, 8, 6, 4),
    "M10": (16, 10, 8, 5), "M12": (18, 12, 10, 6), "M16": (24, 16, 14, 8), "M20": (30, 20, 17, 10),
}
HEADS = ("hex", "socket")
# The parallel keys of DIN 6885-1, form A (rounded ends), by the diameter of the shaft: for a shaft over the first and up to the second
# diameter, the width and the height of the key, in mm. As suppliers print them; not checked against the standard.
KEYS = (
    (6, 8, 2, 2), (8, 10, 3, 3), (10, 12, 4, 4), (12, 17, 5, 5), (17, 22, 6, 6), (22, 30, 8, 7), (30, 38, 10, 8), (38, 44, 12, 8),
    (44, 50, 14, 9), (50, 58, 16, 10), (58, 65, 18, 11), (65, 75, 20, 12), (75, 85, 22, 14), (85, 95, 25, 14), (95, 110, 28, 16),
)
# The deep groove ball bearings of ISO 15 by number (series 60, 62 and 63, and the miniature ones 623 to 609): the bore, the outside
# diameter and the width, in mm. As suppliers print them; not checked against the standard.
BEARINGS = {
    "6000": (10, 26, 8), "6001": (12, 28, 8), "6002": (15, 32, 9), "6003": (17, 35, 10), "6004": (20, 42, 12), "6005": (25, 47, 12),
    "6006": (30, 55, 13), "6007": (35, 62, 14), "6008": (40, 68, 15), "6009": (45, 75, 16), "6010": (50, 80, 16),
    "6200": (10, 30, 9), "6201": (12, 32, 10), "6202": (15, 35, 11), "6203": (17, 40, 12), "6204": (20, 47, 14), "6205": (25, 52, 15),
    "6206": (30, 62, 16), "6207": (35, 72, 17), "6208": (40, 80, 18), "6209": (45, 85, 19), "6210": (50, 90, 20),
    "6300": (10, 35, 11), "6301": (12, 37, 12), "6302": (15, 42, 13), "6303": (17, 47, 14), "6304": (20, 52, 15), "6305": (25, 62, 17),
    "6306": (30, 72, 19), "6307": (35, 80, 21), "6308": (40, 90, 23), "6309": (45, 100, 25), "6310": (50, 110, 27),
    "623": (3, 10, 4), "624": (4, 13, 5), "625": (5, 16, 5), "626": (6, 19, 6), "607": (7, 19, 6), "608": (8, 22, 7), "609": (9, 24, 7),
}


def sized(thread):
    """The sizes of the thread `thread` ("M8"), or a refusal that lists the threads there are."""
    size = FASTENERS.get(thread)
    if size is None:
        raise ValueError("no thread %s: the sizes are %s" % (thread, ", ".join(FASTENERS)))
    return size


def hexagon(flats, height):
    """A hexagonal prism standing on the plane z = 0, `flats` across its flat sides, with a corner pointing along +x."""
    corner = flats / math.sqrt(3)
    points = [FreeCAD.Vector(corner * math.cos(math.pi / 3 * i), corner * math.sin(math.pi / 3 * i), 0) for i in range(7)]
    return Part.Face(Part.makePolygon(points)).extrude(FreeCAD.Vector(0, 0, height))


def fastener_of(feature):
    """A bolt, a nut or a washer of a metric thread, drawn without the thread and without the chamfers. The bolt hangs from its
    head, a hexagon or a round head with a hexagon socket: the bearing face of the head on the plane z of `at`, the head above it
    and the shank, as thick as the thread, below. The nut and the washer stand on that plane."""
    size = sized(feature["thread"])
    if feature["kind"] == "bolt":
        length = feature["length"]
        if not length > 0:
            raise ValueError("length must be above 0 mm, not %s" % length)
        head = feature.get("head") or "hex"
        if head not in HEADS:
            raise ValueError("head must be hex or socket, not %r" % head)
        shank = Part.makeCylinder(size.diameter / 2, length, FreeCAD.Vector(0, 0, -length))
        if head == "socket":
            width, height, flats, depth = SOCKET_HEADS[feature["thread"]]
            # The socket is longer than its depth, so that its end does not lie on the top of the head.
            socket = hexagon(flats, depth + 1)
            socket.translate(FreeCAD.Vector(0, 0, height - depth))
            top = Part.makeCylinder(width / 2, height).cut(socket)
        else:
            top = hexagon(size.flats, size.head)
        shape = top.fuse(shank).removeSplitter()
    elif feature["kind"] == "nut":
        # The bore is longer than the nut, so that its ends do not lie on the nut's faces.
        shape = hexagon(size.flats, size.nut).cut(Part.makeCylinder(size.diameter / 2, size.nut + 2, FreeCAD.Vector(0, 0, -1)))
    else:
        bore = Part.makeCylinder(size.fine / 2, size.washer + 2, FreeCAD.Vector(0, 0, -1))
        shape = Part.makeCylinder(size.outside / 2, size.washer).cut(bore)
    shape.translate(vec(feature.get("at")))
    return shape


def key_of(feature):
    """A parallel key for a shaft of `shaft` mm: its width and height from the table, its ends half circles of the width, `length`
    long with them. It lies along +x from `at`, the width centred on y of `at`, the height standing on the plane z of `at`."""
    shaft, length = feature["shaft"], feature["length"]
    for over, up_to, width, height in KEYS:
        if over < shaft <= up_to:
            break
    else:
        raise ValueError("no key for a shaft of %g mm: the keys of DIN 6885 are for shafts over 6 and up to 110 mm" % shaft)
    if not length > width:
        raise ValueError("length must be above the width of the key, %g mm, not %g" % (width, length))
    radius = width / 2
    body = Part.makeBox(length - width, width, height, FreeCAD.Vector(radius, -radius, 0))
    ends = [Part.makeCylinder(radius, height, FreeCAD.Vector(x, 0, 0)) for x in (radius, length - radius)]
    shape = body.fuse(ends[0]).fuse(ends[1]).removeSplitter()
    shape.translate(vec(feature.get("at")))
    return shape


def bearing_of(feature):
    """A deep groove ball bearing of the number `designation`, drawn as one ring of the bore, the outside diameter and the width the
    number gives, standing on the plane z of `at` with its axis along z. What follows the number (6204-2RS, 6204 ZZ) is left out."""
    given = str(feature["designation"])
    size = BEARINGS.get("".join(itertools.takewhile(str.isdigit, given.strip())))
    if size is None:
        raise ValueError("no bearing %s: the bearings are %s" % (given, ", ".join(BEARINGS)))
    bore, outside, width = size
    shape = Part.makeCylinder(outside / 2, width).cut(Part.makeCylinder(bore / 2, width + 2, FreeCAD.Vector(0, 0, -1)))
    shape.translate(vec(feature.get("at")))
    return shape


def mirror_of(feature, base):
    """`base` joined to its mirror image in the plane through `at` that stands square to `axis`."""
    if feature["axis"] not in AXES:
        raise ValueError("axis must be x, y or z, not %r" % feature["axis"])
    image = base.mirror(vec(feature.get("at")), FreeCAD.Vector(*AXES[feature["axis"]]))
    return base.fuse(image).removeSplitter()


def loft_of(feature, sketches):
    """The solid through the outlines of `sections`, in order: smooth, or ruled with straight lines between them."""
    sections = feature["sections"]
    if len(sections) < 2:
        raise ValueError("a loft needs at least two sections, not %d" % len(sections))
    outlines = []
    for number, section in enumerate(sections, 1):
        sketch, _ = sketches.solve(feature["id"], section)
        wires = sketch.Shape.Wires
        if len(wires) != 1 or not wires[0].isClosed():
            raise ValueError("section %d must be one closed outline, not %d outlines" % (number, len(wires)))
        outlines.append(wires[0])
    return Part.makeLoft(outlines, True, bool(feature.get("ruled")))


def swept_path(points, radius):
    """The wire through `points`: straight lines, and at each corner an arc of `radius` that touches both lines."""
    tol = 1e-6
    count = len(points)
    for number in range(1, count):
        if (points[number] - points[number - 1]).Length < tol:
            raise ValueError("point %d of the path repeats the point before it" % (number + 1))
    if (points[-1] - points[0]).Length < tol:
        raise ValueError("the path must not close on itself: its last point is its first")
    lengths = [(points[number + 1] - points[number]).Length for number in range(count - 1)]
    directions = [(points[number + 1] - points[number]) * (1 / lengths[number]) for number in range(count - 1)]
    # How far before a corner the straight part stops: r tan(turn / 2), the turn being the angle the path bends through.
    stops = [0.0] * count
    for number in range(1, count - 1):
        turn = math.acos(max(-1.0, min(1.0, directions[number - 1].dot(directions[number]))))
        if turn < 1e-6:
            # Straight on: three points on one slanted line differ in the last digit of the dot product, which is a turn of 1e-8.
            continue
        if turn > math.pi - 1e-6:
            raise ValueError("the path turns back on itself at point %d" % (number + 1))
        if not radius or radius <= 0:
            raise ValueError("the path turns at point %d: give a radius to bend it to" % (number + 1))
        stops[number] = radius * math.tan(turn / 2)
    for number in range(count - 1):
        need = stops[number] + stops[number + 1]
        if need > lengths[number] + 1e-9:
            if stops[number] > 0 and stops[number + 1] > 0:
                raise ValueError("the bends at points %d and %d need %g mm of the %g mm between them: use a smaller radius"
                                 % (number + 1, number + 2, need, lengths[number]))
            raise ValueError("the bend at point %d needs %g mm of the %g mm segment next to it: use a smaller radius"
                             % (number + 2 if stops[number + 1] > 0 else number + 1, need, lengths[number]))
    edges = []
    for number in range(count - 1):
        start = points[number] + directions[number] * stops[number]
        end = points[number + 1] - directions[number] * stops[number + 1]
        if (end - start).Length > tol:
            edges.append(Part.LineSegment(start, end).toShape())
        corner = number + 1
        if corner < count - 1 and stops[corner] > 0:
            turn = math.acos(max(-1.0, min(1.0, directions[number].dot(directions[corner]))))
            inward = directions[corner] - directions[number]
            inward.normalize()
            middle = points[corner] + inward * (radius / math.cos(turn / 2) - radius)
            edges.append(Part.Arc(end, middle, points[corner] + directions[corner] * stops[corner]).toShape())
    return Part.Wire(edges)


def sweep_of(feature, shapes, sketches):
    """The outline of the sketch pushed along `path`, bent to `radius` at its corners."""
    points = [vec(point) for point in feature["path"]]
    if len(points) < 2:
        raise ValueError("a sweep needs a path of at least two points, not %d" % len(points))
    path = swept_path(points, feature.get("radius"))
    face, normal = sketches.face_of(feature, shapes)
    plane, offset = feature["sketch"]["plane"], feature["sketch"]["offset"]
    first = points[1] - points[0]
    if first.cross(normal).Length > 1e-6 * first.Length:
        raise ValueError("the sketch plane %s must stand square to the first segment of the path, which runs (%g, %g, %g); "
                         "the normal of that plane is (%g, %g, %g)" % (plane, first.x, first.y, first.z, normal.x, normal.y, normal.z))
    apart = abs((points[0] - normal * offset).dot(normal))
    if apart > 1e-6:
        raise ValueError("the sketch must lie on a plane through the first point of the path: plane %s with offset %g is %g mm from it"
                         % (plane, offset, apart))
    solid = path.makePipe(face)
    return solid.Solids[0] if len(solid.Solids) == 1 else solid


def moved_of(feature, base):
    """A copy of `base` moved by `step`."""
    shape = base.copy()
    shape.translate(vec(feature["step"]))
    return shape


def turned_of(feature, base):
    """A copy of `base` turned by `angle` degrees about the axis through `at`."""
    if feature["axis"] not in AXES:
        raise ValueError("axis must be x, y or z, not %r" % feature["axis"])
    shape = base.copy()
    shape.rotate(vec(feature.get("at")), FreeCAD.Vector(*AXES[feature["axis"]]), feature["angle"])
    return shape


def material_along(shape, point, direction):
    """Where `shape` has material on the line through `point` along the unit vector `direction`: each stretch as (start, end),
    both measured along `direction`, in order."""
    box = tight_box(shape)
    reach = box.DiagonalLength + box.Center.distanceToPoint(point) + 1
    line = Part.LineSegment(point - direction * reach, point + direction * reach).toShape()
    stretches = []
    for piece in shape.common(line).Edges:
        ends = [vertex.Point.dot(direction) for vertex in piece.Vertexes]
        stretches.append((min(ends), max(ends)))
    return sorted(stretches)


TOUCH = 1e-3  # mm: how far off the sheet's edge a flange's line may be drawn, and how far from the line the sheet is looked for


def flange_frame(feature, base):
    """Where a flange bends, read off the sheet `base`: the start of the line on the sheet's edge at the sheet's underside (the
    side the wall rises from is the top), three unit directions square to one another (along the line, the way the wall rises, out
    of the edge), the sheet's thickness, and the length of the line."""
    if feature["toward"] not in FACINGS:
        raise ValueError("unknown face %r" % feature["toward"])
    up = FreeCAD.Vector(*FACINGS[feature["toward"]])
    start, end = vec(feature["from"]), vec(feature["to"])
    span = end - start
    if span.Length < 1e-6:
        raise ValueError("the line from %s to %s has no length" % (describe(start), describe(end)))
    if abs(span.dot(up)) > 1e-6 * span.Length:
        raise ValueError("the line from %s to %s must run square to toward (%s), the way the wall rises" % (describe(start), describe(end), feature["toward"]))
    along = span - up * span.dot(up)
    length = along.Length
    along.normalize()
    side = along.cross(up)
    middle = (start + end) * 0.5
    layers = {sign: material_along(base, middle + side * (sign * TOUCH), up) for sign in (1, -1)}
    held = [sign for sign in layers if layers[sign]]
    if len(held) != 1:
        raise ValueError(
            "the line from %s to %s is not along an edge of the sheet: the sheet is on %s of it" % (describe(start), describe(end), "both sides" if held else "neither side")
        )
    sign = held[0]
    outward = side * -sign
    if len(layers[sign]) != 1:
        raise ValueError("the solid has %d layers along toward at the middle of the line, and a flange bends one sheet" % len(layers[sign]))
    low, high = layers[sign][0]
    # The edge is where the sheet ends along `outward`, found from a point inside the sheet half way through its thickness.
    inside = middle + side * (sign * TOUCH)
    inside = inside + up * ((low + high) / 2 - inside.dot(up))
    here = inside.dot(outward)
    edge = next(far for near, far in material_along(base, inside, outward) if near <= here <= far)
    return outward * edge + up * low + along * start.dot(along), along, up, outward, high - low, length


def flange_of(feature, base):
    """`base`, a sheet, with the edge along the line `from` to `to` bent: a bend of `radius` that turns through `angle` degrees,
    then a straight wall of `height` mm, as thick as the sheet. The section is drawn square to the line and pushed along it."""
    radius, height, angle = feature.get("radius"), feature["height"], feature.get("angle", 90)
    if not 0 < angle <= 180:
        raise ValueError("angle must be more than 0 and at most 180 degrees, not %.4g" % angle)
    if height <= 0:
        raise ValueError("height must be more than 0 mm, not %.4g" % height)
    if radius is not None and radius <= 0:
        raise ValueError("radius must be more than 0 mm, not %.4g" % radius)
    origin, along, up, outward, thickness, length = flange_frame(feature, base)
    radius = thickness if radius is None else radius
    turn = math.radians(angle)

    def point(across, rise):
        return origin + outward * across + up * rise

    def on_bend(rho, phi):  # the bend turns about a line one radius above the sheet, at its edge, from straight below it
        return point(rho * math.cos(phi), thickness + radius + rho * math.sin(phi))

    end, middle = turn - math.pi / 2, turn / 2 - math.pi / 2
    lean = (outward * math.cos(turn) + up * math.sin(turn)) * height
    inner, outer = on_bend(radius, end), on_bend(radius + thickness, end)
    section = Part.Face(Part.Wire([
        Part.Arc(point(0, thickness), on_bend(radius, middle), inner).toShape(),
        Part.LineSegment(inner, inner + lean).toShape(),
        Part.LineSegment(inner + lean, outer + lean).toShape(),
        Part.LineSegment(outer + lean, outer).toShape(),
        Part.Arc(outer, on_bend(radius + thickness, middle), point(0, 0)).toShape(),
        Part.LineSegment(point(0, 0), point(0, thickness)).toShape(),
    ]))
    bend = section.extrude(along * length)
    joined = base.fuse(bend).removeSplitter()
    overlap = base.Volume + bend.Volume - joined.Volume
    if overlap > 1e-6 * joined.Volume:
        raise ValueError("the flange runs into the solid it bends from, over %.4g mm3: use a bigger radius, a smaller angle or a lower wall" % overlap)
    return joined


def solid_of(feature, shapes, sketches, imports):
    kind = feature["kind"]
    if kind == "import":
        shape = Part.read(os.path.join(imports, feature["file"] + ".step"))
        return shape.Solids[0] if len(shape.Solids) == 1 else shape
    if kind in ("pad", "pocket", "revolve"):
        face, normal = sketches.face_of(feature, shapes)
        if kind == "revolve":
            rotation = PLANES[feature["sketch"]["plane"]]
            axis = rotation.multVec(FreeCAD.Vector(*((1, 0, 0) if feature.get("axis") == "x" else (0, 1, 0))))
            origin = normal * feature["sketch"]["offset"]
            body = face.revolve(origin, axis, feature["angle"])
        elif feature.get("taper"):
            body = tapered(face, normal, feature["distance"], feature["taper"])
        else:
            body = face.extrude(normal * feature["distance"])
        base = shapes[feature["base"]] if feature.get("base") else None
        if kind == "pocket":
            return base.cut(body)
        return base.fuse(body).removeSplitter() if base else body
    if kind in ("fillet", "chamfer"):
        base = shapes[feature["base"]]
        edges = pick_edges(base, feature.get("edges") or "all", feature.get("within"))
        size = feature["radius"] if kind == "fillet" else feature["distance"]
        return base.makeFillet(size, edges) if kind == "fillet" else base.makeChamfer(size, edges)
    if kind == "box":
        length, width, height = feature["size"]
        return Part.makeBox(length, width, height, vec(feature.get("at")))
    if kind == "cylinder":
        return Part.makeCylinder(feature["radius"], feature["height"], vec(feature.get("at")))
    if kind == "sphere":
        return Part.makeSphere(feature["radius"], vec(feature.get("at")))
    if kind == "spring":
        return spring_of(feature)
    if kind == "gear":
        return gear_of(feature)
    if kind == "text":
        return text_of(feature)
    if kind in ("bolt", "nut", "washer"):
        return fastener_of(feature)
    if kind == "key":
        return key_of(feature)
    if kind == "bearing":
        return bearing_of(feature)
    if kind in ("linear_array", "circular_array"):
        return array_of(feature, shapes[feature["base"]])
    if kind == "shell":
        return shell_of(feature, shapes[feature["base"]])
    if kind == "mirror":
        return mirror_of(feature, shapes[feature["base"]])
    if kind == "hole":
        return hole_of(feature, shapes[feature["base"]])
    if kind == "loft":
        return loft_of(feature, sketches)
    if kind == "sweep":
        return sweep_of(feature, shapes, sketches)
    if kind == "move":
        return moved_of(feature, shapes[feature["base"]])
    if kind == "rotate":
        return turned_of(feature, shapes[feature["base"]])
    if kind == "flange":
        return flange_of(feature, shapes[feature["base"]])
    base, tool = shapes[feature["base"]], shapes[feature["tool"]]
    if kind == "cut":
        return base.cut(tool)
    if kind == "union":
        return base.fuse(tool)
    if kind == "common":
        return base.common(tool)
    raise ValueError("unknown feature kind %r" % kind)


def step_of(feature, shape, volumes):
    """What a step made, read back from its solid: the volume and the box round it, and the solid it worked on with the volume
    that step reported, so a step that changed nothing shows the very same number."""
    box = tight_box(shape)
    step = {
        "id": feature["id"], "kind": feature["kind"], "volume": volumes[feature["id"]],
        "min": [box.XMin, box.YMin, box.ZMin], "max": [box.XMax, box.YMax, box.ZMax],
    }
    if feature.get("base") is not None:
        step["base"], step["base_volume"] = feature["base"], volumes[feature["base"]]
    return step


EMPTY = {
    "common": "the two solids do not overlap, so they share nothing: make them meet",
    "cut": "the tool covers all of the base, so nothing is left: make the tool smaller",
}


def build(recipe, sketches, imports, trace=None, shapes=None):
    """The solid of the recipe; `trace`, when given, collects what each step made, and `shapes` the solid of each step by its id."""
    shapes = {} if shapes is None else shapes
    volumes = {}
    last = None
    for index, feature in enumerate(recipe["features"]):
        try:
            shape = solid_of(feature, shapes, sketches, imports)
        except Exception as error:
            raise FeatureError(index, feature["id"], str(error))
        if shape.isNull() or not shape.isValid():
            raise FeatureError(index, feature["id"], "the result is not a valid solid")
        if not shape.Faces:
            # A boolean that leaves nothing answers with an empty compound: valid, and with no box to measure.
            raise FeatureError(index, feature["id"], EMPTY.get(feature["kind"], "nothing is left of the solid"))
        if trace is not None:
            volumes[feature["id"]] = shape.Volume
            trace.append(step_of(feature, shape, volumes))
        shapes[feature["id"]] = shape
        last = feature["id"]
    return shapes[recipe.get("result") or last]


class Refused(Exception):
    """A request the engine understood and will not do; the message goes to the person as written."""


class FeatureError(Exception):
    def __init__(self, index, name, message):
        super().__init__(message)
        self.index, self.name, self.message = index, name, message


def write_whole(path, write):
    """Engines of one app may build the same part at once and so write the same files, which another may be reading. Each writes a
    file of its own, named by its process, and renames it over the shared one, so that what is there is always a whole file."""
    root, extension = os.path.splitext(path)
    part = "%s.%d%s" % (root, os.getpid(), extension)
    write(part)
    os.replace(part, path)


def built(request, shapes=None):
    """The solid the recipe of a request makes, the sketches that still have freedom and what each step made; `shapes`, when given,
    collects the solid of each step by its id."""
    sketches = Sketches()
    trace = []
    try:
        shape = build(request["recipe"], sketches, request.get("imports"), trace, shapes)
    finally:
        loose = sketches.loose
        sketches.close()
    return shape, loose, trace


def mass_properties(shape):
    """Where the mass of a solid is and how it resists turning, for a density of 1, in millimetres: the centre of mass and the inertia
    tensor about it in the axes of the world (xx, yy, zz, xy, xz, yz). A compound has none of its own, so its solids are added by
    the parallel-axis rule: each brings its own tensor and V (|d|² E - d dᵀ) for its centre d from the common one."""
    parts = [(solid.Volume, solid.CenterOfMass, solid.MatrixOfInertia) for solid in shape.Solids]
    volume = sum(v for v, _, _ in parts)
    if volume <= 0:
        raise ValueError("the result has no volume, so it has no mass")
    centre = FreeCAD.Vector()
    for v, c, _ in parts:
        centre = centre + c * v
    centre = centre * (1.0 / volume)
    tensor = [[0.0] * 3 for _ in range(3)]
    for v, c, matrix in parts:
        d = c - centre
        offset = (d.x, d.y, d.z)
        own = ((matrix.A11, matrix.A12, matrix.A13), (matrix.A21, matrix.A22, matrix.A23), (matrix.A31, matrix.A32, matrix.A33))
        for i in range(3):
            for j in range(3):
                tensor[i][j] += own[i][j] + v * ((d.dot(d) if i == j else 0.0) - offset[i] * offset[j])
    return [centre.x, centre.y, centre.z], [tensor[0][0], tensor[1][1], tensor[2][2], tensor[0][1], tensor[0][2], tensor[1][2]]


def answer(request):
    shape, loose, trace = built(request)
    stem = request["out"]
    write_whole(stem + ".step", shape.exportStep)
    mesh = MeshPart.meshFromShape(shape, LinearDeflection=request.get("deflection", 0.05))
    write_whole(stem + ".stl", mesh.write)
    box = tight_box(shape)
    centre, inertia = mass_properties(shape)
    return {
        "ok": True,
        "volume": shape.Volume,
        "center_of_mass": centre,
        "inertia": inertia,
        "min": [box.XMin, box.YMin, box.ZMin],
        "max": [box.XMax, box.YMax, box.ZMax],
        "valid": shape.isValid(),
        "faces": len(shape.Faces),
        "edges": len(shape.Edges),
        "triangles": mesh.CountFacets,
        "loose_sketches": loose,
        "steps": trace,
        "solids": len(shape.Solids),
    }


PRINT_DEFLECTION = 0.01  # mm: how far a chord of the print mesh may lie inside the surface; the screen's mesh allows 0.05
PRINT_ANGLE = math.radians(10)  # how far the surface may turn between two neighbouring facets


def print_mesh(request):
    """The part as a fine mesh in a binary STL file at request["out"], for a 3D printer's slicer: millimetres, closed."""
    shape, _, _ = built(request)
    fine = MeshPart.meshFromShape(shape, LinearDeflection=PRINT_DEFLECTION, AngularDeflection=PRINT_ANGLE)
    write_whole(request["out"], fine.write)
    return {"ok": True, "triangles": fine.CountFacets}


def element_json(sketch, index):
    shape = sketch.Geometry[index]
    construction = sketch.getConstruction(index)
    if shape.TypeId == "Part::GeomLineSegment":
        return {"kind": "line", "points": [[shape.StartPoint.x, shape.StartPoint.y], [shape.EndPoint.x, shape.EndPoint.y]], "construction": construction}
    if shape.TypeId == "Part::GeomArcOfCircle":
        ends = [shape.Center, shape.StartPoint, shape.EndPoint]
        return {"kind": "arc", "points": [[point.x, point.y] for point in ends], "construction": construction}
    return {"kind": "circle", "points": [[shape.Center.x, shape.Center.y]], "radius": shape.Radius, "construction": construction}


def solve_sketch(request):
    """One sketch solved on its own, for the editor. A sketch that does not hold is an answer here, not an error: the editor
    shows what is wrong with it. FreeCAD numbers the constraints from 1; the reply counts from 0, as the recipe does."""
    sketches = Sketches()
    try:
        sketch, _ = sketches.make(request["sketch"])
        code = sketch.solve()
        sketches.doc.recompute()
        wires = sketch.Shape.Wires
        return {
            "ok": True,
            "solved": code == 0,
            "freedom": sketch.DoF,
            "conflicting": [number - 1 for number in sketch.ConflictingConstraints],
            "redundant": [number - 1 for number in sketch.RedundantConstraints],
            "elements": [element_json(sketch, index) for index in range(len(sketch.Geometry))],
            "closed": bool(wires) and all(wire.isClosed() for wire in wires),
        }
    finally:
        sketches.close()


Z = FreeCAD.Vector(0, 0, 1)
FACINGS = {
    "top": (0, 0, 1), "bottom": (0, 0, -1), "left": (-1, 0, 0), "right": (1, 0, 0), "front": (0, -1, 0), "back": (0, 1, 0),
    "+x": (1, 0, 0), "-x": (-1, 0, 0), "+y": (0, 1, 0), "-y": (0, -1, 0), "+z": (0, 0, 1), "-z": (0, 0, -1),
}
AXES = {"x": (1, 0, 0), "y": (0, 1, 0), "z": (0, 0, 1)}
PARALLEL = 0.9999  # the cosine of the angle (about 0.8 degrees) within which two directions are one


def describe(point):
    return "(%.4g, %.4g, %.4g)" % (point.x, point.y, point.z)


def flat_faces(shape, direction):
    found = []
    for index, face in enumerate(shape.Faces, 1):
        if face.Surface.TypeId != "Part::GeomPlane":
            continue
        u0, u1, v0, v1 = face.ParameterRange
        normal = face.normalAt((u0 + u1) / 2, (v0 + v1) / 2)
        if normal.dot(direction) > PARALLEL:
            found.append((index, face, normal))
    return found


def round_features(shape, direction):
    """The holes and shafts along `direction`, one per axis and radius (a cylinder may come in two halves)."""
    found = []
    for index, face in enumerate(shape.Faces, 1):
        surface = face.Surface
        if surface.TypeId != "Part::GeomCylinder" or abs(surface.Axis.dot(direction)) < PARALLEL:
            continue
        twin = any(
            abs(other[2].Radius - surface.Radius) < 1e-6 and (other[2].Center - surface.Center).cross(direction).Length < 1e-6
            for other in found
        )
        if not twin:
            found.append((index, face, surface))
    return found


def pick_face(shape, end, label):
    name = end["face"]
    direction = FreeCAD.Vector(*FACINGS[name])
    faces = flat_faces(shape, direction)
    if not faces:
        raise Refused("%s has no flat face looking %s" % (label, name))
    if end.get("near"):
        near = vertex_at(end["near"])
        faces.sort(key=lambda item: item[1].distToShape(near)[0])
        return faces[0]
    faces.sort(key=lambda item: -item[1].CenterOfMass.dot(direction))
    top = faces[0][1].CenterOfMass.dot(direction)
    level = [item for item in faces if abs(item[1].CenterOfMass.dot(direction) - top) < 1e-6]
    if len(level) > 1:
        centres = ", ".join(describe(item[1].CenterOfMass) for item in level)
        raise Refused("%s has %d flat faces looking %s at the same height (%s); say which with near" % (label, len(level), name, centres))
    return faces[0]


def pick_axis(shape, end, label):
    name = end["axis"]
    direction = FreeCAD.Vector(*AXES[name])
    found = round_features(shape, direction)
    if not found:
        raise Refused("%s has no hole or shaft along %s" % (label, name))
    near, radius = end.get("near"), end.get("radius")
    if near is None and radius is None:
        if len(found) > 1:
            raise Refused("%s has %d round features along %s (%s); say which with near or radius" % (label, len(found), name, listed(found)))
        return found[0]

    def off(item):
        surface = item[2]
        gap = (vec(near) - surface.Center) if near is not None else FreeCAD.Vector()
        return (gap - direction * gap.dot(direction)).Length + (abs(surface.Radius - radius) if radius is not None else 0)

    found.sort(key=off)
    if len(found) > 1 and abs(off(found[1]) - off(found[0])) < 1e-6:
        raise Refused("%s has several round features along %s that match equally (%s); say which with near or radius" % (label, name, listed(found)))
    return found[0]


def listed(found):
    return "; ".join("radius %.4g at %s" % (item[2].Radius, describe(item[2].Center)) for item in found)


def vertex_at(point):
    return Part.Vertex(vec(point))


class Held:
    """What one end of a mate holds: a flat face or an axis, with a frame (z is the normal or the axis) in the part's own coordinates."""

    def __init__(self, element, frame):
        self.element, self.frame = element, frame


def hold(shape, end, label):
    if end.get("face"):
        index, face, normal = pick_face(shape, end, label)
        return Held("Face%d" % index, FreeCAD.Placement(face.CenterOfMass, FreeCAD.Rotation(Z, normal)))
    if end.get("axis"):
        index, face, surface = pick_axis(shape, end, label)
        along = (face.CenterOfMass - surface.Center).dot(surface.Axis)
        return Held("Face%d" % index, FreeCAD.Placement(surface.Center + surface.Axis * along, FreeCAD.Rotation(Z, surface.Axis)))
    return Held("", FreeCAD.Placement())


def pose_of(spec):
    roll, pitch, yaw = spec["rotation"]
    return FreeCAD.Placement(vec(spec["position"]), FreeCAD.Rotation(yaw, pitch, roll))


def pose_json(placement):
    yaw, pitch, roll = placement.Rotation.getYawPitchRoll()
    return {"position": list(placement.Base), "rotation": [roll, pitch, yaw]}


def turned_about(placement, centre, turn):
    """`placement` after a turn of the world about `centre`."""
    return FreeCAD.Placement(centre - turn.multVec(centre), turn) * placement


def pre_place(number, mate, objs, held, grounded):
    """The solver iterates from where the parts are: it keeps the side a part starts on, and it gives up on a start that is far
    from the answer or exactly aligned in a way that leaves it nowhere to go. So the part is brought near first: faces that
    should lie against each other face each other, axes are parallel, angles start away from the parallel, and the part is
    moved until its axis is on the other's and its face is the asked distance from the other's."""
    kind = mate["kind"]
    if kind not in ("coincident", "distance", "concentric", "angle"):
        return
    name_a, name_b = mate["a"]["part"], mate["b"]["part"]
    held_a, held_b = held
    if name_b == grounded:
        name_a, name_b, held_a, held_b = name_b, name_a, held_b, held_a
    if name_b == grounded:
        return
    frame_a = objs[name_a].Placement * held_a.frame
    frame_b = objs[name_b].Placement * held_b.frame
    za, zb = frame_a.Rotation.multVec(Z), frame_b.Rotation.multVec(Z)
    if kind in ("coincident", "distance"):
        want = za if mate.get("flush") else za * -1
    elif kind == "concentric":
        want = za if zb.dot(za) >= 0 else za * -1
    else:
        want = None
    if want is not None and zb.dot(want) < PARALLEL:
        objs[name_b].Placement = turned_about(objs[name_b].Placement, frame_b.Base, FreeCAD.Rotation(zb, want))
    elif want is None and za.cross(zb).Length < 1e-3:
        side = za.cross(FreeCAD.Vector(1, 0, 0) if abs(za.x) < 0.9 else FreeCAD.Vector(0, 1, 0))
        objs[name_b].Placement = turned_about(objs[name_b].Placement, frame_b.Base, FreeCAD.Rotation(side, 10))
    if kind == "angle":
        return
    frame_b = objs[name_b].Placement * held_b.frame
    apart = frame_b.Base - frame_a.Base
    if kind == "concentric":
        move = apart - za * apart.dot(za)  # across the axis only; where the part sits along it is for the other mates
    else:
        move = za * (apart.dot(za) - (mate["value"] if kind == "distance" else 0))
    objs[name_b].Placement = FreeCAD.Placement(move * -1, FreeCAD.Rotation()) * objs[name_b].Placement


def make_joint(group, joint_module, mate, objs, held, starts):
    kind = mate["kind"]
    a, b = objs[mate["a"]["part"]], objs[mate["b"]["part"]]
    held_a, held_b = held
    joint = group.newObject("App::FeaturePython", "Joint")
    joint_type = {"fixed": "Fixed", "concentric": "Cylindrical", "coincident": "Distance", "distance": "Distance", "angle": "Angle"}[kind]
    joint_module.Joint(joint, joint_module.JointTypes.index(joint_type))
    joint.Detach1 = True
    joint.Detach2 = True
    joint.Reference1 = [a, [held_a.element, held_a.element]]
    joint.Reference2 = [b, [held_b.element, held_b.element]]
    if kind == "fixed":
        joint.Placement1 = FreeCAD.Placement()
        joint.Placement2 = starts[mate["b"]["part"]].inverse() * starts[mate["a"]["part"]]  # b keeps the pose it started in relative to a
    else:
        joint.Placement1, joint.Placement2 = held_a.frame, held_b.frame
    if kind == "distance":
        joint.Distance = mate["value"]
    elif kind == "coincident":
        joint.Distance = 0
    elif kind == "angle":
        joint.Angle = 180 - mate["value"]  # the joint measures the normals; a mate measures how far from lying flat


def unmet(mate, objs, held, relative):
    """What is wrong with a mate after the solver has run; None when it holds. The solver drops a mate that contradicts
    an earlier one without saying so, so every mate is measured."""
    kind = mate["kind"]
    a, b = objs[mate["a"]["part"]], objs[mate["b"]["part"]]
    if kind == "fixed":
        moved = (a.Placement.inverse() * b.Placement)
        shift = (moved.Base - relative.Base).Length
        turn = math.degrees((relative.Rotation.inverted() * moved.Rotation).Angle)
        return None if shift < 1e-3 and turn < 1e-3 else "the second part moved %.3g mm and %.3g deg from the first" % (shift, turn)
    frame_a, frame_b = a.Placement * held[0].frame, b.Placement * held[1].frame
    za, zb = frame_a.Rotation.multVec(Z), frame_b.Rotation.multVec(Z)
    if kind == "concentric":
        apart = (frame_b.Base - frame_a.Base).cross(za).Length
        skew = math.degrees(math.asin(min(1.0, za.cross(zb).Length)))
        return None if apart < 1e-3 and skew < 1e-3 else "the axes are %.3g mm apart and %.3g deg off parallel" % (apart, skew)
    if kind == "angle":
        found = 180 - math.degrees(math.acos(max(-1.0, min(1.0, za.dot(zb)))))
        return None if abs(found - mate["value"]) < 1e-3 else "the faces are %.4g deg apart, asked %.4g" % (found, mate["value"])
    want = mate["value"] if kind == "distance" else 0
    gap = (frame_b.Base - frame_a.Base).dot(za)
    side = za.dot(zb)
    if (side > PARALLEL) != bool(mate.get("flush")) or abs(side) < PARALLEL:
        return "the faces do not %s" % ("face the same way" if mate.get("flush") else "face each other")
    return None if abs(gap - want) < 1e-3 else "the faces are %.4g mm apart, asked %.4g" % (gap, want)


def placed_shapes(objs, shapes):
    placed = {}
    for name, obj in objs.items():
        shape = shapes[name].copy()
        shape.Placement = obj.Placement
        placed[name] = shape
    return placed


def interferences(placed):
    """Every pair of parts that share volume; parts that only touch share none."""
    names, found = list(placed), []
    for first in range(len(names)):
        for second in range(first + 1, len(names)):
            a, b = placed[names[first]], placed[names[second]]
            if not a.BoundBox.intersect(b.BoundBox):
                continue
            volume = a.common(b).Volume
            if volume > max(1e-3, 1e-6 * min(a.Volume, b.Volume)):
                found.append({"a": names[first], "b": names[second], "volume": volume})
    return found


def box_json(box):
    return {"min": [box.XMin, box.YMin, box.ZMin], "max": [box.XMax, box.YMax, box.ZMax]}


def assemble(request):
    import Import
    import JointObject

    specs, mates = request["parts"], request["mates"]
    if not specs:
        raise Refused("an assembly needs a part")
    names = [spec["name"] for spec in specs]
    for number, mate in enumerate(mates):
        for end in ("a", "b"):
            if mate[end]["part"] not in names:
                raise Refused("mate %d (%s): %s is not a part of the assembly (the parts are %s)" % (number, mate["kind"], mate[end]["part"], ", ".join(names)))
    doc = FreeCAD.newDocument("crucible_assembly")
    try:
        assembly = doc.addObject("Assembly::AssemblyObject", "Assembly")
        assembly.Type = "Assembly"
        group = assembly.newObject("Assembly::JointGroup", "Joints")
        objs, shapes = {}, {}
        for spec in specs:
            shapes[spec["name"]] = Part.read(spec["step"])
            obj = assembly.newObject("Part::Feature", "P%d" % len(objs))
            obj.Label = spec["name"]
            obj.Shape = shapes[spec["name"]]
            obj.Placement = pose_of(spec)
            objs[spec["name"]] = obj
        grounded = names[0]
        pin = group.newObject("App::FeaturePython", "Grounded")
        JointObject.GroundedJoint(pin, objs[grounded])
        held = []
        for number, mate in enumerate(mates):
            label = "mate %d (%s)" % (number, mate["kind"])
            try:
                held.append(tuple(hold(shapes[mate[end]["part"]], mate[end], "%s of %s" % (end, mate[end]["part"])) for end in ("a", "b")))
            except Refused as error:
                raise Refused("%s: %s" % (label, error))
        starts = {name: FreeCAD.Placement(obj.Placement) for name, obj in objs.items()}
        relative = {
            number: starts[mate["a"]["part"]].inverse() * starts[mate["b"]["part"]] for number, mate in enumerate(mates) if mate["kind"] == "fixed"
        }
        # FreeCAD solves as each joint is made; one solve at the end, from the poses the parts start in, is what is meant.
        settings = FreeCAD.ParamGet("User parameter:BaseApp/Preferences/Mod/Assembly")
        solving_as_joints_are_made = settings.GetBool("SolveInJointCreation", True)
        settings.SetBool("SolveInJointCreation", False)
        try:
            for number, mate in enumerate(mates):
                pre_place(number, mate, objs, held[number], grounded)
                make_joint(group, JointObject, mate, objs, held[number], starts)
        finally:
            settings.SetBool("SolveInJointCreation", solving_as_joints_are_made)
        code = assembly.solve()
        if code != 0:
            raise Refused("FreeCAD's solver could not place the parts (code %d)" % code)
        broken = []
        for number, mate in enumerate(mates):
            problem = unmet(mate, objs, held[number], relative.get(number))
            if problem:
                broken.append("mate %d (%s %s to %s): %s" % (number, mate["kind"], mate["a"]["part"], mate["b"]["part"], problem))
        if broken:
            raise Refused("; ".join(broken))
        placed = placed_shapes(objs, shapes)
        reply = {
            "ok": True,
            "placements": {name: pose_json(obj.Placement) for name, obj in objs.items()},
            "bounds": {name: box_json(shape.BoundBox) for name, shape in placed.items()},
            "interferences": interferences(placed),
        }
        if request.get("export"):
            Import.export(list(objs.values()), request["export"])
        return reply
    finally:
        FreeCAD.closeDocument(doc.Name)


def inspect_step(request):
    """The solids of a STEP file with their names, poses (where the file stands each, the groups it nests counted) and
    volumes. With `out`, each is also written there alone, in its own frame."""
    import Import

    doc = FreeCAD.newDocument("crucible_step")
    try:
        Import.insert(request["step"], doc.Name)
        parts = []
        for obj in doc.Objects:
            shape = getattr(obj, "Shape", None)
            if obj.TypeId == "Part::Feature" and shape is not None and not shape.isNull() and shape.Volume > 0:
                stands = obj.getGlobalPlacement()
                alone = shape.copy()
                alone.Placement = FreeCAD.Placement()
                placed = alone.copy()
                placed.Placement = stands
                part = {"name": obj.Label, "volume": shape.Volume}
                part.update(pose_json(stands))
                part.update(box_json(placed.BoundBox))
                if request.get("out"):
                    part["file"] = os.path.join(request["out"], "%d.step" % len(parts))
                    alone.exportStep(part["file"])
                parts.append(part)
        return {"ok": True, "parts": parts}
    finally:
        FreeCAD.closeDocument(doc.Name)


def faces_of(shape, region, label):
    """The faces a region names, as FreeCAD calls them: one flat face, or every face of one hole or shaft."""
    if region.get("face"):
        return ["Face%d" % pick_face(shape, region, label)[0]]
    _, _, surface = pick_axis(shape, region, label)
    return [
        "Face%d" % index
        for index, face in enumerate(shape.Faces, 1)
        if face.Surface.TypeId == "Part::GeomCylinder"
        and abs(face.Surface.Axis.dot(surface.Axis)) > PARALLEL
        and abs(face.Surface.Radius - surface.Radius) < 1e-6
        and (face.Surface.Center - surface.Center).cross(surface.Axis).Length < 1e-6
    ]


TETRAHEDRON = 1 / (6 * math.sqrt(2))  # the volume of a regular tetrahedron of edge 1
DEFAULT_ELEMENTS = 40000  # about 15 s to solve, on a 36 GB Mac
LARGEST_ELEMENTS = 300000  # the solver's matrix grows faster than the mesh: 114 000 elements took 80 s
AWAY_ELEMENTS = 2  # element sizes from a support within which a stress is the support's more than the part's
# Hz: CalculiX looks for modes from here up and drops the ones below. Below it a mode is the part moving as a whole where nothing
# holds it; searched from 0, CalculiX found those at about 0 Hz but lost some of them.
LOWEST_MODE_HZ = 0.1
# CalculiX's buckling step puts first the factors whose lambda / (lambda - 1) is largest: lowest first while all are above 1, but a
# factor well below 1 goes to the back. A column that buckles at 0.54 of its loads gave 4.78, its second mode, and one at 0.108 was
# not found among six. Solved under a thousandth of the loads, every factor down to 0.001 is above 1, and comes in order; the factors
# are counted back. Down to that scale they came out within 0.01 % of the same column under its own loads.
BUCKLING_LOAD_SCALE = 1e-3


def mesh_size_for(shape, asked):
    """The element size to mesh with: what the person asked for, if the mesh stays within reason, or a quarter of the thinnest
    side or a twentieth of the longest, whichever is less, and never so fine that the mesh passes DEFAULT_ELEMENTS."""
    if asked:
        guess = shape.Volume / (TETRAHEDRON * asked ** 3)
        if guess > LARGEST_ELEMENTS:
            raise Refused("elements of %.4g mm would make about %d tetrahedra and take minutes; use a size of at least %.2g mm" % (
                asked, guess, (shape.Volume / (TETRAHEDRON * LARGEST_ELEMENTS)) ** (1 / 3)))
        return asked
    box = shape.BoundBox
    thin, _, long = sorted([box.XLength, box.YLength, box.ZLength])
    return max(min(thin / 4, long / 20), (shape.Volume / (TETRAHEDRON * DEFAULT_ELEMENTS)) ** (1 / 3))


def gmsh_tools(mesh, refine=(), apart=False):
    """FreeCAD's mesher with its input changed as asked: a ball of finer elements around each point of `refine` ({"at": [x, y, z],
    "size", "radius"}, mm), and with `apart` the merging of coincident nodes left out, so that parts which only touch do not grow
    together where their meshes happen to put nodes on the same points."""
    from femmesh.gmshtools import GmshTools

    class Mesher(GmshTools):
        def write_gmsh_input_files(self):
            super().write_gmsh_input_files()
            text = open(self.temp_file_geo).read()
            if refine:
                # The sizes at the surface are not carried into the volume: a fine patch would make a fine cone through the part.
                lines = ["// finer elements around the points where parts touch", "Mesh.CharacteristicLengthExtendFromBoundary = 0;"]
                for number, ball in enumerate(refine, 1):
                    lines.append(
                        "Field[%d] = Ball; Field[%d].VIn = %.12g; Field[%d].VOut = %.12g; Field[%d].Radius = %.12g; Field[%d].Thickness = %.12g; "
                        "Field[%d].XCenter = %.12g; Field[%d].YCenter = %.12g; Field[%d].ZCenter = %.12g;" % (
                            number, number, ball["size"], number, mesh.CharacteristicLengthMax.Value, number, ball["radius"], number, 3 * ball["radius"],
                            number, ball["at"][0], number, ball["at"][1], number, ball["at"][2]))
                last = len(refine) + 1
                lines.append("Field[%d] = Min; Field[%d].FieldsList = {%s};" % (last, last, ", ".join(str(n) for n in range(1, last))))
                lines.append("Background Field = %d;" % last)
                marker = "// optimize the mesh"
                if text.count(marker) != 1:
                    raise Refused("FreeCAD's input for the mesher is not what the refinement expects")
                text = text.replace(marker, "\n".join(lines) + "\n\n" + marker)
            if apart:
                merge = "Coherence Mesh;"
                if text.count(merge) != 1:
                    raise Refused("FreeCAD's input for the mesher is not what keeping parts apart expects")
                text = text.replace(merge, "// parts that only touch stay apart: no")
            open(self.temp_file_geo, "w").write(text)

    return Mesher(mesh)


def solved(request, shape, kind, constrain, read, meshed=None, deck=None):
    """Solves `shape` with CalculiX in FreeCAD's FEM module, on a mesh of second-order tetrahedra that gmsh makes, or on `meshed`, a
    FemMesh of the same shape made before, and hands the result to `read(result, mesh, size, held)` before the document it lives in
    closes. `deck(path)`, when given, may edit the CalculiX deck FreeCAD wrote before the solver reads it. `request["refine"]` (balls of
    finer elements) and `request["apart"]` (no merging of coincident nodes) change the mesher's input, `gmsh_tools`. `kind` is "static", "thermomech" for a
    temperature that has settled with the displacement it makes, or "heat" for the temperature alone. `constrain(doc, analysis, part)` adds the constraints and returns
    the faces that hold the part. The material is `request["material"]`: MPa and kg/m^3, and for heat W/(m K), 1/K and J/(kg K),
    the expansion counted from `request["reference"]` kelvin. Millimetres, newtons, megapascals and kelvin throughout."""
    import ObjectsFem
    from femtools import ccxtools

    # FreeCAD looks for ccx and gmsh on the PATH; its own bin folder holds both.
    binaries = os.path.join(FreeCAD.getHomePath(), "bin")
    os.environ["PATH"] = binaries + os.pathsep + os.environ.get("PATH", "")
    work = tempfile.mkdtemp(prefix="crucible-fem-")
    # FreeCAD makes folders of its own, for the mesher and for the solver, and removes none (27 000 of them, 62 GB, by 18.11): they
    # are made in this solve's folder, which goes with it.
    tempfile.tempdir = work
    doc = FreeCAD.newDocument("crucible_fem")
    try:
        part = doc.addObject("Part::Feature", "Part")
        part.Shape = shape
        analysis = ObjectsFem.makeAnalysis(doc, "Analysis")

        # One material for the part, or one for each part of an assembly with the solids that are of it.
        for number, given in enumerate(request.get("materials") or [request["material"]], 1):
            material = ObjectsFem.makeMaterialSolid(doc, "Material%d" % number)
            values = material.Material
            values["Name"] = "Material%d" % number
            values["YoungsModulus"] = "%.12g MPa" % given["youngs"]
            values["PoissonRatio"] = "%.12g" % given["poisson"]
            values["Density"] = "%.12g kg/m^3" % given["density"]
            if "conductivity" in given:
                values["ThermalConductivity"] = "%.12g W/m/K" % given["conductivity"]
            if "expansion" in given:
                # FreeCAD's writer wants the temperature the expansion is counted from. With an expansion that does not change with
                # temperature CalculiX counts the strain from the initial temperature anyway, which `heat` sets to the same one.
                values["ThermalExpansionCoefficient"] = "%.12g m/m/K" % given["expansion"]
                values["ThermalExpansionReferenceTemperature"] = "%.12g K" % request["reference"]
            if "specific_heat" in given:
                values["SpecificHeat"] = "%.12g J/kg/K" % given["specific_heat"]
            material.Material = values
            if given.get("solids"):
                material.References = [(part, name) for name in given["solids"]]
            analysis.addObject(material)
        plastic = request.get("plastic")
        if plastic:
            # Past the yield strength the material flows: stress (MPa) against plastic strain, rising by the hardening, as CalculiX's
            # *PLASTIC takes it; beyond the last point the stress stays where it is.
            flowing = ObjectsFem.makeMaterialMechanicalNonlinear(doc, material, "Plastic")
            flowing.MaterialModelNonlinearity = "isotropic hardening"
            flowing.YieldPoints = ["%.12g, 0" % plastic["yield"], "%.12g, 1" % (plastic["yield"] + plastic["hardening"])]
            analysis.addObject(flowing)

        solver = ObjectsFem.makeSolverCalculiXCcxTools(doc, "Solver")
        solver.WorkingDir = work
        solver.SplitInputWriter = False
        solver.AnalysisType = "thermomech" if kind == "heat" else kind
        # Large deflections: CalculiX follows the part as it turns and stretches (NLGEOM), in increments it chooses.
        solver.GeometricalNonlinearity = "nonlinear" if request.get("large_deflection") else "linear"
        solver.ThermoMechSteadyState = kind in ("thermomech", "heat")
        if kind == "heat":
            # One unknown a node instead of four: the slab of CADHeatTests (42 000 nodes) took CalculiX 1.6 s instead of 14 s.
            solver.ThermoMechType = "pure heat transfer"
        if kind == "buckling":
            solver.BucklingFactors = request["count"]
        if kind == "frequency":
            # The modes nearest the start of the search come first, and the ones of the part moving as a whole are among them, counted
            # and then dropped for being under the start: six more are asked for, one for each way a free part can move.
            solver.EigenmodesCount = request["count"] + 6
            solver.EigenmodeLowLimit = LOWEST_MODE_HZ
        solver.MatrixSolverType = "default"
        if plastic:
            solver.MaterialNonlinearity = "nonlinear"
        solver.IterationsControlParameterTimeUse = False
        if request.get("increments"):
            # The loads rise in this many equal increments, none larger, and CalculiX prints each; the step is one second long.
            solver.TimeInitialIncrement = "%.12g s" % (1.0 / request["increments"])
            solver.TimeMaximumIncrement = "%.12g s" % (1.0 / request["increments"])
        analysis.addObject(solver)

        held = constrain(doc, analysis, part)
        if request.get("gravity"):
            # The part's own weight, m/s^2 in the part's frame; FreeCAD writes the density for CalculiX once a weight is there.
            pull = vec(request["gravity"])
            weight = ObjectsFem.makeConstraintSelfWeight(doc, "Weight")
            weight.GravityAcceleration = "%.12g m/s^2" % pull.Length
            weight.GravityDirection = pull.normalize()
            analysis.addObject(weight)

        size = mesh_size_for(shape, request.get("mesh_size"))
        mesh = analysis.addObject(ObjectsFem.makeMeshGmsh(doc, "Mesh"))[0]
        mesh.Shape = part
        mesh.ElementOrder = request.get("element_order", "2nd")
        mesh.SecondOrderLinear = False
        # Finer along curved walls, where stress gathers: at the default of 12 a hole's peak came out 6.4 % low (a plate 200 x 50 x 5 mm
        # with a hole of 10 mm, against Heywood's 3.135 times the pull); at 24 it came out 1 % high, for 14 % more elements and 18 % more time.
        mesh.MeshSizeFromCurvature = 24
        mesh.CharacteristicLengthMax = "%.12g mm" % size
        refine = request.get("refine") or []
        mesh.CharacteristicLengthMin = "%.12g mm" % min([size / 4] + [ball["size"] / 2 for ball in refine])
        if request.get("optimize_mesh"):
            # Thin slices of a curved part can turn a curved second-order element inside out; gmsh straightens such ones.
            mesh.HighOrderOptimize = "Optimization"
        if meshed is not None:
            mesh.FemMesh = meshed
        elif not gmsh_tools(mesh, refine, request.get("apart", False)).run(blocking=True):
            raise Refused("the mesher could not mesh this part with elements of %.4g mm; try a larger or a smaller mesh size" % size)
        doc.recompute()

        fea = ccxtools.FemToolsCcx(analysis, solver)
        fea.update_objects()
        fea.setup_working_dir()
        fea.setup_ccx()
        problem = fea.check_prerequisites()
        if problem:
            raise Refused("the solver cannot start: %s" % problem.strip())
        fea.purge_results()
        fea.write_inp_file()
        if deck is not None:
            deck(fea.inp_file_name)
        code = fea.ccx_run()
        if code != 0 and plastic:
            # A material that flows without end finds no balance past some share of the loads: the part gives way there.
            return {
                "ok": True, "collapsed": carried_share(os.path.splitext(fea.inp_file_name)[0] + ".sta"),
                "nodes": mesh.FemMesh.NodeCount, "elements": mesh.FemMesh.VolumeCount, "mesh_size": size,
            }
        if code != 0:
            tail = " ".join((fea.ccx_stderr or fea.ccx_stdout or "").split()[-40:])
            raise Refused("CalculiX stopped with code %s: %s" % (code, tail))
        # FreeCAD also builds a pipeline of the results for its window, and that one cannot take two modes of one frequency (a square
        # beam bends as much one way as the other, a free part has six modes at 0 Hz). The results are read without it.
        from feminout import importCcxFrdResults

        importCcxFrdResults.setupPipeline = lambda *_: None
        fea.load_results()
        found = [item for item in analysis.Group if item.isDerivedFrom("Fem::FemResultObject")]
        if not found:
            raise Refused("CalculiX gave no result")
        return read(found, mesh, size, held)
    finally:
        FreeCAD.closeDocument(doc.Name)
        tempfile.tempdir = None
        shutil.rmtree(work, ignore_errors=True)


ON_FACE = 1e-4  # mm: a piece of a face of the joined parts this close to a face of a part is a piece of that face


SLICE_EXPANSION = 1e-5  # 1/K: what a screw's slice is given, then cooled by 1 K, to draw the screw tight


def shank_of(solid, label):
    """A screw's shank: the largest cylindrical face of its solid, as its axis, the point of the axis at the middle of the face, its
    radius and its length, millimetres."""
    faces = [face for face in solid.Faces if face.Surface.TypeId == "Part::GeomCylinder"]
    if not faces:
        raise Refused("%s has no round shank to tighten" % label)
    face = max(faces, key=lambda item: item.Area)
    axis, centre = FreeCAD.Vector(face.Surface.Axis).normalize(), FreeCAD.Vector(face.Surface.Center)
    along = [(FreeCAD.Vector(vertex.Point) - centre).dot(axis) for vertex in face.Vertexes]
    if len(along) < 2 or max(along) - min(along) <= 0:
        raise Refused("%s: the length of its shank cannot be read" % label)
    return axis, centre + axis * ((min(along) + max(along)) / 2), face.Surface.Radius, max(along) - min(along)


def disc(point, normal, radius):
    return Part.Face(Part.Wire(Part.makeCircle(radius, point, normal)))


def deck_nodes(text):
    """The node numbers of a CalculiX deck, the nodes of output requests left out."""
    numbers, block = [], False
    for line in text:
        upper = line.strip().upper()
        if upper.startswith("*"):
            block = upper.startswith("*NODE") and "FILE" not in upper and "PRINT" not in upper and "OUTPUT" not in upper
        elif block and line.strip():
            numbers.append(int(line.split(",")[0]))
    return numbers


def deck_tetrahedra(path):
    """The second-order tetrahedra of a CalculiX deck, by number, their ten nodes in CalculiX's order."""
    elements, block, pending = {}, False, []
    for line in open(path).read().split("\n"):
        upper = line.strip().upper()
        if upper.startswith("*"):
            block = upper.startswith("*ELEMENT") and "C3D10" in upper
            continue
        if not block or not line.strip():
            continue
        pending += [int(item) for item in line.split(",") if item.strip()]
        if len(pending) >= 11:
            elements[pending[0]] = pending[1:11]
            pending = []
    return elements


# CalculiX's faces of a second-order tetrahedron: corners 1-2-3, 1-4-2, 2-4-3, 3-4-1, then the middle nodes of their edges.
CCX_FACES = {1: (0, 1, 2, 4, 5, 6), 2: (0, 3, 1, 7, 8, 4), 3: (1, 3, 2, 8, 9, 5), 4: (2, 3, 0, 9, 7, 6)}


def face_triangles(pairs, elements):
    """The quadratic triangles of the element faces `pairs`, (element, CalculiX face number), each once."""
    seen, triangles = set(), []
    for element, number in pairs:
        triangle = [elements[element][index] for index in CCX_FACES[number]]
        if frozenset(triangle[:3]) not in seen:
            seen.add(frozenset(triangle[:3]))
            triangles.append(triangle)
    return triangles


def traction(stress, row, normal):
    xx, yy, zz, xy, xz, yz = (column[row] for column in stress)
    return FreeCAD.Vector(xx * normal.x + xy * normal.y + xz * normal.z, xy * normal.x + yy * normal.y + yz * normal.z, xz * normal.x + yz * normal.y + zz * normal.z)


def forces_across(triangles, nodes, row_of, stress, normal):
    """N across a face: the normal force along `normal` and the shear force as a vector in the face, both integrated as `force_across`."""
    pressing, shearing = 0.0, FreeCAD.Vector()
    for triangle in triangles:
        a, b, c = (nodes[number] for number in triangle[:3])
        area = (b - a).cross(c - a).Length / 2
        for number in triangle[3:]:
            t = traction(stress, row_of[number], normal)
            along = t.dot(normal)
            pressing += area / 3 * along
            shearing += (t - normal * along) * (area / 3)
    return pressing, shearing


def force_across(triangles, nodes, row_of, stress, normal):
    """N across a face along `normal`: the normal stress on its quadratic triangles, integrated exactly for a quadratic field, where
    the corner nodes weigh nothing and the middle ones a third each."""
    total = 0.0
    for triangle in triangles:
        a, b, c = (nodes[number] for number in triangle[:3])
        area = (b - a).cross(c - a).Length / 2
        total += area / 3 * sum(traction(stress, row_of[number], normal).dot(normal) for number in triangle[3:])
    return total


def tightening(material):
    """A deck editor that gives Material<material> SLICE_EXPANSION and cools every node by 1 K in the step: the slice that material
    fills shrinks, and the screw it is cut from is drawn tight."""
    def edit(path):
        text = open(path).read().split("\n")
        name = "*MATERIAL,NAME=MATERIAL%d" % material
        start = next((index for index, line in enumerate(text) if line.strip().upper().replace(" ", "") == name), None)
        card = next((index for index in range(start + 1, len(text)) if text[index].strip().upper().startswith("*EXPANSION")), None) if start is not None else None
        if card is None or text[card + 1].strip().startswith("*"):
            raise Refused("the CalculiX deck has no expansion for Material%d to tighten a screw with" % material)
        text[card + 1] = "%.9g" % SLICE_EXPANSION
        numbers = deck_nodes(text)
        nodes = ["*NSET, NSET=CRUCIBLEALL"] + [", ".join(str(number) for number in numbers[k:k + 16]) for k in range(0, len(numbers), 16)]
        step = next(index for index, line in enumerate(text) if line.strip().upper().startswith("*STEP"))
        text = text[:step] + nodes + ["*INITIAL CONDITIONS, TYPE=TEMPERATURE", "CRUCIBLEALL, 0.0"] + text[step:]
        end = max(index for index, line in enumerate(text) if line.strip().upper().startswith("*END STEP"))
        text = text[:end] + ["*TEMPERATURE", "CRUCIBLEALL, -1.0"] + text[end:]
        with open(path, "w") as file:
            file.write("\n".join(text))
    return edit


def von_mises_of(stress, row):
    return von_mises([column[row] for column in stress])


def assembly_stress(request):
    """The parts of an assembly, each where it stands and of its own material, held and pushed as one. They are cut into pieces
    where they meet (FreeCAD's general fuse): two parts that touch share the face between them, so the mesh is one there and they
    are bonded, as if glued or welded. A support or a load names its part; its region and direction are read in the assembly's
    frame.

    A screw (`screws`: its part, its least and largest preload, N, and the settling of its joint, mm) is tightened by superposition
    (the life note, §3.2): a slice of its shank, two radii thick at the middle, is cooled by 1 K on the same mesh with the loads off;
    the force that gives across the slice's face is the screw's unit state, and its free shrink over that force the joint's
    resilience. The joint under load is the loaded state plus each screw's unit state times its preload, the least less what
    settling takes; the parts and the joints are judged at the largest, the joints at the least too."""
    started = time.time()
    specs = request["parts"]
    names = [spec["name"] for spec in specs]
    shapes = placed_parts(specs)
    slices = []
    for screw in request.get("screws") or []:
        if screw["part"] not in names:
            raise Refused("screws: %s is no part of the assembly; the parts are %s" % (screw["part"], ", ".join(names)))
        k = names.index(screw["part"])
        axis, middle, radius, length = shank_of(shapes[k], screw["part"])
        thick = min(2 * radius, length / 3)
        cuts = [disc(middle + axis * (side * thick / 2), axis, 10 * radius) for side in (-1, 1)]
        from BOPTools import SplitAPI

        shapes[k] = SplitAPI.slice(shapes[k], cuts, "Split")
        slices.append({"part": k, "axis": axis, "middle": middle, "radius": radius, "thick": thick, "screw": screw})
    shape = shapes[0].generalFuse(shapes[1:])[0] if len(shapes) > 1 else Part.makeCompound(shapes)
    # The fuse does not keep the order of the parts: a piece is the part's it shares the most volume with.
    owner = [max(range(len(shapes)), key=lambda k: piece.common(shapes[k]).Volume) for piece in shape.Solids]
    for cut in slices:
        cut["solid"] = next(
            (n for n, piece in enumerate(shape.Solids) if owner[n] == cut["part"] and abs((piece.CenterOfMass - cut["middle"]).dot(cut["axis"])) < cut["thick"] / 4
             and abs(piece.Volume - math.pi * cut["radius"] ** 2 * cut["thick"]) < 0.02 * piece.Volume), None)
        if cut["solid"] is None:
            raise Refused("%s: the slice of its shank was not found after the parts were joined" % names[cut["part"]])
        bottom = cut["middle"] - cut["axis"] * (cut["thick"] / 2)
        cut["face"] = next(
            (face for face in shape.Faces if face.Surface.TypeId == "Part::GeomPlane" and (face.CenterOfMass - bottom).Length < 1e-6 * (1 + cut["radius"])
             and abs(face.Area - math.pi * cut["radius"] ** 2) < 0.02 * face.Area), None)
        if cut["face"] is None:
            raise Refused("%s: the face where its slice begins was not found" % names[cut["part"]])
    sliced = {cut["solid"] for cut in slices}
    request = dict(request, materials=[
        dict(spec["material"], solids=["Solid%d" % (n + 1) for n, k in enumerate(owner) if k == index and n not in sliced]) for index, spec in enumerate(specs)
    ] + [dict(specs[cut["part"]]["material"], solids=["Solid%d" % (cut["solid"] + 1)]) for cut in slices], optimize_mesh=bool(slices))
    solids_of = [[n for n, piece in enumerate(shape.Solids) if any(face.isSame(other) for other in piece.Faces)] for face in shape.Faces]
    joints = [(face, sorted({owner[n] for n in solids})) for face, solids in zip(shape.Faces, solids_of) if len({owner[n] for n in solids}) > 1]

    def where(given, label):
        if given["part"] not in names:
            raise Refused("%s: %s is no part of the assembly; the parts are %s" % (label, given["part"], ", ".join(names)))
        k = names.index(given["part"])
        mine = [shapes[k].Faces[int(face[4:]) - 1] for face in faces_of(shapes[k], given["region"], label)]
        return [
            "Face%d" % (n + 1) for n, face in enumerate(shape.Faces)
            if any(owner[m] == k for m in solids_of[n])
            and any(face.Surface.TypeId == whole.Surface.TypeId and whole.distToShape(Part.Vertex(inner_point(face)))[0] < ON_FACE for whole in mine)
        ]

    def constrain(doc, analysis, part):
        held = fix_supports(doc, analysis, part, shape, request["supports"], where)
        pushed(doc, analysis, part, shape, request["loads"], where)
        return held

    decks = []

    def recorded(path):
        decks.append(path)

    def read(results, mesh, size, held):
        result = results[0]
        fem = mesh.FemMesh
        numbers = list(result.NodeNumbers)
        grouped = {fem.getGroupName(group): fem.getGroupElements(group) for group in fem.Groups}
        # Where parts are bonded the stress depends on the bond as it does at a support: both are kept clear of.
        kept = set()
        for number in range(1, len(request["supports"]) + 1):
            kept.update(grouped["Support%d_Nodes" % number])
        joint_nodes = [fem.getNodesByFace(face) for face, _ in joints]
        for found in joint_nodes:
            kept.update(found)
        measured = bool(slices) or bool(request.get("joint_forces"))
        elements = deck_tetrahedra(decks[-1]) if measured else {}
        return {
            "numbers": numbers, "row_of": {number: row for row, number in enumerate(numbers)},
            "nodes": {number: FreeCAD.Vector(point) for number, point in fem.Nodes.items()},
            # A screw's slice is a material of its own, but its nodes are the screw's.
            "part_nodes": [
                list(grouped["Material%d_Nodes" % (k + 1)]) + [number for m, cut in enumerate(slices) if cut["part"] == k for number in grouped["Material%d_Nodes" % (len(specs) + m + 1)]]
                for k in range(len(shapes))
            ],
            "kept": kept, "joint_nodes": joint_nodes,
            "joint_triangles": [face_triangles(fem.getccxVolumesByFace(face), elements) for face, _ in joints] if measured else [],
            "slice_triangles": [face_triangles(fem.getccxVolumesByFace(cut["face"]), elements) for cut in slices],
            "stress": [list(getattr(result, "NodeStress" + name)) for name in ("XX", "YY", "ZZ", "XY", "XZ", "YZ")],
            "moved": [FreeCAD.Vector(vector) for vector in result.DisplacementVectors], "size": size, "mesh": fem.copy(),
            "node_count": fem.NodeCount, "element_count": fem.VolumeCount,
        }

    # Gmsh groups the elements of what the analysis names, so FreeCAD writes the material of each part without looking for its elements
    # one by one; the setting is FreeCAD's own and is put back.
    settings = FreeCAD.ParamGet("User parameter:BaseApp/Preferences/Mod/Fem/General")
    grouping = settings.GetBool("AnalysisGroupMeshing", False)
    settings.SetBool("AnalysisGroupMeshing", True)
    try:
        loaded = solved(request, shape, "static", constrain, read, deck=recorded)
        units = []
        for m, cut in enumerate(slices):
            def supported(doc, analysis, part):
                return fix_supports(doc, analysis, part, shape, request["supports"], where)

            def stresses(results, mesh, size, held):
                result = results[0]
                return {"stress": [list(getattr(result, "NodeStress" + name)) for name in ("XX", "YY", "ZZ", "XY", "XZ", "YZ")],
                        "moved": [FreeCAD.Vector(vector) for vector in result.DisplacementVectors], "numbers": list(result.NodeNumbers)}

            unloaded = dict(request, loads=[])
            unloaded.pop("gravity", None)
            unit = solved(unloaded, shape, "static", supported, stresses, meshed=loaded["mesh"], deck=tightening(len(specs) + m + 1))
            if unit["numbers"] != loaded["numbers"]:
                raise Refused("the screw's unit state was solved on another mesh; send the call again")
            units.append(unit)
        # A weld wears by the range of the loads that come and go alone: with steady loads besides them, those are solved apart.
        cycling = None
        if request.get("cyclic_loads") is not None:
            def cycled(doc, analysis, part):
                held = fix_supports(doc, analysis, part, shape, request["supports"], where)
                pushed(doc, analysis, part, shape, request["cyclic_loads"], where)
                return held

            def stress_only(results, mesh, size, held):
                result = results[0]
                return {"stress": [list(getattr(result, "NodeStress" + name)) for name in ("XX", "YY", "ZZ", "XY", "XZ", "YZ")], "numbers": list(result.NodeNumbers)}

            alone = dict(request, loads=request["cyclic_loads"])
            alone.pop("gravity", None)
            cycling = solved(alone, shape, "static", cycled, stress_only, meshed=loaded["mesh"])
            if cycling["numbers"] != loaded["numbers"]:
                raise Refused("the loads that come and go were solved on another mesh; send the call again")
    finally:
        settings.SetBool("AnalysisGroupMeshing", grouping)

    nodes, row_of, numbers = loaded["nodes"], loaded["row_of"], loaded["numbers"]
    screws, low, high = [], [], []
    for cut, unit, triangles in zip(slices, units, loaded["slice_triangles"]):
        force = force_across(triangles, nodes, row_of, unit["stress"], cut["axis"])
        if force <= 0:
            raise Refused("%s: cooling its slice drew no tension across it" % names[cut["part"]])
        resilience = SLICE_EXPANSION * cut["thick"] / force
        given = cut["screw"]
        settled = given.get("settling", 0.0) / resilience
        least, most = given["preload_min"] - settled, given["preload_max"]
        loading = force_across(triangles, nodes, row_of, loaded["stress"], cut["axis"])
        low.append(max(least, 0.0) / force)
        high.append(most / force)
        screws.append({
            "name": names[cut["part"]], "resilience": resilience, "settling_loss": settled, "preload_low": least, "preload_high": most,
            "load_force": loading, "force_low": max(least, 0.0) + loading, "force_high": most + loading,
        })

    def combined(scales, key):
        if key == "stress":
            return [[base + sum(scale * unit["stress"][c][row] for scale, unit in zip(scales, units)) for row, base in enumerate(column)]
                    for c, column in enumerate(loaded["stress"])]
        return [base + sum((unit["moved"][row] * scale for scale, unit in zip(scales, units)), FreeCAD.Vector()) for row, base in enumerate(loaded["moved"])]

    stress_high = combined(high, "stress") if slices else loaded["stress"]
    moved = combined(high, "moved") if slices else loaded["moved"]
    far = far_from([nodes[number] for number in loaded["kept"]], AWAY_ELEMENTS * loaded["size"])
    parts = []
    for k, placed in enumerate(shapes):
        rows = [row_of[number] for number in loaded["part_nodes"][k] if number in row_of]
        mises = {row: von_mises_of(stress_high, row) for row in rows}
        worst = max(rows, key=mises.__getitem__)
        away = next((row for row in sorted(rows, key=mises.__getitem__, reverse=True) if far(nodes[numbers[row]])), worst)
        parts.append({
            "name": names[k], "max_von_mises": mises[worst], "von_mises_at": list(nodes[numbers[worst]]),
            "max_von_mises_away": mises[away], "von_mises_away_at": list(nodes[numbers[away]]), "volume": placed.Volume,
        })
    checks = []
    stress_low = combined(low, "stress") if slices else None
    for index, (face, pair) in enumerate(joints):
        check = dict(joint_check(face, loaded["joint_nodes"][index], row_of, nodes, stress_high), between=[names[k] for k in pair])
        u, v = face.Surface.parameter(face.CenterOfMass)
        normal = face.normalAt(u, v)
        if request.get("joint_forces"):
            pressing, shearing = forces_across(loaded["joint_triangles"][index], nodes, row_of, (cycling or loaded)["stress"], normal)
            check["normal_force"], check["shear_force"] = pressing, shearing.Length
        if slices:
            check["at_low"] = joint_check(face, loaded["joint_nodes"][index], row_of, nodes, stress_low)
            check["clamp_high"] = -force_across(loaded["joint_triangles"][index], nodes, row_of, stress_high, normal)
            check["clamp_low"] = -force_across(loaded["joint_triangles"][index], nodes, row_of, stress_low, normal)
        checks.append(check)
    moved_most = max(range(len(moved)), key=lambda row: moved[row].Length)
    return {
        "ok": True, "parts": parts, "joints": checks, "screws": screws, "max_displacement": moved[moved_most].Length,
        "displacement_at": list(nodes[numbers[moved_most]]), "displacement": list(moved[moved_most]),
        "nodes": loaded["node_count"], "elements": loaded["element_count"], "mesh_size": loaded["size"], "seconds": time.time() - started,
    }


def joint_check(face, numbers, row_of, nodes, stress):
    """How a face where two parts are bonded is loaded: the share of its nodes that pull it apart and the largest pull, MPa, and the
    friction it would need not to slide as a whole, the shear on it over the pressure. A pull counts once it passes 1 % of the largest
    stress across the face: at its edges a bond pulls a little whatever the load."""
    pulls = []
    sheared = pressed = 0.0
    for number in (number for number in numbers if number in row_of):
        point = nodes[number]
        u, v = face.Surface.parameter(point)
        n = face.normalAt(u, v)
        t = traction(stress, row_of[number], n)
        normal = t.dot(n)
        shear = (t - n * normal).Length
        pulls.append((normal, point))
        sheared += shear
        pressed += max(-normal, 0.0)
    largest = max((abs(normal) for normal, _ in pulls), default=0.0)
    pulling = [(normal, point) for normal, point in pulls if normal > 0.01 * largest]
    worst = max(pulling, default=(0.0, FreeCAD.Vector()), key=lambda item: item[0])
    return {
        "area": face.Area, "opening_share": len(pulling) / len(pulls) if pulls else 0.0, "max_tension": worst[0], "tension_at": list(worst[1]),
        "friction_needed": sheared / pressed if pressed > 0 else None,
    }


def fatigue(request):
    """How a part stands up to loads that come and go: the steady loads (with gravity) and the cycling ones are solved apart on the
    same mesh, and at each node two element sizes from the supports the amplitude is the von Mises stress of the cycling state times
    (1 - R)/2, the mean the first invariant of the steady state plus (1 + R)/2 of the cycling one, with the residual stress, never below
    0. Goodman's margin against `strength` (MPa, the fatigue strength after Marin's factors) and `ultimate`; the worst node and how far
    the largest stress of a cycle is from the yield there."""
    started = time.time()
    shape, _, _ = built(request)

    def solve(loads, gravity, meshed):
        def constrain(doc, analysis, part):
            held = fix_supports(doc, analysis, part, shape, request["supports"])
            pushed(doc, analysis, part, shape, loads)
            return held

        def read(results, mesh, size, held):
            result = results[0]
            nodes = mesh.FemMesh.Nodes
            numbers = list(result.NodeNumbers)
            kept = set()
            for face in held:
                kept.update(mesh.FemMesh.getNodesByFace(face))
            far = far_from([nodes[number] for number in kept], AWAY_ELEMENTS * size)
            columns = [list(getattr(result, "NodeStress" + name)) for name in ("XX", "YY", "ZZ", "XY", "XZ", "YZ")]
            return {
                "at": [FreeCAD.Vector(nodes[number]) for number in numbers], "far": [far(nodes[number]) for number in numbers],
                "stress": list(zip(*columns)), "size": size, "nodes": mesh.FemMesh.NodeCount, "elements": mesh.FemMesh.VolumeCount,
                "mesh": mesh.FemMesh.copy(),
            }

        alone = dict(request, loads=loads)
        alone.pop("gravity", None)
        if gravity:
            alone["gravity"] = gravity
        return solved(alone, shape, "static", constrain, read, meshed)

    # gmsh does not mesh a shape the same way twice: the steady loads are solved on the mesh of the cycling ones, node for node.
    cycling = solve(request["cyclic"], None, None)
    steady = solve(request["steady"], request.get("gravity"), cycling["mesh"]) if request["steady"] or request.get("gravity") else None
    ratio, strength, ultimate, residual = request["ratio"], request["strength"], request["ultimate"], request["residual"]
    worst, largest = None, 0.0
    for row, far in enumerate(cycling["far"]):
        if not far:
            continue
        cyclic = cycling["stress"][row]
        still = steady["stress"][row] if steady else (0.0,) * 6
        largest = max(largest, von_mises([a + b for a, b in zip(still, cyclic)]), von_mises([a + ratio * b for a, b in zip(still, cyclic)]))
        amplitude = (1 - ratio) / 2 * von_mises(cyclic)
        mean = max(sum(still[k] + (1 + ratio) / 2 * cyclic[k] for k in range(3)) + residual, 0.0)
        harm = amplitude / strength + mean / ultimate
        if worst is None or harm > worst[0]:
            worst = (harm, row, amplitude, mean)
    if worst is None:
        raise Refused("no point of the part is two element sizes from its supports; use a smaller mesh size")
    harm, row, amplitude, mean = worst
    return {
        "ok": True, "safety": 1 / harm if harm > 0 else None, "at": list(cycling["at"][row]), "amplitude": amplitude, "mean": mean,
        "yield_safety": request["yield"] / largest if largest > 0 else None, "nodes": cycling["nodes"], "elements": cycling["elements"],
        "mesh_size": cycling["size"], "seconds": time.time() - started,
    }


def von_mises(stress):
    """The von Mises stress of (xx, yy, zz, xy, xz, yz)."""
    xx, yy, zz, xy, xz, yz = stress
    return math.sqrt(0.5 * ((xx - yy) ** 2 + (yy - zz) ** 2 + (zz - xx) ** 2) + 3 * (xy * xy + xz * xz + yz * yz))


def share_at(rows, kelvin):
    """The share of the yield kept at `kelvin`, from rows of (kelvin, share) in rising order: the first row's below them, a straight
    line between them, None above the last."""
    if kelvin <= rows[0][0]:
        return rows[0][1]
    for (low, kept), (high, then) in zip(rows, rows[1:]):
        if kelvin <= high + 1e-9:
            return kept + (then - kept) * (min(kelvin, high) - low) / (high - low)
    return None


def hot_safety(result, mesh, size, held, hot):
    """The least margin of a held part judged at each node by the yield kept at its own temperature, among the nodes two element sizes
    from every support, and whether some stressed node there is hotter than the table reaches."""
    nodes = mesh.FemMesh.Nodes
    kept = set()
    for face in held:
        kept.update(mesh.FemMesh.getNodesByFace(face))
    far = far_from([nodes[number] for number in kept], AWAY_ELEMENTS * size)
    numbers, temperatures, mises = list(result.NodeNumbers), list(result.Temperature), list(result.vonMises)
    least, beyond = None, False
    for row, number in enumerate(numbers):
        if mises[row] <= 0 or not far(nodes[number]):
            continue
        share = share_at(hot["rows"], temperatures[row])
        if share is None:
            beyond = True
            continue
        safety = share * hot["yield"] / mises[row]
        if least is None or safety < least["safety"]:
            least = {"safety": safety, "at": list(nodes[number]), "kelvin": temperatures[row], "share": share, "von_mises": mises[row]}
    return {"least": least, "beyond": beyond}


def inner_point(face):
    """A point inside `face`, the middle of the first triangle FreeCAD cuts it into; its centre of mass may lie in a hole."""
    points, triangles = face.tessellate(0.1)
    corners = [points[index] for index in triangles[0]]
    return (corners[0] + corners[1] + corners[2]) * (1 / 3)


def far_from(points, reach):
    """A test of whether a point is at least `reach` from every one of `points`: the points are kept in cells of that size, so a
    test looks only at the cells round its point."""
    cells = {}

    def cell(point):
        return (math.floor(point.x / reach), math.floor(point.y / reach), math.floor(point.z / reach))

    for point in points:
        cells.setdefault(cell(point), []).append(point)

    def far(point):
        x, y, z = cell(point)
        return all(
            (other - point).Length >= reach
            for dx in (-1, 0, 1) for dy in (-1, 0, 1) for dz in (-1, 0, 1) for other in cells.get((x + dx, y + dy, z + dz), ())
        )

    return far


def carried_share(status):
    """The share of the loads at the last step CalculiX balanced, from its status file: a line per attempt, `step increment attempt
    iterations total-time step-time increment-time`, an attempt that did not balance marked with a U."""
    share = 0.0
    with open(status) as lines:
        for line in lines:
            words = line.split()
            if len(words) == 7 and words[0].isdigit() and words[1].isdigit() and not words[2].endswith("U"):
                share = float(words[5])
    return share


def pushed(doc, analysis, part, shape, loads, where=None):
    """Puts each load of a strength study on its faces: a force in newtons spread over them, a pressure in megapascals, or a
    displacement in millimetres that moves them. `where`
    names the faces of a load, `where(load, label)`; without it they are the faces of `shape` its region names."""
    import ObjectsFem

    for number, load in enumerate(loads, 1):
        names = (where or (lambda given, label: faces_of(shape, given["region"], label)))(load, "load %d" % number)
        if load.get("force"):
            newtons = math.sqrt(sum(item * item for item in load["force"]))
            push = ObjectsFem.makeConstraintForce(doc, "Load%d" % number)
            push.References = [(part, name) for name in names]
            push.Force = "%.12g N" % newtons
            way = doc.addObject("Part::Feature", "Way%d" % number)
            way.Shape = Part.makeLine(FreeCAD.Vector(0, 0, 0), vec([item / newtons for item in load["force"]]))
            push.Direction = (way, ["Edge1"])
            push.Reversed = False
            analysis.addObject(push)
        elif load.get("displacement"):
            # The face moved by this vector: all three ways given, so the sides of a bar moved along it are held in.
            move = ObjectsFem.makeConstraintDisplacement(doc, "Load%d" % number)
            move.References = [(part, name) for name in names]
            for axis, millimetres in zip("xyz", load["displacement"]):
                setattr(move, axis + "Free", False)
                setattr(move, axis + "Displacement", "%.12g mm" % millimetres)
            analysis.addObject(move)
        else:
            press = ObjectsFem.makeConstraintPressure(doc, "Load%d" % number)
            press.References = [(part, name) for name in names]
            press.Pressure = "%.12g MPa" % load["pressure"]
            press.Reversed = False
            analysis.addObject(press)


def fix_supports(doc, analysis, part, shape, supports, where=None):
    """Fixes the faces of each support; returns the faces held. `where` names the faces of a support, `where(support, label)`; without
    it a support is a region of `shape`."""
    import ObjectsFem

    held = []
    for number, region in enumerate(supports, 1):
        names = (where or (lambda given, label: faces_of(shape, given, label)))(region, "support %d" % number)
        held += [shape.Faces[int(name[4:]) - 1] for name in names]
        fixed = ObjectsFem.makeConstraintFixed(doc, "Support%d" % number)
        fixed.References = [(part, name) for name in names]
        analysis.addObject(fixed)
    return held


def stress(request):
    """One part held and pushed, solved by CalculiX on a mesh of second-order tetrahedra that gmsh makes; both are run by
    FreeCAD's FEM module. Millimetres, newtons and megapascals throughout. The direction of a force is the line from the
    origin to the force: FreeCAD would take it from an edge, and an edge points as its curve does, not as its vertices run."""
    import ObjectsFem

    started = time.time()
    shape, _, _ = built(request)

    def constrain(doc, analysis, part):
        held = fix_supports(doc, analysis, part, shape, request["supports"])
        pushed(doc, analysis, part, shape, request["loads"])
        return held

    def read(results, mesh, size, held):
        result = results[0]
        reply = strained(result, mesh, size, held, shape)
        reply.update(ok=True, nodes=mesh.FemMesh.NodeCount, elements=mesh.FemMesh.VolumeCount, mesh_size=size, seconds=time.time() - started)
        if request.get("field"):
            reply["field"] = write_field(request["field"], result, mesh)
        if request.get("plastic"):
            flow = list(result.Peeq)
            most = max(range(len(flow)), key=flow.__getitem__)
            reply.update(max_plastic_strain=flow[most], plastic_strain_at=list(mesh.FemMesh.Nodes[result.NodeNumbers[most]]))
        return reply

    return solved(request, shape, "static", constrain, read)


def write_field(path, result, mesh):
    """The von Mises stress at every node, for a plot to colour the part by: little-endian float32 rows of x, y, z (millimetres) and
    the stress (megapascals), in the order of the result's nodes."""
    import struct

    nodes = mesh.FemMesh.Nodes
    with open(path, "wb") as out:
        for number, value in zip(result.NodeNumbers, result.vonMises):
            point = nodes[number]
            out.write(struct.pack("<4f", point.x, point.y, point.z, value))
    return path


def strained(result, mesh, size, held, shape):
    """What a solved part's von Mises stress and displacement say: the peak and how far it is from a support, the largest stress
    a couple of elements away from every support, and the node that moves most. Millimetres and megapascals."""
    mises, lengths, numbers = list(result.vonMises), list(result.DisplacementLengths), list(result.NodeNumbers)
    nodes = mesh.FemMesh.Nodes
    worst = max(range(len(mises)), key=mises.__getitem__)
    moved = max(range(len(lengths)), key=lengths.__getitem__)
    shift = result.DisplacementVectors[moved]
    # A support holds its edges stiffly, so the largest stress is often at one: how far from a support it is says how much to trust it.
    peak = Part.Vertex(nodes[numbers[worst]])
    # The stress that does not depend on that: the largest one a couple of elements away from every support. Going down from the
    # peak, the first node that far from them is it; the nodes of a singular edge are few, so few distances are measured.
    away = worst
    for index in sorted(range(len(mises)), key=mises.__getitem__, reverse=True):
        spot = Part.Vertex(nodes[numbers[index]])
        if all(spot.distToShape(face)[0] >= AWAY_ELEMENTS * size for face in held):
            away = index
            break
    return {
        "max_von_mises": mises[worst],
        "von_mises_at": list(nodes[numbers[worst]]),
        "von_mises_from_support": min(peak.distToShape(face)[0] for face in held),
        "max_von_mises_away": mises[away],
        "von_mises_away_at": list(nodes[numbers[away]]),
        "max_displacement": lengths[moved],
        "displacement_at": list(nodes[numbers[moved]]),
        "displacement": [shift.x, shift.y, shift.z],
        "volume": shape.Volume,
    }


def heat(request):
    """One part heated and cooled until its temperature settles: faces held at a temperature (kelvin), heat let in through faces
    (watts over each region), air round faces (a film coefficient in W/(m2 K) and its temperature; without a region, every face
    nothing else names), and watts made inside. CalculiX solves the temperature, steady, on second-order tetrahedra; with supports
    it solves the displacement the temperature makes with it, and the stress of the growth they do not let happen is read too.
    Without them the temperature is solved alone, and nothing is said of stress. The part is free of stress at `reference` kelvin."""
    import ObjectsFem

    started = time.time()
    shape, _, _ = built(request)
    supports = request.get("supports", [])

    def constrain(doc, analysis, part):
        start = ObjectsFem.makeConstraintInitialTemperature(doc, "Initial")
        start.initialTemperature = request["reference"]
        analysis.addObject(start)
        named = set()
        for number, given in enumerate(request.get("held", []), 1):
            names = faces_of(shape, given["region"], "held temperature %d" % number)
            named.update(names)
            kept = ObjectsFem.makeConstraintTemperature(doc, "Held%d" % number)
            kept.References = [(part, name) for name in names]
            kept.Temperature = "%.12g K" % given["kelvin"]
            analysis.addObject(kept)
        for number, given in enumerate(request.get("inflows", []), 1):
            names = faces_of(shape, given["region"], "inflow %d" % number)
            named.update(names)
            area = sum(shape.Faces[int(name[4:]) - 1].Area for name in names) * 1e-6
            flux = ObjectsFem.makeConstraintHeatflux(doc, "Inflow%d" % number)
            flux.References = [(part, name) for name in names]
            flux.ConstraintType = "DFlux"
            flux.DFlux = "%.12g W/m^2" % (given["watts"] / area)
            analysis.addObject(flux)
        # Air is counted as it was given, regions or not, so that a face no air finds is named by its place in the list.
        air = list(enumerate(request.get("convection", []), 1))
        for number, given in air:
            if given.get("region"):
                names = faces_of(shape, given["region"], "air %d" % number)
                named.update(names)
                cooled(doc, analysis, part, names, given, "Air%d" % number)
        rest = ["Face%d" % index for index in range(1, len(shape.Faces) + 1) if "Face%d" % index not in named]
        for number, given in air:
            if not given.get("region") and rest:
                cooled(doc, analysis, part, rest, given, "Air%d" % number)
        return fix_supports(doc, analysis, part, shape, supports) if supports else []

    def heated(path):
        # FreeCAD's own source of heat finds its elements by asking of every node whether it lies inside the solid (30 s of the 47 s
        # the slab of CADHeatTests took), and it makes the whole power in each solid of a part of several pieces. The deck's set
        # of every element takes the watts over the whole volume instead, in mW/mm^3 as the deck counts.
        text = open(path).read()
        if text.count("*END STEP") != 1 or "ELSET=Eall" not in text:
            raise Refused("CalculiX's input is not what the heat made inside expects")
        flux = "*DFLUX\nEall,BF,%.13G\n" % (request["power"] * 1e3 / shape.Volume)
        open(path, "w").write(text.replace("*END STEP", flux + "*END STEP"))

    def read(results, mesh, size, held):
        result = results[0]
        numbers, temperatures = list(result.NodeNumbers), list(result.Temperature)
        nodes = mesh.FemMesh.Nodes
        places = [nodes[number] for number in numbers]
        hottest = max(range(len(temperatures)), key=temperatures.__getitem__)
        coldest = min(range(len(temperatures)), key=temperatures.__getitem__)
        mises = list(result.vonMises) if supports else None
        probes = []
        for point in request.get("probes", []):
            spot = vec(point)
            nearest = min(range(len(places)), key=lambda index: (places[index] - spot).Length)
            probe = {"at": list(places[nearest]), "kelvin": temperatures[nearest]}
            if mises is not None:
                probe["von_mises"] = mises[nearest]
            probes.append(probe)
        reply = {
            "ok": True,
            "hottest": temperatures[hottest], "hottest_at": list(places[hottest]),
            "coldest": temperatures[coldest], "coldest_at": list(places[coldest]),
            "probes": probes,
            "nodes": mesh.FemMesh.NodeCount, "elements": mesh.FemMesh.VolumeCount, "mesh_size": size, "seconds": time.time() - started,
        }
        if supports:
            reply["stress"] = strained(result, mesh, size, held, shape)
        if supports and request.get("hot"):
            reply["hot"] = hot_safety(result, mesh, size, held, request["hot"])
        return reply

    return solved(request, shape, "thermomech" if supports else "heat", constrain, read, deck=heated if request.get("power") else None)


def modes(request):
    """The natural frequencies of one part from LOWEST_MODE_HZ up, lowest first, and how it moves in each: CalculiX's eigenvalue
    step on second-order tetrahedra. Hertz and millimetres; a mode's direction is a unit vector, since a mode is a shape whose size
    what shakes the part sets."""
    started = time.time()
    shape, _, _ = built(request)

    def constrain(doc, analysis, part):
        return fix_supports(doc, analysis, part, shape, request.get("supports", []))

    def read(results, mesh, size, held):
        nodes = mesh.FemMesh.Nodes
        found = []
        for result in results:
            hertz = result.EigenmodeFrequency
            found.append(dict(moved_most(result, nodes), hz=float(getattr(hertz, "Value", hertz))))
        return {
            "ok": True, "modes": found[:request["count"]], "volume": shape.Volume,
            "nodes": mesh.FemMesh.NodeCount, "elements": mesh.FemMesh.VolumeCount, "mesh_size": size, "seconds": time.time() - started,
        }

    return solved(request, shape, "frequency", constrain, read)


def buckling(request):
    """The lowest factors the loads of a strength study would have to be multiplied by for the part to buckle, and how it bows in
    each: CalculiX's buckling step on second-order tetrahedra. The part is ideal; a real one, never quite straight, bows out sooner."""
    started = time.time()
    shape, _, _ = built(request)
    scale = BUCKLING_LOAD_SCALE
    request = dict(request, loads=[
        dict(load, force=[item * scale for item in load["force"]]) if load.get("force") else dict(load, pressure=load["pressure"] * scale)
        for load in request["loads"]
    ])
    if request.get("gravity"):
        request["gravity"] = [item * scale for item in request["gravity"]]

    def constrain(doc, analysis, part):
        held = fix_supports(doc, analysis, part, shape, request["supports"])
        pushed(doc, analysis, part, shape, request["loads"])
        return held

    def read(results, mesh, size, held):
        # FreeCAD keeps a factor only in a result's name, to two decimals; CalculiX's own table gives it whole. CalculiX writes the
        # part under the loads first and the modes after it.
        factors = buckling_factors(results[0].Document.getObject("ccx_dat_file").Text)
        shapes = results[len(results) - len(factors):]
        nodes = mesh.FemMesh.Nodes
        return {
            "ok": True, "modes": [dict(moved_most(result, nodes), factor=factor * scale) for result, factor in zip(shapes, factors)],
            "nodes": mesh.FemMesh.NodeCount, "elements": mesh.FemMesh.VolumeCount, "mesh_size": size, "seconds": time.time() - started,
        }

    return solved(request, shape, "buckling", constrain, read)


def buckling_factors(dat):
    """The factors of the buckling table CalculiX writes, in the order of its modes."""
    table = dat.split("B U C K L I N G   F A C T O R   O U T P U T")[-1]
    return [float(words[1]) for words in (line.split() for line in table.splitlines()) if len(words) == 2 and words[0].isdigit()]


def moved_most(result, nodes):
    """Where a mode shape moves most, mm, and which way, a unit vector: a shape has no size of its own."""
    lengths = list(result.DisplacementLengths)
    moved = max(range(len(lengths)), key=lengths.__getitem__)
    shift = result.DisplacementVectors[moved]
    length = shift.Length or 1
    return {"moves_most_at": list(nodes[result.NodeNumbers[moved]]), "direction": [shift.x / length, shift.y / length, shift.z / length]}


def cooled(doc, analysis, part, names, given, label):
    """Air on the faces `names`: its film coefficient, W/(m2 K), and its temperature, kelvin."""
    import ObjectsFem

    air = ObjectsFem.makeConstraintHeatflux(doc, label)
    air.References = [(part, name) for name in names]
    air.ConstraintType = "Convection"
    air.FilmCoef = "%.12g W/m^2/K" % given["coefficient"]
    air.AmbientTemp = "%.12g K" % given["ambient"]
    analysis.addObject(air)


# How a drawing looks at a part from each side: the direction to the viewer, and a hint for which way is up on the sheet.
SIDES = {
    "front": ((0, -1, 0), (0, 0, 1)), "back": ((0, 1, 0), (0, 0, 1)), "top": ((0, 0, 1), (0, 1, 0)),
    "bottom": ((0, 0, -1), (0, -1, 0)), "left": ((-1, 0, 0), (0, 0, 1)), "right": ((1, 0, 0), (0, 0, 1)),
    "iso": ((1, -1, 1), (0, 0, 1)),
}
DRAWING_DEFLECTION = 0.02  # mm: how far a curve drawn as a polyline may stray from the curve
SAME_LINE = 1e-4  # mm


def view_frame(side):
    """The frame a drawing of the part seen from `side` is in: which way is right and up on the sheet, and where the viewer is, in
    the part's own axes."""
    toward, hint = (FreeCAD.Vector(*v) for v in SIDES[side])
    toward.normalize()
    up = hint - toward * hint.dot(toward)
    up.normalize()
    return up.cross(toward), up, toward


def seen_from(shape, side):
    """A copy of the part turned so that the viewer on `side` looks down the z axis with x to the right and y up, the frame a
    drawing is in; TechDraw has a frame of its own for a direction, which is not that one."""
    right, up, toward = view_frame(side)
    turned = shape.copy()
    turned.transformShape(
        FreeCAD.Matrix(right.x, right.y, right.z, 0, up.x, up.y, up.z, 0, toward.x, toward.y, toward.z, 0, 0, 0, 0, 1))
    return turned


def off_line(point, start, end):
    """How far `point` lies from the line through `start` and `end`, or from `start` when they are one point."""
    length = math.hypot(end[0] - start[0], end[1] - start[1])
    if length == 0:
        return math.hypot(point[0] - start[0], point[1] - start[1])
    return abs((end[0] - start[0]) * (start[1] - point[1]) - (start[0] - point[0]) * (end[1] - start[1])) / length


def simplified(points):
    """The polyline without the points that lie on the line between the ones kept: FreeCAD gives a straight edge it cannot tell
    is straight (a circle seen edge-on) a dozen points."""
    if len(points) < 3:
        return points
    far = max(range(1, len(points) - 1), key=lambda i: off_line(points[i], points[0], points[-1]))
    if off_line(points[far], points[0], points[-1]) <= SAME_LINE:
        return [points[0], points[-1]]
    return simplified(points[: far + 1])[:-1] + simplified(points[far:])


def mm(number):
    return round(number, 6) + 0.0  # + 0.0: no -0.0


def arc_points(edge):
    """The points of an open piece of a circle: evenly along it, within DRAWING_DEFLECTION of the curve, and where it reaches furthest
    right, left, up and down when it does. A polyline with no point there would draw the part a little narrower than it is: the
    tip of a gear tooth, or the outline of a plate that is an arc, 100 mm across, written 99.96."""
    curve = edge.Curve
    first, last = edge.FirstParameter, edge.LastParameter
    count = max(1, math.ceil((last - first) / (2 * math.acos(max(-1.0, 1 - DRAWING_DEFLECTION / curve.Radius)))))
    places = [first + (last - first) * number / count for number in range(count + 1)]
    right, up = curve.XAxis, curve.YAxis
    for peak in (math.atan2(up.x, right.x), math.atan2(up.y, right.y)):
        for apex in (peak, peak + math.pi):
            place = apex + TURN * math.ceil((first - apex) / TURN)
            if place <= last:
                places.append(place)
    places.sort()
    return [curve.value(place) for index, place in enumerate(places) if index == 0 or place - places[index - 1] > 1e-9]


def stroke_of(edge):
    """An edge as the drawing keeps it: a whole circle as its centre and radius, anything else as the points along it."""
    curve = edge.Curve
    if isinstance(curve, Part.Circle):
        if edge.isClosed():
            return {"c": [mm(curve.Center.x), mm(curve.Center.y)], "r": mm(curve.Radius)}
        return simplified([[mm(p.x), mm(p.y)] for p in arc_points(edge)])
    return simplified([[mm(p.x), mm(p.y)] for p in edge.discretize(Deflection=DRAWING_DEFLECTION)])


ARC_SWEEP = math.radians(30)  # an arc is a rounding to write the radius of when it turns this much: less is the tip of a tooth
TURN = 2 * math.pi


def piece_of(edge):
    """An open piece of a circle as the drawing sees it: its centre, its radius, the direction of its middle from the centre and how
    far it turns, the last two in radians. None for anything else, a whole circle (a hole, a stroke of its own) among it."""
    curve = edge.Curve
    if not isinstance(curve, Part.Circle) or edge.isClosed():
        return None
    centre = curve.Center
    middle = edge.valueAt((edge.FirstParameter + edge.LastParameter) / 2)
    return (centre.x, centre.y), curve.Radius, math.atan2(middle.y - centre.y, middle.x - centre.x), abs(edge.LastParameter - edge.FirstParameter)


def rounding_of(piece):
    """A piece of a circle as the drawing keeps it to write its radius: where the circle is, how big, the direction in degrees of the
    middle of the piece from its centre, and how many degrees it turns. None for a piece that turns less than ARC_SWEEP."""
    (x, y), radius, middle, turn = piece
    if turn < ARC_SWEEP:
        return None
    return {"c": [mm(x), mm(y)], "r": mm(radius), "mid": mm(math.degrees(middle)), "span": mm(math.degrees(turn))}


def turned(pieces):
    """How much of a turn of one circle the pieces cover between them, in radians; where pieces lie on one another it counts once."""
    spans = []
    for _, _, middle, turn in pieces:
        start = (middle - turn / 2) % TURN
        spans += [(start, TURN), (0.0, start + turn - TURN)] if start + turn > TURN else [(start, start + turn)]
    covered = reach = 0.0
    for start, end in sorted(spans):
        if end > reach:
            covered += end - max(start, reach)
            reach = end
    return covered


def rings_of(pieces):
    """The circles that the open pieces make whole between them, as the centre, the radius and the places of their pieces, the first
    place first. `pieces` are the pieces of a view as (place of its stroke among the visible ones, the piece as `piece_of` gives it). A
    gap of 0.0001 mm along the circle is no gap."""
    circles = {}
    for place, piece in pieces:
        (x, y), radius = piece[0], piece[1]
        circles.setdefault((round(x / SAME_LINE), round(y / SAME_LINE), round(radius / SAME_LINE)), []).append((place, piece))
    return [
        (found[0][1][0], found[0][1][1], [place for place, _ in found])
        for found in circles.values()
        if TURN - turned([piece for _, piece in found]) <= SAME_LINE / found[0][1][1]
    ]


def box_of(edge):
    """The box round an edge in the plane of the drawing, a little wide."""
    box = edge.BoundBox
    return (box.XMin - SAME_LINE, box.XMax + SAME_LINE, box.YMin - SAME_LINE, box.YMax + SAME_LINE)


def along(edge, box, kept):
    """True when the edge lies on the edges already kept (each with its box), as the far end of a hole lies on its near end. Only
    the kept edges whose boxes meet the edge's own are looked at: a part with hundreds of holes has thousands of edges."""
    near = [other for other_box, other in kept if other_box[0] <= box[1] and box[0] <= other_box[1] and other_box[2] <= box[3] and box[2] <= other_box[3]]
    if not near:
        return False
    on = Part.Compound(near)
    span = edge.LastParameter - edge.FirstParameter
    return all(
        Part.Vertex(edge.valueAt(edge.FirstParameter + span * t)).distToShape(on)[0] < SAME_LINE for t in (0.25, 0.5, 0.75))


def lines_of(shape, side):
    """What TechDraw projects of the part seen from `side`, one stroke for each edge: the edges seen, the seen ones where a round
    runs on into a flat face, and the edges behind the part. An edge on one kept before it is left out, so that a hidden edge
    under a seen one is not drawn twice. Seams (the line a cylinder is cut along) and isoparametric lines are not edges. The seen
    pieces of a ring the projection has cut up (the end of a bent pipe, seen end on) are the circle they make, not roundings."""
    import TechDraw

    seen, smooth, _, outline, _, behind, _, _, behind_outline, _ = TechDraw.projectEx(seen_from(shape, side), Z)
    kept = []
    pieces = []
    lines = {}
    for name, edges in (("visible", seen.Edges + outline.Edges), ("smooth", smooth.Edges), ("hidden", behind.Edges + behind_outline.Edges)):
        lines[name] = []
        for edge in edges:
            box = box_of(edge)
            if not along(edge, box, kept):
                kept.append((box, edge))
                piece = piece_of(edge) if name == "visible" else None
                if piece:
                    pieces.append((len(lines[name]), piece))
                lines[name].append(stroke_of(edge))
    whole = rings_of(pieces)
    gone = {place for _, _, places in whole for place in places[1:]}
    joined = gone | {places[0] for _, _, places in whole}
    for (x, y), radius, places in whole:
        lines["visible"][places[0]] = {"c": [mm(x), mm(y)], "r": mm(radius)}
    lines["visible"] = [stroke for place, stroke in enumerate(lines["visible"]) if place not in gone]
    lines["arcs"] = [arc for place, piece in pieces if place not in joined and (arc := rounding_of(piece))]
    return lines


def threads_seen(features, side):
    """The holes cut for a thread that the view of `side` looks straight into, as the sheet shows them: where the circle of the tap
    drill is, its radius and the name of the thread, so that the drawing can write "M6" for it and not the diameter of the drill.
    A hole that a later step moved or turned is not found where its step put it, and the drawing writes its diameter."""
    right, up, toward = view_frame(side)
    seen = []
    for feature in features:
        if feature["kind"] != "hole" or not feature.get("thread") or (feature.get("fit") or "tap") != "tap":
            continue
        if abs(FreeCAD.Vector(*AXES[feature["axis"]]).dot(toward)) < PARALLEL:
            continue
        mouth = vec(feature["at"])
        seen.append({"c": [mm(mouth.dot(right)), mm(mouth.dot(up))], "r": mm(sized(feature["thread"]).tap / 2), "thread": feature["thread"]})
    return seen


BORE_PROBE = 0.05  # mm: how far past the ends of a bore, and inside its wall, the part is looked at to tell a floor from a mouth


def bores_seen(shape, side):
    """The round holes whose mouth the view of `side` looks straight into, as the sheet writes them after their diameter: where the
    circle is and its radius, and for a cylinder that stops short of the other side how far its wall runs from the circle to the
    floor ("depth"), for a cone that widens the mouth (a countersink, a bevelled edge) its height and the angle it includes ("angle").
    A counterbore and the hole in its floor are a bore each. Left out: a hole that goes through, one that opens the other way, a boss
    or a shaft (there the middle of the wall is material), a cone that narrows toward the viewer, and a wall that is not a whole turn."""
    right, up, toward = view_frame(side)
    found = []
    for face in shape.Faces:
        surface = face.Surface
        if not isinstance(surface, (Part.Cylinder, Part.Cone)) or abs(surface.Axis.dot(toward)) < PARALLEL:
            continue
        u0, u1, v0, v1 = face.ParameterRange
        if u1 - u0 < 2 * math.pi - 1e-6:
            continue
        cone = isinstance(surface, Part.Cone)
        sine, cosine = (math.sin(surface.SemiAngle), math.cos(surface.SemiAngle)) if cone else (0.0, 1.0)
        # The two ends of the wall: how far along the axis from the centre of the surface, and how wide, the one nearer the viewer first.
        facing = 1 if surface.Axis.dot(toward) > 0 else -1
        (near_z, near_r), (far_z, far_r) = sorted(((v * cosine, surface.Radius + v * sine) for v in (v0, v1)), key=lambda end: -facing * end[0])
        if cone and near_r <= far_r:
            continue

        def solid(z, radius, nudge):
            return shape.isInside(surface.Center + surface.Axis * z + right * radius + toward * nudge, 1e-6, False)

        def inside(radius):
            # Looked at just inside the wall, not on the axis: below a counterbore the axis runs on into the hole in its floor.
            return radius - min(BORE_PROBE, radius / 2)

        if solid((near_z + far_z) / 2, inside((near_r + far_r) / 2), 0):
            continue
        if cone:
            if solid(near_z, near_r + BORE_PROBE, BORE_PROBE):
                continue
        elif solid(near_z, inside(near_r), BORE_PROBE) or not solid(far_z, inside(far_r), -BORE_PROBE):
            continue
        near = surface.Center + surface.Axis * near_z
        bore = {"c": [mm(near.dot(right)), mm(near.dot(up))], "r": mm(near_r), "depth": mm(abs(near_z - far_z))}
        if cone:
            bore["angle"] = mm(2 * abs(math.degrees(surface.SemiAngle)))
        found.append(bore)
    return found


CUT_MARGIN = 1.0  # mm: how far past the part the box that takes the near half away reaches
BARE_OFF_AXIS = 0.5  # mm: how far from the axis of a screw, nut, washer, shaft, key or pin a plane may run and still cut it along the axis
AXIS_IN_PLANE = 0.01  # the cosine within which an axis lies in a plane
LONG_SIDE = 1.5  # how many times longer than the side next to it the long side of a shaft, key or pin is; a rounder part has no length


def lengthwise_axis(part, fastener):
    """The direction, in the frame of the assembly, that `part` runs along: z of its pose for a screw, nut or washer (`fastener`), the
    longest side of the box round it, as it was built, for a shaft, key or pin that the owner marked. None for a marked part with no
    side `LONG_SIDE` times the next: a ball or a cube has no length for a plane to run along."""
    rotation = part.Placement.Rotation
    if fastener:
        return rotation.multVec(FreeCAD.Vector(0, 0, 1))
    built = part.copy()
    built.Placement = FreeCAD.Placement()
    box = tight_box(built)
    sides = [box.XLength, box.YLength, box.ZLength]
    long = max(range(3), key=lambda i: sides[i])
    if sides[long] < LONG_SIDE * max(side for i, side in enumerate(sides) if i != long):
        return None
    return rotation.multVec(FreeCAD.Vector(*[1.0 if i == long else 0.0 for i in range(3)]))


def cut_along_axis(part, direction, axis, at):
    """Whether the plane across `axis` at `at` runs along `direction`, the length of `part` (`lengthwise_axis`), and passes through its
    centre of mass."""
    volume = sum(solid.Volume for solid in part.Solids)
    centre = sum((solid.CenterOfMass * solid.Volume for solid in part.Solids), FreeCAD.Vector()) * (1.0 / volume)
    return abs((direction.x, direction.y, direction.z)[axis]) < AXIS_IN_PLANE and abs((centre.x, centre.y, centre.z)[axis] - at) <= BARE_OFF_AXIS


def cut_across(shape, side, at, parts=(), lengthwise=None):
    """The part cut across the line of sight of `side` by the plane `at` mm along that axis of the part (halfway through when `at`
    is None), the half between the plane and the viewer taken away. Returns what is left, where the plane is, the index of its axis,
    the face it cuts as loops in the frame of the drawing (a hole in the face is a loop inside another), and whose each loop is:
    the index of its part among `parts`, the parts of an assembly that `shape` is made of, each cut on its own; 0 for a part. Of
    `parts`, `lengthwise` has the index of each screw, nut, washer, shaft, key or pin and the direction it runs along (`lengthwise_axis`):
    one that the plane cuts along that direction is left whole, with no loop, as drawings show it (ISO 128-40). The last is a function
    that gives what is left of the part of an index."""
    right, up, toward = view_frame(side)
    look = (toward.x, toward.y, toward.z)
    axis = max(range(3), key=lambda i: abs(look[i]))
    if abs(look[axis]) < PARALLEL:
        raise Refused("the isometric view looks along no axis of the part, so a section cannot be cut across it")
    box = tight_box(shape)
    low, high = [box.XMin, box.YMin, box.ZMin], [box.XMax, box.YMax, box.ZMax]
    if at is None:
        at = (low[axis] + high[axis]) / 2
    if not low[axis] < at < high[axis]:
        raise Refused(
            "the cutting plane at %s mm along %s misses the part, which spans %s to %s mm along it"
            % (mm(at), "xyz"[axis], mm(low[axis]), mm(high[axis])))
    normal = FreeCAD.Vector(*[1.0 if i == axis else 0.0 for i in range(3)])
    pieces = [part.removeSplitter() for part in parts] or [shape]
    lengthwise = lengthwise or {}
    loops, owners, bare, met = [], [], [], False
    for owner, piece in enumerate(pieces):
        wires = piece.slice(normal, at)
        met = met or bool(wires)
        if owner in lengthwise and wires and cut_along_axis(parts[owner], lengthwise[owner], axis, at):  # the pose is the placed part's: `removeSplitter` leaves none
            bare.append(owner)
            continue
        for wire in wires:
            loops.append(simplified([[mm(p.dot(right)), mm(p.dot(up))] for p in wire.discretize(Deflection=DRAWING_DEFLECTION)]))
            owners.append(owner)
    if not met:
        raise Refused("the cutting plane at %s mm along %s meets no material of the part" % (mm(at), "xyz"[axis]))
    near_low, near_high = [v - CUT_MARGIN for v in low], [v + CUT_MARGIN for v in high]
    if look[axis] > 0:
        near_low[axis] = at
    else:
        near_high[axis] = at
    near = Part.makeBox(*(h - l for l, h in zip(near_low, near_high)), FreeCAD.Vector(*near_low))

    def left_of(owner):
        return pieces[owner] if owner in bare else pieces[owner].cut(near).removeSplitter()

    if not bare:
        return shape.cut(near).removeSplitter(), at, axis, loops, owners, left_of
    rest = Part.makeCompound([piece for owner, piece in enumerate(pieces) if owner not in bare])
    kept = rest.cut(near).removeSplitter().Solids if rest.Solids else []
    return Part.makeCompound(kept + [pieces[owner] for owner in bare]), at, axis, loops, owners, left_of


def cut_line(shape, axis, at, section_side, side):
    """Where the plane of a section (across `axis`, at `at`) stands in the view of `side` when that view looks along the plane: the
    line across the part from one end to the other, running to the right or up, and the way the section is looked at, a unit vector
    across the line. None for a view that looks across the plane."""
    right, up, toward = view_frame(side)
    unit = FreeCAD.Vector(*[1.0 if i == axis else 0.0 for i in range(3)])
    if abs(unit.dot(toward)) > 1e-9:
        return None
    across = (unit.dot(right), unit.dot(up))
    along = (-across[1], across[0])
    if along[0] < -1e-9 or along[1] < -1e-9:
        along = (-along[0], -along[1])
    box = tight_box(shape)
    corners = [FreeCAD.Vector(x, y, z) for x in (box.XMin, box.XMax) for y in (box.YMin, box.YMax) for z in (box.ZMin, box.ZMax)]
    reach = [p.dot(right) * along[0] + p.dot(up) * along[1] for p in corners]
    seen = view_frame(section_side)[2]
    base = (at * across[0], at * across[1])
    return {
        "from": [mm(base[0] + along[0] * min(reach)), mm(base[1] + along[1] * min(reach))],
        "to": [mm(base[0] + along[0] * max(reach)), mm(base[1] + along[1] * max(reach))],
        "look": [mm(-seen.dot(right)), mm(-seen.dot(up))],
    }


def placed_parts(specs):
    """The parts of an assembly, each where it stands: each spec has the STEP file of a part and its pose."""
    placed = []
    for spec in specs:
        shape = Part.read(spec["step"])
        shape.Placement = pose_of(spec)
        placed.append(shape)
    return placed


ANCHOR_POINTS = 12  # how many points of a part the drawing offers for the leader of its balloon
ANCHOR_EDGES = 30  # how many of a part's longest edges are looked at for them
ANCHOR_FACES = 12  # how many of a part's largest faces are looked at when no edge of it shows
FACE_GRID = 5  # a face is looked at on a grid of this many points a side
ON_EDGE = 0.05  # mm: how far a point may lie from a stroke and still be on it
RAY_START = 1e-3  # mm: how far toward the viewer the look from a point starts, so that a face it lies on is not in the way


def off_segment(point, start, end):
    """How far `point` lies from the segment between `start` and `end`."""
    dx, dy = end[0] - start[0], end[1] - start[1]
    square = dx * dx + dy * dy
    t = 0.0 if square == 0 else max(0.0, min(1.0, ((point[0] - start[0]) * dx + (point[1] - start[1]) * dy) / square))
    return math.hypot(point[0] - start[0] - dx * t, point[1] - start[1] - dy * t)


def off_strokes(point, strokes):
    """How far `point` lies from the nearest of the strokes, which are polylines and whole circles as `stroke_of` keeps them."""
    nearest = float("inf")
    for stroke in strokes:
        if isinstance(stroke, dict):
            nearest = min(nearest, abs(math.hypot(point[0] - stroke["c"][0], point[1] - stroke["c"][1]) - stroke["r"]))
        else:
            nearest = min([nearest] + [off_segment(point, a, b) for a, b in zip(stroke, stroke[1:])])
    return nearest


def anchors_of(parts, seen, side, standing=None):
    """Where the view of `side` shows each part of an assembly, for the leader of its balloon: points on its own edges, the longest
    first, that the drawing shows; and, for a part none of whose edges shows (a pin seen from the side, its ends hidden or out of
    the view: the outline of a cylinder is not an edge of it), points on its seen faces, the furthest from any line of the drawing
    first. A point of an edge behind another part can lie on a seen edge on paper, so every point is also looked at from the
    viewer's side: nothing may stand in the way. An edge the drawing leaves out (the seam of a cylinder) is not a place to
    point at. A part nothing shows has no points. `standing` is what stands in the way of the look: the parts, unless a section has
    taken a half of them away."""
    right, up, toward = view_frame(side)
    whole = standing if standing is not None else Part.makeCompound(parts)
    reach = whole.BoundBox.DiagonalLength * 2
    # Only a solid whose box the line of sight crosses can stand in the way: the distance is measured to those, not to the whole of an
    # assembly of many parts, which is most of the time of a drawing.
    solids = [(solid, solid.BoundBox) for solid in whole.Solids]

    def shown(here):
        start = here + toward * RAY_START
        blocking = [solid for solid, box in solids if box.intersect(start, toward)]
        return not blocking or Part.makeCompound(blocking).distToShape(Part.makeLine(start, here + toward * reach))[0] >= SAME_LINE

    found = []
    for index, part in enumerate(parts):
        points = []
        for edge in sorted(part.Edges, key=lambda e: e.Length, reverse=True)[:ANCHOR_EDGES]:
            here = edge.valueAt((edge.FirstParameter + edge.LastParameter) / 2)
            point = [here.dot(right), here.dot(up)]
            if off_strokes(point, seen) < ON_EDGE and shown(here):
                points.append([mm(point[0]), mm(point[1])])
                if len(points) == ANCHOR_POINTS:
                    break
        if not points:
            candidates = []
            for face in sorted(part.Faces, key=lambda f: f.Area, reverse=True)[:ANCHOR_FACES]:
                u0, u1, v0, v1 = face.ParameterRange
                for i in range(FACE_GRID):
                    for j in range(FACE_GRID):
                        u, v = u0 + (u1 - u0) * (i + 0.5) / FACE_GRID, v0 + (v1 - v0) * (j + 0.5) / FACE_GRID
                        if not face.isPartOfDomain(u, v):
                            continue
                        here = face.valueAt(u, v)
                        if shown(here):
                            point = [here.dot(right), here.dot(up)]
                            candidates.append((off_strokes(point, seen), point))
            candidates.sort(key=lambda c: c[0], reverse=True)
            points = [[mm(point[0]), mm(point[1])] for _, point in candidates[:ANCHOR_POINTS]]
        if points:
            found.append({"part": index, "points": points})
    return found


AXIS_BEYOND = 2.0  # mm: how far the axis of a round that a view sees from the side runs beyond its ends
AXIS_SAME = 0.01  # mm: how near two lines are to be one line of axis
AXIS_ANGLE = 1e-4  # the angle, in radians, within which two directions are one


def axes_seen(shape, side):
    """The axis of each cylinder and cone of `shape` that goes half round or more (a corner rounded off is no axis) and that the view of
    `side` sees from the side: a run of two points in the frame of the drawing, from the one end of the round to the other and
    `AXIS_BEYOND` mm beyond each. Rounds that stand on one line of axis, a hole and the pin in it, have one run between them. A round
    seen end on has none, and the isometric view has none."""
    if side == "iso":
        return []
    right, up, toward = view_frame(side)
    lines = {}  # (angle, distance from the origin of the frame) -> [direction, low, high], along the line
    for face in shape.Faces:
        surface = face.Surface
        if not isinstance(surface, (Part.Cylinder, Part.Cone)) or not face.Vertexes:
            continue
        low_turn, high_turn = face.ParameterRange[:2]
        if high_turn - low_turn < math.pi - 1e-3:
            continue
        axis, centre = surface.Axis, surface.Center
        if abs(axis.dot(toward)) > 1 - 1e-6:
            continue
        along = [(vertex.Point - centre).dot(axis) for vertex in face.Vertexes]
        ends = [centre + axis * min(along), centre + axis * max(along)]
        start, finish = ([end.dot(right), end.dot(up)] for end in ends)
        run = [finish[0] - start[0], finish[1] - start[1]]
        length = math.hypot(*run)
        if length < 1e-6:
            continue
        direction = [run[0] / length, run[1] / length]
        if direction[0] < -1e-9 or (abs(direction[0]) <= 1e-9 and direction[1] < 0):
            direction = [-direction[0], -direction[1]]
        offset = start[0] * -direction[1] + start[1] * direction[0]
        reach = [start[0] * direction[0] + start[1] * direction[1], finish[0] * direction[0] + finish[1] * direction[1]]
        angle = math.atan2(direction[1], direction[0])
        key = next((k for k in lines if abs(k[0] - angle) < AXIS_ANGLE and abs(k[1] - offset) < AXIS_SAME), (angle, offset))
        kept = lines.setdefault(key, [direction, min(reach), max(reach)])
        kept[1], kept[2] = min(kept[1], min(reach)), max(kept[2], max(reach))
    found = []
    for (angle, offset), (direction, low, high) in sorted(lines.items()):
        foot = [-direction[1] * offset, direction[0] * offset]
        found.append([[mm(foot[0] + direction[0] * s), mm(foot[1] + direction[1] * s)] for s in (low - AXIS_BEYOND, high + AXIS_BEYOND)])
    return found


def exploded_view(parts, offsets, side):
    """The view of `side` of the parts of an assembly, each moved by its offset in mm, as an exploded view of the assembly shows
    them: the anchors of the balloons are on the parts where they now stand, and for each part that moved there is a trail, the line
    from the middle of the part where it stands in the assembly to where it stands now."""
    right, up, _ = view_frame(side)
    moved, trails = [], []
    for part, offset in zip(parts, offsets):
        shifted = part.copy()
        shifted.translate(vec(offset))
        moved.append(shifted)
        if any(offset):
            middle = tight_box(part).Center
            trails.append([[mm(point.dot(right)), mm(point.dot(up))] for point in (middle, middle + vec(offset))])
    whole = Part.makeCompound(moved).removeSplitter()
    view = {**lines_of(whole, side), "threads": [], "bores": bores_seen(whole, side), "trails": trails}
    view["anchors"] = anchors_of(moved, view["visible"], side)
    return view


def assembled(specs):
    """The parts of an assembly where they stand, as one compound."""
    return Part.makeCompound(placed_parts(specs))


def drawing(request):
    """The lines of a part, or of the `parts` of an assembly where they stand, seen from each side asked for: millimetres, x to the
    right and y up, as on paper, and the holes cut for a thread that each side looks into (of a part, not of an assembly), and the
    volume in cubic millimetres. With a `section`, the view of its side is of the part cut across, without hidden edges and
    with the face the plane cuts as loops; the views that look along the plane say where it stands. The isometric view of an
    assembly says where each part shows in it, for the balloons that number the parts; so does the section, for the parts that
    the isometric view does not show (all of them without one)."""
    parts = []
    if "parts" in request:
        parts = placed_parts(request["parts"])
        shape, features = Part.makeCompound(parts), []
    else:
        shape, _, _ = built(request)
        features = request["recipe"]["features"]
    volume = shape.Volume
    # Faces that lie in one plane, such as the front of a wall and the front of the base it stands on, are one face on paper:
    # without this the edge between them is drawn as a line across the part.
    shape = shape.removeSplitter()
    sides = request["views"]
    cut = request.get("section")
    if cut and cut["side"] not in sides:
        raise Refused("the section is of the %s view, which is not among the views drawn: %s" % (cut["side"], ", ".join(sides)))
    if cut:
        lengthwise = {}
        for number, spec in enumerate(request.get("parts", [])):
            direction = lengthwise_axis(parts[number], bool(spec.get("fastener"))) if spec.get("fastener") or spec.get("whole") else None
            if direction is not None:
                lengthwise[number] = direction
        sectioned, at, axis, loops, owners, left_of = cut_across(shape, cut["side"], cut.get("at"), parts, lengthwise)
    views = []
    explode = request.get("explode") or []
    for side in sides:
        if side == "iso" and parts and any(any(offset) for offset in explode):
            views.append(exploded_view(parts, explode, side))
            continue
        if cut and side == cut["side"]:
            views.append(
                {**lines_of(sectioned, side), "hidden": [], "threads": threads_seen(features, side), "bores": bores_seen(shape, side),
                 "axes": axes_seen(sectioned, side), "cut": {"at": mm(at), "loops": loops, "owners": owners}})
            continue
        view = {**lines_of(shape, side), "threads": threads_seen(features, side), "bores": bores_seen(shape, side), "axes": axes_seen(shape, side)}
        if side == "iso" and parts:
            view["anchors"] = anchors_of(parts, view["visible"], side)
        line = cut_line(shape, axis, at, cut["side"], side) if cut else None
        if line:
            view["cutLine"] = line
        views.append(view)
    if cut and parts:
        # A part that no view numbers (one inside another, hidden from outside) may show in the section, which opens the others.
        numbered = {found["part"] for view in views for found in view.get("anchors", [])}
        missing = [number for number in range(len(parts)) if number not in numbered]
        section = next(view for view in views if "cut" in view)
        for found in anchors_of([left_of(number) for number in missing], section["visible"], cut["side"], sectioned):
            section.setdefault("anchors", []).append({**found, "part": missing[found["part"]]})
    return {"ok": True, "views": views, "volume": mm(volume)}


def sheet_and_flanges(recipe):
    """The flanges that end the recipe, in the order they were bent, and the step they were bent from, the sheet: the result and
    what it bends from, back while the step is a flange."""
    steps = {feature["id"]: feature for feature in recipe["features"]}
    result = steps[recipe.get("result") or recipe["features"][-1]["id"]]
    flanges, step = [], result
    while step["kind"] == "flange":
        flanges.append(step)
        step = steps[step["base"]]
    if not flanges:
        raise Refused(
            "the result, %s, is a %s, not a flange: a flat pattern is laid out from a flat sheet and the flanges bent from it, and nothing comes after them"
            % (result["id"], result["kind"])
        )
    return flanges[::-1], step


def corners_of(wire):
    """A closed wire in the plane of the pattern as the points where it turns, the first one again at the end: the points it
    passes through, less those on the line between their neighbours."""
    points = [(mm(p.x), mm(p.y)) for p in wire.discretize(Deflection=DRAWING_DEFLECTION)]
    if len(points) > 1 and points[0] == points[-1]:
        points.pop()
    while len(points) > 3:
        flat = [i for i, point in enumerate(points) if off_line(point, points[i - 1], points[(i + 1) % len(points)]) <= SAME_LINE]
        if not flat:
            break
        del points[flat[0]]  # one at a time: it changes the neighbours of the next
    return [list(point) for point in points + points[:1]]


def circle_of(wire):
    """The circle a closed wire is when each of its edges is a piece of one circle, as a stroke, else None."""
    curves = [edge.Curve for edge in wire.Edges]
    if not all(isinstance(curve, Part.Circle) for curve in curves):
        return None
    first = curves[0]
    if all(abs(c.Radius - first.Radius) < SAME_LINE and c.Center.distanceToPoint(first.Center) < SAME_LINE for c in curves):
        return {"c": [mm(first.Center.x), mm(first.Center.y)], "r": mm(first.Radius)}
    return None


def flat(request):
    """The flat pattern of a sheet and the flanges bent from its edges, one after the other: the blank to cut, its holes and the
    line of each bend, in millimetres seen along the axis the walls rise on, from the positive side, x to the right and y up. A bend
    of `angle` degrees, inside radius `radius` in a sheet `thickness` thick takes angle x (radius + k x thickness) of the flat sheet,
    on its neutral line; the strip of a flange is that and the wall (`height`) beyond the sheet's edge."""
    k = request.get("k", 0.44)
    if not 0 <= k <= 1:
        raise Refused("k must be between 0 and 1, not %.4g" % k)
    shapes = {}
    built(request, shapes)
    flanges, base = sheet_and_flanges(request["recipe"])
    sheet = shapes[base["id"]]
    axes = [FreeCAD.Vector(1, 0, 0), FreeCAD.Vector(0, 1, 0), FreeCAD.Vector(0, 0, 1)]
    first = FreeCAD.Vector(*FACINGS[flanges[0]["toward"]])
    number = max(range(3), key=lambda i: abs((first.x, first.y, first.z)[i]))
    view, right, upward = axes[number], axes[(number + 1) % 3], axes[(number + 2) % 3]
    for flange in flanges:
        if abs(FreeCAD.Vector(*FACINGS[flange["toward"]]).dot(view)) < PARALLEL:
            raise Refused(
                "the flange %s rises toward %s, along another axis than %s, the first flange, which rises toward %s: a flat pattern is laid out from one flat sheet and flanges bent from its edges along one axis"
                % (flange["id"], flange["toward"], flanges[0]["id"], flanges[0]["toward"])
            )
    faces = [face for _, face, _ in flat_faces(sheet, view)]
    if not faces:
        raise Refused("the sheet, %s, has no flat face toward +%s to lay the pattern out on" % (base["id"], "xyz"[number]))
    face = max(faces, key=lambda face: face.Area)
    frames = [flange_frame(flange, shapes[flange["base"]]) for flange in flanges]
    thickness = frames[0][4]
    for flange, frame in zip(flanges, frames):
        if abs(frame[4] - thickness) > 1e-6:
            raise Refused("the flange %s bends a sheet %.4g mm thick, and the first flange, %s, one of %.4g mm" % (flange["id"], frame[4], flanges[0]["id"], thickness))
    if abs(sheet.Volume - face.Area * thickness) > 1e-6 * sheet.Volume:
        raise Refused(
            "the sheet, %s, is not a plate of one thickness: it holds %.4g mm3 and a plate as thick as the first flange's sheet (%.4g mm) over its flat face (%.4g mm2) would hold %.4g mm3"
            % (base["id"], sheet.Volume, thickness, face.Area, face.Area * thickness)
        )

    def on_paper(vector):
        return FreeCAD.Vector(vector.dot(right), vector.dot(upward), 0)

    blank = face.copy()
    blank.transformShape(FreeCAD.Matrix(right.x, right.y, right.z, 0, upward.x, upward.y, upward.z, 0, view.x, view.y, view.z, 0, 0, 0, 0, 1))
    blank.translate(FreeCAD.Vector(0, 0, -blank.Vertexes[0].Point.z))  # the strips are drawn on z = 0
    strips, bends = [], []
    for flange, (origin, line, _, outward, _, length) in zip(flanges, frames):
        radius = flange.get("radius")
        radius = thickness if radius is None else radius
        angle = flange.get("angle", 90)
        allowance = math.radians(angle) * (radius + k * thickness)
        start, direction, away = on_paper(origin), on_paper(line), on_paper(outward)
        end = start + direction * length
        reach = allowance + flange["height"]
        corners = [start, end, end + away * reach, start + away * reach]
        if direction.cross(away).z < 0:
            corners.reverse()  # the same way round as the sheet's face, which faces the viewer
        strips.append(Part.Face(Part.makePolygon(corners + corners[:1])))
        bend_from, bend_to = start + away * (allowance / 2), end + away * (allowance / 2)
        bends.append({
            "from": [mm(bend_from.x), mm(bend_from.y)], "to": [mm(bend_to.x), mm(bend_to.y)], "angle": angle, "radius": mm(radius),
            "raised": FreeCAD.Vector(*FACINGS[flange["toward"]]).dot(view) > 0,
        })
    joined = blank.fuse(strips).removeSplitter()
    if len(joined.Faces) != 1:
        raise Refused("the flat pattern comes in %d pieces: a flange does not join the sheet" % len(joined.Faces))
    pattern = joined.Faces[0]
    holes = [circle_of(wire) or corners_of(wire) for wire in pattern.Wires if not wire.isSame(pattern.OuterWire)]
    return {"ok": True, "outline": corners_of(pattern.OuterWire), "holes": holes, "bends": bends, "thickness": mm(thickness)}


def face_normal(face, point):
    """The outward normal of `face` at the point of it nearest `point`."""
    u, v = face.Surface.parameter(point)
    return face.normalAt(u, v)


def facing_faces(shapes, first, second, gap, label):
    """Where parts `first` and `second` meet: [(face of first, face of second, the point of the first's face nearest the second's,
    distance)] for each face of one within `gap` mm of a face of the other and facing it, their outward normals opposed where the two
    are nearest. A face that only touches along an edge, like the side of a block standing on a plate, does not face the plate."""
    meet = []
    for i, face in enumerate(shapes[first].Faces):
        for j, other in enumerate(shapes[second].Faces):
            distance, nearest, _ = face.distToShape(other)
            if distance > gap:
                continue
            on_face, on_other = nearest[0]
            if face_normal(face, on_face).dot(face_normal(other, on_other)) >= -0.5:
                continue
            meet.append((i, j, on_face, distance))
    return meet


def own_surfaces(deck, owners):
    """`deck`, the CalculiX input FreeCAD wrote, with each surface `owners` names cut down to the element faces of its own part: `owners`
    maps a surface's name to the number of its part's material, whose elements FreeCAD puts in the set Material<n>Solid."""
    sets = {int(number): set(body.replace(",", " ").split()) for number, body in re.findall(r"\*ELSET,ELSET=Material(\d+)Solid\n((?:\d+,\n)+)", deck)}

    def own(found):
        name = found.group(1)
        if name not in owners:
            return found.group(0)
        kept = [line for line in found.group(2).splitlines() if line.split(",")[0] in sets[owners[name]]]
        if not kept:
            raise Refused("CalculiX's surface %s has no element face of its own part" % name)
        return "*SURFACE, NAME=%s\n%s\n" % (name, "\n".join(kept))

    return re.sub(r"\*SURFACE, NAME=(\w+)\n((?:\d+,S\d\n)+)", own, deck)


def contact_curve(dat, name):
    """From the .dat file of CalculiX's run: the time, area, normal force (negative: pressing) and shear force in contact `name`, for
    each increment. CalculiX prints three blocks for each increment, the total, the normal part and the shear part: the total is the
    first."""
    pattern = r"statistics for slave set DEP%s, master set IND%s and time\s+(\S+)\s+total surface force(?:(?!statistics for slave set).)*?area,\s+normal force \(\+ = tension\) and shear force \(size\)\s+(\S+)\s+(\S+)\s+(\S+)" % (name, name)
    # Before the faces meet CalculiX prints nan for the area and the forces, and JSON has no nan.
    return [tuple(0.0 if math.isnan(number) else number for number in map(float, found)) for found in re.findall(pattern, dat, flags=re.S | re.I)]


def contact_statistics(dat, name):
    """The area, the normal force and the shear force of `contact_curve` at its last increment; zeros where there is none."""
    curve = contact_curve(dat, name)
    return curve[-1][1:] if curve else (0.0, 0.0, 0.0)


def pushed_forces(dat, name):
    """From the .dat file: the time and the total force (fx, fy, fz) on the nodes of set `name`, for each increment."""
    pattern = r"total force \(fx,fy,fz\) for set %s and time\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)" % name
    return [tuple(float(item) for item in found) for found in re.findall(pattern, dat, flags=re.I)]


def frd_pressures(path):
    """The contact pressure CalculiX found at each node, MPa, from the last CONTACT result of its .frd file; a node not in contact is
    not there."""
    pressures, inside, components = {}, False, []
    for line in open(path, errors="replace"):
        if line.startswith(" -4"):
            inside = line.split()[1] == "CONTACT"
            if inside:
                pressures, components = {}, []
        elif inside and line.startswith(" -5"):
            components.append(line.split()[1])
        elif inside and line.startswith(" -1"):
            row = [float(line[13 + 12 * k: 25 + 12 * k]) for k in range((len(line.rstrip("\n")) - 13) // 12)]
            pressure = row[components.index("CPRESS")]
            if pressure > 0:
                pressures[int(line[3:13])] = pressure
    return pressures


def contact_stress(request):
    """The parts of an assembly, each where it stands and of its own material, left apart: they meet only through contacts. A contact
    (`contacts`: the two parts' names, the friction, the gap) pairs the faces of its two parts that face each other within the gap
    (`facing_faces`); CalculiX presses them with its face-to-face penalty contact, the first part's faces the slave, and Coulomb
    friction when the contact has a coefficient. The loads press the parts together by moving a face: a force on a part that only
    touches another leaves it free to fly off before they meet. The penalty slope is the least modulus over the elements' size at the
    contact (`fine_size`, or the mesh's), the friction's stick slope a tenth of it. Reports each contact's force, area and largest
    pressure."""
    import ObjectsFem

    started = time.time()
    specs = request["parts"]
    names = [spec["name"] for spec in specs]
    shapes = placed_parts(specs)
    shape = Part.makeCompound(shapes)
    owner = [k for k, piece in enumerate(shapes) for _ in piece.Solids]
    # The faces of the compound, by part and face: a part's own face numbers are not the compound's.
    joined = {(k, i): "Face%d" % next(n for n, other in enumerate(shape.Faces, 1) if other.isSame(face)) for k, piece in enumerate(shapes) for i, face in enumerate(piece.Faces)}

    def where(given, label):
        if given["part"] not in names:
            raise Refused("%s: %s is no part of the assembly; the parts are %s" % (label, given["part"], ", ".join(names)))
        k = names.index(given["part"])
        return [joined[(k, int(name[4:]) - 1)] for name in faces_of(shapes[k], given["region"], label)]

    fine = request.get("fine_size")
    size = fine or mesh_size_for(shape, request.get("mesh_size"))
    slope = min(spec["material"]["youngs"] for spec in specs) / size
    steps = request.get("increments")
    moved = ["Load%d" % number for number, load in enumerate(request["loads"], 1) if load.get("displacement")]
    if steps and not moved:
        raise Refused("increments read the force on a face that a load moves, and no load moves one")
    ties, refine, clearance = [], [], []
    for number, given in enumerate(request["contacts"], 1):
        first, second = (names.index(name) for name in given["between"])
        meet = facing_faces(shapes, first, second, given["gap"], "contact %d" % number)
        if not meet:
            raise Refused("contact %d: no face of %s is within %.3g mm of a face of %s and facing it" % (number, given["between"][0], given["gap"], given["between"][1]))
        clearance.append(min(item[3] for item in meet))
        for master in sorted({j for _, j, _, _ in meet}):
            ties.append((number - 1, [joined[(first, i)] for i in sorted({i for i, j, _, _ in meet if j == master})], joined[(second, master)], given.get("friction")))
        if fine:
            nearest = min(meet, key=lambda item: item[3])[2]
            refine.append({"at": [nearest.x, nearest.y, nearest.z], "size": fine, "radius": 5 * fine})
    # First-order tetrahedra: on second-order ones CalculiX's face-to-face contact does not balance, the slave side getting a third of
    # the force the master side gets (a block on a plate at 0.04 mm: 38.7 kN in the block, 118.5 kN in the plate; a ball: 1/3.08 of it),
    # and the solve takes 60 times as long (a ball on a plate in 8 increments: 575 s against 9.7 s). On first-order ones the reactions
    # at the supports and at the face that moves, and the force in the contact, agree to four digits.
    request = dict(
        request, refine=refine, apart=True, element_order="1st",
        materials=[dict(spec["material"], solids=["Solid%d" % (n + 1) for n, k in enumerate(owner) if k == index]) for index, spec in enumerate(specs)])

    def constrain(doc, analysis, part):
        held = fix_supports(doc, analysis, part, shape, request["supports"], where)
        pushed(doc, analysis, part, shape, request["loads"], where)
        for number, (_, slaves, master, friction) in enumerate(ties, 1):
            touch = ObjectsFem.makeConstraintContact(doc, "Contact%d" % number)
            touch.References = [(part, name) for name in slaves] + [(part, master)]
            touch.SurfaceBehavior = "Linear"
            touch.Slope = "%.12g MPa/mm" % slope
            if friction:
                touch.Friction = True
                touch.FrictionCoefficient = friction
                touch.StickSlope = "%.12g MPa/mm" % (slope / 10)
            analysis.addObject(touch)
        return held

    decks = []

    def recorded(path):
        text = open(path).read()
        if text.count("*END STEP") != 1:
            raise Refused("CalculiX's input is not what the contact output expects")
        # FreeCAD gives a contact's surfaces the element faces lying on their faces, and where two flat faces lie on each other the
        # elements of both parts lie on both (a block lying on a plate: 55 N in the contact against 4499 N on the face moved). Each
        # surface keeps its own part's: the slave's of the contact's first part, the master's of its second.
        owners = {}
        for number, (index, _, _, _) in enumerate(ties, 1):
            first, second = (names.index(name) for name in request["contacts"][index]["between"])
            owners["DEPContact%d" % number], owners["INDContact%d" % number] = first + 1, second + 1
        text = own_surfaces(text, owners)
        # The contact pressures at the nodes, into the .frd file. (The force on the faces a load moves is printed to the .dat already.)
        open(path, "w").write(text.replace("*END STEP", "*CONTACT FILE\nCDIS, CSTR\n*END STEP"))
        decks.append(path)

    def read(results, mesh, size, held):
        fem = mesh.FemMesh
        base = os.path.splitext(decks[-1])[0]
        dat = open(base + ".dat", errors="replace").read()
        pressures = frd_pressures(base + ".frd")
        reports = []
        for index, given in enumerate(request["contacts"]):
            mine = [(number, tie) for number, tie in enumerate(ties, 1) if tie[0] == index]
            area = normal = shear = 0.0
            for number, _ in mine:
                found = contact_statistics(dat, "Contact%d" % number)
                area, normal, shear = area + found[0], normal + abs(found[1]), shear + found[2]
            if not area:
                raise Refused("contact %d: the faces of %s and %s did not meet under the loads; move one toward the other by more than the gap" % (index + 1, given["between"][0], given["between"][1]))
            nodes = {node for _, (_, slaves, _, _) in mine for name in slaves for node in fem.getNodesByFace(shape.Faces[int(name[4:]) - 1])}
            hottest = max(nodes, key=lambda node: pressures.get(node, 0.0))
            reports.append({
                "between": given["between"], "normal_force": normal, "shear_force": shear, "area": area, "clearance": clearance[index],
                "max_pressure": pressures.get(hottest, 0.0), "pressure_at": list(fem.Nodes[hottest])})
        reply = {"ok": True, "contacts": reports, "nodes": fem.NodeCount, "elements": fem.VolumeCount, "mesh_size": size, "seconds": time.time() - started}
        if moved:
            # The force on the faces the first load moves, all loads on: what bears a force asked of a part only its contacts hold.
            forces = pushed_forces(dat, moved[0])
            if not forces:
                raise Refused("CalculiX printed no force on the faces that %s moves" % moved[0])
            reply["pushed"] = list(forces[-1][1:])
        if steps:
            # At each increment: the force on the faces the first load moves, and the area and normal force of the first contact.
            pressed = {}
            for number, tie in enumerate(ties, 1):
                if tie[0] == 0:
                    for when, area, normal, _ in contact_curve(dat, "Contact%d" % number):
                        total = pressed.get(when, (0.0, 0.0))
                        pressed[when] = (total[0] + area, total[1] + abs(normal))
            reply["steps"] = [
                {"time": when, "pushed": [fx, fy, fz], "area": pressed.get(when, (0.0, 0.0))[0], "normal_force": pressed.get(when, (0.0, 0.0))[1]}
                for when, fx, fy, fz in pushed_forces(dat, moved[0])]
        return reply

    return solved(request, shape, "static", constrain, read, deck=recorded)


OPS = {
    "build": answer, "assemble": assemble, "inspect_step": inspect_step, "sketch": solve_sketch, "stress": stress,
    "drawing": drawing, "flat": flat, "mesh": print_mesh, "heat": heat, "modes": modes, "buckling": buckling, "assembly_stress": assembly_stress, "fatigue": fatigue,
    "contact_stress": contact_stress,
}


def main():
    print(MARK + json.dumps({"ready": True, "version": ".".join(FreeCAD.Version()[:3])}), flush=True)
    # The pipe carries UTF-8 whatever the locale says, and an app started from the Finder has none: read bytes and decode them here.
    # A decode that fails here would end the script, which FreeCAD then runs a second time, to wait for a request it has lost.
    for raw in sys.stdin.buffer:
        line = raw.decode("utf-8").strip()
        if not line:
            continue
        request = json.loads(line)
        try:
            reply = OPS[request.get("op", "build")](request)
        except FeatureError as error:
            reply = {"ok": False, "error": error.message, "feature": error.index, "name": error.name}
        except Refused as error:
            reply = {"ok": False, "error": str(error)}
        except Exception as error:
            reply = {"ok": False, "error": "%s: %s" % (type(error).__name__, error), "trace": traceback.format_exc()}
        reply["id"] = request["id"]
        # FreeCAD's progress text has no newline of its own and would glue onto the start of the reply.
        print("\n" + MARK + json.dumps(reply), flush=True)


main()
