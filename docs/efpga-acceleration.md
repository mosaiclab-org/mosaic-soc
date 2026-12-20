# eFPGA adaptive acceleration

**Status: foundation only.** The data model, the flash entries, the firmware
and the arithmetic exist and are tested one by one. Nothing has loaded a
library stream in simulation yet, and every cycle count below is an estimate.

## The idea

Different workloads want different hardware, and a fabric holds one design at a
time. So the SoC keeps a **library** of pre-built accelerator streams in flash,
and firmware loads the one a workload needs, **at run time, only when it pays**:
a load costs cycles (every word of the stream goes from flash to the loader),
and each call on the fabric then saves some. Firmware loads when

    expected_calls x (sw_cycles - hw_cycles) > load cycles

and otherwise stays in software. If the design is already in the fabric (its
`TAG` matches) nothing is loaded at all.

## What exists

| Piece | Where |
|---|---|
| `large` preset: 12 x 12, 960 LUT4, 24 pads. Declared only, never compiled or hardened ([the preset](efpga.md#the-preset-large)) | `configs/efpga/large.csv`; limits in `util/mosaic_gen/efpga_fabric.py` |
| The library file: name, design, preset, workload id, `sw_cycles`, `hw_cycles`, and whether those are estimates | `configs/efpga/accel/library.yaml`, read and checked by `util/mosaic_gen/accel_library.py` |
| Flash: table kind 4, a stream the cold-boot loader skips; `dest` is the workload id; the payload is the unload words, then the stream | `util/mosaic_gen/pack_flash.py --accel`, `sw/firmware/common/cold_boot.c` |
| The companion table `accel_library.h`: tag, unload length and cycles per workload (the table entry has no room for them) | `accel_library.py header` |
| Firmware: `mosaic_accel_select(fabric, workload, expected_calls, &status)` | `sw/firmware/common/accel.h` |
| Break-even arithmetic and its command line | `util/mosaic_gen/accel_breakeven.py` |
| A test that would measure a load and N calls with the cycle counter | `tb/efpga/accel_select_test.c` |

The firmware returns `RESIDENT`, `LOADED`, `NOT_WORTH`, `UNKNOWN` (no such
workload or stream), `STUCK` (another design is in the fabric and flash has no
unload for it) or `FAILED` (the loader refused; `STATUS` is in `*status`). To
replace a design it first writes the resident one's own unload, as
`tb/efpga/swap_test.c` does, since a fabric refuses the unload of any other
design. Then it loads the new stream and connects the fabric.

The library shares the 15-entry table with the workers and the boot design
([why](../sw/firmware/DEPLOYMENT.md)).

## Try the arithmetic

```
python -m util.mosaic_gen.accel_breakeven --words 2343 --sw 300 --hw 25
python util/mosaic_gen/accel_library.py check configs/efpga/accel/library.yaml
```

The first prints the load cycles, the saving per call and the number of calls
after which the load has paid (341 for a stream the size of `medium`'s, at 40
cycles a word). That 40 is a guess.

## What is stubbed or unproven

- **Cycle counts.** `sw_cycles` and `hw_cycles` in the library are estimates
  written by hand, and so is the 40 cycles a word of `MOSAIC_ACCEL_CYCLES_PER_WORD`.
  `mosaic_accel_record_load` lets firmware replace the second with a measured
  load, for the calls that follow.
- **No simulation.** `accel.h` compiles (host `gcc -fsyntax-only`; no RISC-V
  toolchain was at hand), but no run loads a kind-4 stream. `accel_select_test.c`
  is in no run case.
- **No streams.** The designs of the example library have streams only for
  `small` and `medium` where they were built; none exists for `large`.
  `accel_library.py` takes a directory of `<design>.hex` and `.unload.hex`.
- **One preset per library row, not checked against the fabric.** The loader
  refuses a stream for columns the fabric does not have, but a stream built for
  a smaller fabric than the one it is loaded into is not told apart.
- **The tag** the firmware compares is read from the second word of the unload
  stream, as `swap_test.c` does.
- **The companion table is compiled into the firmware**, so a library change
  means a firmware rebuild. Keeping it in flash is a possible next step.

## Next steps

1. Build the streams of the example library with `efpga_gen.py`, pack them with
   `--accel`, and wire `accel_select_test.c` into a run case like `efpga_swap`.
2. **Measure real load cycles in simulation**: the load of each stream on
   `small` and `medium` through the memory-mapped flash, the cost of a call in
   software and on the fabric, and then replace the estimates (`cycles_source:
   measured`).
3. Compile and harden `large` (FABulous, then the flow) so its stream size and
   timing are known before anyone depends on its 960 LUT4.
4. Decide what firmware does when a load fails or the call count is a guess:
   fall back to software, or retry after an unload.
