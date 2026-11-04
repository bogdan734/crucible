# Validation

`refs/` holds reference data for the physics checks, one JSON file per source. Every file names its source,
says whether the numbers come from the primary publication or a copy, and gives the date they were checked.

`crucible validate --suite quick|full|perf` runs the cases against these files (S1 onwards).
