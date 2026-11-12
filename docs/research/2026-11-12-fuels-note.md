# Fuel as a thing you choose: piston engines and rockets — the note

Written 12.11 on the wish of 12.11: "this engine runs on such and such", petrol of this or that quality, diesel, gases, and a
rocket engine on its propellants, all of it counted. It belongs to S4, S5 and S14 of `PLAN.md`, which are not built yet; it fixes what a fuel is
in the model and through which formulas each of its numbers reaches the result. [V] checked this session against a secondary source, [M] from
memory of the cited text: не проверено.

## 0. In short

1. A fuel is **a composition and a few ratings**. From the composition come the heating value, the air it needs, the gas it burns to and the CO₂
   it makes: these are computed, never typed, so they cannot disagree with each other. The ratings (octane, cetane, methane number) are measured
   properties and are typed.
2. Quality reaches the result along **five paths**: energy per kg of air, the air the fuel displaces or cools, knock (how early the spark may
   come, how much compression or boost the engine bears), how fast it burns, and what leaves the exhaust. The cycle model of S4 already has a
   place for each; no "fuel factor" is needed anywhere.
3. A rocket is the same chemistry at another pressure: propellants in, equilibrium in the chamber, expansion in the nozzle. One equilibrium
   solver serves the piston engine's burnt gas and the rocket's chamber.
4. What stays an estimate and is said so: knock (a correlation of one engine family), burn duration against flame speed, NOx. What is exact:
   air demand, CO₂, energy balance.

## 1. What a fuel is

`C_x H_y O_z N_w` per kilogram (a blend is the mass-weighted sum of its parts), density, heat of evaporation, state when it meets the air
(liquid or gas), and its ratings: RON and MON for spark ignition, cetane number for diesel, methane number for gas. With the enthalpy of
formation of the fuel (or its measured heating value, from which the enthalpy follows) everything else is derived:

- Air demand, per carbon atom of `CH_yO_z`: `(A/F)_s = 34.56 (4 + y − 2z) / (12.011 + 1.008 y + 15.999 z)` (Heywood, Internal Combustion Engine
  Fundamentals, eq. 3.6 [M], air as O₂ + 3.773 N₂). Petrol `CH₁.₈₇` 14.60, diesel `CH₁.₈` 14.50, methane 17.23, propane 15.67, ethanol 9.00,
  methanol 6.47, hydrogen 34.29: the published 14.6, 14.5, 17.2, 15.7, 9.0, 6.45, 34.3 [V].
- CO₂: `44.01 / (12.011 + 1.008 y + 15.999 z)` kg per kg burnt: petrol 3.17, diesel 3.18, methane 2.74, propane 2.99, ethanol 1.91, hydrogen 0.
- Lower heating values, MJ/kg: petrol about 44, diesel 42.8, methane 50.0, propane 46.4, ethanol 26.9, methanol 19.9, hydrogen 120.0
  (Heywood, Table D.4 [M]; the U.S. DOE fuel table agrees within 1 % [V]).
- Per kilogram of stoichiometric mixture, `LHV / (1 + A/F)`: petrol 2.82 MJ, diesel 2.76, methane 2.74, propane 2.78, ethanol 2.69, hydrogen 3.40.
  This is why an engine makes nearly the same power on any hydrocarbon: the differences come from the other paths.

Presets carry a source each: EN 228 petrol (RON 95 and MON 85 at least), 92, 98 and 100 RON grades, E10 and E85, EN 590 diesel (cetane 51 at
least, 820 to 845 kg/m³), winter diesel, biodiesel, HVO, CNG, LPG (propane to butane share), hydrogen, methanol, ethanol [M for the limits].

## 2. The five paths in a piston engine

**Energy and mixture.** Fuel per cycle is air per cycle over `λ (A/F)_s`; heat released is that times LHV times combustion efficiency. A blend
is linear by mass (E10, a tenth ethanol by volume and 10.5 % by mass: 4 % less energy per kg, `(A/F)_s` 14.0).

**Air displaced and air cooled.** A gas fed into the port takes the place of air: by volume, in a stoichiometric mixture, methane 9.5 %,
propane 4.0 %, hydrogen 29.5 %, petrol vapour 1.6 %. Injected into the cylinder after the valve shuts, nothing is lost. A liquid cools the
charge as it evaporates, `ΔT = h_fg / ((A/F) c_p,air + c_p,fuel)` at most: petrol about 21 K, ethanol 80 K, methanol 122 K. Cooler charge is
denser and knocks later, which is most of why alcohol fuels make power.

**Knock (spark ignition).** The end gas ignites by itself when `∫ dt/τ = 1` before the flame arrives (Livengood and Wu, 1955), with
`τ = 17.68 (ON/100)^3.402 p^−1.7 exp(3800/T)` ms, `p` in atm, `T` in K (Douaud and Eyzat, SAE 780080; Heywood eq. 9.42 [M]). At 40 atm and
800 K: 2.80 ms at 91, 3.24 ms at 95, 3.61 ms at 98, 5.18 ms at 109: from 91 to 98 the mixture waits 29 % longer. The model then does what the
plan's S5 says: it advances the spark to best torque or to the knock limit, whichever comes first, and the lost torque of a poor petrol is
simply the retard it forces. Which octane number goes in: `ON = RON − K (RON − MON)` (Kalghatgi, 2001 [M]); `K = 0.5` is the pump average,
old hot engines sit near 1, modern boosted direct-injection ones at 0 and below, where a fuel with a wide gap between RON and MON (alcohol
blends) does better than its MON suggests. `K` is the engine's, default 0, and is printed. Gases: methane about 120, propane about 112,
ethanol 109 over 90, hydrogen above 130 but lit by any hot spot: flag pre-ignition and backfire, give no knock limit [M].

**How fast it burns.** The Wiebe duration of S4 is calibrated on one fuel. For another it stretches with the laminar flame speed:
`Δθ ∝ S_L^(−2/3)` (Hires, Tabaczynski and Novak, SAE 780232 [M]); `S_L = S_L0 (T_u/298)^α (p/1 atm)^β`, `S_L0 = B_m + B_φ (φ − φ_m)²`
(Metghalchi and Keck, 1982; Heywood eq. 9.33 to 9.35 [M]): isooctane 26.3 cm/s at `φ_m = 1.13`, propane 34.2 at 1.08, methanol 36.9 at 1.11;
methane about 38, hydrogen 200 to 300 cm/s at stoichiometry [M]. Hydrogen burns in a third of the angle; a lean mixture burns slowly, which is
the lean limit the model then shows by itself.

**Diesel.** The delay between injection and ignition, in crank degrees:
`τ = (0.36 + 0.22 S̄_p) exp[E_A (1/(R T) − 1/17190) (21.2/(p − 12.4))^0.63]`, `E_A = 618840/(CN + 25)`, `S̄_p` mean piston speed in m/s, `T` in
K, `p` in bar, `R = 8.3143` (Hardenberg and Hase, SAE 790493; Heywood eq. 10.37 [M]; whether the pressure term sits inside the exponent is to be
read from the paper). At 8 m/s: 900 K and 50 bar give 3.50°, 3.25° and 2.99° for cetane 40, 51 and 70; at 750 K and 30 bar, a cold engine,
6.33°, 5.40° and 4.48°. Cetane matters when the engine is cold and slow. The delay sets the share burnt at once,
`β = 1 − 0.926 φ^0.37 / τ^0.26`, `τ` in ms (Watson, Pilley and Marzouk, SAE 800029 [M]), in a two-part Wiebe law: a long delay gives a hard,
loud first rise of pressure and more NOx. A delay longer than the time left before the piston is well down is a misfire: say so.

**Exhaust.** CO₂ and SO₂ are exact from the composition. Water, CO and the temperature of the burnt gas come from equilibrium. NO is slower
than equilibrium (extended Zeldovich, three reactions, Heywood §11.2): an estimate, printed as one. Soot and unburnt fuel: refuse.

## 3. Rockets

**Propellants.** Each is a formula and an enthalpy at its storage state (liquid oxygen at 90 K, liquid hydrogen at 20 K, RP-1 as `CH₁.₉₅`,
liquid methane, N₂O₄, MMH, hydrogen peroxide of a stated strength, ethanol and water; data from NASA's `thermo.inp`, public). The pair, the
mixture ratio O/F, the chamber pressure and the nozzle's area ratio are the inputs.

**Chamber.** Equilibrium at constant enthalpy and pressure: minimise Gibbs energy over the product species subject to the element balance
(Gordon and McBride, NASA RP-1311, 1994: the CEA method). It gives `T_c`, the molar mass `M` and `γ`.

**Nozzle.** Expansion at constant entropy, either with the composition frozen at the chamber's or re-equilibrated at every pressure
("shifting"). A real nozzle lies between. Report both as a band and apply the usual losses on top, 1 to 6 % on `c*` and 1 to 8 % on the
thrust coefficient (Sutton, Rocket Propulsion Elements [M]).

**Check formulas (ideal gas, constant `γ`).** `c* = √(R̃ T_c/M) / Γ`, `Γ = √γ (2/(γ+1))^((γ+1)/(2(γ−1)))`;
`C_F = √(2γ²/(γ−1) · (2/(γ+1))^((γ+1)/(γ−1)) · [1 − (p_e/p_c)^((γ−1)/γ)]) + ε (p_e − p_a)/p_c`; `I_sp = c* C_F / g₀`. For `T_c = 3500 K`, `M = 13.5`,
`γ = 1.20`, `p_c/p_e = 1000`: `c*` 2264 m/s, `ε` 71.6, `C_F` 1.929 in vacuum, 445 s. Flown engines for the order of magnitude, vacuum: oxygen
and hydrogen 453 s (Space Shuttle), oxygen and kerosene 304 s (Saturn V first stage), N₂O₄ and MMH 313 s (Shuttle OMS) [V].

**Quality here** is the mixture ratio (off the optimum the impulse and the chamber temperature both move, and the engine is run fuel-rich to
spare the wall), the strength of peroxide, the hydrogen-to-carbon ratio of the kerosene, the share of aluminium and oxidiser in a solid grain,
and what the solid's burn-rate law `r = a pⁿ` is fitted to (S14 has it).

## 4. Gates

No engine needed: the seven air demands and the CO₂ figures above to 0.5 %; the four Douaud–Eyzat delays and the nine Hardenberg–Hase delays
above to 0.5 %; the ideal rocket numbers above to 0.1 %; a blend's properties equal the mass-weighted sum.

With the equilibrium solver: methane and air at `φ = 1` against GRI-Mech 3.0 within 1 % (the gate S9 already names); hydrogen and oxygen at a
stated O/F and pressure against NASA CEA within 1 % on `T_c` and `c*`, the CEA case run once and kept with its inputs beside the test, not
quoted from memory.

With the cycle model: Otto's efficiency stays as it is; on 91 the knock-limited spark comes later than on 98 and the torque is lower; a
port-fed methane engine makes less torque than the same engine on petrol by about the air it displaces, and the same engine with methane
injected into the cylinder does not; raising the cetane number shortens the delay and lowers the first pressure rise.

## 5. Refuse

A knock limit for an engine the correlation was not fitted to without saying it is an estimate; octane from a composition (it is measured, not
computed); soot, particles, unburnt hydrocarbons; cold-start behaviour beyond "the delay is longer than the time there is"; detonation or
instability in a rocket chamber; a specific impulse without the two bands and the losses named.

## 6. Where it goes in the plan

- S4: the `fuel` component (composition, state, heat of evaporation, ratings, source), presets, derived properties; the engine names its fuel;
  energy, displaced air and charge cooling in the cycle. Equilibrium of the burnt gas by an own Gibbs solver over NASA data, no sidecar: the
  same solver S14 needs.
- S5: knock with `ON = RON − K·S`; burn duration against flame speed; diesel delay and the two-part burn.
- S14: propellants as a pair of the same kind of component, chamber and nozzle as §3.
- Chat: "this engine runs on 92", "switch it to methane, fed into the port", "diesel of cetane 45", "oxygen and methane at O/F 3.4": each is an
  edit of the engine's or the rocket's fuel, and the bench answers with what changed and along which path.

## 7. A table of substances, fuels of one's own, coolants, and the way to wear (owner, 12.11, second wish)

**Table of substances.** One library that fuels, propellants, coolants and exhaust all draw from: per substance its formula, molar mass, gas
thermodynamics (NASA polynomials), and as a liquid its density, heat capacity, heat of evaporation, viscosity, conductivity, boiling and
freezing points, each row with its source. To start with: isooctane, n-heptane, toluene, n-dodecane, methane, ethane, propane, butane,
methanol, ethanol, hydrogen, ammonia, nitromethane, water, ethylene and propylene glycol, oxygen, nitrous oxide, N₂O₄, hydrogen peroxide,
hydrazine, MMH, UDMH, RP-1, aluminium, ammonium perchlorate, HTPB. It is S9's "properties of substances", used without the sidecar.

**A fuel of one's own** is a list of substances with their shares by mass or by volume. Everything of §1 follows from it by the same
formulas. Its ratings do not: octane and cetane numbers are measured. For a blend they are estimated from the parts' blending numbers by
mole share and marked as an estimate (alcohols blend far from linearly); a typed rating overrides the estimate.

**A coolant of one's own** is the same kind of mixture (water and glycol in a given share). It reaches the engine through the wall: its
density, heat capacity, viscosity and conductivity set the film coefficient on the coolant side (Dittus–Boelter, `Nu = 0.023 Re^0.8 Pr^0.4`
[M]), that sets the wall and piston temperatures, and those feed back into knock (a hotter end gas ignites sooner) and into the strength of
the hot parts. Boiling at the system's pressure and freezing are limits to flag. In a rocket the coolant is the fuel itself in the wall's
channels: the same formula, and a flag where kerosene would coke.

**From fuel to wear** there are two kinds of link, and they must not be mixed.

- Computed, through tools that exist or are planned: the cycle gives the cylinder pressure over the crank angle and the heat flow to the
  walls. The peak pressure is a cyclic load (from near zero to the peak, every cycle) on the piston, the pin, the rod and the bearings:
  `cad_stress` with `cycle`, then fatigue (T19.18). The gas temperature and Woschni's film coefficient are the `air` of `cad_heat`: hot
  strength (T19.17) and the creep flag. A fuel that knocks later lets the engine run more advance and more pressure; a fuel that burns hotter
  loads the piston crown more. This is the honest answer to "how does the fuel wear the engine": through loads and temperatures, part by part.
- Flagged, not computed: sulphur in the fuel (acid in the oil; EN 590 allows 10 mg/kg [M]); diesel lubricity (EN 590: a wear scar of at most
  460 µm in the HFRR test [M]; alcohols and gases lubricate nothing, so the pump and injectors need their own); alcohols against aluminium,
  zinc and some rubbers, and thinning the oil; dry gas fuels and valve-seat recession; hydrogen and high-strength steel; knock itself, which
  breaks ring lands and erodes pistons but whose damage has no formula worth printing. Ring and liner wear by Archard's law (T19.22) is an
  order of magnitude at best and is offered as that.

## Sources

Checked [V]: stoichiometric ratios and heating values (U.S. DOE alternative-fuels property table, eere.energy.gov/afdc/pdfs/fueltable.pdf;
Colorado State thermodynamics notes, engr.colostate.edu/~allan/thermo/page10/page10.html); flown specific impulses (Wikipedia, Liquid rocket
propellant). From memory [M]: Heywood's equations and Table D.4; Douaud–Eyzat and Hardenberg–Hase constants (their origin, SAE 780080 and
790493, confirmed; the constants not); Metghalchi–Keck; Hires et al.; Watson et al.; Kalghatgi's `K`; EN 228 and EN 590 limits; Sutton's loss
ranges; octane numbers of the gases.
