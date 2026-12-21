// Every register and immediate operation, on pairs of operands from memory.
#include "gpu_kernel.h"

#define RR(op) __asm__ volatile(#op " %0, %1, %2" : "=r"(r) : "r"(a), "r"(b)); *out++ = r;
#define RI(op, imm) __asm__ volatile(#op " %0, %1, " #imm : "=r"(r) : "r"(a)); *out++ = r;

void kernel(const uint32_t *arg) {
  uint32_t pairs = arg[0], r;
  uint32_t step = gpu_count();
  // gen_data.py makes `pairs` a multiple of 16, so every lane does as many rounds.
  for (uint32_t i = gpu_id(); i < pairs; i += step) {
    uint32_t a = arg[1 + 2 * i], b = arg[2 + 2 * i];
    uint32_t *out = (uint32_t *)0xc000 + 24 * i;
    RR(add) RR(sub) RR(sll) RR(slt) RR(sltu) RR(xor) RR(srl) RR(sra) RR(or) RR(and)
    RR(mul) RR(mulh) RR(mulhsu) RR(mulhu)
    RI(addi, -1234) RI(slti, 77) RI(sltiu, -5) RI(xori, 0x2a5) RI(ori, 0x10f)
    RI(andi, -16) RI(slli, 7) RI(srli, 9) RI(srai, 13) RI(addi, 2047)
  }
}
