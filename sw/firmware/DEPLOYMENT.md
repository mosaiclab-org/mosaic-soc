# MOSAIC AMP cold boot and deployment

Production multi-core firmware is packaged as `build/mosaic_flash.bin` (raw
programmer input), `build/mosaic_flash.hex` (simulation flash-model input), and
`build/mosaic_flash.json` (auditable placement and hashes). These are generated
from the same `boot_images.json` topology contract as the RTL.

Cold boot uses the existing x-heep silicon path:

1. Strap `boot_select=1` and `execute_from_flash=1`.
2. The immutable boot ROM enables the SPI memory-mapped window and jumps to
   `0x4000_0180`.
3. TITAN executes in place, validates the deployment magic, version, table CRC,
   and generated topology fingerprint.
4. TITAN copies every worker payload to its configured SRAM boot address and
   verifies its CRC32 before configuring or waking the TDU.
5. On a design with an eFPGA (`soc.efpga`), the last entries may hold an
   eFPGA design: its unload stream, the fabric's clock it was timed at, and
   its stream. After a reset that kept power the fabric still holds the
   design that ran (`TAG` is not 0), and TITAN first writes the unload to the
   loader's `BITSTREAM` register. It then sets `CLKDIV`, reads it back, and
   loads no design if the wrapper kept another value (exit value
   `0x8010_0000` with that value). It then writes the stream and connects the fabric if the loader reports
   `configured`. A stream the loader refuses leaves the fabric isolated; the
   boot goes on, and after the workers ran TITAN exits with the loader's
   `STATUS`, bit 31 set (docs/efpga.md).

The table (`pack_flash.py`, version 2) is a header of eight words (magic,
version, header size, entry count, flags, topology CRC, table CRC, TITAN
offset) and an entry of five words per payload: kind, destination, size,
flash offset, CRC32. Kind 0 is a worker image, copied to its destination in
SRAM; kind 1 an eFPGA stream, written word by word to the `BITSTREAM` register
at its destination; kind 2 that design's unload stream, written the same way
before it, and only when `TAG` is not 0; kind 3 one word, N − 1, written to the
`CLKDIV` register at its destination between the two, so that the fabric's
clock pulses one cycle in N (its CRC is checked). Kind 4 is a library
stream (`--accel WORKLOAD=STREAM.hex,UNLOAD.hex`, [eFPGA
acceleration](../../docs/efpga-acceleration.md)): the loader only skips it. Its
destination is a workload id, not an address, and its payload is a design's
unload words and then its stream, for `common/accel.h` to load at run time.
The loader takes at most 15
entries, and so does the packer. The library shares that budget with the
workers and the boot design, instead of getting a table of its own: the
loader's table is checked by one CRC, read before anything else, and a second
table would be a second format for TITAN to validate before a single worker
runs. With two workers and a boot design (four entries) that leaves 11
accelerators; each one more worker or fabric takes one away. Build with `EFPGA_STREAM=<absolute path>/<design>.hex`
to pack one; `EFPGA_UNLOAD` defaults to the `<design>.unload.hex` beside it,
and `EFPGA_DIV=N` adds the clock, which is otherwise the reset value, 4.

`mosaic_flash.json` also records SHA-256 for each binary so a host programmer or
release pipeline can authenticate the exact deployment artifact. Runtime CRC32
detects transfer/corruption errors; it is not a cryptographic secure-boot root.

`tb/mosaic_soc/run_fw.sh` exercises this path without hierarchical SRAM preload:
the testbench initializes only the external SPI flash model. An exit success
therefore covers boot-ROM handoff, TITAN XIP, worker copy/verification, TDU wake,
and execution by all configured workers.

## Generic per-image startup

Each generated `linker/image_<n>.ld` reserves a stack for every hart in that
image and exports the hart list, stack stride/base/end, and per-ordinal stack-top
symbols. `include/mosaic_runtime.h` mirrors the mapping.

For C applications, `startup/image_<n>_crt0.S` is emitted when the startup is
truthful: singleton images use their constant hart ID, while shared images
require every participating core to expose `mhartid`. The image's lowest hart
clears BSS exactly once after load, releases secondaries through an
initialized-data handoff word, and calls `mosaic_main(hart_id)`. Park/reset/wake
cycles reuse that initialized image state, which avoids clearing shared BSS
while another core is running. The code uses no atomic extension and only the
RV32E register subset.

Shared FazyRV, SERV/QERV, PicoRV32, Rocket, or BOOM images do not expose a
reliable per-instance `mhartid`, so their manifest records
`startup_source: null`; no misleading generic crt0 is emitted. Those images
must provide a topology-specific entry point (the checked-in production
workers use the TDU descriptor's `core_hint`) while still benefiting from the
generated linker and stack contract.
