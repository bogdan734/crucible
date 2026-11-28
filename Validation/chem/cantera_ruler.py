"""Cantera's own answers with GRI-Mech 3.0, the ruler CrucibleChem's kinetics is checked against: net production rates at a few
states, and ignition delays of methane and air in a constant-pressure adiabatic reactor (the time of the steepest rise of the
temperature).

Run with the Cantera of vendor/cantera: vendor/cantera/venv/bin/python -I Validation/chem/cantera_ruler.py"""
import datetime
import json
import sys

import cantera as ct
import numpy as np

STATES = [
    (1500.0, ct.one_atm, "CH4:1, O2:2, N2:7.52, H:0.01, O:0.01, OH:0.01"),
    (2000.0, 10 * ct.one_atm, "H2:0.2, O2:0.1, H2O:0.1, OH:0.02, H:0.02, O:0.01, HO2:0.001, H2O2:0.001, AR:0.5"),
    (1100.0, 5 * ct.one_atm, "CH4:0.05, C2H6:0.01, CH3:0.001, CH2O:0.002, HCO:0.0005, CO:0.02, CO2:0.03, O2:0.15, N2:0.7, H2O:0.03"),
]

IGNITIONS = [(t, p) for p in (1.0, 10.0) for t in (1200.0, 1400.0, 1600.0)]


def ignition_delay(gas, temperature, atmospheres):
    gas.TP = temperature, atmospheres * ct.one_atm
    gas.set_equivalence_ratio(1.0, "CH4", "O2:1, N2:3.76")
    reactor = ct.IdealGasConstPressureReactor(gas, energy="on", clone=False)
    net = ct.ReactorNet([reactor])
    net.rtol, net.atol = 1e-10, 1e-20
    times, temperatures = [0.0], [reactor.T]
    while net.time < 1.0 and reactor.T < temperature + 1500:
        net.step()
        times.append(net.time)
        temperatures.append(reactor.T)
    # Then a while longer, so the steepest rise is in the record.
    end = net.time * 1.2
    while net.time < end:
        net.step()
        times.append(net.time)
        temperatures.append(reactor.T)
    t, temp = np.array(times), np.array(temperatures)
    slope = np.diff(temp) / np.diff(t)
    i = int(np.argmax(slope))
    return 0.5 * (t[i] + t[i + 1])


def main(path):
    gas = ct.Solution("gri30.yaml")
    rates = []
    for temperature, pressure, composition in STATES:
        gas.TPX = temperature, pressure, composition
        rates.append({
            "temperature": temperature, "pressure": pressure, "moleFractions": {n: x for n, x in zip(gas.species_names, gas.X) if x > 0},
            "netProduction": dict(zip(gas.species_names, gas.net_production_rates.tolist())),
        })
    ignitions = [{"temperature": t, "atmospheres": p, "equivalence": 1.0, "fuel": "CH4", "delay": ignition_delay(gas, t, p)} for t, p in IGNITIONS]
    gas.transport_model = "mixture-averaged"
    transport = []
    for temperature, pressure, composition in STATES + [(300.0, ct.one_atm, "CH4:1, O2:2, N2:7.52")]:
        gas.TPX = temperature, pressure, composition
        transport.append({
            "temperature": temperature, "pressure": pressure, "moleFractions": {n: x for n, x in zip(gas.species_names, gas.X) if x > 0},
            "viscosity": gas.viscosity, "conductivity": gas.thermal_conductivity,
            "speciesViscosities": dict(zip(gas.species_names, gas.species_viscosities.tolist())),
            "mixtureDiffusion": dict(zip(gas.species_names, gas.mix_diff_coeffs.tolist())),
        })
    data = {
        "source": f"Cantera {ct.__version__} with its gri30.yaml (GRI-Mech 3.0); ignition: IdealGasConstPressureReactor, rtol 1e-10, delay at the steepest rise of the temperature",
        "kind": "computed by another program with the same mechanism: a ruler, not a measurement",
        "accessed": datetime.date.today().isoformat(),
        "rates": rates, "ignitions": ignitions, "transport": transport,
    }
    with open(path, "w") as f:
        json.dump(data, f, indent=1)
        f.write("\n")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "Validation/refs/cantera_gri30.json")
