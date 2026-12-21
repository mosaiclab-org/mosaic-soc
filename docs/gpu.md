# GPU core

`mosaic_gpu` is a small integer SIMT core: groups of lanes (warps) that run the
same instruction on different data. It is a foundation. It works alone in
simulation, it has been synthesised but not laid out, and **the generator cannot
place it in an SoC yet**: there is no `soc.gpu` key.

| Fact | Value |
|---|---|
| Sizes | 1, 2 or 4 warps of 1, 2 or 4 lanes |
| Instructions | RV32I, Zmmul (multiply, no divide), CSR reads, and six of Vortex's control instructions |
| Pipeline | one instruction in flight in the whole core |
| Memory | one OBI master for instructions and data, one lane at a time; no cache, no scratchpad |
| Control | an OBI register port and one interrupt |

## Why not Vortex

[Vortex](https://github.com/vortexgpgpu/vortex) is the best open GPU to build
on, and too large for this chip. Its smallest configuration tried here (2 warps
of 2 threads, integer only, no data cache) takes 2.18 mm² of IHP sg13g2 cells,
with its memories not counted. `mosaic_gpu` with 2 warps of 2 lanes takes
0.58 mm², registers included. The two are not equals: Vortex is pipelined and
has caches. Both numbers are synthesis results at the typical corner.

`mosaic_gpu` keeps Vortex's encodings for TMC, WSPAWN, SPLIT, JOIN, BAR and
PRED, and its CSR numbers, so that Vortex's compiler can be tried later. No
Vortex-compiled program has been run on it. Known differences:

- barrier numbers are 0 to 3, and any other number is a fault;
- WSPAWN onto a warp that is still running is a fault;
- there is no divide, no atomic, no floating point and no trap.

## Blocks

| File in `hw/gpu/` | Contents | Share of 0.58 mm² at 2x2 |
|---|---|---|
| `gpu_regfile.sv` | 32 registers per lane per warp, in flip-flops | 0.39 mm² |
| `gpu_lane.sv` | one lane's arithmetic, with a 33-bit multiplier | 0.08 mm² each |
| `gpu_divergence.sv` | the split and join stack | 0.006 mm² |
| `gpu_warp_sched.sv` | warp state, round-robin choice, barriers | 0.007 mm² |
| `mosaic_gpu.sv` | decoding, bus master, registers, faults | 0.05 mm² |

The parts add up to 0.61 mm², because they were measured without optimising
across block borders.

The register file is the first thing to replace. The core never reads and
writes it in the same cycle, and `gpu_regfile` already has an SRAM's read
timing. IHP's 64 x 32 two-port macro is 0.053 mm² by its LEF, and one per lane
would do at 2x2. That would bring the core to about 0.30 mm². This is an
estimate: the macro has not been tried.

## Registers

| Offset | Name | Meaning |
|---|---|---|
| 0x00 | CTRL | write 1: start. Write 2: stop |
| 0x04 | STATUS | bit 0 busy, bit 1 done, bit 2 fault, bits 7:4 cause. Write 1 to bit 1 or 2 to clear |
| 0x08 | PC | address of the kernel |
| 0x0C | ARG | the kernel's argument, usually a pointer |
| 0x10 | CYCLES | cycles of the last kernel |
| 0x14 | INSTRS | instructions retired |
| 0x18 | LANES | active lanes summed over those instructions |
| 0x1C | CONFIG | bits 7:0 warps, bits 15:8 lanes |
| 0x20 | FAULTPC | address of the instruction that faulted |

`LANES / (INSTRS x lanes)` is the share of the lanes that did work.

A fault stops the whole core. Causes: 1 unknown instruction, 2 misaligned
address, 3 lanes disagree on a branch without a split, 4 barrier (bad number,
or every warp waiting), 5 spawn onto a running warp, 6 split and join do not
nest.

## Writing a kernel

`sw/gpu/gpu_kernel.h` lets GCC build kernels. `kernel` runs once in every lane:

```c
#include "gpu_kernel.h"

void kernel(const uint32_t *arg) {
  uint32_t n = arg[0];                       // a multiple of gpu_count()
  for (uint32_t i = gpu_id(); i < n; i += gpu_count()) {
    uint32_t x = arg[1 + i];
    GPU_IF(x & 1, { x = 3 * x + 1; }, { x >>= 1; });
    ((volatile uint32_t *)0xc000)[i] = x;
  }
}
```

A condition that can differ between lanes must go through `GPU_IF` or
`GPU_WHILE`. A plain `if` on it stops the kernel with fault 3.

## Testing it

```bash
nix develop .#sim --command tb/gpu/run.sh          # 1x1, 2x2 and 4x4, seconds
```

It runs five kernels whose results are computed separately in Python, with a
memory that never waits and one that waits at random. It also runs eight
programs that must fault, one the host must stop, and one with a wrong expected
result that the bench must catch.

Performance per area, for any process:

```bash
LIBERTY=<typical .lib> scripts/gpu_trials.sh 1x1 2x2
```

| Size | Cycles of `dot` (256 pairs) | IHP cells |
|---|---|---|
| 1 warp x 1 lane | 11,527 | 0.21 mm² |
| 2 x 2 | 6,673 | 0.58 mm² |
| 4 x 4 | 4,717 | not measured: over the time limit used |

Sixteen lanes are only 2.4 times as fast as one, because every lane waits for
the same memory port. So the first method to add is a scratchpad that serves all
lanes at once.

## Trials, in order

1. The register file in two-port SRAM, against flip-flops and latches.
2. A scratchpad with one bank per lane.
3. Hardware loops and streaming loads.
4. A packed INT8 dot product.
5. Warp-wide reduce and vote.
6. Storing identical lane values once, only if traces show that at least 30% of
   register reads are identical.

Each is kept only if `cycles x mm²` falls. After 1 and 2, the core gets its
`soc.gpu` key, a TDU slot and a comparison with a CPU in the SoC.
