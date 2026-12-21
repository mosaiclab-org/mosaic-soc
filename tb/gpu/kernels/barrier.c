// Each warp writes, waits for all the others, then reads its neighbour's value.
#include "gpu_kernel.h"

void kernel(const uint32_t *arg) {
  uint32_t rounds = arg[0], me = gpu_id(), count = gpu_count();
  volatile uint32_t *box = (volatile uint32_t *)0xb000;
  uint32_t sum = arg[1] + me;
  for (uint32_t r = 0; r < rounds; r++) {
    // Uneven work, so that the warps arrive at different times.
    for (volatile uint32_t d = 0; d < 5 * ((gpu_warp() + r) & 3); d++) {}
    box[me] = sum;
    gpu_barrier(r & 3, gpu_warps());
    uint32_t got = box[(me + gpu_lanes()) % 16 & (count - 1)];
    gpu_barrier((r + 1) & 3, gpu_warps());
    sum = sum * 3 + got;
  }
  ((volatile uint32_t *)0xc000)[me] = sum;
}
