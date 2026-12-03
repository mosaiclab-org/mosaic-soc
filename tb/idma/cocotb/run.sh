#!/bin/bash
# Build + run the iDMA cocotb tests (cocotb + Verilator), both levels:
#   per-block : iDMA + dual-port memory          (TOPLEVEL=idma_tb_top)
#   SoC-level : iDMA + shared, arbitrated memory  (TOPLEVEL=idma_soc_tb_top)
# Requires cocotb + verilator. The iDMA is static RTL, but it reads two generated
# packages: mosaic_soc_pkg, rendered from mosaic.yaml as tb/mosaic/cocotb does,
# and dma_reg_pkg, which regtool writes from the rendered dma.hjson.
# Usage: tb/idma/cocotb/run.sh

set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE"
source "$HERE/../../tools.sh"
mosaic_need_verilator

REPO="$(cd "$HERE/../../.." && pwd)"
PY="${PYTHON:-python3}"
TPLS=$(cd "$REPO" && mosaic_templates)
(cd "$REPO" && $PY util/mosaic_gen/mcu_gen.py --mosaic_config mosaic.yaml \
    --base_config configs/general.hjson --pads_cfg configs/pad_cfg.py \
    --outtpl "$TPLS" --externaltpl "" >/dev/null) || exit 1
MANIFEST=$(cd "$REPO" && $PY util/mosaic_gen/build_manifest.py locate \
    --config mosaic.yaml --base-config configs/general.hjson \
    --pads-cfg configs/pad_cfg.py --repo-root "$REPO") || exit 1
GENERATED_ROOT=$($PY -c \
    'import json,sys; print(json.load(open(sys.argv[1]))["generated_root"])' \
    "$MANIFEST") || exit 1
DMA_REG_DIR="$HERE/sim_build_regs"
mkdir -p "$DMA_REG_DIR"
$PY "$REPO/hw/vendor/pulp_platform/register_interface/vendor/lowrisc_opentitan/util/regtool.py" \
    -r -t "$DMA_REG_DIR" "$GENERATED_ROOT/hw/vendor/xheep/dma/data/dma.hjson" || exit 1

rc=0
for top in idma_tb_top idma_soc_tb_top; do
  echo "### ===== iDMA cocotb: TOPLEVEL=$top ====="
  if [[ "$top" == "idma_tb_top" ]]; then
    build_dir="sim_build_block"
  else
    build_dir="sim_build_soc"
  fi
  make SIM=verilator TOPLEVEL="$top" SIM_BUILD="$build_dir" \
    MOSAIC_GENERATED_ROOT="$GENERATED_ROOT" DMA_REG_DIR="$DMA_REG_DIR" || rc=1
done
exit $rc
