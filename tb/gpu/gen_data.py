#!/usr/bin/env python3
# Copyright 2026 MOSAIC-SoC contributors
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""Input and expected output of each GPU test kernel, computed here in Python.

Usage: gen_data.py KERNEL WARPS LANES OUTDIR. Writes in.hex (loaded at 0x8000)
and expect.hex (compared with memory from 0xC000 on), one word per line.
"""
import random
import sys

M = 0xFFFFFFFF


def s32(x):
    x &= M
    return x - (1 << 32) if x >> 31 else x


def alu(a, b):
    sa, sb, sh = s32(a), s32(b), b & 31
    return [a + b, a - b, a << sh, sa < sb, a < b, a ^ b, a >> sh, sa >> sh, a | b, a & b,
            a * b, (sa * sb) >> 32, (sa * b) >> 32, (a * b) >> 32,
            a - 1234, sa < 77, a < ((-5) & M), a ^ 0x2A5, a | 0x10F, a & -16,
            a << 7, a >> 9, sa >> 13, a + 2047]


def make(kernel, warps, lanes):
    rng = random.Random(kernel)
    count = warps * lanes
    if kernel == "alu":
        edge = [0, 1, M, 0x80000000, 0x7FFFFFFF, 0x80000001]
        pairs = [(a, b) for a in edge for b in edge]
        pairs += [(rng.getrandbits(32), rng.getrandbits(32)) for _ in range(64 - len(pairs))]
        return [len(pairs)] + [v for p in pairs for v in p], [v for p in pairs for v in alu(*p)]
    if kernel == "diverge":
        xs = [rng.randrange(1, 60) for _ in range(32)]
        out = []
        for x in xs:
            if x & 1:
                kind = 100 + ((7 if x & 4 else 3) if x & 2 else 1)
            else:
                kind = 200 + (8 if x & 8 else 0)
            steps = 0
            while x != 1:
                x = 3 * x + 1 if x & 1 else x >> 1
                steps += 1
            out += [kind, steps]
        return [len(xs)] + xs, out
    if kernel == "barrier":
        rounds, seed = 6, 1000
        sums = [seed + i for i in range(count)]
        for _ in range(rounds):
            sums = [sums[i] * 3 + sums[(i + lanes) % count] for i in range(count)]
        return [rounds, seed], sums
    if kernel == "bytes":
        words, out = [rng.getrandbits(32) for _ in range(32)], []
        for i, w in enumerate(words):
            by = [(w >> (8 * k)) & 255 for k in range(4)]
            hw = [w & 0xFFFF, w >> 16]
            s = u = 0
            for v in by:
                s = s * 5 + (v - 256 if v > 127 else v)
                u = u * 5 + v
            sh = [h - 65536 if h > 32767 else h for h in hw]
            ob = M & ~(255 << (8 * (i & 3))) | (u & 255) << (8 * (i & 3))
            oh = M & ~(0xFFFF << (16 * (i & 1))) | (s & 0xFFFF) << (16 * (i & 1))
            out += [s, u, sh[0] * 7 + sh[1], hw[0] * 7 + hw[1], ob, oh, i, 0]
        return [len(words)] + words, out
    if kernel == "dot":
        n = 256
        a, b = ([rng.getrandbits(32) for _ in range(n)] for _ in "ab")
        return [n] + a + b, [sum(a[j] * b[j] for j in range(i, n, count)) for i in range(count)]
    raise SystemExit(f"unknown kernel {kernel}")


if __name__ == "__main__":
    name, w, l, out = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
    for path, words in zip(("in.hex", "expect.hex"), make(name, w, l)):
        with open(f"{out}/{path}", "w") as f:
            f.writelines(f"{int(v) & M:08x}\n" for v in words)
