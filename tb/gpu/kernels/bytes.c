// Byte and halfword loads and stores, signed and unsigned, at every offset.
#include "gpu_kernel.h"

void kernel(const uint32_t *arg) {
  uint32_t n = arg[0], step = gpu_count();
  for (uint32_t i = gpu_id(); i < n; i += step) {
    const volatile uint8_t *in = (const volatile uint8_t *)(arg + 1 + i);
    volatile uint32_t *out = (volatile uint32_t *)0xc000 + 8 * i;
    int32_t s = 0;
    uint32_t u = 0;
    for (int b = 0; b < 4; b++) {
      s = s * 5 + (int8_t)in[b];
      u = u * 5 + in[b];
    }
    const volatile int16_t *h = (const volatile int16_t *)in;
    out[0] = s;
    out[1] = u;
    out[2] = h[0] * 7 + h[1];
    out[3] = (uint16_t)h[0] * 7 + (uint16_t)h[1];
    volatile uint8_t *ob = (volatile uint8_t *)(out + 4);
    volatile uint16_t *oh = (volatile uint16_t *)(out + 5);
    out[4] = out[5] = 0xffffffff;
    ob[i & 3] = u;
    oh[i & 1] = s;
    out[6] = i;
    out[7] = 0;
  }
}
