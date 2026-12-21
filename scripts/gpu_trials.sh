#!/bin/bash
# Copyright 2026 MOSAIC-SoC contributors
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
#
# scripts/gpu_trials.sh -- performance per area of mosaic_gpu, one row per size.
#
# For each size: tb/gpu/run.sh (which must pass) for the cycles of the `dot`
# kernel, and Yosys for the cell area. Synthesis only: no layout, no timing.
# A size stops after LIMIT seconds and is reported as such; the others go on.
#
#   LIBERTY=<typical .lib> scripts/gpu_trials.sh [WxL ...]    default 1x1 2x2
#
# Environment:
#   LIBERTY  the cell library to map to (required)
#   YOSYS    a Yosys with the slang plugin (default: yosys on PATH)
#   JOBS     sizes synthesised at once (default 2; each needs a few GB at 4x4)
#   LIMIT    seconds per synthesis (default 600)
#   OUT      where the reports go (default build/gpu_trials)
# Verilator and the RISC-V compiler come from `nix develop .#sim`.
set -euo pipefail

cd "$(dirname "$0")/.."
: "${LIBERTY:?set LIBERTY to the typical-corner .lib of the process}"
[ -r "$LIBERTY" ] || { echo "ERROR: cannot read $LIBERTY" >&2; exit 2; }
YOSYS=${YOSYS:-yosys} JOBS=${JOBS:-2} LIMIT=${LIMIT:-600}
OUT=$(realpath -m "${OUT:-build/gpu_trials}")
SIZES=${*:-1x1 2x2}
"$YOSYS" -m slang -p "help read_slang" > /dev/null 2>&1 ||
  { echo "ERROR: $YOSYS has no slang plugin; set YOSYS" >&2; exit 2; }
mkdir -p "$OUT"

# shellcheck disable=SC2086
tb/gpu/run.sh $SIZES > "$OUT/tb.log" 2>&1 && grep -q '^TB PASS$' "$OUT/tb.log" ||
  { tail -20 "$OUT/tb.log"; echo "ERROR: the bench failed; no area is worth measuring" >&2; exit 1; }

area() {  # <WxL>
  cat > "$OUT/$1.ys" <<YS
read_slang --top mosaic_gpu -G Warps=${1%x*} -G Lanes=${1#*x} hw/mosaic_soc/include/obi_pkg.sv hw/gpu/gpu_pkg.sv hw/gpu/gpu_lane.sv hw/gpu/gpu_regfile.sv hw/gpu/gpu_divergence.sv hw/gpu/gpu_warp_sched.sv hw/gpu/mosaic_gpu.sv
synth -top mosaic_gpu
check -assert
dfflibmap -liberty "$LIBERTY"
abc -liberty "$LIBERTY"
opt_clean
tee -o "$OUT/$1.area" stat -liberty "$LIBERTY"
YS
  rm -f "$OUT/$1.area"
  timeout "$LIMIT" "$YOSYS" -m slang -l "$OUT/$1.log" "$OUT/$1.ys" > /dev/null 2>&1 ||
    echo "$1: no area (exit $?, 124 is the time limit); see $OUT/$1.log" >&2
}
export -f area
export OUT LIBERTY YOSYS LIMIT
# shellcheck disable=SC2086
printf '%s\n' $SIZES | xargs -P "$JOBS" -I{} bash -c 'area {}'

python3 - "$OUT" "$LIBERTY" $SIZES <<'EOF_PY'
import json, pathlib, re, sys
out, liberty, sizes = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3:]
bench = [json.loads(l) for l in open("build/gpu/results.jsonl")]
rows = []
for size in sizes:
    w, l = map(int, size.split("x"))
    cycles = next(b["cycles"] for b in bench
                  if (b["kernel"], b["warps"], b["lanes"]) == ("dot", w, l))
    path = out / f"{size}.area"
    found = re.findall(r"Chip area for .*: ([\d.]+)", path.read_text()) if path.is_file() else []
    mm2 = float(found[-1]) / 1e6 if found else None
    rows.append({"design": "mosaic_gpu", "warps": w, "lanes": l, "dot_cycles": cycles,
                 "area_mm2": mm2, "liberty": pathlib.Path(liberty).name,
                 "cycles_mm2": round(cycles * mm2, 1) if mm2 else None})
(out / "results.jsonl").write_text("".join(json.dumps(r) + "\n" for r in rows))
print(f"{'size':>6} {'dot cycles':>11} {'area mm2':>9} {'cycles x mm2':>13}   (lower is better)")
for r in rows:
    print(f"{r['warps']}x{r['lanes']:<4} {r['dot_cycles']:>11} "
          f"{r['area_mm2'] and round(r['area_mm2'], 3) or '-':>9} {r['cycles_mm2'] or '-':>13}")
EOF_PY
