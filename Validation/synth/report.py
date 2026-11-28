"""What scripts/synthesize found: the simulation's last output, and for each design its cells, area, top clock, power and the
equivalence check of its routed netlist. Fails when the simulation does not end on 42, halted, or a design's flow did not finish."""
import json
import pathlib
import re
import sys

folder = pathlib.Path(sys.argv[1])
vcd = (folder / "sim.vcd").read_text()
names = {code: name for code, name in ((m.group(1), m.group(2)) for m in re.finditer(r"\$var\s+\w+\s+\d+\s+(\S+)\s+(\S+)", vcd))}
last, when, time = {}, {}, 0
for line in vcd.splitlines():
    if line.startswith("#"):
        time = int(line[1:])
        continue
    found = re.match(r"^b([01xz]+)\s+(\S+)$", line) or re.match(r"^([01xz])(\S+)$", line)
    if found and names.get(found.group(2)) in ("out", "halted"):
        name = names[found.group(2)]
        if last.get(name) != found.group(1):
            when[name] = time
        last[name] = found.group(1)
output = int(last.get("out", "x").replace("x", "0").replace("z", "0"), 2) if last.get("out") else None
print(f"simulation: out {output} from clock {when.get('out', 0) // 10}, halted {last.get('halted')}")
ok = output == 42 and last.get("halted") == "1" and when.get("out") == 560
for design in ("eightbit", "eightbit_core"):
    report = folder / f"flow/logs/sky130hd/{design}/base/6_report.json"
    lec = folder / f"flow/logs/sky130hd/{design}/base/6_final_lec_check.log"
    stat = folder / f"flow/reports/sky130hd/{design}/base/synth_stat.txt"
    if not report.exists():
        print(f"{design}: the flow did not finish")
        ok = False
        continue
    metrics = json.loads(report.read_text())
    cells = re.search(r"^\s+(\d+)\s+\S+\s+\d+\s+\S+\s+cells$", stat.read_text(), re.M)
    same = "Circuits are IDENTICAL" in lec.read_text() if lec.exists() else False
    print(
        f"{design}: {cells.group(1) if cells else '?'} cells after synthesis, {metrics['finish__design__instance__count__class:sequential_cell']} flip-flops,"
        f" {metrics['finish__design__instance__area__stdcell']:.0f} um2 of cells on {metrics['finish__design__die__area']:.0f} um2 of die,"
        f" top clock {metrics['finish__timing__fmax'] / 1e6:.1f} MHz, {metrics['finish__power__total'] * 1e3:.3f} mW at 100 MHz,"
        f" routed netlist {'the same logic' if same else 'NOT checked equal'}")
    ok = ok and same
sys.exit(0 if ok else 1)
