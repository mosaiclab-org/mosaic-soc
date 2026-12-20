#!/usr/bin/env python3
"""The accelerator library: which designs the SoC keeps in flash, and what each
saves per call (docs/efpga-acceleration.md).

A library is a YAML file (configs/efpga/accel/library.yaml). Each accelerator
has a name, a design under tb/efpga, the fabric preset it is built for, a
workload id that firmware asks for, and the cycles of one call in software
and on the fabric. Those cycles are estimates unless `cycles_source` says
`measured`.

  python util/mosaic_gen/accel_library.py check LIBRARY.yaml
  python util/mosaic_gen/accel_library.py header LIBRARY.yaml STREAMS_DIR OUT.h
  python util/mosaic_gen/accel_library.py pack-args LIBRARY.yaml STREAMS_DIR

STREAMS_DIR holds <design>.hex and <design>.unload.hex of each design
(util/mosaic_gen/efpga_gen.py). `pack-args` prints the --accel options of
pack_flash.py; `header` writes accel_library.h, the table that
sw/firmware/common/accel.h reads for the tag and the cycles of each workload.
"""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
import sys

import yaml

REPO = Path(__file__).resolve().parents[2]
DESIGNS = REPO / "tb" / "efpga"
PRESETS = REPO / "configs" / "efpga"
CYCLES_SOURCES = ("estimate", "measured")
KEYS = {"name", "design", "preset", "workload", "sw_cycles", "hw_cycles"}
MAX_WORKLOAD = 0xFFFF  # the destination word of a kind-4 entry holds it


class LibraryError(ValueError):
    pass


@dataclass(frozen=True)
class Accelerator:
    name: str
    design: str  # a path under tb/efpga
    preset: str
    workload: int
    sw_cycles: int  # one call, in software
    hw_cycles: int  # one call, on the fabric

    @property
    def stem(self) -> str:
        return Path(self.design).stem

    @property
    def saving(self) -> int:
        """Cycles one call saves; negative when the fabric is slower."""
        return self.sw_cycles - self.hw_cycles


@dataclass(frozen=True)
class Library:
    cycles_source: str
    accelerators: tuple[Accelerator, ...]


def _int(value) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


def parse(data, designs: Path = DESIGNS, presets: Path = PRESETS) -> Library:
    """The library of ``data`` (a loaded YAML). Raises LibraryError naming
    every problem found, one per line."""
    errors: list[str] = []
    if not isinstance(data, dict) or not isinstance(data.get("accelerators"), list) or not data["accelerators"]:
        raise LibraryError("library: a mapping with a non-empty list `accelerators`")
    source = data.get("cycles_source")
    if source not in CYCLES_SOURCES:
        errors.append(f"cycles_source {source!r} not in {list(CYCLES_SOURCES)}: say whether the cycles are estimates")
    for key in set(data) - {"accelerators", "cycles_source"}:
        errors.append(f"{key}: unknown key")
    found, names, workloads = [], set(), set()
    for k, item in enumerate(data["accelerators"]):
        where = f"accelerators[{k}]"
        if not isinstance(item, dict):
            errors.append(f"{where}: not a mapping")
            continue
        where = f"{where} ({item.get('name')})"
        errors += [f"{where}.{key}: unknown key" for key in sorted(set(item) - KEYS)]
        errors += [f"{where}.{key}: missing" for key in sorted(KEYS - set(item))]
        if KEYS - set(item):
            continue
        before = len(errors)
        if not isinstance(item["name"], str) or not item["name"]:
            errors.append(f"{where}.name: a non-empty string")
        elif item["name"] in names:
            errors.append(f"{where}.name: used twice")
        names.add(item["name"])
        if not _int(item["workload"]) or not 0 <= item["workload"] <= MAX_WORKLOAD:
            errors.append(f"{where}.workload: an integer from 0 to {MAX_WORKLOAD}, got {item['workload']!r}")
        elif item["workload"] in workloads:
            errors.append(f"{where}.workload: {item['workload']} used twice")
        workloads.add(item["workload"])
        if not isinstance(item["preset"], str) or not (presets / f"{item['preset']}.csv").is_file():
            errors.append(f"{where}.preset {item['preset']!r}: no {presets.name}/<preset>.csv")
        design = item["design"]
        path = (designs / design).resolve() if isinstance(design, str) else None
        if path is None or designs.resolve() not in path.parents or path.suffix != ".v" or not path.is_file():
            errors.append(f"{where}.design {design!r}: no such .v file under {designs.name}")
        for key, least in (("sw_cycles", 1), ("hw_cycles", 0)):
            if not _int(item[key]) or item[key] < least:
                errors.append(f"{where}.{key}: an integer of at least {least}, got {item[key]!r}")
        if len(errors) == before:
            found.append(Accelerator(**{key: item[key] for key in KEYS}))
    if errors:
        raise LibraryError("\n".join(errors))
    return Library(source, tuple(found))


def load(path: Path, designs: Path = DESIGNS, presets: Path = PRESETS) -> Library:
    return parse(yaml.safe_load(Path(path).read_text()), designs, presets)


def stream_paths(library: Library, streams: Path) -> list[tuple[int, Path, Path]]:
    """The (workload id, stream, unload) of each accelerator, which is what
    pack_flash.pack takes as ``library`` and becomes one kind-4 flash entry
    each. Raises LibraryError for a stream that is not in ``streams``."""
    streams, out, missing = Path(streams), [], []
    for acc in library.accelerators:
        paths = streams / f"{acc.stem}.hex", streams / f"{acc.stem}.unload.hex"
        missing += [str(p) for p in paths if not p.is_file()]
        out.append((acc.workload, *paths))
    if missing:
        raise LibraryError("no stream: " + ", ".join(missing))
    return out


def tag_of(unload: Path) -> int:
    """The tag of a design, the low 16 bits of the second word of its unload."""
    words = unload.read_text().split()
    if len(words) < 2:
        raise LibraryError(f"{unload}: not an unload stream")
    return int(words[1], 16) & 0xFFFF


def c_header(library: Library, streams: Path) -> str:
    """accel_library.h: the table of sw/firmware/common/accel.h, one row
    {workload, tag, unload_words, sw_cycles, hw_cycles} per accelerator."""
    rows = []
    for acc, (workload, stream, unload) in zip(library.accelerators, stream_paths(library, streams)):
        rows.append(f"    {{{workload}u, 0x{tag_of(unload):04X}u, {len(unload.read_text().split())}u, "
                    f"{acc.sw_cycles}u, {acc.hw_cycles}u}},  /* {acc.name}: {acc.design} on {acc.preset} */")
    return ("/* Generated by util/mosaic_gen/accel_library.py: do not edit. */\n"
            f"/* The cycles are {library.cycles_source}s. */\n"
            "#define MOSAIC_ACCEL_CYCLES_ARE_ESTIMATES "
            f"{1 if library.cycles_source == 'estimate' else 0}\n"
            "#define MOSAIC_ACCEL_LIBRARY_ROWS \\\n"
            + " \\\n".join(row for row in rows) + "\n")


def main(argv=None) -> int:
    argv = list(sys.argv[1:] if argv is None else argv)
    try:
        if len(argv) == 2 and argv[0] == "check":
            library = load(Path(argv[1]))
            print(f"{argv[1]}: {len(library.accelerators)} accelerators, cycles are {library.cycles_source}s")
        elif len(argv) == 3 and argv[0] == "pack-args":
            library = load(Path(argv[1]))
            print(" ".join(f"--accel {w}={s},{u}" for w, s, u in stream_paths(library, Path(argv[2]))))
        elif len(argv) == 4 and argv[0] == "header":
            library = load(Path(argv[1]))
            Path(argv[3]).write_text(c_header(library, Path(argv[2])))
        else:
            print(__doc__.strip().split("\n\n")[2], file=sys.stderr)
            return 2
    except (LibraryError, OSError, yaml.YAMLError) as exc:
        print(exc, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
