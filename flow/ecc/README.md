# ECC flow

The second physical flow, beside `flow/librelane/`. It uses the
[ECOS Chip Compiler](https://github.com/openecos-projects/ecc) (ECC, Apache-2.0,
alpha) for ICS55 and IHP sg13g2. GF180MCU stays on LibreLane: ECC has no GF180
profile.

**Status: foundation only.** No MOSAIC design has been through ECC yet. The
project files follow ECC's README and configuration reference; the first
`ecc check` on a real design is the test that matters.

## Steps

1. Install ECC (see its README) and check the host with `ecc doctor`.
2. Fetch the PDK:

   ```bash
   make -C flow/librelane clone-pdk-ics55
   export ECC_PDK_ROOT=$PWD/flow/librelane/ics55
   ```

3. Generate the RTL and its file list with the PDK's cells:

   ```bash
   make mosaic-gen MOSAIC_CFG=configs/mosaic_ics55_probe.yaml
   python3 flow/librelane/scripts/gen_filelist.py . --pdk ics55 \
       --manifest <build manifest> --build-root <build root> \
       --output build/ecc/ics55_probe.yaml
   ```

4. Write the ECC project, then hand it to ECC:

   ```bash
   python3 -m harness.physical.ecc --name mosaic_ics55_probe --top <top> \
       --pdk ics55 --from-filelist build/ecc/ics55_probe.yaml \
       --clock-port clk_i --period-ns 100 --out build/ecc/ics55_probe
   ecc check --project build/ecc/ics55_probe
   ecc run --project build/ecc/ics55_probe     # preset syn_sta by default
   ```

The project is `ecc.toml`, `mosaic.f` (the file list) and `timing.tcl` (ECC's
five-field timing input, which is TOML, not Tcl).

## Not tried yet

- **Defines.** ECC's file list ignores `+define+`. ECC defines `SYNTHESIS`
  itself, and the LibreLane file list drops other defines too, but a design
  that needs one will not get it.
- **The eFPGA.** Its fabric is a hard macro. The project writer refuses a
  design that carries one.
- **The wrapper and top.** The LibreLane file list includes a delivery wrapper
  per design. Which top ECC should harden (the SoC core, or the wrapper) is
  still to decide.
- **IHP on ECC.** ECC has an sg13g2 profile, but its documentation is written
  around ICS55.
- **Calibration.** A completed ECC run is what would give ICS55 its area
  calibration and routability record, the two gaps `./mosaic pdk-port ics55`
  reports first.
