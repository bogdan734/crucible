"""Measures the prototype's estimates against the reference set and writes the file the Swift port is checked against.

    python3 -I Validation/chem/measure.py Validation/refs [--alternatives]

Prints, per property, how many compounds, the mean and rms miss, the bias and the worst case, then how many estimates lie within their
stated spread; with --alternatives, the recipes the note weighed and dropped. Writes refs/chem_estimates.json.
"""
import json
import math
import os
import sys

sys.dont_write_bytecode = True  # no cache folder beside the sources
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import estimate_proto as ep

refs = sys.argv[1]
joback = ep.table(os.path.join(refs, "joback_groups.json"))
reference = json.load(open(os.path.join(refs, "chem_reference_set.json"), encoding="utf-8"))
stats, inside = {}, {}


def record(key, estimate, measured, name, relative=True, spread=None):
    if estimate is None or measured is None:
        return
    stats.setdefault(key, []).append(((estimate / measured - 1) * 100 if relative else estimate - measured, name))
    if spread is not None:
        inside.setdefault(key.split(",")[0], []).append(abs(estimate - measured) <= spread)


def volume_rackett(e, t, z):
    return ep.R * e["tc"] / e["pc"] * z ** (1 + (1 - t / e["tc"]) ** (2 / 7))


for row in reference["compounds"]:
    name, smiles = row["name"], row["smiles"]
    s = ep.substance(smiles, joback)
    e = ep.read(smiles, joback)
    typed = ep.read(smiles, joback, boiling=row.get("boilingK"))
    kilo = 1e3
    record("boiling point, K", s["boiling"][0], row.get("boilingK"), name, False, s["boiling"][1])
    record("critical temperature, K", s["criticalTemperature"][0], row.get("criticalK"), name, False, 30)
    record("critical temperature with the boiling point typed, K", typed["tc"], row.get("criticalK"), name, False)
    record("critical pressure, %", s["criticalPressure"][0], row.get("criticalBar") and row["criticalBar"] * 1e5, name)
    record("critical volume, %", s["criticalVolume"][0], row.get("criticalLitrePerMole") and row["criticalLitrePerMole"] * 1e-3, name)
    if "formationEnthalpy" in s and "formationGasKJ" in row:
        value, spread, _ = s["formationEnthalpy"]
        kind = "heat of formation, kJ/mol" if spread < 20e3 else "heat of formation, wide class, kJ/mol"
        record(kind, value / kilo, row["formationGasKJ"], name, False, spread / kilo)
    for t, measured in row.get("gasHeatCapacity", {}).items():
        record(f"gas heat capacity at {int(t):4d} K, %", ep.gas_heat_capacity(e, float(t)), measured, name)
    if "evaporationHeat" in s:
        record("heat of evaporation at 298 K, %", s["evaporationHeat"][0] / kilo, row.get("evaporationKJ"), name, True)
        if "evaporationKJ" in row:
            inside.setdefault("heat of evaporation", []).append(abs(s["evaporationHeat"][0] / kilo - row["evaporationKJ"]) <= s["evaporationHeat"][1] / kilo)
    if "density" in s and "density" in row and abs(row["densityK"] - 293.15) < 6:
        record("density, %", s["density"][0], row["density"], name)
        inside.setdefault("density", []).append(abs(s["density"][0] - row["density"]) <= s["density"][1])
    if "heatCapacityLiquid" in s and "liquidHeatCapacity" in row:
        donor = bool(ep.DONORS & set(s["groups"]))
        record("liquid heat capacity, donors, %" if donor else "liquid heat capacity, others, %", s["heatCapacityLiquid"][0], row["liquidHeatCapacity"], name)
        inside.setdefault("liquid heat capacity", []).append(abs(s["heatCapacityLiquid"][0] - row["liquidHeatCapacity"]) <= s["heatCapacityLiquid"][1])
    if "viscosity" in s and abs(row.get("viscosityK", 0) - 298.15) < 0.1:
        record("viscosity at 298 K, %", s["viscosity"][0] * 1e3, row["viscosityMilliPascalSecond"], name)
        inside.setdefault("viscosity", []).append(abs(s["viscosity"][0] * 1e3 - row["viscosityMilliPascalSecond"]) <= s["viscosity"][1] * 1e3)
    record("melting point (Joback's, not offered), K", e.get("melting"), row.get("meltingK"), name, False)
    if "--alternatives" in sys.argv:
        grams = e["molarMass"]
        zc, omega = e["pc"] * e["vc"] / (ep.R * e["tc"]), ep.acentric(e["boiling"], e["tc"], e["pc"])
        if "density" in row and e["boiling"] > 298.15:
            t = row["densityK"]
            record("alternative: density by Rackett from the critical constants, %", grams / 1e3 / volume_rackett(e, t, zc), row["density"], name)
            record("alternative: density by Yamada and Gunn, %", grams / 1e3 / volume_rackett(e, t, 0.29056 - 0.08775 * omega), row["density"], name)
        record("alternative: boiling point without Stein and Brown, K", e["summedBoiling"], row.get("boilingK"), name, False)
        if "liquidHeatCapacity" in row and "cp" in e and e["boiling"] > 298.15:
            tr = 298.15 / e["tc"]
            rowlinson = ep.gas_heat_capacity(e, 298.15) + ep.R * (1.586 + 0.49 / (1 - tr) + omega * (4.2775 + 6.3 * (1 - tr) ** (1 / 3) / tr + 0.4355 / (1 - tr)))
            shaw = ep.dadgostar_shaw(298.15, e["count"] / grams) * grams
            kind = "donors" if ep.DONORS & set(e["groups"]) else "others"
            record(f"alternative: liquid heat capacity by Rowlinson alone, {kind}, %", rowlinson, row["liquidHeatCapacity"], name)
            record(f"alternative: liquid heat capacity by Dadgostar and Shaw alone, {kind}, %", shaw, row["liquidHeatCapacity"], name)
        counts = e["formula"]
        if "Cl" not in counts:
            c, h, o, n = (counts.get(k, 0) for k in "CHON")
            liquid = row.get("boilingK", 0) > 298.15 and "formationLiquidKJ" in row and name != "naphthalene"
            formed = row.get("formationLiquidKJ") if liquid else row.get("formationGasKJ")
            if formed is not None:
                higher = -(c * -393.51 + h / 2 * -285.83 - formed) / grams
                kind = "nitrogen with oxygen" if n and o else "oxygen 45 % or more" if 15.999 * o / grams >= 0.45 else "oxygen under 45 %"
                record(f"formula alone: Boie's heating value, {kind}, %", ep.boie(counts), higher, name)
            saturated = any(a.ring and not a.aromatic for a in e["atoms"])
            kind = "with oxygen or nitrogen" if o or n else "saturated rings" if saturated else "hydrocarbons"
            for t, measured in row.get("gasHeatCapacity", {}).items():
                if float(t) <= 1000:
                    record(f"formula alone: Lastovka and Shaw, {kind}, %", ep.lastovka_shaw(float(t), e["count"] / grams) * grams, measured, name)

for key in sorted(stats):
    errors = stats[key]
    sizes = [abs(v) for v, _ in errors]
    worst = max(errors, key=lambda pair: abs(pair[0]))
    print(f"{key:66s} n={len(sizes):2d} mean {sum(sizes) / len(sizes):6.2f} rms {math.sqrt(sum(v * v for v in sizes) / len(sizes)):6.2f} "
          f"bias {sum(v for v, _ in errors) / len(errors):+6.2f} worst {worst[0]:+7.2f} ({worst[1]})")
print("within the stated spread:", ", ".join(f"{key} {sum(v)}/{len(v)}" for key, v in sorted(inside.items())))

# Wikipedia's worked example: acetone, with the boiling point as summed.
acetone = ep.read("CC(C)=O", joback, boiling=322.11)
assert abs(acetone["summedBoiling"] - 322.11) < 1e-9 and abs(acetone["tc"] - 500.5590) < 5e-5 and abs(acetone["pc"] / 1e5 - 48.0250) < 5e-5
assert abs(acetone["hf"] / 1e3 + 217.83) < 1e-9 and abs(acetone["gf"] / 1e3 + 154.54) < 1e-9 and abs(acetone["hvapBoiling"] / 1e3 - 29.018) < 1e-9
assert abs(acetone["hfus"] / 1e3 - 5.125) < 1e-9 and abs(acetone["vc"] * 1e6 - 209.5) < 1e-9 and abs(acetone["melting"] - 173.5) < 1e-9
assert abs(ep.gas_heat_capacity(acetone, 300) - 75.3264) < 5e-5
assert abs(acetone["molarMass"] * math.exp(acetone["eta"][0] / 300 + acetone["eta"][1]) - 0.0002942) < 5e-8
assert abs(ep.lastovka_shaw(1000.0, 0.22491) * 1000 - 3730.2807601773725) < 1e-9 and abs(ep.dadgostar_shaw(355.6, 0.139) * 1000 - 1802.5291501191516) < 1e-9

estimates = {}
for smiles in [row["smiles"] for row in reference["compounds"]] + reference["structures"]:
    try:
        estimates[smiles] = ep.substance(smiles, joback)
    except ep.Refused as reason:
        # Which step refused: reading the structure, cutting it into groups, or estimating from them.
        try:
            atoms = ep.parse(smiles)
            stage = "estimate"
            if "C" not in ep.formula(atoms):
                stage = "groups"
            else:
                try:
                    ep.groups(atoms)
                except ep.Refused:
                    stage = "groups"
            estimates[smiles] = {"refused": str(reason), "stage": stage, "formula": ep.formula(ep.parse(smiles))}
        except ep.Refused:
            estimates[smiles] = {"refused": str(reason), "stage": "structure"}
out = {"source": "computed by Validation/chem/estimate_proto.py, the prototype of docs/research/2026-11-13-chem-own-substance-material-note.md",
       "kind": "computed by another program, the note's prototype: not measurements, the numbers the Swift port must reproduce", "accessed": "2026-11-13",
       "units": "each property is [value, spread, unit]; molarMass kg/mol", "estimates": estimates}
json.dump(out, open(os.path.join(refs, "chem_estimates.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=1, sort_keys=True)
print(f"wrote chem_estimates.json: {len(estimates)} structures, {sum('refused' in v for v in estimates.values())} of them refused")

# A formula alone (the note, §6): the cases the Swift port must reproduce.
formulas = []
for text, liquid, heating in (("C19H36O2", (874.0, 250e3), None), ("C12H23", (820.0, 300e3), None), ("C2H6O", (789.0, 918e3), None), ("CH3OH", (792.0, 1168e3), None),
                              ("C7H16", (680.0, 365e3), None), ("C3H8", None, None), ("CH3NO2", (1137.0, 600e3), None), ("C19H36O2", (874.0, 250e3), 37.5e6),
                              ("CH1.9O0.02", (750.0, 350e3), None), ("C2H4O2", (1049.0, 395e3), None), ("C6H7N", (1022.0, 600e3), None), ("CH3NO2", (1137.0, 600e3), 10.5e6),
                              ("C2H6S", None, None), ("H2O", None, None), ("C2H-1", None, None), ("C0H4", None, None), ("C 2 H 6", None, None), ("C2H5Cl", None, None)):
    case = {"formula": text, "liquid": list(liquid) if liquid else None, "heating": heating}
    try:
        case.update(ep.formula_alone(text, liquid, heating))
    except ep.Refused as reason:
        case["refused"] = str(reason)
    formulas.append(case)
out = {"source": "computed by Validation/chem/estimate_proto.py, the prototype of docs/research/2026-11-13-chem-own-substance-material-note.md §6",
       "kind": "computed by another program, the note's prototype: not measurements, the numbers the Swift port must reproduce", "accessed": "2026-11-13",
       "units": "each property is [value, spread, unit]; gasHeatCapacityAt J/(mol K) by temperature in K; molarMass kg/mol", "cases": formulas}
json.dump(out, open(os.path.join(refs, "chem_formula_estimates.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=1, sort_keys=True)
print(f"wrote chem_formula_estimates.json: {len(formulas)} cases, {sum('refused' in c for c in formulas)} of them refused")
