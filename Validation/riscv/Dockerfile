# The GNU toolchain for RISC-V that Ubuntu packages, to build the official riscv-tests for Crucible's machines.
FROM ubuntu:24.04
RUN apt-get update && apt-get install -y --no-install-recommends gcc-riscv64-unknown-elf binutils-riscv64-unknown-elf && rm -rf /var/lib/apt/lists/*
