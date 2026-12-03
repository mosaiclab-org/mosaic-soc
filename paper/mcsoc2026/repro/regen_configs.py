#!/usr/bin/env python3
"""Write the three configurations regen_diff.sh compares, from the wake test.

cmp_fazyrv: the wake test as shipped (cv32e20 TITAN, FazyRV ATLAS, SERV NANO).
cmp_hazard3: the same with Hazard3 as the ATLAS worker.
cmp_add_hazard3: the shipped one plus a Hazard3 ATLAS worker as a fourth core.
"""
import sys

src_path, out = sys.argv[1], sys.argv[2]
src = open(src_path).read()
fazy = ("    - ip: fazyrv          # ATLAS worker (hart 1) — boots dormant, woken by the TDU\n"
        "      isa: rv32i\n      chunksize: 8\n")
haz = ("    - ip: hazard3         # ATLAS worker (hart 1) — boots dormant, woken by the TDU\n"
       "      isa: rv32imc\n")
added = ("    - ip: hazard3         # added ATLAS worker\n      isa: rv32imc\n"
         "      count: 1\n      role: atlas\n      boot_addr: 0x1800\n")
assert fazy in src, "wake-test config changed; update regen_configs.py"
serv = src.index("    - ip: serv ")
open(f"{out}/cmp_fazyrv.yaml", "w").write(src)
open(f"{out}/cmp_hazard3.yaml", "w").write(src.replace(fazy, haz))
open(f"{out}/cmp_add_hazard3.yaml", "w").write(src[:serv] + added + src[serv:])
