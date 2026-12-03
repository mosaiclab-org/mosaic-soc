#!/usr/bin/env python3
"""Dispatch latency (Sec. IX-C) from the [tdumon] lines of a firmware run.

Usage: latency.py sim-fw.log
Prints, per pushed task: push->wake, wake->pop and push->pop in cycles, then
the hand-off interval and the largest number of workers running at once.
"""
import re
import sys

EV = re.compile(r"\[tdumon\] (\d+) (PUSH|POP|WAKE|PARK)\s+(.*)")


def parse(lines):
    ev = []
    for line in lines:
        m = EV.search(line)
        if m:
            ev.append((int(m.group(1)), m.group(2), m.group(3)))
    return ev


def onehot(bits):
    """Index of the set bit in a binary string printed MSB first."""
    return len(bits) - 1 - bits.index("1")


def analyse(ev):
    rows, pushes, run = [], [], {}
    pending = None
    for cyc, kind, rest in ev:
        if kind == "PUSH":
            pending = {"hint": int(re.search(r"hint=(\d+)", rest).group(1)), "push": cyc}
            pushes.append(cyc)
        elif kind == "WAKE" and pending and "wake" not in pending:
            pending["wake"] = cyc
        elif kind == "POP" and pending:
            pending["pop"] = cyc
            run[pending["hint"]] = [cyc, None]
            rows.append(pending)
            pending = None
        elif kind == "PARK":
            run[onehot(rest.split()[0])][1] = cyc
    gaps = sorted({b - a for a, b in zip(pushes, pushes[1:])})
    spans = [(a, b) for a, b in run.values() if b is not None]
    peak = max(sum(a <= t < b for a, b in spans) for t, _ in spans) if spans else 0
    return rows, gaps, pushes, peak


def main():
    rows, gaps, pushes, peak = analyse(parse(open(sys.argv[1])))
    for r in rows:
        print(f"hart {r['hint']}: push->wake {r['wake'] - r['push']}, "
              f"wake->pop {r['pop'] - r['wake']}, push->pop {r['pop'] - r['push']}")
    print(f"hand-off interval(s): {gaps}")
    print(f"first to last push: {pushes[-1] - pushes[0]} cycles")
    print(f"most workers running at once: {peak}")


def _selftest():
    log = """[tdumon] 10 PUSH id=0002 hint=1
[tdumon] 11 WAKE 0000010 sleep=1111110
[tdumon] 34 POP  id=0002 hint=1
[tdumon] 50 PUSH id=0001 hint=3
[tdumon] 51 WAKE 0001000 sleep=1111100
[tdumon] 161 POP  id=0001 hint=3
[tdumon] 200 PARK 0001000
[tdumon] 300 PARK 0000010""".splitlines()
    rows, gaps, pushes, peak = analyse(parse(log))
    assert [(r["wake"] - r["push"], r["pop"] - r["wake"]) for r in rows] == [(1, 23), (1, 110)]
    assert gaps == [40] and peak == 2


if __name__ == "__main__":
    if len(sys.argv) == 2 and sys.argv[1] == "--selftest":
        _selftest()
        print("selftest ok")
    else:
        main()
