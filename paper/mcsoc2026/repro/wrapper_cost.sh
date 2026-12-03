#!/usr/bin/env bash
# Sec. VI (TDU cost) and Table VI (SCI cost): Yosys generic-gate synthesis.
# Run inside `nix develop .#physical` (Yosys 0.62 with the slang frontend).
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(git -C "$HERE" rev-parse --show-toplevel)"
OUT="${OUT:-$REPO/build/mcsoc2026_cost}"
mkdir -p "$OUT"; cd "$REPO"
OBI=hw/mosaic_soc/include/obi_pkg.sv
CC=hw/vendor/pulp_platform/common_cells/src
V=hw/vendor/mosaic
INC="-I $V/hazard3/rtl -I hw/vendor/pulp_platform/common_cells/include"
syn() {  # name top extra-slang-flags files...
  local name=$1 top=$2 flags=$3; shift 3
  yosys -m slang -q -p "read_slang --keep-hierarchy $flags $INC $* --top $top; \
    hierarchy -top $top; synth -top $top; tee -q -o $OUT/stat_$name.txt stat" \
    > "$OUT/log_$name.txt" 2>&1 && echo "$name ok" || echo "$name FAILED (see $OUT/log_$name.txt)"
}
syn serv     serv_sci     "" $OBI $V/serv/rtl/*.v $V/serv/servile/*.v hw/sci/serv_sci.sv
syn fazyrv   fazyrv_sci   "" $OBI $V/fazyrv/rtl/*.sv $V/fazyrv/rtl/*.v hw/sci/fazyrv_sci.sv
syn picorv32 picorv32_sci "" $OBI $V/picorv32/picorv32.v hw/sci/picorv32_sci.sv
syn hazard3  hazard3_sci  "" $OBI $V/hazard3/rtl/*.v $V/hazard3/rtl/arith/*.v hw/sci/hazard3_sci.sv
# Upstream Snitch indexes past a packed array; slang rejects it unless relaxed.
syn snitch   snitch_sci   "--compat vcs -Wno-index-oob" $OBI $CC/cf_math_pkg.sv $CC/lzc.sv \
    $CC/fall_through_register.sv $CC/fifo_v3.sv hw/vendor/pulp_platform/fpnew/src/fpnew_pkg.sv \
    $V/snitch/rtl/snitch_pkg.sv $V/snitch/rtl/riscv_instr.sv $V/snitch/rtl/snitch_regfile_ff.sv \
    $V/snitch/rtl/snitch_lsu.sv $V/snitch/rtl/snitch.sv hw/sci/snitch_sci.sv
# The bridges take their bus types as parameters; the tops give them the
# types their wrappers use.
syn tl_obi    top_tl  "" $OBI $V/tl_obi/mosaic_tilelink_to_obi.sv "$HERE/top_tl.sv"
syn axi_burst top_axi "" $OBI hw/vendor/pulp_platform/axi/src/axi_pkg.sv \
    $V/axi_obi/mosaic_axi_burst_to_obi.sv "$HERE/top_axi.sv"
for n in 4 7 16; do
  syn tdu$n tdu "-G NUM_HARTS=$n" hw/mosaic_soc/include/reg_pkg.sv hw/tdu/rtl/tdu_pkg.sv hw/tdu/rtl/tdu.sv
done
python3 "$HERE/cost.py" "$OUT"
