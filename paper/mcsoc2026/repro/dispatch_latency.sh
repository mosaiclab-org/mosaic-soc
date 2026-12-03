#!/usr/bin/env bash
# Sec. IX-C: the seven-core firmware run with a simulation-only TDU monitor.
# Run inside `nix develop .#sim`. The monitor is bound into the TDU only for
# this run; the RTL is not changed.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(git -C "$HERE" rev-parse --show-toplevel)"
TB="$REPO/tb/mosaic_soc"
trap 'rm -f "$TB/tdu_mon.sv" "$TB/run_fw_mon.sh"' EXIT
cp "$HERE/tdu_mon.sv" "$TB/tdu_mon.sv"
sed -e 's#> "\$HERE/soc.f" || { echo "filelist gen failed"; exit 1; }#> "$HERE/soc.f" || { echo "filelist gen failed"; exit 1; }\necho "$HERE/tdu_mon.sv" >> "$HERE/soc.f"#' \
    "$TB/run_fw.sh" > "$TB/run_fw_mon.sh"
grep -q tdu_mon "$TB/run_fw_mon.sh" || { echo "could not insert the monitor"; exit 1; }
bash "$TB/run_fw_mon.sh"
python3 "$HERE/latency.py" "$TB/sim-fw.log"
