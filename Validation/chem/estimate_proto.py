"""The prototype of chemistry's stage 2 (docs/research/2026-11-13-chem-own-substance-material-note.md): a structure written as SMILES is cut
into Joback's groups and its properties are estimated, each with its spread. It is a second program beside the Swift code, written first:
`measure.py` runs it on the reference set and writes `refs/chem_estimates.json`, which the Swift port must reproduce.

Python 3, standard library only; run with -I.
"""
import json
import math

R = 8.314462618
LARGEST = 200  # atoms that are not hydrogen
VALENCE = {"C": [4], "N": [3, 5], "O": [2], "Cl": [1]}  # the bonds an atom holds; nitrogen five where three are taken
MASS = {"C": 12.011, "H": 1.008, "O": 15.999, "N": 14.007, "Cl": 35.45}  # g/mol, as CrucibleChem's ChemElement
ELEMENT_ENTROPY = {"C": 5.740, "H": 65.340, "O": 102.576, "N": 95.8045, "Cl": 111.5405}  # J/(mol K) per atom at 298.15 K and 1 bar
COLUMNS = ["tc", "pc", "vc", "tb", "tm", "hf", "gf", "a", "b", "c", "d", "hfus", "hvap", "eta_a", "eta_b"]
DONORS = {"-OH (alcohol)", "-OH (phenol)", "-COOH (acid)", "-NH2", ">NH (non-ring)", ">NH (ring)", "=NH"}
DIPOLES = {"-NO2", "-CN"}
CARBONYLS = {"-COOH (acid)", "-COO- (ester)", "O=CH- (aldehyde)", ">C=O (non-ring)", ">C=O (ring)"}


class Refused(Exception):
    """A structure the method does not read or has no group for, with the reason."""


class Atom:
    def __init__(self, element, aromatic=False, hydrogens=None, charge=0):
        self.element, self.aromatic, self.hydrogens, self.charge = element, aromatic, hydrogens, charge
        self.bonds = []  # (index of the other atom, order); an aromatic bond has order 1.5
        self.ring = False
        self.closing = 0  # how many of its bonds close a ring
        self.group = None  # the group's name
        self.first = None  # the index of the group's first atom, which tells two groups of one name apart


def parse(smiles):
    """The atoms of a SMILES string with their bonds, hydrogens and ring flags."""
    atoms, stack, previous, pending, rings = [], [], None, None, {}
    i = 0

    def bond(a, b, order):
        if a == b or any(other == b for other, _ in atoms[a].bonds):
            raise Refused("two atoms are bonded twice, or one to itself")
        if order is None:
            order = 1.5 if atoms[a].aromatic and atoms[b].aromatic else 1
        atoms[a].bonds.append((b, order))
        atoms[b].bonds.append((a, order))

    def add(atom):
        nonlocal previous, pending
        if len(atoms) == LARGEST:
            raise Refused(f"more than {LARGEST} atoms: a group method has nothing to say of a molecule that large")
        atoms.append(atom)
        if previous is not None:
            bond(previous, len(atoms) - 1, pending)
        previous, pending = len(atoms) - 1, None

    while i < len(smiles):
        ch = smiles[i]
        if ch == "[":
            end = smiles.find("]", i)
            if end < 0:
                raise Refused("a bracket is left open")
            body = smiles[i + 1:end]
            if body[:1].isdigit():
                raise Refused("isotopes are not read")
            element = body[:2] if body[:2] == "Cl" else body[:1]
            j = len(element)
            aromatic = element.islower()
            element = element.upper() if aromatic else element
            if element == "H" or element not in VALENCE:
                raise Refused(f"[{body}] is not read: the elements are C, H, O, N and Cl, and a hydrogen is written on its atom, as [nH]")
            while j < len(body) and body[j] == "@":
                j += 1
            hydrogens = 0
            if j < len(body) and body[j] == "H":
                hydrogens, j = 1, j + 1
                if j < len(body) and body[j].isdigit():
                    hydrogens, j = int(body[j]), j + 1
            charge = 0
            while j < len(body) and body[j] in "+-":
                charge += 1 if body[j] == "+" else -1
                j += 1
            if j != len(body):
                raise Refused(f"[{body}] is not read")
            add(Atom(element, aromatic, hydrogens, charge))
            i = end + 1
        elif smiles.startswith("Cl", i):
            add(Atom("Cl"))
            i += 2
        elif ch in "CNO":
            add(Atom(ch))
            i += 1
        elif ch in "cno":
            add(Atom(ch.upper(), aromatic=True))
            i += 1
        elif ch in "-=#:/\\":
            pending = {"-": 1, "=": 2, "#": 3, ":": 1.5, "/": None, "\\": None}[ch]
            i += 1
        elif ch == "(":
            stack.append(previous)
            i += 1
        elif ch == ")":
            if not stack:
                raise Refused("a branch closes that was never opened")
            previous = stack.pop()
            i += 1
        elif ch.isdigit() or ch == "%":
            label, i = (smiles[i + 1:i + 3], i + 3) if ch == "%" else (ch, i + 1)
            if previous is None:
                raise Refused("a ring number comes before any atom")
            if label in rings:
                other, order = rings.pop(label)
                bond(other, previous, pending if pending is not None else order)
            else:
                rings[label] = (previous, pending)
            pending = None
        elif ch == ".":
            raise Refused("a dot joins separate molecules: make a mixture of them instead")
        else:
            raise Refused(f"'{ch}' is not read: the elements are C, H, O, N and Cl")
    if rings or stack:
        raise Refused("a ring or a branch is left open")
    if pending is not None:
        raise Refused("a bond at the end leads nowhere")
    if not atoms:
        raise Refused("no atoms")
    # A nitro group written with charges, [N+](=O)[O-], becomes N(=O)=O.
    for index, atom in enumerate(atoms):
        if atom.element == "N" and atom.charge == 1:
            for k, (other, order) in enumerate(atom.bonds):
                if atoms[other].element == "O" and atoms[other].charge == -1 and order == 1:
                    back = [n for n, (a, _) in enumerate(atoms[other].bonds) if a == index][0]
                    atom.bonds[k], atoms[other].bonds[back] = (other, 2), (index, 2)
                    atom.charge = atoms[other].charge = 0
                    break
    if any(atom.charge for atom in atoms):
        raise Refused("charged atoms are not read, except a nitro group written [N+](=O)[O-]")
    for atom in atoms:
        total = sum(2 if order == 2 else 3 if order == 3 else 1 for _, order in atom.bonds)
        holds = VALENCE[atom.element]
        if atom.hydrogens is not None:  # a bracket said them: with its bonds they must fill the atom, an aromatic one but for one
            if total + atom.hydrogens not in ([holds[0] - 1, holds[0]] if atom.aromatic else holds):
                raise Refused("an atom in brackets has bonds missing or to spare: radicals and ions are not read")
        elif atom.aromatic:
            if total > holds[0] or len(atom.bonds) > (3 if atom.element == "C" else holds[0]):
                raise Refused(f"{atom.element} has more bonds than it can hold")
            atom.hydrogens = max(0, holds[0] - total - 1)
        else:
            fits = [v for v in holds if v >= total]
            if not fits:
                raise Refused(f"{atom.element} has more bonds than it can hold")
            atom.hydrogens = fits[0] - total

    def reached(start, without):
        seen, queue = {start}, [start]
        while queue:
            node = queue.pop()
            for other, _ in atoms[node].bonds:
                if {node, other} != without and other not in seen:
                    seen.add(other)
                    queue.append(other)
        return seen

    if len(reached(0, set())) != len(atoms):
        raise Refused("the structure is in separate pieces")
    closing = set()
    for a, atom in enumerate(atoms):
        for b, _ in atom.bonds:
            if a < b and b in reached(a, {a, b}):  # still joined without the bond: it closes a ring
                atoms[a].ring = atoms[b].ring = True
                atoms[a].closing += 1
                atoms[b].closing += 1
                closing.add((a, b))
    perceive(atoms, closing)
    return atoms


def perceive(atoms, closing):
    """Marks as aromatic the rings written with single and double bonds: a ring of six whose every atom has a double bond in a ring (or is
    written aromatic), and a ring of five with four such atoms and one oxygen or nitrogen to give its pair."""
    def in_ring(a, b):
        return (min(a, b), max(a, b)) in closing

    def joined(i):
        return atoms[i].aromatic or any(order == 2 and in_ring(i, other) for other, order in atoms[i].bonds)

    def gives(i):
        return atoms[i].element in ("O", "N")

    found = set()

    def walk(path):
        last = path[-1]
        for other, _ in atoms[last].bonds:
            if other == path[0] and len(path) in (5, 6):
                lone = [i for i in path if not joined(i)]
                if (len(path) == 6 and not lone) or (len(path) == 5 and len(lone) == 1 and gives(lone[0])):
                    found.update(path)
            elif other not in path and len(path) < 6:
                walk(path + [other])

    for start, atom in enumerate(atoms):
        if atom.ring:
            walk([start])
    for index in found:
        atoms[index].aromatic = True


def formula(atoms):
    counts = {}
    for atom in atoms:
        counts[atom.element] = counts.get(atom.element, 0) + 1
        if atom.hydrogens:
            counts["H"] = counts.get("H", 0) + atom.hydrogens
    return counts


def molar_mass(counts):
    """g/mol."""
    return sum(MASS[e] * n for e, n in counts.items())


def groups(atoms):
    """Each atom into one of Joback's groups: ({group: count}, the bonds outside the groups' thermochemistry)."""
    found = {}

    def take(name, *members):
        for m in members:
            atoms[m].group, atoms[m].first = name, members[0]
        found[name] = found.get(name, 0) + 1

    def free(index, element, order):
        return [o for o, k in atoms[index].bonds if atoms[o].element == element and k == order and atoms[o].group is None]

    def heavy(index):
        return len(atoms[index].bonds)

    def side(atom):
        return "ring" if atom.ring else "non-ring"

    for i, atom in enumerate(atoms):  # nitro
        if atom.element == "N":
            oxygens = free(i, "O", 2)
            if len(oxygens) == 2:
                take("-NO2", i, *oxygens)
    for i, atom in enumerate(atoms):  # nitrile
        if atom.element == "C" and atom.group is None:
            nitrogens = [n for n in free(i, "N", 3) if heavy(n) == 1]
            if nitrogens:
                if heavy(i) != 2 or atom.hydrogens:
                    raise Refused("hydrogen cyanide has no group")
                take("-CN", i, nitrogens[0])
    for i, atom in enumerate(atoms):  # acid, ester
        if atom.element != "C" or atom.group is not None or atom.hydrogens:
            continue
        doubled = free(i, "O", 2)
        if not doubled:
            continue
        hydroxyls = [o for o in free(i, "O", 1) if heavy(o) == 1]
        bridges = [o for o in free(i, "O", 1) if not atoms[o].ring]  # reached only when none of them is a hydroxyl
        if hydroxyls:
            take("-COOH (acid)", i, doubled[0], hydroxyls[0])
        elif bridges:
            take("-COO- (ester)", i, doubled[0], bridges[0])
    for i, atom in enumerate(atoms):  # aldehyde, ketone
        if atom.element != "C" or atom.group is not None:
            continue
        doubled = free(i, "O", 2)
        if len(doubled) > 1:
            raise Refused("carbon dioxide and its like have no group")
        if len(doubled) == 1:
            if free(i, "O", 1):
                raise Refused("formic acid, formates and ring esters have no group")
            if atom.hydrogens == 1:
                take("O=CH- (aldehyde)", i, doubled[0])
            elif atom.hydrogens == 0:
                take(f">C=O ({side(atom)})", i, doubled[0])
            else:
                raise Refused("formaldehyde has no group")
    for i, atom in enumerate(atoms):  # the oxygens left
        if atom.element != "O" or atom.group is not None:
            continue
        if any(order == 2 for _, order in atom.bonds):
            take("=O (other than above)", i)
        elif atom.hydrogens == 1 and heavy(i) == 1:
            other = atoms[atom.bonds[0][0]]
            take("-OH (phenol)" if other.aromatic else "-OH (alcohol)", i)
        elif atom.hydrogens == 0 and heavy(i) == 2:
            take(f"-O- ({side(atom)})", i)
        else:
            raise Refused("an oxygen here fits no group (water is in the table)")
    for i, atom in enumerate(atoms):  # nitrogens
        if atom.element != "N" or atom.group is not None:
            continue
        orders = [order for _, order in atom.bonds]
        if atom.aromatic:
            if not atom.hydrogens and heavy(i) != 2:
                raise Refused("a nitrogen with three bonds in a ring has no group")
            take(">NH (ring)" if atom.hydrogens else "-N= (ring)", i)
        elif 3 in orders:
            raise Refused("a triple bond to nitrogen outside a nitrile has no group")
        elif 2 in orders:
            if atom.hydrogens == 1 and heavy(i) == 1:
                take("=NH", i)
            elif atom.hydrogens == 0 and heavy(i) == 2:
                take(f"-N= ({side(atom)})", i)
            else:
                raise Refused("a nitrogen with a double bond here fits no group")
        elif atom.hydrogens == 2 and heavy(i) == 1:
            take("-NH2", i)
        elif atom.hydrogens == 1 and heavy(i) == 2:
            take(f">NH ({side(atom)})", i)
        elif atom.hydrogens == 0 and heavy(i) == 3:
            if atom.ring:
                raise Refused("a nitrogen with three bonds in a ring has no group")
            take(">N- (non-ring)", i)
        else:
            raise Refused("a nitrogen here fits no group (ammonia is in the table)")
    for i, atom in enumerate(atoms):  # chlorine
        if atom.element == "Cl":
            take("-Cl", i)
    for i, atom in enumerate(atoms):  # carbons
        if atom.element != "C" or atom.group is not None:
            continue
        orders, h = [order for _, order in atom.bonds], atom.hydrogens
        name = None
        if atom.aromatic:
            name = ["=C (ring)", "=CH- (ring)"][h] if h < 2 else None
        elif 3 in orders:
            if atom.ring:
                raise Refused("a triple bond in a ring has no group")
            name = ["≡C-", "≡CH"][h] if h < 2 else None
        elif orders.count(2) == 2:
            if atom.ring:
                raise Refused("a carbon with two double bonds in a ring has no group")
            name = "=C="
        elif 2 in orders:
            names = ["=C", "=CH-"] if atom.ring else ["=C", "=CH-", "=CH2"]
            name = f"{names[h]} ({'ring' if atom.ring else 'chain'})" if h < len(names) else None
        else:
            names = [">C", ">CH-", "-CH2-"] if atom.ring else [">C", ">CH-", "-CH2-", "-CH3"]
            name = f"{names[h]} ({'ring' if atom.ring else 'chain'})" if h < len(names) else None
        if name is None:
            raise Refused("a carbon here fits no group (methane is in the table)")
        take(name, i)
    uncovered = []
    for a, atom in enumerate(atoms):
        for b, _ in atom.bonds:
            if a < b and atom.element != "C" and atoms[b].element != "C" and atom.first != atoms[b].first:
                uncovered.append(f"{atom.element}-{atoms[b].element}")
        if atom.element == "C" and atom.group in CARBONYLS and any(atoms[b].element == "N" for b, _ in atom.bonds):
            uncovered.append("N-C=O")
    return found, uncovered


def wide(atoms, counts):
    """Whether the heat of formation is of the wide class: a ring atom that is not aromatic, two rings sharing an atom, fewer than three
    carbons, or a carbon carrying two groups with atoms that are not carbon."""
    saturated = any(a.ring and not a.aromatic for a in atoms)
    fused = any(a.closing >= 3 for a in atoms)

    def hetero_groups(a):
        return {atoms[b].first for b, _ in a.bonds if atoms[b].element != "C"}

    crowded = any(a.element == "C" and len(hetero_groups(a)) >= 2 for a in atoms)
    return saturated or fused or crowded or counts.get("C", 0) < 3


def table(path):
    """Joback's table as {group: its 15 numbers, None where it has none}."""
    return {row["name"]: row["values"] for row in json.load(open(path, encoding="utf-8"))["groups"]}


def sums(found, joback):
    total = {}
    for column, name in enumerate(COLUMNS):
        values = [(count, joback[group][column]) for group, count in found.items()]
        total[name] = None if any(v is None for _, v in values) else sum(count * v for count, v in values)
    return total


def stein_brown(tb):
    """Stein and Brown's correction of a boiling point summed from groups, K."""
    return tb - 94.84 + 0.5577 * tb - 0.0007705 * tb * tb if tb <= 700 else tb + 282.7 - 0.5209 * tb


def acentric(tb, tc, pc):
    """Lee and Kesler's, from the boiling point, the critical temperature (K) and pressure (Pa)."""
    theta, p = tb / tc, pc / 101325
    top = -math.log(p) - 5.92714 + 6.09648 / theta + 1.28862 * math.log(theta) - 0.169347 * theta ** 6
    return top / (15.2518 - 15.6875 / theta - 13.4721 * math.log(theta) + 0.43577 * theta ** 6)


def dadgostar_shaw(t, alpha):
    """Liquid heat capacity, J/(g K), from alpha, moles of atoms per gram."""
    a11, a12, a21, a22, a31, a32 = -0.3416, 2.2671, 0.1064, -0.3874, -9.8231e-5, 4.182e-4
    return 24.5 * (a11 * alpha + a12 * alpha ** 2) + (a21 * alpha + a22 * alpha ** 2) * t + (a31 * alpha + a32 * alpha ** 2) * t * t


def lastovka_shaw(t, alpha):
    """Heat capacity of the ideal gas, J/(g K), from alpha: the form for all but cyclic aliphatics."""
    term = 1.25 + (0.58 - 1.25) / (1 + math.exp((alpha - 0.17338003) / 0.014))

    def einstein(theta):
        x = math.exp(-theta / t)
        return (theta / t) ** 2 * x / (1 - x) ** 2

    return (term + (0.73917383 + 8.88308889 * alpha) * einstein(1188.28051 + 1813.04613 * alpha)
            + (0.0483019 + 4.35656721 * alpha) * einstein(2897.01927 + 5987.80407 * alpha))


def boie(counts):
    """Higher heating value, MJ/kg, from the mass shares of the elements."""
    m = molar_mass(counts)
    w = {e: MASS[e] * n / m for e, n in counts.items()}
    return 34.73 * w.get("C", 0) + 115.1 * w.get("H", 0) + 2.9 * w.get("N", 0) - 10.8 * w.get("O", 0)


def read(smiles, joback, boiling=None):
    """The structure with its group sums and Joback's own estimates, SI: the raw material of `substance` and of the alternatives
    `measure.py` compares. `boiling` is a typed boiling point, K."""
    atoms = parse(smiles)
    counts = formula(atoms)
    if "C" not in counts:
        raise Refused("the group method is for compounds of carbon")
    found, uncovered = groups(atoms)
    s = sums(found, joback)
    n = sum(counts.values())
    summed = 198.2 + s["tb"]
    e = {"atoms": atoms, "formula": counts, "groups": found, "uncovered": uncovered, "molarMass": molar_mass(counts), "count": n,
         "summedBoiling": summed, "boiling": boiling or stein_brown(summed), "typedBoiling": boiling is not None}
    missing = [name for name in ("tc", "pc", "vc") if s[name] is None]
    if missing:
        lacking = sorted(g for g in found if any(joback[g][COLUMNS.index(name)] is None for name in missing))
        raise Refused(f"the table has no critical constants for {', '.join(lacking)}")
    ratio = 0.584 + 0.965 * s["tc"] - s["tc"] ** 2  # the boiling point over the critical temperature: 0.82 at most, and under 0 for a huge sum
    if ratio <= 0:
        raise Refused("the group sums leave no critical point above the boiling point: the molecule is past what the method holds for")
    e["tc"] = e["boiling"] / ratio
    e["pc"] = (0.113 + 0.0032 * n - s["pc"]) ** -2 * 1e5
    e["vc"] = (17.5 + s["vc"]) * 1e-6
    if not uncovered and s["hf"] is not None and s["gf"] is not None:
        e["hf"], e["gf"] = (68.29 + s["hf"]) * 1e3, (53.88 + s["gf"]) * 1e3
    if all(s[k] is not None for k in "abcd"):
        e["cp"] = [s["a"] - 37.93, s["b"] + 0.210, s["c"] - 3.91e-4, s["d"] + 2.06e-7]
    if s["hvap"] is not None:
        e["hvapBoiling"] = (15.30 + s["hvap"]) * 1e3
    if s["hfus"] is not None:
        e["hfus"] = (-0.88 + s["hfus"]) * 1e3
    if s["tm"] is not None:
        e["melting"] = 122.5 + s["tm"]
    if s["eta_a"] is not None and s["eta_b"] is not None:
        e["eta"] = [s["eta_a"] - 597.82, s["eta_b"] - 11.202]
    return e


KNEE, TOP = 1200.0, 6000.0


def gas_fit(e):
    """The gas's heat capacity as NASA writes it, cp/R = a1 + a2 T + a3 T2 + a4 T3 + a5 T4, in two ranges: Joback's cubic from 200 K to the
    knee, then a cubic that leads it from its value there to the classical limit, (3N - 2) R, reached at the top. With a heat of formation
    and an entropy the sixth and seventh coefficients follow, the upper range's by keeping enthalpy and entropy whole at the knee."""
    low = [x / R for x in e["cp"]] + [0.0]
    limit = 3 * e["count"] - 2
    at_knee = low[0] + KNEE * (low[1] + KNEE * (low[2] + KNEE * low[3]))
    gap, span = max(limit - at_knee, 0.0), TOP - KNEE
    top = limit if gap > 0 else at_knee
    high = [top - gap * TOP ** 3 / span ** 3, 3 * gap * TOP ** 2 / span ** 3, -3 * gap * TOP / span ** 3, gap / span ** 3, 0.0]
    return low, high


def gas_heat_capacity(e, t):
    """J/(mol K)."""
    a = gas_fit(e)[0 if t <= KNEE else 1]
    return R * (a[0] + t * (a[1] + t * (a[2] + t * (a[3] + t * a[4]))))


def nasa(e, formation, entropy):
    """The seven coefficients of each range, given the heat of formation, J/mol, and the entropy, J/(mol K), at 298.15 K."""
    def enthalpy(a, t):  # h/R less a6
        return t * (a[0] + t * (a[1] / 2 + t * (a[2] / 3 + t * (a[3] / 4 + t * a[4] / 5))))

    def entropy_of(a, t):  # s/R less a7
        return a[0] * math.log(t) + t * (a[1] + t * (a[2] / 2 + t * (a[3] / 3 + t * a[4] / 4)))

    low, high = gas_fit(e)
    low = low + [formation / R - enthalpy(low, 298.15), entropy / R - entropy_of(low, 298.15)]
    high = high + [low[5] + enthalpy(low, KNEE) - enthalpy(high, KNEE), low[6] + entropy_of(low, KNEE) - entropy_of(high, KNEE)]
    return {"ranges": [200.0, KNEE, TOP], "coefficients": [low, high]}


def substance(smiles, joback, boiling=None):
    """What the note estimates for a structure: {property: [value, spread, unit]} beside its formula, groups and molar mass (kg/mol)."""
    e = read(smiles, joback, boiling)
    atoms, counts, found = e["atoms"], e["formula"], e["groups"]
    tb, tc, pc, vc, grams = e["boiling"], e["tc"], e["pc"], e["vc"], e["molarMass"]
    out = {"formula": counts, "groups": found, "molarMass": grams / 1e3, "uncovered": e["uncovered"], "wide": wide(atoms, counts)}
    out["boiling"] = [tb, 0.0 if e["typedBoiling"] else 15.0, "K"]
    out["criticalTemperature"] = [tc, 13.0 if e["typedBoiling"] else 30.0, "K"]
    out["criticalPressure"] = [pc, 0.06 * pc, "Pa"]
    out["criticalVolume"] = [vc, 0.03 * vc, "m3/mol"]
    if "hf" in e:
        out["formationEnthalpy"] = [e["hf"], 35e3 if wide(atoms, counts) else 10e3, "J/mol, gas, 298.15 K"]
        out["entropy"] = [(e["hf"] - e["gf"]) / 298.15 + sum(ELEMENT_ENTROPY[k] * n for k, n in counts.items()), 15.0, "J/(mol K), gas, 298.15 K"]
    if "cp" in e:
        out["heatCapacityGas"] = [gas_heat_capacity(e, 298.15), 0.03 * gas_heat_capacity(e, 298.15), "J/(mol K) at 298.15 K"]
        if "hf" in e:
            out["gasFit"] = nasa(e, e["hf"], out["entropy"][0])
    if tb < 298.15:
        return out
    if "hvapBoiling" in e:
        heat = e["hvapBoiling"] * ((1 - 298.15 / tc) / (1 - tb / tc)) ** 0.38
        out["evaporationHeat"] = [heat, 0.08 * heat, "J/mol at 298.15 K"]
    zc = pc * vc / (R * tc)
    volume = 0.285 * (vc * 1e6) ** 1.048 * 1e-6 * zc ** ((1 - 293.15 / tc) ** (2 / 7) - (1 - tb / tc) ** (2 / 7))
    density = grams / 1e3 / volume
    out["density"] = [density, (0.15 if len(atoms) > 12 else 0.05) * density, "kg/m3 at 293.15 K"]
    if "cp" in e:
        tr, omega = 298.15 / tc, acentric(tb, tc, pc)
        rowlinson = gas_heat_capacity(e, 298.15) + R * (1.586 + 0.49 / (1 - tr) + omega * (4.2775 + 6.3 * (1 - tr) ** (1 / 3) / tr + 0.4355 / (1 - tr)))
        if DONORS & set(found):
            shaw = dadgostar_shaw(298.15, e["count"] / grams) * grams
            middle = (rowlinson + shaw) / 2
            out["heatCapacityLiquid"] = [middle, max(abs(rowlinson - shaw) / 2, 0.10 * middle), "J/(mol K) at 298.15 K"]
        else:
            out["heatCapacityLiquid"] = [rowlinson, (0.15 if DIPOLES & set(found) else 0.05) * rowlinson, "J/(mol K) at 298.15 K"]
    hydroxyls = found.get("-OH (alcohol)", 0) + found.get("-OH (phenol)", 0) + found.get("-COOH (acid)", 0)
    if "eta" in e and hydroxyls < 2:
        viscosity = grams * math.exp(e["eta"][0] / 298.15 + e["eta"][1])
        out["viscosity"] = [viscosity, 0.25 * viscosity, "Pa s at 298.15 K"]
    conductivity = 1.1053 / math.sqrt(grams) * (3 + 20 * (1 - 298.15 / tc) ** (2 / 3)) / (3 + 20 * (1 - tb / tc) ** (2 / 3))
    out["conductivity"] = [conductivity, 0.15 * conductivity, "W/(m K) at 298.15 K"]
    return out


# ---- A formula alone (the note, §6) ------------------------------------------------------------------------------------------------

WATER_EVAPORATION = 43.99e3  # J/mol at 25 °C, as CrucibleChem's table has water
MIDDLE = 500.0  # where the two quartics of a formula's heat capacity meet, K


def read_formula(text):
    """The atoms of a formula written as text, "C19H36O2", "CH1.9O0.02" or "CH3OH": an element may come more than once."""
    counts, i = {}, 0
    text = text.replace(" ", "")
    while i < len(text):
        element = text[i:i + 2] if text[i:i + 2] == "Cl" else text[i:i + 1]
        if element not in MASS:
            raise Refused(f"'{text[i]}' is not read in a formula: the elements are C, H, O, N and Cl")
        i += len(element)
        j = i
        while j < len(text) and (text[j].isdigit() or text[j] == "."):
            j += 1
        try:
            number = float(text[i:j]) if j > i else 1.0
        except ValueError:
            raise Refused(f"'{text[i:j]}' is no number of atoms")
        if number <= 0:
            raise Refused("a number of atoms must be above 0")
        counts[element] = counts.get(element, 0) + number
        i = j
    if "C" not in counts:
        raise Refused("the estimates from a formula are for compounds of carbon")
    return counts


def chebyshev_fit(function, low, high):
    """The quartic through `function` at the five Chebyshev points of low to high, as coefficients of 1, T, T2, T3, T4: Newton's divided
    differences in x = (T - middle) / half, then the powers of x opened into those of T."""
    middle, half = (low + high) / 2, (high - low) / 2
    xs = [math.cos((2 * k + 1) * math.pi / 10) for k in range(5)]
    table = [function(middle + half * x) for x in xs]
    for level in range(1, 5):
        for k in range(4, level - 1, -1):
            table[k] = (table[k] - table[k - 1]) / (xs[k] - xs[k - level])
    in_x = [0.0] * 5  # the polynomial in x, lowest power first, by Horner's rule on Newton's form
    for k in range(4, -1, -1):
        shifted = [0.0] + in_x[:4]
        in_x = [shifted[n] - xs[k] * in_x[n] for n in range(5)]
        in_x[0] += table[k]
    out = [0.0] * 5  # x = (T - middle) / half opened by the binomial
    for n, c in enumerate(in_x):
        for m in range(n + 1):
            out[m] += c * math.comb(n, m) * (-middle) ** (n - m) / half ** n
    return out


def formula_alone(text, liquid=None, heating=None):
    """What a formula alone gives: {property: [value, spread, unit]}. `liquid` is (density kg/m3, heat of evaporation J/kg) for a liquid,
    None for a gas; `heating` a typed lower heating value, J/kg, of the substance as it stands."""
    counts = read_formula(text)
    grams = molar_mass(counts)
    n = sum(counts.values())
    alpha = n / grams
    out = {"atoms": counts, "molarMass": grams / 1e3}
    share = MASS["O"] * counts.get("O", 0) / grams
    if heating is not None:
        out["lowerHeatingValue"] = [heating, 0.0, "J/kg, typed"]
    elif counts.get("N") and counts.get("O"):
        raise Refused("a formula with both nitrogen and oxygen may be a nitro compound, which the heating-value rule misses by a third: type its heating value")
    elif counts.get("Cl"):
        raise Refused("the heating-value rule has no term for chlorine: type the heating value")
    else:
        higher = boie(counts) * 1e6
        lower = higher - WATER_EVAPORATION * counts.get("H", 0) / 2 / (grams / 1e3)
        out["lowerHeatingValue"] = [lower, (0.10 if share >= 0.45 else 0.03) * higher, "J/kg"]
    plain = set(counts) <= {"C", "H"}
    # Two quartics follow the correlation within a thousandth; one misses by up to 5 %.
    cold = chebyshev_fit(lambda t: lastovka_shaw(t, alpha) * grams / R, 200.0, MIDDLE)
    warm = chebyshev_fit(lambda t: lastovka_shaw(t, alpha) * grams / R, MIDDLE, KNEE)
    at_knee = warm[0] + KNEE * (warm[1] + KNEE * (warm[2] + KNEE * (warm[3] + KNEE * warm[4])))
    limit = 3 * n - 2
    gap, span = max(limit - at_knee, 0.0), TOP - KNEE
    top = limit if gap > 0 else at_knee
    high = [top - gap * TOP ** 3 / span ** 3, 3 * gap * TOP ** 2 / span ** 3, -3 * gap * TOP / span ** 3, gap / span ** 3, 0.0]
    def heat(t):
        a = cold if t <= MIDDLE else warm if t <= KNEE else high
        return R * (a[0] + t * (a[1] + t * (a[2] + t * (a[3] + t * a[4]))))
    out["heatCapacityGas"] = [heat(298.15), (0.05 if plain else 0.15) * heat(298.15), "J/(mol K) at 298.15 K"]
    out["gasHeatCapacityAt"] = {str(t): heat(t) for t in (200, 300, 700, 1200, 2000, 3500)}
    if liquid is not None:
        density, evaporation = liquid
        out["density"] = [density, 0.0, "kg/m3, typed"]
        out["evaporationHeat"] = [evaporation * grams / 1e3, 0.0, "J/mol, typed"]
        liquid_heat = dadgostar_shaw(298.15, alpha) * grams
        out["heatCapacityLiquid"] = [liquid_heat, (0.10 if plain else 0.25) * liquid_heat, "J/(mol K) at 298.15 K"]
    return out
