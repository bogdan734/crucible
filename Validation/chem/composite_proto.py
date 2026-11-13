"""The prototype of chemistry's stage 3 (docs/research/2026-11-13-chem-own-substance-material-note.md, §8): a composite from its fibre or
particles and its matrix. Moduli in Pa, densities kg/m3. Writes refs/composite.json, which the Swift port must reproduce.

    python3 -I Validation/chem/composite_proto.py Validation/refs/composite.json
"""
import json
import sys


def halpin_tsai(fibre, matrix, share, xi):
    eta = (fibre / matrix - 1) / (fibre / matrix + xi)
    return matrix * (1 + xi * eta * share) / (1 - eta * share)


def lamina(f, m, vf, voids=0.0):
    """A unidirectional layer. `f` and `m` hold E, nu, rho and, where known, alpha, k and cp; a fibre that is not isotropic also holds E2,
    G, alpha2 and k2, across itself. Voids take the matrix's place in the density and along the fibres; across them they are not modelled."""
    vm = 1 - vf - voids
    shear_f, shear_m = f.get("G", f["E"] / (2 * (1 + f["nu"]))), m["E"] / (2 * (1 + m["nu"]))
    across = f.get("E2", f["E"])
    out = {"density": vf * f["rho"] + vm * m["rho"]}
    out["fibreMassShare"] = vf * f["rho"] / out["density"]
    out["E1"] = vf * f["E"] + vm * m["E"]
    out["E2lower"] = 1 / (vf / across + (1 - vf) / m["E"])
    out["E2"] = halpin_tsai(across, m["E"], vf, 2)
    out["nu12"] = vf * f["nu"] + (1 - vf) * m["nu"]
    out["G12lower"] = 1 / (vf / shear_f + (1 - vf) / shear_m)
    out["G12"] = halpin_tsai(shear_f, shear_m, vf, 1)
    if "alpha" in f and "alpha" in m:
        out["alpha1"] = (f["E"] * f["alpha"] * vf + m["E"] * m["alpha"] * vm) / (f["E"] * vf + m["E"] * vm)
        out["alpha2"] = (1 + f["nu"]) * f.get("alpha2", f["alpha"]) * vf + (1 + m["nu"]) * m["alpha"] * vm - out["alpha1"] * out["nu12"]
    if "k" in f and "k" in m:
        out["k1"] = vf * f["k"] + vm * m["k"]
        out["k2"] = halpin_tsai(f.get("k2", f["k"]), m["k"], vf, 1)
    if "cp" in f and "cp" in m:
        out["cp"] = (vf * f["rho"] * f["cp"] + vm * m["rho"] * m["cp"]) / out["density"]
    return out


def quasi_isotropic(layer):
    """The laminate of equal layers at 0, ±45 and 90 degrees (or a mat of random long fibres) in its plane, from the layer's invariants."""
    d = 1 - layer["nu12"] ** 2 * layer["E2"] / layer["E1"]
    q11, q22, q66 = layer["E1"] / d, layer["E2"] / d, layer["G12"]
    q12 = layer["nu12"] * q22
    u1 = (3 * q11 + 3 * q22 + 2 * q12 + 4 * q66) / 8
    u4 = (q11 + q22 + 6 * q12 - 4 * q66) / 8
    out = {"E": (u1 * u1 - u4 * u4) / u1, "nu": u4 / u1, "G": (q11 + q22 - 2 * q12 + 4 * q66) / 8, "density": layer["density"]}
    if "alpha1" in layer:
        out["alpha"] = ((q11 + q12) * layer["alpha1"] + (q22 + q12) * layer["alpha2"]) / (q11 + q22 + 2 * q12)
    if "k1" in layer:
        out["k"] = (layer["k1"] + layer["k2"]) / 2
    if "cp" in layer:
        out["cp"] = layer["cp"]
    return out


def hashin_shtrikman(a, b, share):
    """Two isotropic phases, `b` with `share` by volume: the lower and the upper bound, each as K, G, E and nu."""
    def moduli(p):
        return p["E"] / (3 * (1 - 2 * p["nu"])), p["E"] / (2 * (1 + p["nu"]))

    def bound(k1, g1, v1, k2, g2, v2):  # phase 1 coats phase 2
        k = k1 + v2 / (1 / (k2 - k1) + 3 * v1 / (3 * k1 + 4 * g1)) if k2 != k1 else k1
        g = g1 + v2 / (1 / (g2 - g1) + 6 * v1 * (k1 + 2 * g1) / (5 * g1 * (3 * k1 + 4 * g1))) if g2 != g1 else g1
        return k, g

    def engineering(k, g):
        return {"K": k, "G": g, "E": 9 * k * g / (3 * k + g), "nu": (3 * k - 2 * g) / (2 * (3 * k + g))}

    (ka, ga), (kb, gb) = moduli(a), moduli(b)
    one, two = bound(ka, ga, 1 - share, kb, gb, share), bound(kb, gb, share, ka, ga, 1 - share)
    return engineering(min(one[0], two[0]), min(one[1], two[1])), engineering(max(one[0], two[0]), max(one[1], two[1]))


if __name__ == "__main__":
    glass = {"E": 72e9, "nu": 0.22, "rho": 2540, "alpha": 5.0e-6, "k": 1.0, "cp": 800}
    epoxy = {"E": 3.5e9, "nu": 0.35, "rho": 1200, "alpha": 55e-6, "k": 0.2, "cp": 1100}
    carbon = {"E": 230e9, "E2": 15e9, "nu": 0.20, "G": 15e9, "rho": 1760, "alpha": -0.5e-6, "alpha2": 10e-6, "k": 10.0, "k2": 2.0, "cp": 710}
    cases = {}
    for name, fibre, voids in (("glass in epoxy, 0.60", glass, 0.0), ("carbon in epoxy, 0.60", carbon, 0.0), ("glass in epoxy, 0.60, voids 0.02", glass, 0.02)):
        layer = lamina(fibre, epoxy, 0.6, voids)
        cases[name] = {"lamina": layer, "quasiIsotropic": quasi_isotropic(layer)}
    lower, upper = hashin_shtrikman(epoxy, glass, 0.3)
    cases["glass beads in epoxy, 0.30"] = {"lower": lower, "upper": upper, "voigtE": 0.3 * glass["E"] + 0.7 * epoxy["E"], "reussE": 1 / (0.3 / glass["E"] + 0.7 / epoxy["E"]),
                                           "density": 0.3 * glass["rho"] + 0.7 * epoxy["rho"]}
    shear = epoxy["E"] / (2 * (1 + epoxy["nu"]))
    lower, upper = hashin_shtrikman(epoxy, {"E": 2 * shear * 1.2, "nu": 0.2}, 0.4)
    cases["equal shear moduli, 0.40"] = {"lower": lower, "upper": upper}
    out = {"source": "computed by Validation/chem/composite_proto.py, the prototype of docs/research/2026-11-13-chem-own-substance-material-note.md §8",
           "kind": "computed by another program, the note's prototype: not measurements, the numbers the Swift port must reproduce; "
                   "the constituents are typical of makers' sheets, from memory: не проверено", "accessed": "2026-11-13",
           "constituents": {"glass": glass, "epoxy": epoxy, "carbon": carbon}, "cases": cases}
    json.dump(out, open(sys.argv[1], "w", encoding="utf-8"), ensure_ascii=False, indent=1, sort_keys=True)
    for name, case in cases.items():
        print(name, json.dumps(case, sort_keys=True)[:260])
