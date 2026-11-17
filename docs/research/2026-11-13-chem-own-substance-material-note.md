# Chemistry, stages 2 and 3: a substance of one's own and a material of one's own — the note

Written 13.11 for `PLAN.md` S9 ("Математика ступеней 2 и 3 пишется перед началом раздела"). It fixes the formulas, what each
number may claim, what is refused, the gates and the tasks. Stage 1 (the table of substances and mixtures of them) is built; this note starts
where a substance is not in the table and a material is not in the list.

**Status of numbers.** [V] checked this session against the source named at the end. [P] measured this session by the note's prototype
(`Validation/chem/estimate_proto.py`, run by `measure.py`) on the reference set: 37 compounds with NIST WebBook thermochemistry and phase data and Wikipedia's
densities and viscosities, kept in `Validation/refs/chem_reference_set.json`. [M] from memory of the cited text: не проверено.

## 0. In short

1. **A structure in, numbers out, each with its spread.** A SMILES string is cut into Joback's groups (one table: 41 groups, 15 numbers each
   [V]). The groups give the heat of formation, the gas's heat capacity, the boiling and critical points; corresponding states turn those
   into the heat of evaporation, the liquid's density, heat capacity and conductivity; the groups again give viscosity.
2. **What is exact is never estimated.** Molar mass, atoms, air demand, CO₂ and water made follow from the formula, as in stage 1.
3. **The spreads are measured here, not quoted** [P]. A spread is the typical miss, between seven and nine estimates in ten land inside it; it is
   not a bound, and the worst case seen is printed beside it in §4.
4. **A measured value typed by the owner replaces the estimate** and re-anchors what hangs on it (a typed boiling point cuts the error of the
   critical temperature from 30 K to 13 K).
5. **The method says where it fails.** No heat of formation for N–N, O–O, N–O bonds and amides (it would miss by 70 to 150 kJ/mol); no
   freezing point at all; no viscosity for two or more OH groups; density flagged beyond twelve heavy atoms.
6. **A formula alone** gives a heating value within 3 % (Boie) and a gas heat capacity (Lastovka and Shaw): enough for a fuel named by its
   analysis, with density and heat of evaporation typed.
7. **Materials.** A composite is computed: density exactly, moduli between bounds, an isotropic equivalent for a quasi-isotropic lay-up and
   for particles, which goes into every strength, heat and life study that exists. A unidirectional lamina is a card for hand checks until
   an orthotropic solve is built. Strength is always typed. An alloy or a plastic is a card a person fills: nothing about its strength,
   fatigue or corrosion is predicted from its composition, and the section says so.

## 1. What is exact

From the formula `C_c H_h O_o N_n Cl_k`: molar mass; moles of each element per kilogram; oxygen demand `c + h/4 − o/2` (chlorine leaves as
HCl and takes one hydrogen each: `c + (h − k)/4 − o/2`); CO₂ `44.01 c / M`. These need no structure and carry no spread. The heat of
formation is **not** a function of the formula: dimethyl ether and ethanol are both C₂H₆O, at −184.1 and −234.0 kJ/mol [V].

## 2. Reading a structure

The SMILES subset, enough for fuels, solvents, coolants and propellants of C, H, O, N and Cl (the table's elements):

- atoms `C N O Cl` and aromatic `c n o`; bracket atoms `[nH]`, `[C@@H]`, `[N+]`, `[O-]` with hydrogens and one charge; chirality marks and
  `/ \` are read and dropped;
- bonds `- = # :`, branches `( )`, ring closures `1`…`9` and `%nn`;
- hydrogens fill the valence: C 4, N 3 (5 where its bonds already need it), O 2, Cl 1; an aromatic atom keeps one valence for the ring, so
  `c` with two neighbours has one hydrogen and `n` has none;
- a nitro group written `[N+](=O)[O-]` is read as `N(=O)=O`; any other charge is refused, as are isotopes, `.` (two molecules are a mixture,
  stage 1) and elements outside the table (S, F, Br, I, P: Joback has groups for four of them; the table has no products for them).

A bond is a ring bond when cutting it leaves the molecule in one piece; an atom with a ring bond is a ring atom.

**A ring written with single and double bonds is the same ring.** `C1=CC=CC=C1` and `c1ccccc1` must give one answer (the phenol's `−OH`
and the wide class of §3 ask whether an atom is aromatic). An atom is marked aromatic when it sits in a ring of six whose every atom has a
double bond that is a ring bond (or is written aromatic), or in a ring of five with four such atoms and one oxygen or nitrogen giving
its pair. Cyclohexadiene, cyclopentadiene and quinone stay as they are; furan, pyrrole, pyridine and naphthalene come
out the same in both spellings [P].

**Refused as written wrong:** an open bracket, branch or ring; a bond that leads nowhere; two atoms bonded twice; pieces not joined; an
atom, aromatic ones too, with more bonds than it can hold; an atom in brackets whose bonds and hydrogens do not fill it (a radical);
more than 200 atoms. Refused as past the method: group sums that leave no critical temperature
(a chain of some seventy carbons does).

## 3. Groups

Each atom that is not hydrogen goes into exactly one group, in this order; an atom that fits none stops the estimate with its reason.

1. `−NO2`: N with two `=O`.
2. `−CN`: C triple-bonded to a terminal N, with one other neighbour.
3. `−COOH`: C with a `=O`, an `−OH` and no hydrogen. `−COO−`: C with a `=O`, no hydrogen and an `−O−` that is not in a ring (the first
   by atom order if there are two: a carbonate is an ester and an ether).
4. A carbon still holding a terminal `=O`: with an unassigned single-bonded O beside it, refused (formic acid, formates, lactones have no
   group: taken as aldehyde and ether, methyl formate misses by 53 kJ/mol [M for its measured value]); with one hydrogen and outside a ring, `O=CH−`; with none,
   `>C=O`, ring or non-ring; with two hydrogens or two `=O`, refused (formaldehyde, CO₂).
5. Oxygen left: `=O` on anything else is `=O (other)`; `−OH` on an aromatic carbon is the phenol's, else the alcohol's; `−O−`, ring or
   non-ring.
6. Nitrogen left: aromatic `n` with two neighbours is `−N= (ring)`, `[nH]` is `>NH (ring)`; with a double bond, `=NH` or `−N=`; else
   `−NH2`, `>NH` (ring or non-ring), `>N−` (non-ring only: with three bonds in a ring, aromatic or not, Joback has no group, refused).
7. `−Cl`.
8. Carbon left, by its bonds, hydrogens and ring: aromatic `=CH−`, `=C<` (ring); `≡CH`, `≡C−`; `=C=`; `=CH2`, `=CH−`, `=C<` (ring or
   non-ring); `−CH3`, `−CH2−`, `>CH−`, `>C<` (ring or non-ring). Four hydrogens (methane) fit nothing.

Every group has its own atoms, so the groups' atoms summed must be the molecule's: a test for every structure in the reference file.

**Outside the groups' thermochemistry** (the structure is read and the physical estimates are given, the heat of formation is withheld
and must be typed): a bond between two atoms that are not carbon, outside one group (hydrazines: methylhydrazine would come out 71 kJ/mol
low; peroxides: di-tert-butyl peroxide 150 kJ/mol low; nitrates, nitrites, azo) and a nitrogen on a carbonyl carbon (amides: acetamide
75 kJ/mol high); the measured values of these three [M].

**The wide class** (spread 35 instead of 10 kJ/mol): a ring atom that is not aromatic (cyclohexane +31, decalin +53: the constant 68.29
stands for a chain's two ends, which a ring lacks); two rings sharing an atom (naphthalene +28); fewer than three carbons (methanol −14,
dimethyl ether −33); a carbon carrying two groups with atoms that are not carbon (acetals, carbonates, acyl chlorides) [P].

## 4. The estimates

`Σ` is the sum of a column of the table over the groups, `N` the number of atoms with hydrogens, `T_r = T/T_c`, `θ = T_b/T_c`.

| property | formula | source | spread | measured [P]: n, mean, rms, worst |
|---|---|---|---|---|
| boiling point, K | `T' = 198.2 + Σ`, then `T_b = T' − 94.84 + 0.5577 T' − 0.0007705 T'²` (to 700 K; `T' + 282.7 − 0.5209 T'` above) | Joback [V]; Stein and Brown 1994 [M] | 15 K | 37: 11.5, 15.2, −38 (ethylene glycol) |
| critical temperature, K | `T_b / (0.584 + 0.965 Σ − Σ²)` | Joback [V] | 30 K; 13 K with `T_b` typed | 35: 20, 31, −127; typed: 5.5, 13, −75 (glycol) |
| critical pressure, bar | `(0.113 + 0.0032 N − Σ)⁻²` | Joback [V] | 6 % | 33: 4.1, 6.3, −19 |
| critical volume, cm³/mol | `17.5 + Σ` | Joback [V] | 3 % | 22: 2.2, 3.2, −9.9 (hexadecane) |
| heat of formation, gas, 298 K, kJ/mol | `68.29 + Σ` | Joback [V] | 10; 35 in the wide class | 22: 3.2, 5.3, +16 (aniline); wide 13: 17, 23, +53 |
| Gibbs energy of formation, kJ/mol | `53.88 + Σ` | Joback [V] | not stated: only the entropy below uses it | |
| heat capacity of the gas, J/(mol K) | `(Σa − 37.93) + (Σb + 0.210) T + (Σc − 3.91e-4) T² + (Σd + 2.06e-7) T³` | Joback [V] | 3 % | 26 at 300, 600, 1000 K: 2.0, 1.3, 1.3; worst +6.0 |
| heat of evaporation at `T_b`, kJ/mol | `15.30 + Σ` | Joback [V] | | |
| the same at 298.15 K | `ΔH(T_b) ((1 − T_r)/(1 − θ))^0.38` | Watson [V] | 8 % | 34: 4.5, 7.3, +31 (2,5-dimethylfuran) |
| liquid volume at `T_b`, cm³/mol | `V_b = 0.285 V_c^1.048` | Tyn and Calus [M] | | |
| liquid density at 293.15 K | `M / (V_b Z_c^{(1 − T_r)^{2/7} − (1 − θ)^{2/7}})`, `Z_c = P_c V_c/(R T_c)` | Rackett, as a ratio [V] | 5 %; 15 % past 12 heavy atoms | 32: 3.7, 4.6, +9.7 (hexadecane) |
| acentric factor | Lee and Kesler from `T_b`, `T_c`, `P_c` | [V] | used inside only | |
| liquid heat capacity at 298.15 K | `C_p° + R [1.586 + 0.49/(1 − T_r) + ω (4.2775 + 6.3 (1 − T_r)^{1/3}/T_r + 0.4355/(1 − T_r))]` | Rowlinson, as Poling gives it [V] | 5 %; 15 % with `−NO2` or `−CN` | 26: 3.2, 4.6, +16 (acetonitrile) |
| the same with an H-bond donor (`−OH`, `−COOH`, `−NH2`, `>NH`, `=NH`) | midway between Rowlinson and Dadgostar–Shaw (§6) | [V] both | half their gap, 10 % at least | 7: 9.3, 11, +17; alone they miss by +28 and −22 |
| liquid viscosity, Pa·s | `M exp((Σ η_a − 597.82)/T + Σ η_b − 11.202)`, `M` in g/mol | Joback [V] | 25 % | 14 at 298 K: 13, 16, −35 (benzene) |
| liquid conductivity at 298.15 K, W/(m K) | `1.1053/√M · (3 + 20 (1 − T_r)^{2/3})/(3 + 20 (1 − θ)^{2/3})` | Sato and Riedel [V] | 15 % | 16 against remembered values [M]: 9.8, 12, +30 |

- **Why the density goes by the boiling point.** Rackett's equation straight from Joback's three critical constants misses by 7.5 % on
  average and 33 % at worst, Yamada and Gunn's by 9.4 % and 52 %; anchored on Tyn and Calus's volume at the boiling point and used only as
  a ratio it misses by 3.7 % and 9.7 % [P]. Past twelve heavy atoms it runs high (dodecane +3 %, hexadecane +10 %, methyl oleate +15 %):
  Joback's critical volume grows too slowly along a chain (−6 % at C₁₂, −10 % at C₁₆). The spread there is 15 %.
- **Why the boiling point is corrected.** On the set the correction changes nothing (rms 15.3 to 15.2 K). On long molecules it is the
  difference between useless and usable: methyl oleate 697 K uncorrected, 616 K corrected, about 622 K measured; eicosane 657, 596, 616
  (both measured values [M]).
- **Heat capacity of the gas outside 273 to 1000 K.** The engine's cycle asks the fresh charge for its energy at the temperature of the
  whole cylinder, up to 3500 K, so the fit must reach there as the table's own fits do. Joback's cubic is his for 273 to 1000 K; it is
  kept from 200 to 1200 K (rms 2.2 % at 1200 K against NIST's tables; low by up to 11 % at 250 K and 20 % at 200 K, both methanol [P]). By
  1500 K it strays (rms 6.3 %, methyl acetate −21 %), so from 1200 K the heat capacity is led to its classical limit, `(3N − 2) R` (three
  translations, three rotations, every vibration awake), which it reaches at 6000 K:
  `C_p = C_∞ − (C_∞ − C_p(1200)) ((6000 − T)/4800)³`. Against NIST's tables this misses by 3.3 % rms at 1500 K (24 compounds, worst
  −7.9 %), 2.0 % at 2000 K and 4.2 % at 3000 K (7 compounds, worst +7.6 %); against NASA's fits of nine of the table's own substances it
  stays within 8.3 % to 3500 K, and the enthalpy from 298 to 3000 K within 1.2 % but for isooctane's −6.3 % [P]. The knee and the power
  were chosen among ten pairs by these errors. A cubic already above the limit at 1200 K (none of the structures tried) stays level.
- **Withheld.** Freezing point: Joback's misses by 25 K on average and 111 K at worst (cyclohexane) [P]; it must be typed, and a check
  that needs it says it was not made. Viscosity with two or more `−OH` or `−COOH`: −22 % for ethylene glycol, −59 % for propylene
  glycol, −79 % for glycerol [P]. Any property whose column has no number for a group of the molecule (the table has gaps: `−NH2` has no
  viscosity, `−N=` outside a ring has no heat capacity): refused naming the group.
- **Gas at room temperature.** A boiling point under 298.15 K: no liquid block; the substance is a gas, as propane in the table.

## 5. From the estimates to a substance of the table

A `ChemSubstance` needs a NASA fit and a `ChemLiquid`. The fit has two ranges, 200 to 1200 and 1200 to 6000 K: in the lower `a₁…a₄` are
the cubic's coefficients over `R`, in the upper those of the cubic that leads to the classical limit, `a₅ = 0` in both; the lower `a₆`
puts the enthalpy at 298.15 K on the heat of formation, the upper keeps the enthalpy whole at 1200 K, and the `a₇` do the same for the
entropy, which at 298.15 K is
`S° = (Δ_fH − Δ_fG)/298.15 + Σ_elements S°_el`, with 5.740 (graphite), 65.340 (½ H₂), 102.576 (½ O₂), 95.8045 (½ N₂) and 111.5405 (½ Cl₂)
J/(mol K) (CODATA [M]; ethanol comes out at 284.8 against 282.6 measured [M]). The entropy is there for completeness: a substance of
one's own is a reactant, and the solvers ask a reactant only for its enthalpy.

The liquid block: density at 293.15 K, heat of evaporation and heat capacity at 298.15 K per kilogram, viscosity and conductivity at
298.15 K, boiling point; freezing point only if typed.

**Typed values.** Boiling point (re-anchors the critical temperature, the density, the heat of evaporation, the conductivity), heat of
formation of the gas or a heating value (below), density, heat of evaporation, liquid heat capacity, viscosity, conductivity, freezing
point. A typed value has no spread and is said to be typed.

**A heating value instead of a heat of formation.** People know a fuel's heating value more often. Lower, of the fuel as it is burnt:
`Δ_fH(fuel) = c Δ_fH(CO₂) + (h/2) Δ_fH(H₂O, gas) + LHV · M`, the inverse of what `ChemFuel.lowerHeatingValue` computes, so the bench gives
the typed number back exactly. For a liquid the gas's heat of formation is that plus the heat of evaporation.

**Every estimate is carried as one**: the substance keeps, per property, whether it was typed or estimated, by which method and with which
spread, and every answer built on it repeats that (§7).

## 6. A formula alone

For a fuel known by its analysis (`C₁₉H₃₆O₂`, "86 % carbon, 13 % hydrogen").

- **Heating value.** Boie: `HHV = 34.73 w_C + 115.1 w_H + 2.9 w_N − 10.8 w_O` MJ/kg, `w` the mass shares [V; Perry's example reproduced].
  On the set: 29 compounds with oxygen under 45 % by mass miss by 1.6 % on average, 2.1 % rms, 7.0 % at worst (dimethyl ether), low
  by 1.5 % on the whole; at 45 % oxygen and above 3.8 %, worst +8.9 % (acetic acid); nitromethane −35 % [P]. Spread 3 %, 10 % from 45 %
  oxygen; refused for a formula with both nitrogen and oxygen, and for one with chlorine, for which the rule has no term, unless the
  heating value is typed. On all 33, nitromethane among them, Boie
  misses by 2.8 % on average, Channiwala and Parikh (coefficients [M]) by 3.0 %, 418 kJ per mole of oxygen by 3.1 %, Dulong by 5.9 %:
  Boie is kept.
  `LHV = HHV − 2.442 · 8.936 w_H` MJ/kg (water's heat of evaporation at 25 °C, 44.0 kJ/mol).
- **Heat capacity of the gas.** Lastovka and Shaw from `α`, moles of atoms per gram [V; their decane example reproduced]:
  `C_p° = A + (B₁₁ + B₁₂ α) E(θ₁/T) + (B₂₁ + B₂₂ α) E(θ₂/T)` J/(g K), `E(x) = x² eˣ/(eˣ − 1)²`, `θᵢ = Cᵢ₁ + Cᵢ₂ α`,
  `A = 1.25 − 0.67/(1 + exp((α − 0.17338003)/0.014))`, `B₁₁ = 0.73917383`, `B₁₂ = 8.88308889`, `C₁₁ = 1188.28051`, `C₁₂ = 1813.04613`,
  `B₂₁ = 0.0483019`, `B₂₂ = 4.35656721`, `C₂₁ = 2897.01927`, `C₂₂ = 5987.80407`. Hydrocarbons without a saturated ring: 2.0 % on average,
  worst −5.8 %; with oxygen or nitrogen +6.6 % high on average, worst +29 %; saturated rings +27 % at 300 K (the paper has another `A`
  for them, which a formula cannot choose) [P]. Spread 5 % for a formula of carbon and hydrogen, 15 % otherwise. It becomes a NASA fit of three ranges: a quartic through five
  Chebyshev points of 200 to 500 K, another of 500 to 1200 K (together within 0.2 % of the rule; one quartic over the whole span
  misses by up to 5 %), then the same lead to the classical limit; the fit carries no entropy and `entropy` of it throws.
- **Liquid heat capacity.** Dadgostar and Shaw [V; their example reproduced]:
  `C_p = 24.5 (a₁₁α + a₁₂α²) + (a₂₁α + a₂₂α²) T + (a₃₁α + a₃₂α²) T²` J/(g K), `a₁₁ = −0.3416`, `a₁₂ = 2.2671`, `a₂₁ = 0.1064`,
  `a₂₂ = −0.3874`, `a₃₁ = −9.8231e-5`, `a₃₂ = 4.182e-4`. Hydrocarbons 6 % on average, worst +22 % (decalin); with oxygen or nitrogen
  15 % low on average [P]. Spread 10 % and 25 %.
- **Typed, because nothing gives them without a structure:** density and, for a liquid, heat of evaporation. A formula alone has no
  boiling point, viscosity or conductivity.

## 7. How the spreads reach the answers

A result that rests on an estimate names it and carries its spread through the formula it used; independent spreads add in quadrature.

- **Heating value.** `δLHV = δ(Δ_fH)/M`, with the heat of evaporation's spread for a liquid. Heptane ±0.10 MJ/kg (0.2 %), methyl
  oleate ±0.04 (0.1 %), isobutanol ±0.14 (0.4 %), ethanol ±0.76 (2.8 %, it is in the wide class; its actual miss is 0.1 MJ/kg) [P]. For
  anything heavier than about 80 g/mol the heating value of an estimated substance is good to under 1 %: the group method's best use.
- **Rocket.** The chamber's enthalpy moves by the fuel's share of the spread; `I_sp ∝ √(T_c/M)` moves by about half of the relative
  change in heat released: 10 kJ/mol on a 60 g/mol fuel at O/F 2 is 0.06 MJ/kg of propellant in some 7, 0.4 % of specific impulse.
  Built (T9.5c): the band is worked out, not estimated by this rule, the chamber and the nozzle run again at the two ends of each
  estimated propellant's spread and the half-widths added in quadrature. n-Dodecane from its SMILES with liquid oxygen at O/F 2.6,
  70 bar and an area ratio of 25: 349.8 s in vacuum, shifting, ±0.29 s for its estimate (±0.12 s with its heat of formation typed),
  against 348.0 s for the table's RP-1 [P].
- **Engine.** Energy per cycle follows the heating value; charge cooling follows the heat of evaporation (8 %); the fuel pump's volume
  follows the density (5 %). Octane and cetane numbers are not estimated (the fuels note, §5): typed or absent.
- **Coolant.** The film coefficient goes as `ρ^0.8 c_p^0.4 k^0.6 μ^−0.4`: 5 %, 5 %, 15 % and 25 % give 14 %; with a donor's heat capacity
  and a withheld viscosity there is no coefficient until the viscosity is typed. The answer lists which of the four were estimated.

## 8. A composite

Two constituents, each a card: modulus along the fibre `E_f` and across it `E_f2` (carbon and aramid differ tenfold; glass does not),
shear modulus `G_f` (from `E` and `ν` when isotropic), Poisson's ratio, density, and where known expansion (along and across),
conductivity (along and across) and specific heat. `V_f` is the fibre's share by volume, `V_v` the voids', `V_m = 1 − V_f − V_v`.

- **Shares.** By mass `w_f` to volume: `V_f = (w_f/ρ_f)/(w_f/ρ_f + (1 − w_f)/ρ_m) · (1 − V_v)`. Asked both ways; they must agree.
- **Density, exact:** `ρ = V_f ρ_f + V_m ρ_m`. Specific heat, exact: by mass.
- **Along the fibres** (Voigt, equal strain) [V]: `E₁ = V_f E_f + V_m E_m`; `ν₁₂ = V_f ν_f + (1 − V_f) ν_m`. Good to a few percent for
  straight continuous fibres.
- **Across and in shear.** The lower bound (Reuss, equal stress) [V]: `1/E₂ = V_f/E_f2 + (1 − V_f)/E_m`, the same for `G₁₂`. The
  estimate, Halpin and Tsai [M]: `P/P_m = (1 + ξηV_f)/(1 − ηV_f)`, `η = (P_f/P_m − 1)/(P_f/P_m + ξ)`, `ξ = 2` for `E₂`, 1 for `G₁₂`.
  `ξ → 0` is Reuss and `ξ → ∞` is Voigt, so it cannot leave the bounds. Both are printed: the truth lies between the lower bound and a
  little above the estimate, and a design that needs the transverse modulus to better than 20 % needs a coupon.
- **Heat.** Conductivity along `k₁ = V_f k_f + V_m k_m` [V]; across by Halpin and Tsai with `ξ = 1`. Expansion (Schapery [M]):
  `α₁ = (E_f α_f V_f + E_m α_m V_m)/(E_f V_f + E_m V_m)`, `α₂ = (1 + ν_f) α_f2 V_f + (1 + ν_m) α_m V_m − α₁ ν₁₂`.
- **Lay-ups.**
  - *Unidirectional*: `E₁, E₂, G₁₂, ν₁₂` as above. It is not isotropic and the stress studies carry one modulus: it is **refused** by
    `cad_stress` and its kin with that reason, and is given as numbers for hand checks. An orthotropic solve (CalculiX takes engineering
    constants and an orientation) is a task of its own, not in this stage.
  - *Quasi-isotropic laminate, or a mat of random long fibres, in its plane*: with `Q₁₁ = E₁/D`, `Q₂₂ = E₂/D`, `Q₁₂ = ν₁₂ Q₂₂`,
    `Q₆₆ = G₁₂`, `D = 1 − ν₁₂² E₂/E₁`: `U₁ = (3Q₁₁ + 3Q₂₂ + 2Q₁₂ + 4Q₆₆)/8`, `U₄ = (Q₁₁ + Q₂₂ + 6Q₁₂ − 4Q₆₆)/8`;
    `E = (U₁² − U₄²)/U₁`, `ν = U₄/U₁`, and `G = E/(2(1 + ν))` holds exactly (Tsai and Pagano's invariants [M]; the identity checked in
    the prototype). In-plane expansion `α = ((Q₁₁ + Q₁₂) α₁ + (Q₂₂ + Q₁₂) α₂)/(Q₁₁ + Q₂₂ + 2Q₁₂)` (derived here from the same
    invariants), conductivity `(k₁ + k₂)/2`. This is a `CADMaterial` and goes into every study, with the note that through the
    thickness the laminate is as weak and as soft as its matrix and that nothing here sees delamination.
  - *Particles in a matrix* (filled plastic, a cermet): isotropic. Hashin and Shtrikman's bounds [M] on the bulk and shear moduli, phase
    1 the softer: `K⁻ = K₁ + v₂/(1/(K₂ − K₁) + 3v₁/(3K₁ + 4G₁))`, `G⁻ = G₁ + v₂/(1/(G₂ − G₁) + 6v₁(K₁ + 2G₁)/(5G₁(3K₁ + 4G₁)))`, the upper
    pair with the phases exchanged; `E = 9KG/(3K + G)`, `ν = (3K − 2G)/(2(3K + G))`. Stiff particles in a soft matrix sit at the lower
    bound (for the bulk modulus it is the exact answer for spheres each coated by matrix), so the card takes `E⁻, ν⁻` and prints `E⁺`; the conductivity the same way
    (Maxwell's formula is that bound: `k⁻ = k₁ + v₂/(1/(k₂ − k₁) + v₁/(3k₁))`). The expansion follows from the bulk modulus by
    Levin's relation, exact for two phases: `α = α_m + (α_p − α_m)(1/K − 1/K_m)/(1/K_p − 1/K_m)` [M].
- **Strength is typed.** The rule of mixtures does not hold for strength: the stiffer phase breaks first, and across the fibres the
  matrix and the bond decide [V]. A composite card without a typed strength gives stress, deflection, frequency and buckling but no
  safety factor, and says why. The typed number is the first-failure or design stress of that lay-up from a coupon or the supplier.
- **Not modelled, said in every answer:** short fibres with their length and orientation spread, woven crimp, voids beyond their mass
  (2 % of voids already cuts interlaminar strength), moisture, fatigue (no endurance data, so `cad_fatigue` refuses as it does for ABS),
  creep of the matrix, and the temperature limit, which is the matrix's glass transition: typed, or the hot-strength check refuses.

Worked numbers (the reference file): E-glass 72 GPa, 0.22, 2540 kg/m³ in epoxy 3.5 GPa, 0.35, 1200 kg/m³ at `V_f = 0.60`: density 2004,
fibre 76.05 % by mass, `E₁` 44.60 GPa, `E₂` 14.89 (lower bound 8.16), `G₁₂` 4.459 (3.040), `ν₁₂` 0.272; quasi-isotropic `E` 23.37 GPa,
`ν` 0.3255, `G` 8.816. Glass beads at 0.30 in the same epoxy: `E` between 6.222 and 16.28 GPa (Reuss 4.898, Voigt 24.05). Constituent
values typical of the makers' sheets [M].

## 9. An alloy, a plastic: the card

A `CADMaterial` typed by a person: name, source, Young's modulus, Poisson's ratio, density, strength (0.2 % proof or yield for a metal,
the design stress for anything brittle); optional conductivity, expansion, specific heat, a hot-strength table, fatigue data (ultimate
strength, endurance, its cycles, whether there is a limit) and a family for the environment rules.

- **Checked on entry:** positive numbers; `−1 < ν < 0.5`; ultimate at least the yield; endurance at most the ultimate; a hot table that
  starts at 1 and never rises. **Warned, not refused:** a specific stiffness `E/ρ` outside 0.1 to 200 MN·m/kg; an endurance over 0.6 of the
  ultimate; a density more than 5 % from `1/Σ(wᵢ/ρᵢ)` of the pure elements when a composition is typed (6061 within 0.3 %, Ti-6Al-4V 1.2 %,
  304 2.4 %, brass 2.5 % by hand with handbook densities [M]: a check against a slipped digit, not a prediction).
- **What a study does without a field** is already built, and a card of one's own gets exactly that: no thermal numbers, no heat study;
  no hot table, the yield is an upper bound when hot; no fatigue data, no fatigue verdict; no family, the environment rules are silent
  and say so.
- **Not predicted from composition:** yield and ultimate strength (they are made by heat treatment and cold work: 4140 runs from 415 to
  1650 MPa by temper alone [M]), endurance, toughness, corrosion rate, creep. The section says this in its first line.

## 10. Gates

No tolerance below rests on an [M] value alone.

1. **The table and the formulas.** Wikipedia's worked acetone, to its digits [V]: `T_b'` 322.11 K, `T_c` 500.559 K (from 322.11), `P_c`
   48.025 bar, `V_c` 209.5 cm³/mol, heat of formation −217.83, Gibbs −154.54 kJ/mol, heat of evaporation 29.018, of fusion 5.125 kJ/mol,
   `C_p` 75.3264 J/(mol K) at 300 K, viscosity 0.0002942 Pa·s at 300 K.
2. **Reading and groups.** For each of the 162 structures of `Validation/refs/chem_estimates.json` (55 of them refused): the formula, the groups, the atoms of
   the groups summing to the formula, or the refusal with its reason; the two spellings of a nitro group give the same answer.
3. **The port against the prototype.** Every number of that file to 1e-9 of its value.
4. **Against the table's own substances** (NASA's fits, in the repo): heats of formation of n-heptane, isooctane, toluene, ethanol,
   propane and n-butane within 3 kJ/mol (0.0, 1.5, 1.5, 1.9, 0.6, 0.1 now), methanol 15.3 away and inside its wide spread; heat capacity
   within 6 % from 300 to 1200 K and within 9 % on to 3500 K.
5. **Against measurement** (the reference set): the rms figures of §4, each held a tenth above what is measured now, so a change of
   recipe that worsens one shows.
6. **The round trip.** A substance made with a typed lower heating value gives that value back through `ChemFuel` to 1e-9.
7. **Formula alone.** The library's examples [V]: Lastovka and Shaw 3730.28 J/(kg K) at 1000 K and `α = 0.22491`; Dadgostar and Shaw
   1802.53 J/(kg K) at 355.6 K and `α = 0.139`; Boie 35 560.1 J/g for Perry's tire rubber (C 80.33, H 7.66, N 0.35, O 10.79 %) without
   its sulphur, which the table of elements lacks (35 596.6 with sulphur's 42 J/g per percent at 0.87 %, as the library prints).
8. **Composite.** The worked numbers of §8 to 1e-9; Halpin and Tsai at `ξ = 1e-9` and `1e9` equal Reuss and Voigt to 1e-6; at `V_f` 0 and
   1 every formula gives the matrix and the fibre; `G = E/(2(1 + ν))` for the quasi-isotropic card to 1e-12; Hashin and Shtrikman's
   bounds meet when the shear moduli are equal (Hill's exact case), lie inside Reuss and Voigt on `K`, and swap with the phases.
9. **Through the tools.** A fuel with an estimated part runs the bench and its answer names the estimate and its spread; a
   quasi-isotropic card runs `cad_stress` and a unidirectional one is refused with its reason.

## 11. Refuse

A heat of formation across a bond the groups do not cover, and anything that needs it; a freezing point; octane and cetane numbers from
a structure; a viscosity for polyols. Toxicity, flash point, stability, sensitivity, detonation of any
compound: none of it is computed, and an answer about a compound with nitro, nitrate, azide or peroxide groups says that the estimate
tells nothing of how safe it is to make, keep or handle. No route to make anything (PLAN's global constraint). For materials: strength,
fatigue, corrosion and creep from a composition; a unidirectional composite in an isotropic solve; a laminate's strength from its
constituents.

## 12. Tasks

Stage 2, in `CrucibleChem` (Foundation only): T9.1 `ChemStructure` (the reader, rings, hydrogens); T9.2 `ChemGroups` (the table, the
assignment, the classes); T9.3 `ChemEstimate` (§4, spreads, typed values) and the substance it makes (§5); T9.4 the formula alone (§6);
T9.5 the `substance` component, the fuel's parts and the rocket's propellants taking it, the chat tool and the spreads in the answers (§7).
Stage 3, in `CrucibleCAD`: T9.6 the `material` component (the card of §9, its checks) and the studies taking it by name; T9.7
`CADComposite` (§8) and its tool; T9.8 the window. A coolant of one's own (a mixture of liquids through `ChemCoolant`) waits for T9.5 and
for a typed viscosity rule; molecules in 3D and xtb wait for the sidecar's "yes".

## Sources

Checked [V]: Joback's formulas, the table of 41 groups and the acetone example (Wikipedia, "Joback method", read 13.11.2026; Joback and
Reid, Chem. Eng. Commun. 57 (1987) 233); Watson's exponent, Rackett's equation, Lee and Kesler's acentric factor, Rowlinson's liquid heat
capacity in Poling's form, Sato and Riedel, Lastovka and Shaw (Fluid Phase Equilib. 356 (2013) 338), Dadgostar and Shaw (313 (2012) 211)
and Boie's formula from Perry's 9th edition, all as stated in the documentation of the `chemicals` library (chemicals.readthedocs.io, read
13.11.2026), three with examples reproduced here; the rule of mixtures, its inverse, and that neither holds for strength (Wikipedia,
"Rule of mixtures"); measured values of the reference set (NIST Chemistry WebBook, webbook.nist.gov, the gas, condensed and phase-change
pages of each compound; where a page lists several heats of formation the calorimetric one with a stated uncertainty is taken: methanol
−239.5 liquid, nitromethane −113.1 liquid, cyclohexane −123.1 gas, triethylamine −92.9 gas; densities and viscosities from the
compounds' Wikipedia infoboxes), all read 13.11.2026. From memory [M]: Stein and Brown's correction (J. Chem. Inf. Comput. Sci. 34 (1994)
581), Tyn and Calus's volume at the boiling point (in Poling, Prausnitz and O'Connell, The Properties of Gases and Liquids), whose effect
is nonetheless measured above; the elements' entropies; Halpin and Tsai (Halpin and Kardos, Polym. Eng. Sci. 16 (1976) 344); Hashin and
Shtrikman (J. Mech. Phys. Solids 11 (1963) 127); Schapery (J. Compos. Mater. 2 (1968) 380); Levin's relation (1967); Tsai and Pagano's
invariants; constituent
properties; the remembered conductivities; the alloy densities.
