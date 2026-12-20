# Copyright 2026 MOSAIC-SoC contributors
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
"""The accelerator library: its YAML, its flash entries and its table for
firmware (docs/efpga-acceleration.md)."""

import copy
import json
import struct
import sys
from pathlib import Path

import pytest
import yaml

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "util" / "mosaic_gen"))

import accel_library  # noqa: E402
import pack_flash  # noqa: E402
import software_gen  # noqa: E402
from mosaic_config import load_mosaic_yaml  # noqa: E402

LIBRARY = REPO / "configs" / "efpga" / "accel" / "library.yaml"
DEMO = REPO / "configs" / "mosaic_efpga_demo.yaml"


def _data():
    return copy.deepcopy(yaml.safe_load(LIBRARY.read_text()))


def _words(path, words):
    path.write_text("".join(f"{word:08x}\n" for word in words))
    return path


def test_the_example_library_is_valid_and_says_its_cycles_are_estimates():
    library = accel_library.load(LIBRARY)
    assert library.cycles_source == "estimate"
    assert [a.name for a in library.accelerators] == ["alu", "mac", "task_count"]
    assert [a.workload for a in library.accelerators] == [1, 2, 3]
    assert library.accelerators[1].saving == 275
    assert all((REPO / "tb/efpga" / a.design).is_file() for a in library.accelerators)


@pytest.mark.parametrize("edit, error", [
    (lambda d: d["accelerators"][1].update(name="alu"), "name: used twice"),
    (lambda d: d["accelerators"][1].update(workload=1), "workload: 1 used twice"),
    (lambda d: d["accelerators"][0].update(workload=70000), "workload: an integer from 0 to 65535"),
    (lambda d: d["accelerators"][0].update(workload=True), "workload: an integer"),
    (lambda d: d["accelerators"][0].update(preset="huge"), "preset 'huge'"),
    (lambda d: d["accelerators"][0].update(design="nope.v"), "design 'nope.v'"),
    (lambda d: d["accelerators"][0].update(design="../../README.md"), "design '../../README.md'"),
    (lambda d: d["accelerators"][0].update(sw_cycles=0), "sw_cycles: an integer of at least 1"),
    (lambda d: d["accelerators"][0].update(hw_cycles=-1), "hw_cycles: an integer of at least 0"),
    (lambda d: d["accelerators"][0].update(extra=1), "extra: unknown key"),
    (lambda d: d["accelerators"][0].pop("preset"), "preset: missing"),
    (lambda d: d.pop("cycles_source"), "cycles_source None not in"),
    (lambda d: d.update(accelerators=[]), "non-empty list"),
])
def test_a_wrong_library_is_refused_by_name(edit, error):
    data = _data()
    edit(data)
    with pytest.raises(accel_library.LibraryError, match=error.replace("(", r"\(")):
        accel_library.parse(data)


def test_large_is_a_known_preset():
    data = _data()
    data["accelerators"][0]["preset"] = "large"
    assert accel_library.parse(data).accelerators[0].preset == "large"


def test_the_stream_paths_name_each_design_and_a_missing_one(tmp_path):
    library = accel_library.load(LIBRARY)
    with pytest.raises(accel_library.LibraryError, match="no stream"):
        accel_library.stream_paths(library, tmp_path)
    for stem in ("alu_regs", "mac_regs", "task_count"):
        _words(tmp_path / f"{stem}.hex", [1])
        _words(tmp_path / f"{stem}.unload.hex", [1])
    got = accel_library.stream_paths(library, tmp_path)
    assert [(w, s.name, u.name) for w, s, u in got] == [
        (1, "alu_regs.hex", "alu_regs.unload.hex"), (2, "mac_regs.hex", "mac_regs.unload.hex"),
        (3, "task_count.hex", "task_count.unload.hex")]


def test_the_header_has_a_row_per_workload_with_its_tag(tmp_path):
    library = accel_library.load(LIBRARY)
    for k, stem in enumerate(("alu_regs", "mac_regs", "task_count")):
        _words(tmp_path / f"{stem}.hex", [0xFAB0FAB1, 5, 6, 7])
        _words(tmp_path / f"{stem}.unload.hex", [0xFAB0FAB1, 0xA0000 | 0x1230 + k, 9])
    header = accel_library.c_header(library, tmp_path)
    assert "#define MOSAIC_ACCEL_CYCLES_ARE_ESTIMATES 1" in header
    assert "{1u, 0x1230u, 3u, 40u, 12u}," in header and "{2u, 0x1231u, 3u, 300u, 25u}," in header
    assert header.rstrip().endswith("*/") and "{3u, 0x1232u, 3u, 90u, 30u}," in header


def _pack(tmp_path, library, **kwargs):
    artifacts = software_gen.generate_software_artifacts(load_mosaic_yaml(DEMO), tmp_path / "sw")
    images = {}
    for image in json.loads(artifacts.boot_manifest.read_text())["images"]:
        path = tmp_path / f"image_{image['image_id']}.bin"
        path.write_bytes(bytes([image["image_id"]]) * 8)
        images[int(image["image_id"])] = path
    return pack_flash.pack(artifacts.boot_manifest, images, tmp_path / "flash.bin", library=library, **kwargs)


def test_a_library_stream_is_a_kind_4_entry_with_its_workload_in_the_destination(tmp_path):
    unload, stream = [0xFAB0FAB1, 0xA0001234, 1], [0xFAB0FAB1, 2, 3, 4]
    library = [(7, _words(tmp_path / "s.hex", stream), _words(tmp_path / "u.hex", unload))]
    deployment = _pack(tmp_path, library)
    flash = (tmp_path / "flash.bin").read_bytes()
    _, _, header_size, count, *_ = pack_flash.HEADER.unpack_from(flash)
    entries = [pack_flash.ENTRY.unpack_from(flash, pack_flash.HEADER.size + k * pack_flash.ENTRY.size)
               for k in range(count)]
    kind, destination, size, offset, crc = entries[-1]
    assert (kind, destination, size) == (pack_flash.KIND_EFPGA_LIBRARY, 7, 4 * (len(unload) + len(stream)))
    assert pack_flash.KIND_EFPGA_LIBRARY == 4
    payload = flash[offset:offset + size]
    assert struct.unpack(f"<{len(payload) // 4}I", payload) == tuple(unload + stream)  # unload first
    assert crc == pack_flash.binascii.crc32(payload)
    record, = deployment["efpga_library"]
    assert (record["workload"], record["unload_words"], record["load_words"]) == (7, 3, 4)
    # Nothing else about the boot changed: no efpga stream was asked for.
    assert deployment["efpga_bitstream"] is None
    assert {k for k, *_ in entries} == {pack_flash.KIND_COPY, pack_flash.KIND_EFPGA_LIBRARY}


def test_the_library_shares_the_table_budget_and_refuses_bad_input(tmp_path, monkeypatch):
    stream, unload = _words(tmp_path / "s.hex", [1, 2]), _words(tmp_path / "u.hex", [1, 2])
    with pytest.raises(pack_flash.PackError, match="workload id 7 twice"):
        _pack(tmp_path, [(7, stream, unload), (7, stream, unload)])
    with pytest.raises(pack_flash.PackError, match="0 to 65535"):
        _pack(tmp_path, [(1 << 16, stream, unload)])
    (tmp_path / "bad.hex").write_text("1fab0fab1\n")
    with pytest.raises(pack_flash.PackError, match="not streams of 32-bit words"):
        _pack(tmp_path, [(1, tmp_path / "bad.hex", unload)])
    monkeypatch.setattr(pack_flash, "MAX_ENTRIES", 2)  # the two workers fill it
    with pytest.raises(pack_flash.PackError, match="the cold-boot loader takes 2"):
        _pack(tmp_path, [(1, stream, unload)])


def test_a_design_without_an_efpga_takes_no_library(tmp_path):
    artifacts = software_gen.generate_software_artifacts(
        load_mosaic_yaml(REPO / "configs" / "mosaic_wake_demo.yaml"), tmp_path / "sw")
    images = {}
    for image in json.loads(artifacts.boot_manifest.read_text())["images"]:
        path = tmp_path / f"image_{image['image_id']}.bin"
        path.write_bytes(b"\x01" * 8)
        images[int(image["image_id"])] = path
    stream = _words(tmp_path / "s.hex", [1, 2])
    with pytest.raises(pack_flash.PackError, match="no eFPGA"):
        pack_flash.pack(artifacts.boot_manifest, images, tmp_path / "f.bin", library=[(1, stream, stream)])


def test_cold_boot_skips_kind_4_before_it_reads_the_destination_as_an_address():
    c = (REPO / "sw/firmware/common/cold_boot.c").read_text()
    assert "#define MOSAIC_DEPLOY_EFPGA_LIBRARY 4u" in c
    skip = c.index("if (kind == MOSAIC_DEPLOY_EFPGA_LIBRARY) continue;")
    assert skip < c.index("(destination_address - MOSAIC_EFPGA_BASE)") and skip < c.index("kind != MOSAIC_DEPLOY_COPY")
    accel = (REPO / "sw/firmware/common/accel.h").read_text()
    assert f"#define MOSAIC_ACCEL_ENTRY_LIBRARY {pack_flash.KIND_EFPGA_LIBRARY}u" in accel
    assert f"#define MOSAIC_ACCEL_ENTRY_UNLOAD {pack_flash.KIND_EFPGA_UNLOAD}u" in accel


def test_the_cli_checks_and_refuses(tmp_path, capsys):
    assert accel_library.main(["check", str(LIBRARY)]) == 0
    assert "3 accelerators, cycles are estimates" in capsys.readouterr().out
    data = _data()
    data["accelerators"][0]["design"] = "nope.v"
    bad = tmp_path / "bad.yaml"
    bad.write_text(yaml.safe_dump(data))
    assert accel_library.main(["check", str(bad)]) == 1
    assert "nope.v" in capsys.readouterr().err
