# S10: heating, fatigue and wear of a part in use — brief for the note

Written 11.11. It holds what is there, what is not, and what the note
must answer. It decides nothing about the physics.

## The wish

Owner, 04.11 (S10 in `PLAN.md`): test materials and bodies in statics and in motion: load, pressure, temperature, failure. Owner, 11.11: how a part
heats in use and how it wears; the math is still to be worked out.

## What is there (all in `Sources/CrucibleCAD`, bridge `Resources/cad_bridge.py`)

- Static stress of one CAD part: `CADEngine.stress(_:study:)` runs the bridge op `stress`: gmsh makes second-order tetrahedra, CalculiX solves, both
  inside `vendor/FreeCAD.app` (the bridge adds their `bin` to `PATH`). `CADStudy {material, supports, loads, meshSize?}` (`CADStudy.swift`);
  `CADStress` answers peak von Mises, where, away from supports, displacement, safety factor against yield, mass, mesh size, seconds.
- Chat tool `cad_stress` (`CADStressTool.swift`), the "Прочность" section of the part inspector (`StrengthModel`).
- Materials: `CADMaterials.all` in `CADMaterial.swift`, five of them, each with modulus, Poisson, density and yield only, typical handbook values marked
  "не проверено". No property depends on temperature; none has a fatigue limit, a conductivity, an expansion or a wear coefficient.
- Validated (PLAN T19.9): cantilever against Euler-Bernoulli (+0.3 % deflection), bar in tension, plate with a hole against Kirsch (+1.0 to +1.8 %);
  the finding that the peak at a rigid support depends on the mesh, hence the "away from supports" figure.

## What is not

Heat conduction and convection, thermal expansion and thermal stress, properties that change with temperature, melting limits, loads that change in
time, fatigue, wear, creep, contact between two parts. The plan (S8, S10) names the first group for the voxel solver of SDF shapes; for CAD parts
T19.9 chose the real tetrahedra of CalculiX. CalculiX has heat-transfer and coupled temperature-displacement steps (from memory: probe before relying on it).

## What the note must answer

For each of (a) heating and thermal stress, (b) fatigue, (c) wear (and creep, if it earns a place):

1. The physical model and the formulas, each with a source, or marked "не проверено"; where it stops being true.
2. The inputs it needs that the model does not have (duty cycle, heat sources, convection and friction coefficients, lubrication, surface finish,
   wear coefficient), what the user gives and what a default can be, and from which table.
3. What we report and how the uncertainty is named. A wear coefficient is known to scatter by orders of magnitude: say what is honest to print.
4. Gates against analytic cases with numbers (as `PLAN.md` S10 does: heated rod +-2 %), cheap to run in `scripts/check`.
5. Where it plugs in: a new op in the bridge, fields of `CADStudy`, new tools or new arguments of `cad_stress`, the inspector; how many tasks.
6. What to refuse to claim.

## Rules of the repo that bind the note

Numbers carry a source or "не проверено". Plans hold contracts, not code: per task paths, signatures, test names, the verify command, about 20 lines
a task and 400 a plan. One commit per task, tests first, `scripts/check` green, no push. The owner wants no agents and short messages.
