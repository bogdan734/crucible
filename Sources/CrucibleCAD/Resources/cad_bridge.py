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

MARK = "@@CAD "


def vec(point):
    return FreeCAD.Vector(*(point or (0, 0, 0)))


def solid_of(feature, shapes):
    kind = feature["kind"]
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


def build(recipe):
    shapes = {}
    last = None
    for index, feature in enumerate(recipe["features"]):
        try:
            shape = solid_of(feature, shapes)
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
    shape = build(request["recipe"])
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
