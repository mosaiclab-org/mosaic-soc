"""The ECC project writer (harness/physical/ecc.py).

ECC itself is not installed in CI and nothing here runs it. These tests pin
the project format to what ECC's README and config reference describe, and
the refusals that keep a design off a flow it has no profile for.
"""
from __future__ import annotations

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
    render_timing,
    write_project,
)


def _project(**kw):
    base = dict(name="mosaic_ics55_probe", top="mosaic_soc", pdk="ics55",
                sources=["/abs/a.sv", "/abs/b.v"], include_dirs=["/abs/inc"],
                clock_port="clk_i", period_ns=20.0)
    base.update(kw)
    return EccProject(**base)


def test_ics55_and_ihp_map_to_eccs_builtin_names():
    assert ECC_PDKS == {"ics55": "ics55", "ihp-sg13g2": "sg13g2"}


@pytest.mark.parametrize("pdk", ["gf180mcu", "sky130", None])
def test_a_pdk_ecc_has_no_profile_for_is_refused(pdk):
    gap = ecc_gap(pdk)
    assert gap and "no built-in profile" in gap
    assert project_errors(_project(pdk=pdk))


def test_ecc_toml_is_valid_toml_with_the_readme_layout():
    doc = tomllib.loads(render_ecc_toml(_project(pdk_root="/pdk/ics55")))
    assert doc["design"] == {"name": "mosaic_ics55_probe", "top": "mosaic_soc",
                             "rtl": ["mosaic.f"], "sdc": "timing.tcl"}
    assert doc["pdk"] == {"name": "ics55", "root": "/pdk/ics55"}
    assert doc["flow"] == {"preset": "syn_sta"}


def test_ihp_uses_eccs_sg13g2_name():
    doc = tomllib.loads(render_ecc_toml(_project(pdk="ihp-sg13g2")))
    assert doc["pdk"]["name"] == "sg13g2"


def test_no_root_leaves_it_to_the_environment():
    doc = tomllib.loads(render_ecc_toml(_project()))
    assert "root" not in doc["pdk"]
    assert "ECC_PDK_ROOT" in render_ecc_toml(_project())


def test_timing_input_is_five_toml_strings_not_tcl():
    doc = tomllib.loads(render_timing(_project(period_ns=12.5)))
    assert set(doc) == {"primary_clocks", "generated_clocks", "clock_groups",
                        "io_constraints", "timing_exceptions"}
    assert doc["primary_clocks"].strip() == (
        "create_clock -name CLK_clk_i -period 12.5 [get_ports clk_i]")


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
    assert sorted(p.name for p in out.iterdir()) == ["ecc.toml", "mosaic.f", "timing.tcl"]
    assert "ecc check --project" in capsys.readouterr().out


def test_the_ics55_probe_config_names_ics55():
    from harness.core import REPO_ROOT
    text = (REPO_ROOT / "configs/mosaic_ics55_probe.yaml").read_text()
    assert "pdk: ics55" in text and "target: simulation" in text
