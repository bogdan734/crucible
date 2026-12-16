<p align="center">
  <img src="docs/images/icon.png" width="128" alt="Crucible icon">
</p>

<h1 align="center">Crucible</h1>

<p align="center">
  <b>An engineering sandbox for the Mac.</b><br>
  Draw a part, load it, heat it, blow air at it, drive it, burn something —<br>
  and tell an assistant what to change in plain words.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-26-000000?logo=apple&logoColor=white" alt="macOS 26">
  <img src="https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white" alt="Swift 6.2">
  <img src="https://img.shields.io/badge/GPU-Metal-5E5CE6" alt="Metal">
  <img src="https://img.shields.io/badge/CAD-FreeCAD%201.1-418FDE" alt="FreeCAD 1.1">
  <img src="https://img.shields.io/badge/CFD-LBM%20%2B%20OpenFOAM-2EA44F" alt="LBM and OpenFOAM">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow" alt="MIT licence"></a>
</p>

<p align="center">
  <a href="README.ru.md">Русский</a> ·
  <a href="#quick-start">Quick start</a> ·
  <a href="#checked-against-references">Checked against references</a> ·
  <a href="#the-assistant">Assistant</a>
</p>

![The Crucible window: model tree, 3D view with a view cube and standard views, the steps of a CAD part](docs/images/window.png)

> The app's interface is in Russian. The assistant takes commands in Russian, Ukrainian and English.

## Feels like a CAD program

If you have used Fusion 360, Inventor or SolidWorks, the view does what your hands expect.

| To… | Mouse or trackpad | Keys |
|---|---|---|
| Rotate | left drag, or two fingers on the trackpad | |
| Pan | middle or right drag, ⇧ + two fingers | |
| Zoom | wheel, pinch | |
| Show all | double-click the middle button | ⌘0 |
| Front, back, left, right, top, bottom, isometric | the cube icons over the view, or the view cube | ⌘1 … ⌘7 |
| Move a part | drag its arrows | |
| Find any parameter | | ⌘K |
| Ask the assistant | | ⌘J |

The middle button follows your habit: the menu **Виды → Средняя кнопка мыши** picks *Fusion 360 / Inventor / AutoCAD* (it pans, ⇧ turns) or *SolidWorks* (it turns, ⌃ pans).

Also there: a view cube with faces, edges and corners; a model tree that opens to whatever you pick; a status bar with the selection, the mouse hints and the units; parameters that take formulas (`body.length / 2 + 5 mm`); a ruler, a section plane, an exploded view; undo for everything, the assistant's changes included.

## What is inside

<table>
<tr>
<td width="50%" valign="top">
<h3>CAD and drawings</h3>
<p>Parametric features built by FreeCAD: sketches, pads, pockets, revolves, lofts, sweeps, holes, fillets, shells, patterns; standard parts from bolts to gears and bearings. STEP and STL in and out, sheet metal unfolded, a check for 3D printing, drawing sheets with dimensions.</p>
<p><img src="docs/images/drawing.png" alt="A drawing sheet of an L bracket: three views and an isometric one, dimensions, a title block"></p>
</td>
<td width="50%" valign="top">
<h3>Structures and heat</h3>
<p>Stress and deflection solved by CalculiX and drawn on the part, from no stress to the yield strength; large deflections, contact and impact; steady heat conduction with heat sources.</p>
<p><img src="docs/images/stress.png" alt="Von Mises stress on a loaded plate with two holes, with a red peak at the hole nearer the support"></p>
</td>
</tr>
<tr>
<td width="50%" valign="top">
<h3>The world around the project</h3>
<p>Real terrain from Copernicus DEM, the Sun at your date and hour, the weather, roads from OpenStreetMap, and the globe from orbit.</p>
<p><img src="docs/images/world.png" alt="The Chablais Alps in the morning, rendered from elevation data"></p>
</td>
<td width="50%" valign="top">
<h3>An assistant that edits the model</h3>
<p>Plain words become tool calls; every change is shown and can be undone. This conversation is real: <code>qwen2.5:3b</code> running on the Mac through Ollama.</p>
<p><img src="docs/images/chat.png" width="360" alt="The chat: set the block's height to 300 mm, then the flow speed to 120 km/h"></p>
</td>
</tr>
</table>

| Area | What you can do |
|---|---|
| **Flow** | A live wind tunnel on the GPU (lattice Boltzmann, Metal) while you edit the shape; OpenFOAM for numbers to trust: external aerodynamics, pipes, free surface, power-law fluids, jets, heat between fluid and solid, shocks and nozzles |
| **Vehicles** | Drive a 14 degree-of-freedom car (keyboard or gamepad) with telemetry; Nürburgring lap times; braking, skidpad and hill tests in Project Chrono |
| **Engines** | Crank-angle cycle simulation, torque curves, and the engine's sound |
| **Rockets and drones** | Motors and trajectories with wind, supersonic wave drag; multicopter and wing endurance and missions |
| **Chemistry** | Equilibrium, ignition delay, flame speed (GRI-Mech 3.0); estimates for substances and composites |
| **Electronics** | From logic gates to an 8-bit CPU and a pipelined RV32I core with caches; a systolic array; analog circuits (MNA); chip temperature |

## Checked against references

Numbers from the project's own validation runs. Details and dates are in [PLAN.md](PLAN.md) (in Russian); the reference data and their sources are in [Validation/refs](Validation/refs).

| Check | Difference | Against |
|---|---|---|
| NACA 0012 drag at 0° (OpenFOAM) | −0.9 % | Ladson, 1988 |
| NACA 0012 lift at 10° and 15° (OpenFOAM) | +1.6 %, +0.5 % (drag at 15°: +19 %) | Ladson, 1988 |
| Ahmed body drag, 25° and 35° slant (OpenFOAM) | +6.9 %, **+13.3 %** (35° misses the 10 % gate) | Ahmed, 1984 |
| Ignition delay of CH₄/air, 1200–1600 K, 1 and 10 atm | within 0.01 % | Cantera |
| Laminar flame speed of CH₄/air | within 0.4 % | Cantera |
| Sphere pressed into a plate: force for a given approach, contact radius | +2.5 %, +4.0 % | Hertz theory |
| Pipelined RV32I core | 42 of 42 `rv32ui` tests | riscv-tests |
| Nordschleife lap of a BMW 335i | +4.7 % | sport auto, 2006 |
| Flight time of a 3DR IRIS+ | +7.6 % | its manual |

**Read the live tunnel as a preview, not a measurement.** On separated flows its lattice Boltzmann levels give two to three times the drag of the references. Use OpenFOAM for numbers.

## Quick start

You need a Mac with macOS 26 and Xcode 26 (Swift 6.2). It is developed and measured on an M3 Max.

```bash
git clone https://github.com/bogdan734/crucible.git && cd crucible
```

```bash
scripts/bundle && open .build/Crucible.app
```

The app opens with the system Open panel; choose **New Document**. Or from a terminal:

```bash
swift run crucible new demo.crucible && open -a .build/Crucible.app demo.crucible
```

Some features need other programs. Each is optional; without one, the rest works.

| Program | Unlocks | Where Crucible looks |
|---|---|---|
| [FreeCAD](https://www.freecad.org/downloads.php) 1.1 | CAD parts, drawings, STEP, stress and heat | `vendor/FreeCAD.app`, then `/Applications/FreeCAD.app` |
| [OpenFOAM v2606 for macOS](https://github.com/gerlero/openfoam-app) | the reference-grade flow | `vendor/openfoam/`, then `/Applications` |
| Project Chrono 10 and Eigen | multibody vehicle tests | build with `scripts/build-chrono && scripts/build-vehicle` |
| Copernicus DEM GLO-30 tiles | terrain in the world view | the folder set in Settings → Мир |
| [Ollama](https://ollama.com/download) | a free assistant on your Mac | `localhost:11434` |

`CRUCIBLE_VENDOR` points at another `vendor` folder.

## The assistant

The chat in the right-hand panel (⌘J) works with any of these. Nothing is paid unless you choose a paid one.

| Who answers | Cost | What you need |
|---|---|---|
| `ollama` | free, on your Mac | [Ollama](https://ollama.com/download) and a model that takes tools, e.g. `ollama pull qwen2.5:3b` |
| `openrouter`, `gemini`, `groq`, `mistral`, `cerebras`, `github`, `nvidia`, `sambanova`, `huggingface` | free tiers, with each service's limits | your own key from the service |
| `custom` | yours | any OpenAI-compatible API (LM Studio, vLLM, a company gateway) |
| `claude`, `hybrid` | paid (Anthropic) | `ANTHROPIC_API_KEY` |

Each person keeps their own settings in a `.env` file, which git ignores:

```bash
cp .env.example .env
```

Or use **Settings → Помощник → «Открыть файл .env»**. A choice made in Settings wins over `CRUCIBLE_PROVIDER`; with nothing chosen, the chat takes Claude if `ANTHROPIC_API_KEY` is set, else the first free service whose key is there.

```bash
swift run crucible services
```

```bash
swift run crucible models openrouter
```

Small local models are weak at this: in the project's own test of 64 commands, models of 2–4 GB got 12–45 % right. For real work use a large hosted model. How it was measured, and what was not: [docs/free-models.md](docs/free-models.md).

The chat sends your messages and the project's tree to the service you choose. Keys are read from `.env` or the keychain only and are never written into projects or logs.

## How it is built

```mermaid
flowchart LR
  App[CrucibleApp<br>SwiftUI] --> UI[CrucibleUI<br>views, Metal viewport]
  CLI[crucible<br>command line] --> Assistant
  UI --> Assistant[CrucibleAssistant<br>chat and tools]
  Assistant --> Physics[Flow · CAD · Engine · Rocket<br>Vehicle · Chem · Circuit · World]
  UI --> Geometry[CrucibleGeometry<br>distance fields, meshes]
  Physics --> Core[CrucibleCore<br>units, model graph, commands]
  Geometry --> Core
```

The model stores SI only. Every change, by a click or by the assistant, is one command, so undo and history cover everything.

```bash
scripts/check
```

builds, runs the tests and the command-line checks; it takes about ten minutes. One commit per task, and a test for every behaviour.

## Licence

The code is under the [MIT licence](LICENSE). Data keeps its sources' terms: the road extracts in `Validation/refs` are OpenStreetMap data (ODbL), and the reference and mechanism files name where they come from ([third-party notices](THIRD_PARTY_NOTICES.md)). The programs Crucible runs (FreeCAD, CalculiX, OpenFOAM, Chrono) have their own licences and are not part of this repository.

## Data and thanks

Crucible stands on [FreeCAD](https://www.freecad.org) and [CalculiX](https://www.calculix.de), [OpenFOAM](https://www.openfoam.com), [Project Chrono](https://projectchrono.org), [Eigen](https://eigen.tuxfamily.org), [GRI-Mech 3.0](http://combustion.berkeley.edu/gri-mech/), [Cantera](https://cantera.org) (as a reference), [riscv-tests](https://github.com/riscv-software-src/riscv-tests), [Yosys](https://yosyshq.net/yosys/) and [OpenROAD](https://theopenroadproject.org).

Road data © [OpenStreetMap](https://www.openstreetmap.org/copyright) contributors (ODbL). Terrain pictures contain Copernicus DEM data: © DLR e.V. 2010–2014 and © Airbus Defence and Space GmbH 2014–2018, provided under COPERNICUS by the European Union and ESA; all rights reserved.

<sub>The pictures are drawn off screen by the app's own views and renderers: <a href="Tests/CrucibleUITests/ReadmeShotsTests.swift">ReadmeShotsTests</a>.</sub>
