#!/usr/bin/env python3
"""When does loading an accelerator pay? (docs/efpga-acceleration.md)

Loading a stream costs cycles (every word is read from flash and written to
the BITSTREAM register); each call on the fabric then saves
sw_cycles - hw_cycles. The stream pays after `breakeven` calls: the least N
with N x saving > load cycles, the test sw/firmware/common/accel.h applies.

  python -m util.mosaic_gen.accel_breakeven --words 2343 --sw 300 --hw 25
  python -m util.mosaic_gen.accel_breakeven --stream mac_regs.hex --sw 300 --hw 25

--cycles-per-word is the cost of one word of the load path. The default is
an ESTIMATE nobody has measured; tb/efpga/accel_select_test.c measures it.
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from pathlib import Path
from typing import Sequence

# One word: a read of the memory-mapped SPI flash (a transfer of 32 bits plus
# the command, address and dummy cycles when the window is not warm) and a
# store to BITSTREAM. Kept equal to MOSAIC_ACCEL_CYCLES_PER_WORD of accel.h.
DEFAULT_CYCLES_PER_WORD = 40
# STATUS reads after the last word, at most 64 (mosaic_efpga_load_at).
DEFAULT_OVERHEAD = 0


@dataclass(frozen=True)
class Breakeven:
    words: int
    load_cycles: int
    saving: int  # cycles one call saves; 0 or less: the fabric does not help
    calls: int | None  # least number of calls that pay the load back, None: never

    def worth(self, expected_calls: int) -> bool:
        return self.saving > 0 and expected_calls * self.saving > self.load_cycles


def load_cycles(words: int, cycles_per_word: int = DEFAULT_CYCLES_PER_WORD, overhead: int = DEFAULT_OVERHEAD) -> int:
    if words < 0 or cycles_per_word < 0 or overhead < 0:
        raise ValueError("words, cycles per word and overhead must not be negative")
    return words * cycles_per_word + overhead


def breakeven(words: int, sw_cycles: int, hw_cycles: int,
              cycles_per_word: int = DEFAULT_CYCLES_PER_WORD, overhead: int = DEFAULT_OVERHEAD) -> Breakeven:
    """The load of a stream of ``words`` against a call that takes
    ``sw_cycles`` in software and ``hw_cycles`` on the fabric."""
    load = load_cycles(words, cycles_per_word, overhead)
    saving = sw_cycles - hw_cycles
    # N x saving > load  <=>  N > load / saving: the next integer after it.
    return Breakeven(words, load, saving, load // saving + 1 if saving > 0 else None)


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--words", type=int, help="the words of the stream")
    source.add_argument("--stream", type=Path, help="a <design>.hex stream: one word per line")
    parser.add_argument("--sw", type=int, required=True, help="cycles of one call in software")
    parser.add_argument("--hw", type=int, required=True, help="cycles of one call on the fabric")
    parser.add_argument("--cycles-per-word", type=int, default=DEFAULT_CYCLES_PER_WORD,
                        help=f"of the load path (default {DEFAULT_CYCLES_PER_WORD}, an estimate)")
    parser.add_argument("--overhead", type=int, default=DEFAULT_OVERHEAD, help="cycles on top of the words")
    args = parser.parse_args(argv)
    words = args.words if args.stream is None else len(args.stream.read_text().split())
    try:
        result = breakeven(words, args.sw, args.hw, args.cycles_per_word, args.overhead)
    except ValueError as exc:
        parser.error(str(exc))
    print(f"stream words      {result.words}")
    print(f"load cycles       {result.load_cycles}  ({args.cycles_per_word} per word + {args.overhead})")
    print(f"saving per call   {result.saving}  (software {args.sw}, fabric {args.hw})")
    print("break-even calls  " + (f"{result.calls}" if result.calls is not None else "never: the fabric is no faster"))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
