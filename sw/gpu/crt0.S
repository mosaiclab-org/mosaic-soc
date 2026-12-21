# Copyright 2026 MOSAIC-SoC contributors
# SPDX-License-Identifier: Apache-2.0
#
# A kernel starts in warp 0, lane 0. Start the other warps and every lane, give
# each lane 256 bytes of stack, call kernel(arg), and end the warp.
    .section .text.start
    .globl _start
_start:
    csrr  t0, 0xfc1
    la    t1, 1f
    .insn r 0x0b, 1, 0, x0, t0, t1      # wspawn: warps 1.. at 1f
1:  li    t0, -1
    .insn r 0x0b, 0, 0, x0, t0, x0      # tmc: every lane
    csrr  t0, 0xcc1
    csrr  t1, 0xfc0
    mul   t0, t0, t1
    csrr  t1, 0xcc0
    add   t0, t0, t1
    slli  t0, t0, 8
    la    sp, _stack_top
    sub   sp, sp, t0
    csrr  a0, 0x340
    call  kernel
    .insn r 0x0b, 0, 0, x0, x0, x0      # tmc 0: this warp has ended
