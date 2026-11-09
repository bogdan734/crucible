"""Crucible's CAD bridge: runs inside FreeCAD's `freecadcmd`, one JSON request per line on stdin.

FreeCAD prints its own progress to stdout, so every reply is one line that starts with MARK.
The bridge keeps no state between requests: a recipe in, a solid (STEP, STL, numbers) out.
"""
import json
import sys
import traceback

import FreeCAD
import Part
import MeshPart
import Sketcher

MARK = "@@CAD "


def vec(point):
    return FreeCAD.Vector(*(point or (0, 0, 0)))


PLANES = {
    "xy": FreeCAD.Rotation(),
    "xz": FreeCAD.Rotation(FreeCAD.Vector(1, 0, 0), 90),
    "yz": FreeCAD.Rotation(FreeCAD.Vector(1, 1, 1), 120),
}
POINT_KINDS = {"coincident", "distanceX", "distanceY"}


class Sketches:
    """One scratch document holds every sketch of a request; the solver lives in its objects."""

    def __init__(self):
        self.doc = FreeCAD.newDocument("crucible")
        self.loose = []

    def close(self):
        FreeCAD.closeDocument(self.doc.Name)

    def solve(self, feature_id, spec):
        sketch = self.doc.addObject("Sketcher::SketchObject", "S%d" % len(self.doc.Objects))
        rotation = PLANES[spec["plane"]]
        normal = rotation.multVec(FreeCAD.Vector(0, 0, 1))
        sketch.Placement = FreeCAD.Placement(normal * spec["offset"], rotation)
        for element in spec["elements"]:
            points = [FreeCAD.Vector(x, y, 0) for x, y in element["points"]]
            if element["kind"] == "line":
                geometry = Part.LineSegment(*points)
            else:
                geometry = Part.Circle(points[0], FreeCAD.Vector(0, 0, 1), element["radius"])
            sketch.addGeometry(geometry, element["construction"])
        for constraint in spec["constraints"]:
            sketch.addConstraint(constraint_of(constraint))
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


def pick_edges(shape, rule):
    box = shape.BoundBox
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
    if not picked:
        raise ValueError("edge rule %r matches no edge" % rule)
    return picked


def solid_of(feature, shapes, sketches):
    kind = feature["kind"]
    if kind in ("pad", "pocket", "revolve"):
        face, normal = sketches.face_of(feature, shapes)
        if kind == "revolve":
            rotation = PLANES[feature["sketch"]["plane"]]
            axis = rotation.multVec(FreeCAD.Vector(*((1, 0, 0) if feature.get("axis") == "x" else (0, 1, 0))))
            origin = normal * feature["sketch"]["offset"]
            body = face.revolve(origin, axis, feature["angle"])
        else:
            body = face.extrude(normal * feature["distance"])
        base = shapes[feature["base"]] if feature.get("base") else None
        if kind == "pocket":
            return base.cut(body)
        return base.fuse(body).removeSplitter() if base else body
    if kind in ("fillet", "chamfer"):
        base = shapes[feature["base"]]
        edges = pick_edges(base, feature.get("edges") or "all")
        size = feature["radius"] if kind == "fillet" else feature["distance"]
        return base.makeFillet(size, edges) if kind == "fillet" else base.makeChamfer(size, edges)
    if kind == "box":
        length, width, height = feature["size"]
        return Part.makeBox(length, width, height, vec(feature.get("at")))
    if kind == "cylinder":
        return Part.makeCylinder(feature["radius"], feature["height"], vec(feature.get("at")))
    base, tool = shapes[feature["base"]], shapes[feature["tool"]]
    if kind == "cut":
        return base.cut(tool)
    if kind == "union":
        return base.fuse(tool)
    if kind == "common":
        return base.common(tool)
    raise ValueError("unknown feature kind %r" % kind)


def build(recipe, sketches):
    shapes = {}
    last = None
    for index, feature in enumerate(recipe["features"]):
        try:
            shape = solid_of(feature, shapes, sketches)
        except Exception as error:
            raise FeatureError(index, feature["id"], str(error))
        if shape.isNull() or not shape.isValid():
            raise FeatureError(index, feature["id"], "the result is not a valid solid")
        shapes[feature["id"]] = shape
        last = feature["id"]
    return shapes[recipe.get("result") or last]


class FeatureError(Exception):
    def __init__(self, index, name, message):
        super().__init__(message)
        self.index, self.name, self.message = index, name, message


def answer(request):
    sketches = Sketches()
    try:
        shape = build(request["recipe"], sketches)
    finally:
        loose = sketches.loose
        sketches.close()
    stem = request["out"]
    shape.exportStep(stem + ".step")
    mesh = MeshPart.meshFromShape(shape, LinearDeflection=request.get("deflection", 0.05))
    mesh.write(stem + ".stl")
    box = shape.BoundBox
    return {
        "ok": True,
        "volume": shape.Volume,
        "min": [box.XMin, box.YMin, box.ZMin],
        "max": [box.XMax, box.YMax, box.ZMax],
        "valid": shape.isValid(),
        "faces": len(shape.Faces),
        "edges": len(shape.Edges),
        "triangles": mesh.CountFacets,
        "loose_sketches": loose,
    }


def main():
    print(MARK + json.dumps({"ready": True, "version": ".".join(FreeCAD.Version()[:3])}), flush=True)
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        request = json.loads(line)
        try:
            reply = answer(request)
        except FeatureError as error:
            reply = {"ok": False, "error": error.message, "feature": error.index, "name": error.name}
        except Exception as error:
            reply = {"ok": False, "error": "%s: %s" % (type(error).__name__, error), "trace": traceback.format_exc()}
        reply["id"] = request["id"]
        print(MARK + json.dumps(reply), flush=True)


main()
