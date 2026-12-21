"""The ECC project writer (harness/physical/ecc.py).

These tests pin the project format to what ECC 0.1.0-alpha.12 accepts, and the
refusals that keep a design off a flow it has no profile for. ECC is not
installed in CI, so the one test that asks ECC itself is skipped there.
"""
from __future__ import annotations

import shutil
import subprocess
import tomllib
from pathlib import Path

import pytest

from harness.physical.ecc import (
    ECC_PDKS,
    EccProject,
    ecc_gap,
    main,
    project_errors,
    read_librelane_fragment,
    render_ecc_toml,
    render_filelist,
    write_project,
)


def _project(**kw):
    base = dict(name="mosaic_ics55_probe", top="mosaic_soc", pdk="ics55",
                sources=["/abs/a.sv", "/abs/b.v"], include_dirs=["/abs/inc"],
                clock_port="clk_i", period_ns=20.0)
    base.update(kw)
    return EccProject(**base)


def test_only_the_pdk_eccs_command_line_accepts_is_mapped():
    assert ECC_PDKS == {"ics55": "ics55"}


@pytest.mark.parametrize("pdk", ["gf180mcu", "ihp-sg13g2", "sky130", None])
def test_a_pdk_ecc_has_no_profile_for_is_refused(pdk):
    gap = ecc_gap(pdk)
    assert gap and "does not accept" in gap
    assert project_errors(_project(pdk=pdk))


def test_ecc_toml_carries_everything_ecc_check_requires():
    doc = tomllib.loads(render_ecc_toml(_project(pdk_root="/pdk/ics55")))
    assert doc["design"] == {"name": "mosaic_ics55_probe", "top": "mosaic_soc",
                             "rtl": ["mosaic.f"], "clock_port": "clk_i",
                             "frequency_mhz": 50}
    assert doc["pdk"] == {"name": "ics55", "root": "/pdk/ics55"}
    assert doc["flow"] == {"preset": "syn_sta"}


def test_no_root_leaves_it_to_eccs_own_install():
    assert "root" not in tomllib.loads(render_ecc_toml(_project()))["pdk"]


def test_the_clock_row_gives_every_corner_the_same_frequency():
    doc = tomllib.loads(render_ecc_toml(_project(period_ns=12.5)))
    assert doc["design"]["frequency_mhz"] == 80
    assert doc["params"]["sdc"]["clock_list"].split() == [
        "clk_i", "MAX:80", "WCL:80", "MIN:80", "ML:80", "TYP:80"]


def test_filelist_puts_include_dirs_first_and_no_defines():
    text = render_filelist(_project())
    body = [l for l in text.splitlines() if not l.startswith("#")]
    assert body == ["+incdir+/abs/inc", "/abs/a.sv", "/abs/b.v"]
    assert not any(l.startswith("+define+") for l in body)


@pytest.mark.parametrize("change, needle", [
    (dict(preset="full"), "unknown ECC preset"),
    (dict(sources=[]), "no RTL sources"),
    (dict(period_ns=0), "greater than 0"),
    (dict(top="bad name"), "plain identifier"),
    (dict(sources=["/b/efpga/Fabric/eFPGA_top.v"]), "hard macro"),
])
def test_refusals(change, needle):
    assert any(needle in e for e in project_errors(_project(**change)))


def test_write_refuses_before_writing(tmp_path):
    with pytest.raises(ValueError):
        write_project(_project(pdk="gf180mcu"), tmp_path / "p")
    assert not (tmp_path / "p").exists()


def test_cli_converts_a_librelane_fragment(tmp_path, capsys):
    frag = tmp_path / "frag.yaml"
    frag.write_text("# GENERATED\nVERILOG_FILES:\n- /abs/a.sv\n- /abs/b.v\n"
                    "VERILOG_INCLUDE_DIRS:\n- /abs/inc\n")
    assert read_librelane_fragment(frag) == (["/abs/a.sv", "/abs/b.v"], ["/abs/inc"])
    out = tmp_path / "proj"
    assert main(["--name", "p", "--top", "mosaic_soc", "--pdk", "ics55",
                 "--from-filelist", str(frag), "--out", str(out)]) == 0
    assert sorted(p.name for p in out.iterdir()) == ["ecc.toml", "mosaic.f"]
    assert "ecc check --project" in capsys.readouterr().out


def test_the_ics55_probe_config_names_ics55():
    from harness.core import REPO_ROOT
    text = (REPO_ROOT / "configs/mosaic_ics55_probe.yaml").read_text()
    assert "pdk: ics55" in text and "target: simulation" in text


@pytest.mark.skipif(shutil.which("ecc") is None, reason="ECC is not installed")
def test_the_installed_ecc_accepts_a_generated_project(tmp_path):
    rtl = tmp_path / "counter.sv"
    rtl.write_text("module counter(input logic clk_i, output logic [7:0] q_o);\n"
                   "  always_ff @(posedge clk_i) q_o <= q_o + 8'd1;\nendmodule\n")
    out = tmp_path / "proj"
    write_project(_project(name="counter", top="counter", sources=[str(rtl)],
                           include_dirs=[]), out)
    done = subprocess.run(["ecc", "check", "--plain", "--project", str(out)],
                          capture_output=True, text=True, timeout=120)
    assert done.returncode == 0, done.stdout + done.stderr
