# S14 rockets: prior art (12.11.2026)

**Question.** What to reuse, adapt or build for S14: the atmosphere, the chamber and nozzle of a liquid engine, a solid motor's grain, the
airframe's aerodynamics, the flight, navigation and orbit. **Constraints.** Own Swift code, no sidecar (PLAN, S4 note: the Gibbs solver is
shared with S14); outside tools are rulers only; downloads only after the owner's yes, with size and source; no warhead, no impact areas,
no guidance onto a target.

| Option | What it is | Fit | Cost and risk | Source |
|---|---|---|---|---|
| NASA CEA 3 | Gibbs minimisation (Gordon and McBride, RP-1311), rocket problem, frozen and shifting nozzle; open source, Apache 2.0, also a `cea` Python package (v3.2.0) | the ruler for the chamber and nozzle gate | a download and one run, after the owner's yes | nasa.github.io/cea, pypi.org/project/cea (12.11.2026) |
| Own Gibbs solver (S4) | `ChemEquilibrium.solve` at T and p, `adiabatic` at H and p over NASA-7 fits to 6000 K | the chamber; the nozzle needs an isentrope (S at p) on top | small: the fits already reach rocket temperatures | `Sources/CrucibleChem` |
| OpenRocket | extended Barrowman for the centre of pressure and drag, 6-DOF, GPL | the ruler for the centre of pressure | GPL: only as a separate program; its numbers by hand | openrocket.readthedocs.io |
| RocketPy | 6-DOF with variable mass, parachutes; published flights within 1–2 % on apogee (NDRT 1310 m against 1320 m, Bella Lui 461 m against 459 m) | the method and the flights to check against | MIT; its flight data are web pages | pypi.org/project/rocketpy (0.9.9, 0.11.1) |
| openMotor | internal ballistics: grain regression by fast marching from the port, `r = a pⁿ`, chamber pressure where the gas made leaves through the throat | the method of the solid motor | GPL; method only | github.com/reilleya/openMotor |
| ThrustCurve.org | measured thrust curves of hobby motors, total impulse | the ruler for the motors | a download of a few curves, after the owner's yes | thrustcurve.org |
| Barrowman (TIR-33) | centre of pressure and CNα of nose, body, transitions and fins; within a few % of wind tunnels below transonic (NARAM-40) | the airframe | none | rocketryforum and RASAero notes (12.11.2026) |

**Recommendation: build**, with the rulers above. The chamber is the S4 solver at constant H and p with the propellants' assigned enthalpies;
the nozzle an isentrope solved for T at each pressure, frozen and shifting, the throat where the mass flux peaks. The grain is a 2D exact
distance from the port (an analytic SDF, so no marching is needed) on a grid, its burning perimeter and port area by marching squares at each
web, as openMotor does with fast marching. The flight is 6-DOF with variable mass as RocketPy, the aerodynamics Barrowman's.

**Improvements worth trying.** The grain's distance on Metal for fine grids; the nozzle's band (frozen to shifting) with Sutton's named losses
instead of one number; the atmosphere and gravity written so that S17 can move them into the world without change.

**Open questions.** The owner's yes to download ThrustCurve curves (a few text files of a few kB each) and NASA CEA (a Python wheel, a few MB)
for the two gates that need them; until then those gates wait and the rest is built. Aluminised solids need condensed products (Al₂O₃) in the
Gibbs solver: the first grain is aluminium-free and says so.

**Sources** (all read 12.11.2026, secondary unless said): nasa.github.io/cea and pypi.org/project/cea (primary for CEA's licence and
version); pypi.org/project/rocketpy/0.9.9 and 0.11.1 (the maintainers' validation tables); github.com/reilleya/openMotor (README: fast
marching, Sutton and Nakka as its sources); openrocket.readthedocs.io (extended Barrowman); the NARAM-40 and RASAero comparisons as quoted on
rocketryforum.com and in RASAero's manual.
