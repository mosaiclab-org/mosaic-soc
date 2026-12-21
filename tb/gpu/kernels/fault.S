# One program per fault: -DCASE=n. Each must stop with that cause, and none may
# reach the store at `bad`.
    .section .text.start
    .globl _start
_start:
#if CASE == 11                          /* division is not implemented */
    div   t0, t0, t1
#elif CASE == 12                        /* a CSR write */
    csrw  0x340, t0
#elif CASE == 2                         /* a misaligned word */
    li    t0, 0xc002
    sw    t0, 0(t0)
#elif CASE == 3                         /* lanes disagree without a split */
    li    t0, -1
    .insn r 0x0b, 0, 0, x0, t0, x0
    csrr  t1, 0xcc0
    beqz  t1, bad
#elif CASE == 4                         /* a barrier nobody else reaches */
    li    t0, 1
    li    t1, 9
    .insn r 0x0b, 4, 0, x0, t0, t1
#elif CASE == 14                        /* barrier 4 does not exist */
    li    t0, 4
    .insn r 0x0b, 4, 0, x0, t0, x0
#elif CASE == 5                         /* spawn onto a live warp */
    li    t0, 2
    la    t1, 1f
    .insn r 0x0b, 1, 0, x0, t0, t1
1:  .insn r 0x0b, 1, 0, x0, t0, t1
    j     1b
#elif CASE == 6                         /* a join without a split */
    li    t0, 1
    .insn r 0x0b, 3, 0, x0, t0, x0
#elif CASE == 0                         /* never ends: the host stops it */
1:  j     1b
#endif
bad:
    li    t0, 0xc000
    li    t1, 0x0bad0bad
    sw    t1, 0(t0)
    .insn r 0x0b, 0, 0, x0, x0, x0
