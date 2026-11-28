"""Monchick and Mason's reduced collision integrals (J. Chem. Phys. 35, 1676, 1961) as Cantera's MMCollisionInt.cpp tabulates them,
written out as JSON for CrucibleChem: Ω(2,2)* and A* = Ω(2,2)* / Ω(1,1)* against the reduced temperature T* = kT/ε and the reduced
dipole moment δ*.

Run with the Cantera source of vendor/cantera: python3 -I Validation/chem/mm_tables_to_json.py vendor/cantera/src/MMCollisionInt.cpp"""
import json
import re
import sys


def table(text, name):
    body = re.search(r"double MMCollisionInt::" + re.escape(name) + r"\[[^\]]*\]\s*=\s*\{(.*?)\};", text, re.S).group(1)
    return [float(x) for x in re.findall(r"[-+]?\d*\.\d+(?:[eE][-+]?\d+)?|[-+]?\d+(?:[eE][-+]?\d+)?", body)]


def main(source, path):
    text = open(source).read()
    data = {
        "source": "Monchick and Mason, J. Chem. Phys. 35, 1676 (1961), as Cantera 3.2.0 tabulates them in src/transport/MMCollisionInt.cpp (BSD-3)",
        "delta": table(text, "delta"), "tstar22": table(text, "tstar22"), "omega22": table(text, "omega22_table"),
        "tstar": table(text, "tstar"), "astar": table(text, "astar_table"),
    }
    assert len(data["delta"]) == 8 and len(data["tstar22"]) == 37 and len(data["omega22"]) == 37 * 8
    assert len(data["tstar"]) == 39 and len(data["astar"]) == 39 * 8
    with open(path, "w") as f:
        json.dump(data, f, indent=0, separators=(",", ":"))
        f.write("\n")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else "Sources/CrucibleChem/Resources/monchick_mason.json")
