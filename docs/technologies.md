# Technologies

MOSAIC knows three processes. Only one has a hardened design.

| Process | Cell library (site) | Physical flow | State |
|---|---|---|---|
| GF180MCU (`gf180mcu`) | `gf180mcu_fd_sc_mcu7t5v0` (0.56 x 3.92 um) | LibreLane | Hardened and signed off. The only tapeout target. |
| IHP sg13g2 (`ihp-sg13g2`) | `sg13g2_stdcell` (0.48 x 3.78 um) | LibreLane, or ECC | Declared. Cells bound, signoff template written. Never hardened. |
| ICS55 (`ics55`) | `ICsprout55_9TSVT`, v2 9-track (0.2 x 1.8 um) | ECC only | Declared. Cells bound. Never synthesised. |

"Declared" means the site geometry and corner names are read from the PDK's
own files into `harness/physical/technology.py`, and the clock-gate and
tristate cells are bound in `hw/asic/<pdk>/`. It does not mean a die can be
sized: that needs an area calibration from a real run, and the floorplanner
refuses until one exists. `./mosaic pdk-port <pdk>` lists what each process
still lacks.

## The two physical flows

**LibreLane** (`flow/librelane/`) is the measured one. It runs GF180MCU, and it
can run IHP because the IHP PDK ships its own LibreLane configuration.

**ECC**, the [ECOS Chip Compiler](https://github.com/openecos-projects/ecc), is
the second. It is the only open flow with an ICS55 profile, and it also has an
IHP profile, which lets the same IHP netlist go through two flows.
`harness/physical/ecc.py` writes an ECC project from a MOSAIC file list. It runs
nothing. See [flow/ecc/README.md](../flow/ecc/README.md) for the steps and what
has not been tried.

## ICS55 terms

ICS55 is a preview PDK under Apache-2.0. Its README forbids any commercial
production tapeout and says it has not passed full silicon qualification.
SRAMs come from an online compiler, so no SRAM macro is declared here.
`make clone-pdk-ics55` fetches the v2 (9-track) release. The 7-track v1 release
is a different technology and is not declared.
