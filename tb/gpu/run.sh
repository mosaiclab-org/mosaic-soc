#!/bin/bash
# Copyright 2026 MOSAIC-SoC contributors
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
#
# tb/gpu/run.sh -- mosaic_gpu alone, running small kernels.
#
# For each size: five kernels whose results gen_data.py computes on its own,
# each with a memory that never waits and with one that waits at random; eight
# programs that must each stop with their own fault; one the host must stop;
# and one negative control, a wrong expected word that the bench must catch.
#
# Pass criterion: "TB PASS" on stdout, printed once, after every run.
# Usage: tb/gpu/run.sh [WxL ...]     default 1x1 2x2 4x4, in `nix develop .#sim`
# Results per kernel (cycles, instructions, lanes) go to build/gpu/results.jsonl.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
cd "$REPO"
source tb/tools.sh
mosaic_need_verilator
mosaic_need_riscv_tc
OUT="$REPO/build/gpu"
KERNELS="alu diverge barrier bytes dot"
FAULTS="11:1 12:1 2:2 3:3 4:4 14:4 5:5 6:6"   # case:cause, see kernels/fault.S
SIZES=${*:-1x1 2x2 4x4}
RTL="hw/mosaic_soc/include/obi_pkg.sv hw/gpu/gpu_pkg.sv hw/gpu/gpu_lane.sv
     hw/gpu/gpu_regfile.sv hw/gpu/gpu_divergence.sv hw/gpu/gpu_warp_sched.sv
     hw/gpu/mosaic_gpu.sv"
rm -rf "$OUT"
mkdir -p "$OUT/img"

CC="$TC-gcc -march=rv32i_zicsr_zmmul -mabi=ilp32 -O2 -Wall -Werror -ffreestanding
    -nostdlib -Isw/gpu -T sw/gpu/kernel.ld"
image() {  # <elf>: one 32-bit word per line, for $readmemh
  "$TC-objcopy" -O binary "$1" "${1%.elf}.bin"
  python3 -c 'import sys
b = open(sys.argv[1], "rb").read()
b += bytes(-len(b) % 4)
print("\n".join(b[i:i+4][::-1].hex() for i in range(0, len(b), 4)))' "${1%.elf}.bin" > "${1%.elf}.hex"
}
for k in $KERNELS; do
  $CC sw/gpu/crt0.S "tb/gpu/kernels/$k.c" -o "$OUT/img/$k.elf"
  image "$OUT/img/$k.elf"
done
for f in $FAULTS 0:0; do
  # div is for the core to refuse, so the assembler must accept it.
  $CC -march=rv32im_zicsr -DCASE="${f%:*}" tb/gpu/kernels/fault.S -o "$OUT/img/fault${f%:*}.elf"
  image "$OUT/img/fault${f%:*}.elf"
done

run_size() {  # <WxL>
  local w=${1%x*} l=${1#*x} d="$OUT/$1" sim k f stall line
  mkdir -p "$d"
  verilator --binary --timing --timescale 1ns/1ps -j 4 --top-module tb_mosaic_gpu \
    --Mdir "$d/obj" -GWarps="$w" -GLanes="$l" --assert --x-initial unique --x-assign unique \
    -Wno-fatal -MAKEFLAGS OPT_FAST=-O1 -CFLAGS -Wno-cpp $RTL tb/gpu/tb_mosaic_gpu.sv > "$d/build.log" 2>&1 ||
    { tail -20 "$d/build.log"; return 1; }
  sim="$d/obj/Vtb_mosaic_gpu +verilator+rand+reset+2 +verilator+seed+7"
  for k in $KERNELS; do
    mkdir -p "$d/$k"
    python3 "$HERE/gen_data.py" "$k" "$w" "$l" "$d/$k"
    for stall in 0 4; do
      line=$($sim +image="$OUT/img/$k.hex" +in="$d/$k/in.hex" +expect="$d/$k/expect.hex" \
        +words="$(wc -l < "$d/$k/expect.hex")" +stall=$stall 2>&1) && grep -q "^RUN PASS" <<< "$line" ||
        { echo "$1 $k stall=$stall"; echo "$line"; return 1; }
      line=$(grep "^RUN PASS" <<< "$line")
      echo "$1 $k stall=$stall ${line#RUN PASS }"
      [ $stall = 0 ] && sed -E 's/.*cycles=([0-9]+) instrs=([0-9]+) lanes=([0-9]+)/\1 \2 \3/' <<< "$line" |
        { read -r c i a; echo "{\"kernel\":\"$k\",\"warps\":$w,\"lanes\":$l,\"cycles\":$c,\"instructions\":$i,\"active_lanes\":$a}" > "$d/$k.json"; }
    done
  done
  for f in $FAULTS; do
    # One warp cannot spawn onto another, and one lane cannot disagree.
    [ "$w" = 1 ] && [ "${f%:*}" = 5 ] && continue
    [ "$l" = 1 ] && [ "${f%:*}" = 3 ] && continue
    line=$($sim +image="$OUT/img/fault${f%:*}.hex" +cause="${f#*:}" +stall=2 2>&1) &&
      grep -q "^RUN PASS" <<< "$line" || { echo "$1 fault ${f%:*}"; echo "$line"; return 1; }
  done
  line=$($sim +image="$OUT/img/fault0.hex" +stop=1 2>&1) && grep -q "^RUN PASS" <<< "$line" ||
    { echo "$1 stop"; echo "$line"; return 1; }
  sed '1s/.*/00000001/' "$d/dot/expect.hex" > "$d/dot/wrong.hex"
  line=$($sim +image="$OUT/img/dot.hex" +in="$d/dot/in.hex" +expect="$d/dot/wrong.hex" +words=1 2>&1) &&
    { echo "$1: the bench accepted a wrong result"; return 1; }
  grep -q "1 of 1 words differ" <<< "$line" || { echo "$1 negative control"; echo "$line"; return 1; }
  echo "$1 faults, stop and negative control ok"
}

pids=()
for s in $SIZES; do run_size "$s" > "$OUT/$s.log" 2>&1 & pids+=($!); done
ok=1
for p in "${pids[@]}"; do wait "$p" || ok=0; done
for s in $SIZES; do cat "$OUT/$s.log"; done
[ $ok = 1 ] || { echo "TB FAIL"; exit 1; }
cat "$OUT"/*/*.json > "$OUT/results.jsonl"
echo "TB PASS"
