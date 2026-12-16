# Cantera's own answers for the flame of methane and air in GRI-Mech 3.0, the ruler CrucibleChem's flame is checked against: the
# laminar flame speed at 1 atm and 300 K for a run of equivalence ratios, on a grid refined until the speed stops moving, the same
# for other fuels, pressures and temperatures, and one whole flame, its grid with the temperature and mass fractions at each point,
# to test the equations on.
#
# Run with the Cantera of vendor/cantera: vendor/cantera/venv/bin/python -I Validation/chem/flame_ruler.py Validation/refs/cantera_flames.json
import datetime
import json
import sys

import cantera as ct

EQUIVALENCES = [0.7, 0.8, 0.9, 1.0, 1.1, 1.2, 1.3, 1.4]
PROFILE_EQUIVALENCE = 1.0
TEMPERATURE = 300.0
WIDTH = 0.03
# label, fuel, equivalence ratio, K, atm
CONDITIONS = [
    ("CH4 5 atm", "CH4", 1.0, 300.0, 5.0), ("CH4 400 K", "CH4", 1.0, 400.0, 1.0), ("CH4 lean 0.5", "CH4", 0.5, 300.0, 1.0),
    ("H2", "H2", 1.0, 300.0, 1.0), ("C2H6", "C2H6", 1.0, 300.0, 1.0), ("C3H8", "C3H8", 1.0, 300.0, 1.0), ("C2H4", "C2H4", 1.0, 300.0, 1.0),
]


def flame(equivalence, ratio, slope, curve, fuel="CH4", temperature=TEMPERATURE, atmospheres=1.0):
    gas = ct.Solution("gri30.yaml", transport_model="mixture-averaged")
    gas.TP = temperature, atmospheres * ct.one_atm
    gas.set_equivalence_ratio(equivalence, fuel, "O2:1.0, N2:3.76")
    free = ct.FreeFlame(gas, width=WIDTH)
    free.set_refine_criteria(ratio=ratio, slope=slope, curve=curve)
    free.solve(loglevel=0, auto=True)
    return gas, free


def main(path):
    speeds = []
    for equivalence in EQUIVALENCES:
        # Two grids: the coarse one is what a flame needs to be right to a few tenths of a per cent, the fine one is the answer.
        _, coarse = flame(equivalence, 3, 0.06, 0.12)
        gas, fine = flame(equivalence, 2, 0.02, 0.04)
        speeds.append({
            "equivalence": equivalence, "speed": float(fine.velocity[0]), "points": len(fine.grid),
            "coarseSpeed": float(coarse.velocity[0]), "coarsePoints": len(coarse.grid),
            "burnedTemperature": float(fine.T[-1]),
        })
        print(speeds[-1], flush=True)
    conditions = []
    for label, fuel, equivalence, temperature, atmospheres in CONDITIONS:
        _, fine = flame(equivalence, 2, 0.02, 0.04, fuel, temperature, atmospheres)
        conditions.append({
            "label": label, "fuel": fuel, "equivalence": equivalence, "temperature": temperature, "pressure": atmospheres * ct.one_atm,
            "speed": float(fine.velocity[0]), "points": len(fine.grid), "burnedTemperature": float(fine.T[-1]),
        })
        print(conditions[-1], flush=True)
    gas, free = flame(PROFILE_EQUIVALENCE, 3, 0.06, 0.12)
    unburned = ct.Solution("gri30.yaml")
    unburned.TP = TEMPERATURE, ct.one_atm
    unburned.set_equivalence_ratio(PROFILE_EQUIVALENCE, "CH4", "O2:1.0, N2:3.76")
    profile = {
        "equivalence": PROFILE_EQUIVALENCE, "temperature": TEMPERATURE, "pressure": ct.one_atm,
        "moleFractions": {n: x for n, x in zip(unburned.species_names, unburned.X) if x > 0},
        "massFlux": float(free.density[0] * free.velocity[0]),
        "grid": [round(float(z), 12) for z in free.grid],
        "temperatures": [float(f"{t:.9g}") for t in free.T],
        "massFractions": {n: [float(f"{y:.9g}") for y in free.Y[i]] for i, n in enumerate(free.gas.species_names)},
    }
    out = {
        "source": f"Cantera {ct.__version__}, FreeFlame with GRI-Mech 3.0 and mixture-averaged transport without Soret, 1 atm, "
                  f"{TEMPERATURE:.0f} K, CH4 with air as O2:1 N2:3.76",
        "kind": "computed by another program with the same mechanism: a ruler, not a measurement",
        "accessed": datetime.date.today().isoformat(),
        "speeds": speeds,
        "conditions": conditions,
        "profile": profile,
    }
    with open(path, "w") as handle:
        json.dump(out, handle, separators=(",", ":"))


if __name__ == "__main__":
    main(sys.argv[1])
