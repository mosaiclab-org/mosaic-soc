# MCSoC 2026 camera-ready: how the new numbers were measured

These scripts produce the numbers added to the camera-ready of "MOSAIC-SoC: A
Configuration-Driven Generator for Heterogeneous Multi-Core RISC-V
Systems-on-Chip" (IEEE MCSoC 2026) in answer to the reviews. The tag
`mcsoc2026` marks this revision.

All of them were run on 2026-11-06 at public `main` `a495cc1`. They do not
change any RTL.

| Paper | Script | Shell | Result |
|---|---|---|---|
| Sec. VI "Cost" (TDU) and Table VI (SCI wrappers) | `wrapper_cost.sh` | `nix develop .#physical` (Yosys 0.62 + slang) | see below |
| Sec. VIII "Adding a core" | `regen_diff.sh` | generator venv | swap: 6 of 48 files, 52 lines; add: 20 of 50 files, 2,942 lines (2,515 PLIC) |
| Sec. IX-C "Dispatch Latency" | `dispatch_latency.sh` | `nix develop .#sim` (Verilator 5.050) | push to wake 1; wake to pop 23 (FazyRV), 110–111 (SERV) |
| Table IV "TDU corner cases" | `hw/tdu/tb/run.sh` | `nix develop .#sim` (Verilator 5.050) | 30/30 checks; see below |

Run each script from the repository root.

```bash
nix develop .#physical -c paper/mcsoc2026/repro/wrapper_cost.sh
paper/mcsoc2026/repro/regen_diff.sh
nix develop .#sim -c paper/mcsoc2026/repro/dispatch_latency.sh
nix develop .#sim -c hw/tdu/tb/run.sh
```

## Wrapper and TDU cost (`wrapper_cost.sh`, then `cost.py`)

```
serv      gates    79  ffs    2  share 1.8%
fazyrv    gates    82  ffs   67  share 2.1%
picorv32  gates    15  ffs    1  share 0.2%
hazard3   gates    72  ffs   74  share 1.2%
snitch    gates    96  ffs   72  share 1.8%
tl_obi    gates  2413  ffs  193  (bridge alone)
axi_burst gates   627  ffs  193  (bridge alone)
tdu4      gates  1460  ffs  441
tdu7      gates  1710  ffs  546
tdu16     gates  2252  ffs  861
```

- The counts are Yosys generic cells, not a technology mapping. "Gates" counts every generic cell that isn't a flip-flop.
- Each wrapper is synthesised together with its core, keeping the module hierarchy. The wrapper's own module is what Table VI reports.
- "Share" divides the wrapper's own cells by every cell in the hierarchy, so the core and its register file are included. For SERV, the wrapper instantiates the register-file memory; `cost.py` counts it as part of the core.
- The TileLink and AXI bridges take their bus types as parameters. `top_tl.sv` and `top_axi.sv` give them the same types `rocket_sci.sv` and `cva6_sci.sv` use.
- Ibex, and the X-HEEP adapter used by cv32e20, were not synthesised.

## Dispatch latency (`dispatch_latency.sh`, then `latency.py`)

`tdu_mon.sv` is a simulation-only monitor. It is bound into the `tdu` module for the seven-core firmware run, `tb/mosaic_soc/run_fw.sh` on `mosaic.yaml`, and prints a line for every push, pop, wake and park. `sim-fw.log` is the log from the run the paper reports. `python3 latency.py sim-fw.log` prints:

```
hart 1: push->wake 1, wake->pop 23, push->pop 24
hart 2: push->wake 1, wake->pop 23, push->pop 24
hart 3: push->wake 1, wake->pop 110, push->pop 111
hart 4: push->wake 1, wake->pop 111, push->pop 112
hart 5: push->wake 1, wake->pop 111, push->pop 112
hart 6: push->wake 1, wake->pop 110, push->pop 111
hand-off interval(s): [10814]
first to last push: 54070 cycles
most workers running at once: 4
```

Harts 1–2 are FazyRV and harts 3–6 are SERV. The TITAN executes this image in place from the SPI flash model. `python3 latency.py --selftest` checks the parser.

## TDU corner cases (`hw/tdu/tb/tdu_corner_tb.sv`)

Table IV cites this testbench with 28 checks. The file the paper was checked
with was lost before it was committed. The one in this tag was rewritten on
2026-12-03 from the list in the paper: overflow, empty pop, masked, awake and
out-of-range hints, priority order, back-to-back pops, partial writes, and
20,000 random operations against a reference queue with a monitor that checks
`core_wake` in every cycle. It has 30 checks, not 28, and all 30 pass.

Four broken copies of `tdu.sv` each fail it: a push to a full queue accepted,
the wake broadcast to every sleeping core, the strobe check removed, and a pop
from an empty queue allowed.
