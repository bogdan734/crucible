// Crucible's environment for the official riscv-tests: a machine with no privileged state, its memory from address 0. A test
// starts at 0 and ends with ecall, gp telling how it went: 1 when it passed, else the number of the case that failed, doubled,
// plus one. The official environments set up traps and report through tohost, which Crucible's machines have no use for.
#ifndef CRUCIBLE_RISCV_TEST_H
#define CRUCIBLE_RISCV_TEST_H

#define TESTNUM gp

#define RVTEST_RV64U .macro init; .endm
#define RVTEST_RV32U .macro init; .endm

#define RVTEST_CODE_BEGIN .section .text.init; .align 6; .globl _start; _start: init;
#define RVTEST_CODE_END unimp

#define RVTEST_PASS fence; li TESTNUM, 1; ecall
#define RVTEST_FAIL fence; 1: beqz TESTNUM, 1b; sll TESTNUM, TESTNUM, 1; or TESTNUM, TESTNUM, 1; ecall

#define EXTRA_DATA
#define RVTEST_DATA_BEGIN EXTRA_DATA .align 4; .global begin_signature; begin_signature:
#define RVTEST_DATA_END .align 4; .global end_signature; end_signature:

#endif
