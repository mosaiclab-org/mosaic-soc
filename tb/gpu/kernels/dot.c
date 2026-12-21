// Integer dot product, one partial sum per lane. The performance baseline.
#include "gpu_kernel.h"

void kernel(const uint32_t *arg) {
  uint32_t n = arg[0], step = gpu_count(), sum = 0;
  const uint32_t *a = arg + 1, *b = a + n;
  for (uint32_t i = gpu_id(); i < n; i += step) sum += a[i] * b[i];
  ((volatile uint32_t *)0xc000)[gpu_id()] = sum;
}
