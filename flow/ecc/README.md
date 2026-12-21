# ECC flow

The second physical flow, beside `flow/librelane/`. It uses the
[ECOS Chip Compiler](https://github.com/openecos-projects/ecc) (ECC, Apache-2.0,
alpha) for ICS55. GF180MCU and IHP sg13g2 use LibreLane.

**Status: foundation.** With ECC 0.1.0-alpha.12, an 8-bit counter went from RTL
to GDS on ICS55, and the cells in `hw/asic/ics55/` were mapped in a small
synthesis probe. No MOSAIC design has been through ECC yet.

## Steps

1. Install ECC (see its README) and check the host with `ecc doctor`. The
   install brings its own 7-track ICS55 PDK, so no PDK path is needed.
2. Generate the RTL and its file list with the ICS55 cells:

   ```bash
   make mosaic-gen MOSAIC_CFG=configs/mosaic_ics55_probe.yaml
   python3 flow/librelane/scripts/gen_filelist.py . --pdk ics55 \
       --manifest <build manifest> --build-root <build root> \
       --output build/ecc/ics55_probe.yaml
   ```

3. Write the ECC project, then hand it to ECC:

   ```bash
   python3 -m harness.physical.ecc --name mosaic_ics55_probe --top <top> \
       --pdk ics55 --from-filelist build/ecc/ics55_probe.yaml \
       --clock-port clk_i --period-ns 100 --out build/ecc/ics55_probe
   ecc check --project build/ecc/ics55_probe
   ecc run --project build/ecc/ics55_probe     # preset syn_sta by default
   ```

The project is `ecc.toml` (design, clock, preset) and `mosaic.f` (the file
list). ECC adds its own `project.json` on the first run.

## Test

`test/test_mosaic_gen/test_ecc_flow.py` checks the project format. When `ecc` is
installed it also runs `ecc check` on a generated project, which is the test
that catches a format change in a new ECC version.

## Limits

- **IHP.** `ecc check` refuses `sg13g2`, although ECC's Python package contains
  a profile for it.
- **Defines.** ECC's file list ignores `+define+`. ECC defines `SYNTHESIS`
  itself, and the LibreLane file list drops other defines too, but a design
  that needs one will not get it.
- **The eFPGA.** Its fabric is a hard macro. The project writer refuses a
  design that carries one.
- **The wrapper and top.** The LibreLane file list includes a delivery wrapper
  per design. Which top ECC should harden (the SoC core, or the wrapper) is
  still to decide.
- **Signoff.** ECC's antenna and power-integrity steps are advisory. A passing
  run is not a foundry signoff.
- **Calibration.** A completed run of a MOSAIC design is what would give ICS55
  its area calibration and routability record, the two gaps
  `./mosaic pdk-port ics55` reports first.
