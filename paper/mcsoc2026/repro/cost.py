#!/usr/bin/env python3
"""Summarise wrapper_cost.sh: logic outside each core, in Yosys generic cells.

Usage: cost.py <dir with stat_*.txt>
'Gates' are generic cells other than flip-flops; 'share' is the wrapper's own
cells over all cells of the wrapper hierarchy (core and register file included).
"""
import re
import sys

FF = re.compile(r"^\$_(S?DFF|DFFE|SDFF|ALDFF|DLATCH|SR|DFFSR)")


def modules(path):
    mods, cur = {}, None
    for line in open(path):
        m = re.match(r"^=== (.*) ===$", line.strip())
        if m:
            cur = m.group(1)
            mods[cur] = {}
            continue
        m = re.match(r"^\s+(\d+)\s+(\$_\S+)\s*$", line)
        if m and cur:
            mods[cur][m.group(2)] = int(m.group(1))
    mods.pop("design hierarchy", None)
    return mods


def count(cells):
    ff = sum(n for t, n in cells.items() if FF.match(t))
    return sum(cells.values()) - ff, ff


def main(d):
    for name, top in [("serv", "serv_sci"), ("fazyrv", "fazyrv_sci"),
                      ("picorv32", "picorv32_sci"), ("hazard3", "hazard3_sci"),
                      ("snitch", "snitch_sci")]:
        mods = modules(f"{d}/stat_{name}.txt")
        g, f = count(mods[top])
        tg, tf = map(sum, zip(*(count(c) for c in mods.values())))
        print(f"{name:9s} gates {g:5d}  ffs {f:4d}  share {100 * (g + f) / (tg + tf):.1f}%")
    for name in ("tl_obi", "axi_burst"):
        mods = modules(f"{d}/stat_{name}.txt")
        g, f = count(next(c for m, c in mods.items() if "to_obi" in m))
        print(f"{name:9s} gates {g:5d}  ffs {f:4d}  (bridge alone)")
    for n in (4, 7, 16):
        g, f = count(modules(f"{d}/stat_tdu{n}.txt")["tdu"])
        print(f"tdu{n:<6d} gates {g:5d}  ffs {f:4d}")


if __name__ == "__main__":
    main(sys.argv[1])
