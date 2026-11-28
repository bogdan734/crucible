"""GRI-Mech 3.0 as Cantera ships it (gri30.yaml) written out as JSON for CrucibleChem: species with their NASA-7 thermo and
transport data, reactions with their rates, all in Cantera's units (kmol, m, s, J/kmol).

Run with the Cantera of vendor/cantera: vendor/cantera/venv/bin/python -I Validation/chem/gri30_to_json.py"""
import json
import sys

import cantera as ct

KINDS = {"Arrhenius": "elementary", "three-body-Arrhenius": "threeBody", "falloff-Lindemann": "lindemann", "falloff-Troe": "troe"}


def arrhenius(rate):
    return [rate.pre_exponential_factor, rate.temperature_exponent, rate.activation_energy]


def main(path):
    gas = ct.Solution("gri30.yaml")
    species = []
    for s in gas.species():
        thermo, transport = s.thermo.input_data, s.transport.input_data
        species.append({
            "name": s.name, "composition": dict(s.composition),
            "ranges": thermo["temperature-ranges"], "coefficients": thermo["data"],
            "transport": {
                "geometry": transport["geometry"], "diameter": transport["diameter"], "wellDepth": transport["well-depth"],
                "dipole": transport.get("dipole", 0.0), "polarizability": transport.get("polarizability", 0.0),
                "rotationalRelaxation": transport.get("rotational-relaxation", 0.0),
            },
        })
    reactions = []
    for r in gas.reactions():
        kind = KINDS[r.reaction_type]
        entry = {"equation": r.equation, "reactants": dict(r.reactants), "products": dict(r.products), "reversible": r.reversible, "kind": kind}
        if kind in ("elementary", "threeBody"):
            entry["rate"] = arrhenius(r.rate)
        else:
            entry["rate"], entry["low"] = arrhenius(r.rate.high_rate), arrhenius(r.rate.low_rate)
            if kind == "troe":
                entry["troe"] = list(r.rate.falloff_coeffs)
        if r.third_body is not None:
            entry["efficiencies"] = dict(r.third_body.efficiencies)
            entry["defaultEfficiency"] = r.third_body.default_efficiency
        reactions.append(entry)
    data = {
        "source": f"GRI-Mech 3.0 (Smith, Golden, Frenklach et al., 1999, combustion.berkeley.edu/gri-mech) as Cantera {ct.__version__} ships it, gri30.yaml",
        "units": "kmol, m, s, J/kmol; thermo NASA-7 over its temperature ranges; transport: diameter Å, well depth K, dipole Debye, polarizability Å³",
        "species": species, "reactions": reactions,
    }
    with open(path, "w") as f:
        json.dump(data, f, indent=0, separators=(",", ":"))
        f.write("\n")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "Sources/CrucibleChem/Resources/gri30.json")
