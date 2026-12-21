// Copyright 2026 MOSAIC-SoC contributors
// SPDX-License-Identifier: Apache-2.0
//
// Kernels for mosaic_gpu in plain C, with GCC. `kernel` runs once in every lane
// of every warp (sw/gpu/crt0.S), so it finds its share of the work from gpu_id()
// and gpu_count().
//
// GCC does not know that lanes can disagree. A condition that may differ between
// lanes must go through GPU_IF or GPU_WHILE; a plain `if` or loop on it stops the
// kernel with fault 3. The instructions are Vortex's, so Vortex's compiler, which
// inserts them itself, is the other way to build kernels.
//
// The core has no divider: keep `/` and `%` to constant powers of two. To share
// n items, n a multiple of gpu_count():
//   for (uint32_t i = gpu_id(); i < n; i += gpu_count()) ...
#ifndef MOSAIC_GPU_KERNEL_H
#define MOSAIC_GPU_KERNEL_H

#include <stdint.h>

#define GPU_CSR(num)                                        \
  ({                                                        \
    uint32_t v_;                                            \
    __asm__ volatile("csrr %0, " #num : "=r"(v_));          \
    v_;                                                     \
  })

static inline uint32_t gpu_arg(void)     { return GPU_CSR(0x340); }
static inline uint32_t gpu_lane(void)    { return GPU_CSR(0xcc0); }
static inline uint32_t gpu_warp(void)    { return GPU_CSR(0xcc1); }
static inline uint32_t gpu_active(void)  { return GPU_CSR(0xcc4); }
static inline uint32_t gpu_lanes(void)   { return GPU_CSR(0xfc0); }
static inline uint32_t gpu_warps(void)   { return GPU_CSR(0xfc1); }
static inline uint32_t gpu_id(void)      { return gpu_warp() * gpu_lanes() + gpu_lane(); }
static inline uint32_t gpu_count(void)   { return gpu_warps() * gpu_lanes(); }

// Wait until `count` warps have reached barrier `id` (0 to 3).
static inline void gpu_barrier(uint32_t id, uint32_t count) {
  __asm__ volatile(".insn r 0x0b, 4, 0, x0, %0, %1" ::"r"(id), "r"(count) : "memory");
}

// The condition is an output of the asm too: GCC then cannot use what it knew
// about it to move the branch in front of the split.
static inline uint32_t gpu_split(uint32_t *cond) {
  uint32_t level, c = *cond;
  __asm__ volatile(".insn r 0x0b, 2, 0, %0, %1, x0" : "=&r"(level), "+r"(c)::"memory");
  *cond = c;
  return level;
}
static inline void gpu_join(uint32_t level) {
  __asm__ volatile(".insn r 0x0b, 3, 0, x0, %0, x0" ::"r"(level) : "memory");
}
static inline uint32_t gpu_pred(uint32_t cond, uint32_t mask) {
  __asm__ volatile(".insn r 0x0b, 5, 0, x0, %0, %1" : "+r"(cond) : "r"(mask) : "memory");
  return cond;
}

// GPU_IF(c, { then }, { else });  no return, break or goto out of a block.
#define GPU_IF(c, then_, else_)                             \
  do {                                                      \
    uint32_t cond_ = !!(c);                                 \
    uint32_t level_ = gpu_split(&cond_);                    \
    if (cond_) then_ else else_                             \
    gpu_join(level_);                                       \
  } while (0)

// GPU_WHILE(c, { body });  each lane leaves when its own condition is 0.
#define GPU_WHILE(c, body_)                                 \
  do {                                                      \
    uint32_t mask_ = gpu_active();                          \
    while (gpu_pred(!!(c), mask_)) body_                    \
  } while (0)

#endif
