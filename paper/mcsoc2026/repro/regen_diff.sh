#!/usr/bin/env bash
# Sec. VIII "Adding a core": what regeneration rewrites when the ATLAS worker of
# the three-core wake test is swapped from FazyRV to Hazard3, and when a Hazard3
# worker is added as a fourth core. Needs the generator's Python (.venv).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(git -C "$HERE" rev-parse --show-toplevel)"
OUT="${OUT:-$REPO/build/mcsoc2026_regen}"
PY="$REPO/.venv/bin/python"; [ -x "$PY" ] || PY=python3
cd "$REPO"; rm -rf "$OUT"; mkdir -p "$OUT"
"$PY" "$HERE/regen_configs.py" configs/mosaic_wake_demo.yaml "$OUT"
TPLS=$(find . \( -path './build/*' -o -path './.claude/*' \
  -o -path './hw/vendor/*' ! -path './hw/vendor/xheep' ! -path './hw/vendor/xheep/*' \
  -o -path './util/*' -o -path './test/*' \) -prune -o -name '*.tpl' -print | tr '\n' ' ')
for c in fazyrv hazard3 add_hazard3; do
  "$PY" util/mosaic_gen/mcu_gen.py --mosaic_config "$OUT/cmp_$c.yaml" \
    --base_config configs/general.hjson --pads_cfg configs/pad_cfg.py \
    --output-root "$OUT/gen_$c" --outtpl "$TPLS" --externaltpl "" > "$OUT/gen_$c.log" 2>&1
done
echo "## swap FazyRV -> Hazard3"
python3 "$HERE/regen_diff.py" "$OUT"/gen_fazyrv/* "$OUT"/gen_hazard3/* | tail -1
echo "## add a Hazard3 worker (3 -> 4 cores)"
python3 "$HERE/regen_diff.py" "$OUT"/gen_fazyrv/* "$OUT"/gen_add_hazard3/*
