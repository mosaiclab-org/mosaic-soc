#!/bin/bash
# Build and run the register-level TDU testbenches with Verilator:
#   tdu_tb.sv         registers, FIFO order, targeted wake
#   tdu_corner_tb.sv  overflow, empty pop, hints, priority, partial writes,
#                     20,000 random operations against a reference queue
# Usage: hw/tdu/tb/run.sh   (from nix develop .#sim)

set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../../.." && pwd)"
source "$REPO/tb/tools.sh"
mosaic_need_verilator

rc=0
for tb in tdu_tb tdu_corner_tb; do
  echo "### ===== $tb ====="
  out="$REPO/build/tdu_tb/$tb"
  rm -rf "$out"; mkdir -p "$out"
  verilator --binary --timing -j 0 -Wno-fatal --top-module "$tb" -Mdir "$out" \
    -I"$REPO/hw/vendor/pulp_platform/common_cells/include" \
    "$REPO/hw/mosaic_soc/include/reg_pkg.sv" \
    "$REPO/hw/tdu/rtl/tdu_pkg.sv" "$REPO/hw/tdu/rtl/tdu.sv" "$HERE/$tb.sv" \
    >"$out.build.log" 2>&1 || { echo "build failed: $out.build.log"; rc=1; continue; }
  "$out/V$tb" | tee "$out.log" | grep -E '^\[(FAIL|MON|RND|INFO)\]|==='
  [ "${PIPESTATUS[0]}" -eq 0 ] && ! grep -q '^\[FAIL\]' "$out.log" || rc=1
done
exit $rc
