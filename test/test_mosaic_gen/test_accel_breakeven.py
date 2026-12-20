# Copyright 2026 MOSAIC-SoC contributors
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""The arithmetic of util/mosaic_gen/accel_breakeven.py (docs/efpga-acceleration.md)."""

import re
import subprocess
import sys
from pathlib import Path

import pytest

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO))

from util.mosaic_gen import accel_breakeven as ab  # noqa: E402


def test_load_cycles_are_words_times_cost_plus_overhead():
    assert ab.load_cycles(100, 40) == 4000
    assert ab.load_cycles(100, 40, 25) == 4025
    assert ab.load_cycles(0, 40) == 0
    with pytest.raises(ValueError):
        ab.load_cycles(-1)


def test_breakeven_is_the_first_call_count_that_beats_the_load():
    result = ab.breakeven(words=2343, sw_cycles=300, hw_cycles=25, cycles_per_word=40)
    assert (result.load_cycles, result.saving, result.calls) == (93720, 275, 341)
    assert 340 * 275 <= 93720 < 341 * 275  # 340 calls do not pay, 341 do
    assert not result.worth(340) and result.worth(341)


def test_a_load_that_divides_evenly_needs_one_more_call():
    # 4 x 25 == 100: a tie is not a saving, as in accel.h (strictly greater).
    result = ab.breakeven(words=10, sw_cycles=35, hw_cycles=10, cycles_per_word=10)
    assert result.load_cycles == 100 and result.calls == 5
    assert not result.worth(4) and result.worth(5)


def test_a_fabric_that_is_not_faster_never_pays():
    for hw in (50, 80):
        result = ab.breakeven(words=1, sw_cycles=50, hw_cycles=hw)
        assert result.calls is None and not result.worth(10**9)


def test_a_free_load_pays_at_the_first_call():
    assert ab.breakeven(0, 10, 5).calls == 1


def test_the_default_cost_matches_the_firmware():
    header = (REPO / "sw/firmware/common/accel.h").read_text()
    assert f"#define MOSAIC_ACCEL_CYCLES_PER_WORD {ab.DEFAULT_CYCLES_PER_WORD}u" in header


def test_the_cli_prints_the_four_numbers(tmp_path):
    run = subprocess.run([sys.executable, "-m", "util.mosaic_gen.accel_breakeven", "--words", "2343",
                          "--sw", "300", "--hw", "25"], cwd=REPO, capture_output=True, text=True)
    assert run.returncode == 0, run.stderr
    assert re.search(r"stream words\s+2343", run.stdout) and re.search(r"load cycles\s+93720", run.stdout)
    assert re.search(r"saving per call\s+275", run.stdout) and re.search(r"break-even calls\s+341", run.stdout)
    stream = tmp_path / "d.hex"
    stream.write_text("fab0fab1\n00000001\n00000002\n")
    run = subprocess.run([sys.executable, "-m", "util.mosaic_gen.accel_breakeven", "--stream", str(stream),
                          "--sw", "10", "--hw", "10"], cwd=REPO, capture_output=True, text=True)
    assert run.returncode == 0 and "stream words      3" in run.stdout and "never" in run.stdout
