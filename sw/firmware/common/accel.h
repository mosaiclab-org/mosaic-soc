// Copyright 2026 MOSAIC-SoC Contributors
// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1

// The accelerator library at run time (docs/efpga-acceleration.md): firmware
// picks which stream of the flash to load into a fabric, and only when the
// calls it expects save more cycles than the load costs. Header-only, like
// efpga.h, whose driver it uses. NOT YET RUN: it compiles, and no simulation
// has loaded a stream through it.
//
// The streams are the kind-4 entries of the deployment table
// (util/mosaic_gen/pack_flash.py --accel): destination = the workload id,
// payload = the design's unload words, then its load words. cold_boot.c skips
// them. The table has no room for the cycles or the tag, so a companion
// table, accel_library.h, written next to the streams by
// util/mosaic_gen/accel_library.py, has a row per workload:
//   {workload, tag, unload_words, sw_cycles, hw_cycles}
// The cycles are ESTIMATES while MOSAIC_ACCEL_CYCLES_ARE_ESTIMATES is 1.

#ifndef MOSAIC_ACCEL_H_
#define MOSAIC_ACCEL_H_

#include <stdint.h>

#include <mosaic_deployment.h>
#include <mosaic_memory_map.h>

#include "efpga.h"
#include "accel_library.h"  // MOSAIC_ACCEL_LIBRARY_ROWS, MOSAIC_ACCEL_CYCLES_ARE_ESTIMATES

#define MOSAIC_ACCEL_ENTRY_LIBRARY 4u  // KIND_EFPGA_LIBRARY of pack_flash.py
#define MOSAIC_ACCEL_ENTRY_UNLOAD 2u   // KIND_EFPGA_UNLOAD: the unload of the boot design

// Cycles to move one word of a stream from flash to BITSTREAM: an ESTIMATE
// (util/mosaic_gen/accel_breakeven.py has the same number) until
// tb/efpga/accel_select_test.c measures it; mosaic_accel_record_load keeps a
// measured cost per workload and replaces this.
#ifndef MOSAIC_ACCEL_CYCLES_PER_WORD
#define MOSAIC_ACCEL_CYCLES_PER_WORD 40u
#endif

typedef enum {
    MOSAIC_ACCEL_RESIDENT = 0,  // its design was in the fabric already: nothing loaded
    MOSAIC_ACCEL_LOADED = 1,    // loaded and connected
    MOSAIC_ACCEL_NOT_WORTH = 2, // the expected calls do not repay the load: stay in software
    MOSAIC_ACCEL_UNKNOWN = 3,   // no such workload in the library, or no stream in the table
    MOSAIC_ACCEL_STUCK = 4,     // another design is in the fabric and its unload is not in flash
    MOSAIC_ACCEL_FAILED = 5,    // the loader refused a stream: STATUS is in *status
} mosaic_accel_status_t;

typedef struct {
    uint32_t workload, tag, unload_words, sw_cycles, hw_cycles;
} mosaic_accel_info_t;

typedef struct {
    uint32_t kind, destination, size, flash_offset, crc32;
} mosaic_accel_entry_t;

static const mosaic_accel_info_t mosaic_accel_library[] = {MOSAIC_ACCEL_LIBRARY_ROWS};
#define MOSAIC_ACCEL_COUNT (sizeof(mosaic_accel_library) / sizeof(mosaic_accel_library[0]))

// Cycles one load took, measured by the caller, per row of the library; 0:
// not measured.
static uint32_t mosaic_accel_measured[MOSAIC_ACCEL_COUNT];

static inline const mosaic_accel_info_t *mosaic_accel_info(uint32_t workload) {
    for (uint32_t row = 0; row < MOSAIC_ACCEL_COUNT; ++row) {
        if (mosaic_accel_library[row].workload == workload) return &mosaic_accel_library[row];
    }
    return 0;
}

// The deployment table's entries (cold_boot.c checks the header; this reads).
static inline uint32_t mosaic_accel_entry_count(void) {
    return ((const volatile uint32_t *)(uintptr_t)MOSAIC_FLASH_BASE)[3];
}

static inline mosaic_accel_entry_t mosaic_accel_entry(uint32_t index) {
    const volatile uint32_t *word = (const volatile uint32_t *)(uintptr_t)
        (MOSAIC_FLASH_BASE + 8u * sizeof(uint32_t) + index * sizeof(mosaic_accel_entry_t));
    const mosaic_accel_entry_t entry = {word[0], word[1], word[2], word[3], word[4]};
    return entry;
}

// The kind-4 entry of `workload`: its payload (unload words, then the stream)
// and the payload's size in words; 0 if the table has none.
static inline const volatile uint32_t *mosaic_accel_stream(uint32_t workload, uint32_t *words) {
    for (uint32_t index = 0; index < mosaic_accel_entry_count(); ++index) {
        const mosaic_accel_entry_t entry = mosaic_accel_entry(index);
        if (entry.kind == MOSAIC_ACCEL_ENTRY_LIBRARY && entry.destination == workload &&
            (entry.flash_offset & 3u) == 0u && entry.flash_offset < MOSAIC_FLASH_SIZE &&
            entry.size <= MOSAIC_FLASH_SIZE - entry.flash_offset) {
            *words = entry.size >> 2;
            return (const volatile uint32_t *)(uintptr_t)(MOSAIC_FLASH_BASE + entry.flash_offset);
        }
    }
    return 0;
}

// The unload of the design with `tag` in the fabric: the one a library row
// names, or else the boot design's (a kind-2 entry of this fabric, whose
// second word is the tag). Sets *words; returns 0 if flash has none.
static inline const volatile uint32_t *mosaic_accel_unload_of(uint32_t fabric, uint32_t tag,
                                                              uint32_t *words) {
    for (uint32_t row = 0; row < MOSAIC_ACCEL_COUNT; ++row) {
        uint32_t payload;
        const volatile uint32_t *stream = mosaic_accel_stream(mosaic_accel_library[row].workload, &payload);
        if (mosaic_accel_library[row].tag == tag && stream != 0 &&
            mosaic_accel_library[row].unload_words <= payload) {
            *words = mosaic_accel_library[row].unload_words;
            return stream;
        }
    }
    const uint32_t registers = MOSAIC_EFPGA_BASE + fabric * MOSAIC_EFPGA_STRIDE;
    for (uint32_t index = 0; index < mosaic_accel_entry_count(); ++index) {
        const mosaic_accel_entry_t entry = mosaic_accel_entry(index);
        if (entry.kind != MOSAIC_ACCEL_ENTRY_UNLOAD || entry.destination != registers ||
            (entry.flash_offset & 3u) != 0u || entry.size < 8u ||
            entry.flash_offset >= MOSAIC_FLASH_SIZE || entry.size > MOSAIC_FLASH_SIZE - entry.flash_offset) {
            continue;
        }
        const volatile uint32_t *stream = (const volatile uint32_t *)(uintptr_t)
            (MOSAIC_FLASH_BASE + entry.flash_offset);
        if ((stream[1] & 0xFFFFu) == tag) {
            *words = entry.size >> 2;
            return stream;
        }
    }
    return 0;
}

// Cycles the load of `workload` costs now: a measured one if recorded, else
// the words of its stream (and of the unload of the design it replaces) at
// MOSAIC_ACCEL_CYCLES_PER_WORD.
static inline uint32_t mosaic_accel_load_cycles(uint32_t fabric, uint32_t workload) {
    uint32_t payload = 0u, words = 0u;
    const mosaic_accel_info_t *info = mosaic_accel_info(workload);
    if (info == 0 || mosaic_accel_stream(workload, &payload) == 0) return 0u;
    const uint32_t row = (uint32_t)(info - mosaic_accel_library);
    if (mosaic_accel_measured[row] != 0u) return mosaic_accel_measured[row];
    words = payload - mosaic_accel_library[row].unload_words;  // the stream, not its unload
    const uint32_t tag = *mosaic_efpga_reg_at(fabric, MOSAIC_EFPGA_TAG);
    uint32_t unload = 0u;
    if (tag != 0u && tag != mosaic_accel_library[row].tag) {
        (void)mosaic_accel_unload_of(fabric, tag, &unload);
    }
    return (words + unload) * MOSAIC_ACCEL_CYCLES_PER_WORD;
}

// Keeps what a load of `workload` took (mcycle before and after, see
// tb/efpga/accel_select_test.c): the next decision uses it, not the estimate.
static inline void mosaic_accel_record_load(uint32_t workload, uint32_t cycles) {
    const mosaic_accel_info_t *info = mosaic_accel_info(workload);
    if (info != 0) mosaic_accel_measured[info - mosaic_accel_library] = cycles;
}

// Puts the accelerator of `workload` in fabric `fabric`, if it pays:
//   - its design already in the fabric (TAG): RESIDENT, whatever the calls;
//   - expected_calls * (sw_cycles - hw_cycles) <= the load's cycles, or the
//     fabric no faster: NOT_WORTH, nothing is touched;
//   - another design in the fabric is first removed by its own unload (a
//     fabric refuses the unload of any other design, docs/efpga.md), from the
//     library or the boot design's; if flash has none, STUCK;
//   - then the stream is loaded and connected: LOADED, or FAILED with the
//     loader's STATUS in *status (may be 0). The library must have been built
//     for this fabric's preset: the loader refuses a stream whose columns the
//     fabric does not have, and cannot tell a smaller fabric's otherwise.
// Streams are 32-bit words in flash and the library cycles are per call.
static inline mosaic_accel_status_t mosaic_accel_select(uint32_t fabric, uint32_t workload,
                                                        uint32_t expected_calls, uint32_t *status) {
    uint32_t payload = 0u, ignored;
    if (status == 0) status = &ignored;
    *status = 0u;
    const mosaic_accel_info_t *info = mosaic_accel_info(workload);
    const volatile uint32_t *stream = mosaic_accel_stream(workload, &payload);
    if (info == 0 || stream == 0 || fabric >= MOSAIC_EFPGA_COUNT || payload <= info->unload_words) {
        return MOSAIC_ACCEL_UNKNOWN;
    }
    const uint32_t tag = *mosaic_efpga_reg_at(fabric, MOSAIC_EFPGA_TAG);
    // TAG 0 is an empty fabric, never a resident design, even if a tag hashed to 0.
    if (tag != 0u && tag == info->tag) return MOSAIC_ACCEL_RESIDENT;
    if (info->sw_cycles <= info->hw_cycles ||
        (uint64_t)expected_calls * (info->sw_cycles - info->hw_cycles) <=
            (uint64_t)mosaic_accel_load_cycles(fabric, workload)) {
        return MOSAIC_ACCEL_NOT_WORTH;
    }
    if (tag != 0u) {
        uint32_t words = 0u;
        const volatile uint32_t *unload = mosaic_accel_unload_of(fabric, tag, &words);
        if (unload == 0) return MOSAIC_ACCEL_STUCK;
        *status = mosaic_efpga_load_at(fabric, unload, words);
        if (!MOSAIC_EFPGA_EMPTY(*status)) return MOSAIC_ACCEL_FAILED;
    }
    *status = mosaic_efpga_load_at(fabric, stream + info->unload_words, payload - info->unload_words);
    if (!MOSAIC_EFPGA_LOADED(*status)) return MOSAIC_ACCEL_FAILED;
    mosaic_efpga_connect_at(fabric);
    return MOSAIC_ACCEL_LOADED;
}

#endif  // MOSAIC_ACCEL_H_
