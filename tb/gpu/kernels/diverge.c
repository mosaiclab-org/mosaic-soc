// Nested divergence, and loops that each lane leaves at its own time.
#include "gpu_kernel.h"

void kernel(const uint32_t *arg) {
  uint32_t n = arg[0], step = gpu_count();
  volatile uint32_t *out = (volatile uint32_t *)0xc000;
  for (uint32_t i = gpu_id(); i < n; i += step) {
    uint32_t x = arg[1 + i], steps = 0, kind = 0;
    GPU_IF(x & 1, {
      GPU_IF(x & 2, {
        GPU_IF(x & 4, { kind = 7; }, { kind = 3; });
      }, { kind = 1; });
      kind += 100;
    }, {
      GPU_IF(x & 8, { kind = 8; }, { });
      kind += 200;
    });
    GPU_WHILE(x != 1, {                                   // Collatz
      GPU_IF(x & 1, { x = 3 * x + 1; }, { x >>= 1; });
      steps++;
    });
    out[2 * i] = kind;
    out[2 * i + 1] = steps;
  }
}
