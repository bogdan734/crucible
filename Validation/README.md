# Validation

`refs/` holds reference data for the physics checks, one JSON file per source. Every file names its source,
says whether the numbers come from the primary publication or a copy, and gives the date they were checked.

`crucible validate --suite quick|full|perf` runs the cases against these files (S1 onwards).

`openrocket/OpenRocketRuler.java` writes `refs/openrocket.json`: OpenRocket 22.02 (its jar in `vendor/openrocket/`, not kept in git) run on
the same rockets as a second program to measure against. Build and run it from the repository's root:

    javac -cp vendor/openrocket/OpenRocket-22.02.jar -d /tmp/ruler Validation/openrocket/OpenRocketRuler.java
    java -Djava.awt.headless=true -cp vendor/openrocket/OpenRocket-22.02.jar:/tmp/ruler OpenRocketRuler \
        Sources/CrucibleRocket/RocketMotorCatalog.swift Validation/refs/openrocket.json

`chem/` holds the prototype of chemistry's stages 2 and 3 (`docs/research/2026-11-13-chem-own-substance-material-note.md`), a second
program written before the Swift code. From the repository's root:

    python3 -I Validation/chem/measure.py Validation/refs --alternatives
    python3 -I Validation/chem/composite_proto.py Validation/refs/composite.json

The first prints the estimates' errors against `refs/chem_reference_set.json` (measured values, NIST and Wikipedia) and writes
`refs/chem_estimates.json`; the second writes `refs/composite.json`. Both files are what the Swift port must reproduce, not measurements.
