# Crucible

Personal engineering sandbox for macOS: airflow and fluids, engines, vehicles, rockets, chemistry, structures and electronics, with an assistant that edits any parameter from plain language.

- Plan: [PLAN.md](PLAN.md)
- Research: [docs/research/2026-11-04-prior-art.md](docs/research/2026-11-04-prior-art.md)

```
scripts/check                           # build, test, CLI smoke check
scripts/bundle                          # builds .build/Crucible.app
swift run crucible new demo.crucible    # a starter project
open -a .build/Crucible.app demo.crucible
```

Opening the app without a file shows the system Open panel; use New Document there.
