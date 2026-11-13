# Validation

`refs/` holds reference data for the physics checks, one JSON file per source. Every file names its source,
says whether the numbers come from the primary publication or a copy, and gives the date they were checked.

`crucible validate --suite quick|full|perf` runs the cases against these files (S1 onwards).

`openrocket/OpenRocketRuler.java` writes `refs/openrocket.json`: OpenRocket 22.02 (its jar in `vendor/openrocket/`, not kept in git) run on
the same rockets as a second program to measure against. Build and run it from the repository's root:

    javac -cp vendor/openrocket/OpenRocket-22.02.jar -d /tmp/ruler Validation/openrocket/OpenRocketRuler.java
    java -Djava.awt.headless=true -cp vendor/openrocket/OpenRocket-22.02.jar:/tmp/ruler OpenRocketRuler \
        Sources/CrucibleRocket/RocketMotorCatalog.swift Validation/refs/openrocket.json
