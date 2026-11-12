# S10: what wears a part out in use — brief for the note

Written 11.11, brought up to date 12.11. It holds what is
there, what is not, and what the note must answer. It decides nothing about the physics.

## The wish

Owner, 04.11 (S10 in `PLAN.md`): test materials and bodies in statics and in motion: load, pressure, temperature, failure. Owner, 11.11: how a part
heats in use and how it wears; the math is worked out separately. Owner, 11.11 evening: as close to reality as it can be: contact and preload in an assembly,
plasticity past yield, corrosion and the ageing of plastics, residual stresses, welds, roughness (fatigue depends on it), gravity.

## What is there now (all in `Sources/CrucibleCAD`, bridge `Resources/cad_bridge.py`; each checked against a formula, see `PLAN.md` T19.9–T19.16)

All solves are CalculiX 2.23 inside `vendor/FreeCAD.app`, on gmsh's second-order tetrahedra, linear elastic unless said otherwise.

- One part: static stress (`cad_stress`; peak, the peak away from supports, safety factor against yield, movement, mass).
- Gravity in any study (`gravity: true` or a vector).
- Heat: steady conduction with faces held at a temperature, heat let in, air with a film coefficient, power inside; the thermal stress of a part
  that is held (`cad_heat`). Properties do not depend on temperature; the yield used is the room-temperature one.
- Natural frequencies and mode shapes (`cad_modes`); linear buckling factor (`cad_stress buckling: true`).
- Plasticity past yield: elastic, then perfectly plastic or with linear hardening; collapse load from where the solve stops balancing
  (`cad_stress plastic: true`). One step only: no unloading, so no residual deflection, only the plastic strain left.
- An assembly as one: parts fused so that touching parts share a face and are bonded; each part its own material; stress part by part
  (`cad_stress` on a group). Each bonded joint is checked from the stress across it: the share that would open and the friction it would need
  not to slide as a whole (∫|τ| / ∫ pressure).
- Materials: five (S235 steel, 304 stainless, 6061-T6 aluminium, Ti-6Al-4V, ABS) with modulus, Poisson, density, yield, conductivity, expansion,
  specific heat, from EN 1993-1-1/1-2 and MatWeb (the last marked "не проверено"). No fatigue limit, ultimate strength, hardening curve,
  wear or corrosion data, no property against temperature.

## What is not, and why it comes to the note

- Contact that opens and slides, friction, bolt preload. Probe 12.11: CalculiX contact (face-to-face and mortar) converged for pressing and told
  the parts came apart when pulled in a second step, but with friction it did not converge even under pressing alone: a part held only by contact
  is free sideways until pressure builds. The way round (temporary supports in a first step, `*PRE-TENSION SECTION` for screws) is software;
  the joint model it serves is not: preload, how the load shares between screw and clamped parts, when the joint opens or slips.
- Fatigue, with roughness, size, mean stress, welds and residual stresses. Wear. Corrosion. Ageing of plastics. Creep. Properties against
  temperature (a hot part is weaker; today only a note says so).

## What the note must answer

For each of: (a) bolted joints, (b) fatigue with surface, size, mean stress, welds and residual stresses, (c) wear, (d) corrosion of metals,
(e) ageing of plastics (heat, UV, water), (f) creep, (g) properties against temperature for the five materials:

1. The model and its formulas, each with a source (standard, handbook, paper) or marked "не проверено"; where it stops being true.
2. The inputs the user gives and the defaults when not given, with their sources: duty cycle and number of cycles, surface finish, weld detail
   class, tightening method and friction, environment class, temperature and time.
3. What the answer reports and how its uncertainty is named. Wear and corrosion rates and fatigue lives scatter by factors of several: say
   what is honest to print, a range or a class, not a single life.
4. Gates: analytic cases with numbers, cheap enough for `scripts/check` (as the existing gates: a formula, a tolerance, one CalculiX solve or
   none).
5. Where it plugs in: which of it is a check after the stress solve (most of fatigue and the joint checks are), which needs a new solve (a
   preload step, a temperature field), which needs new material data; the tool arguments; how many tasks.
6. What to refuse to claim.

For (a) also: how a preload is best put into the bonded FE model that exists (a temperature drop in the screw and superposition, or a
pre-tension section with contact), and which closed-form joint model (VDI 2230 load factor and stiffnesses) checks the FE result.

## Rules of the repo that bind the note

Numbers carry a source or "не проверено". Plans hold contracts, not code: per task paths, signatures, test names, the verify command, about 20 lines
a task and 400 a plan. One commit per task, tests first, `scripts/check` green, no push. The owner wants no agents and short messages.
