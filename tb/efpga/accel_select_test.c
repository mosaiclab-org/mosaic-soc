// Copyright 2026 MOSAIC-SoC contributors
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
//
// SKELETON, NOT WIRED INTO ANY RUN CASE. It compiles against accel.h but no
// sweep step builds it, nothing has run it, and the calls below are
// placeholders. What it is for: measure, with the cycle counter, (1) what the
// load of a library stream costs, (2) what N calls cost in software and on the
// fabric, so that the estimates of configs/efpga/accel/library.yaml and the
// MOSAIC_ACCEL_CYCLES_PER_WORD of accel.h can be replaced with numbers
// (docs/efpga-acceleration.md, "Next steps"). To wire it: build the library
// streams, pack them with pack_flash.py --accel, generate accel_library.h with
// util/mosaic_gen/accel_library.py, and add a step to the sweep as
// efpga_swap does for swap_test.c (EFPGA_TEST=tb/efpga/accel_select_test.c).
// Returns 0, or the number of the check that failed. The measured cycles go to
// the three globals below, for a waveform or a debugger to read.

#include <stdint.h>

#include "accel.h"

#define WORKLOAD 1u  // `alu` of configs/efpga/accel/library.yaml: alu_regs.v
#define CALLS 100u

volatile uint32_t accel_load_cycles;  // one load of the stream, mcycle before to after
volatile uint32_t accel_sw_cycles;    // CALLS calls in software
volatile uint32_t accel_hw_cycles;    // CALLS calls on the fabric

static inline uint32_t cycles(void) {
    uint32_t value;
    __asm__ volatile("csrr %0, mcycle" : "=r"(value));  // rdcycle, from machine mode
    return value;
}

// One call in software: the same work as alu_regs, A + B and A < B.
static uint32_t sw_call(uint32_t a, uint32_t b) { return (a + b) ^ (a < b); }

// One call on the fabric: write A and B, read the two results.
static uint32_t hw_call(uint32_t a, uint32_t b) {
    volatile uint32_t *const win = (volatile uint32_t *)(uintptr_t)MOSAIC_EFPGA_WINDOW_BASE;
    win[0] = a;
    win[1] = b;
    return win[0] ^ win[1];
}

uint32_t efpga_test(void) {
    uint32_t status, sink = 0u, start;

    // Too few calls must not load; the fabric must stay as it was.
    if (mosaic_accel_select(0u, WORKLOAD, 1u, &status) != MOSAIC_ACCEL_NOT_WORTH) return 1;

    // The load, measured. expected_calls is large so that the estimate allows it.
    start = cycles();
    if (mosaic_accel_select(0u, WORKLOAD, 1u << 20, &status) != MOSAIC_ACCEL_LOADED) return 2;
    accel_load_cycles = cycles() - start;
    mosaic_accel_record_load(WORKLOAD, accel_load_cycles);  // the next decision uses it

    start = cycles();
    for (uint32_t call = 0; call < CALLS; ++call) sink += hw_call(call, 7u);
    accel_hw_cycles = cycles() - start;

    start = cycles();
    for (uint32_t call = 0; call < CALLS; ++call) sink += sw_call(call, 7u);
    accel_sw_cycles = cycles() - start;
    (void)sink;

    // Its design is in the fabric now: no second load.
    if (mosaic_accel_select(0u, WORKLOAD, 1u << 20, &status) != MOSAIC_ACCEL_RESIDENT) return 3;
    return 0;
}
