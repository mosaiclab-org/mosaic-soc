"""QoR feedback: what recorded runs support trying next, and what they do not."""
from __future__ import annotations

import json
from pathlib import Path

import pytest

from harness.agent_tools import AgentToolRegistry
from harness.physical import qor
from harness.physical.report import HARD_CHECKS

CLEAN = {**{k: 0 for k in HARD_CHECKS},
         "timing__setup__ws": 20.0, "timing__hold__ws": 0.1,
         "design__max_slew_violation__count": 0,
         "design__max_cap_violation__count": 0,
         "design__instance__area__class:stdcell": 1000.0,
         "design__die__area": 1_500_000, "power__total": 0.1}


def _run(tmp_path, name, metrics=None, **resolved):
    d = tmp_path / "runs" / name
    (d / "final").mkdir(parents=True)
    (d / "final/metrics.json").write_text(json.dumps({**CLEAN, **(metrics or {})}))
    (d / "resolved.json").write_text(json.dumps(
        {"DESIGN_NAME": "d", "PDK": "p", "CLOCK_PERIOD": 100.0,
         "GRT_DESIGN_REPAIR_MAX_SLEW_PCT": 30, **resolved}))
    return d


def _records(tmp_path, *runs):
    journal = tmp_path / "d.jsonl"
    for r in runs:
        entry, errors = qor.record_librelane(r)
        assert entry is not None, errors
        qor.append(journal, entry)
    records, notes = qor.load(journal)
    assert not notes
    return records


def _ecc(path: Path, *, state="passed", ws=6.893, tclk=20.0, name="full"):
    gate = lambda i, w: {"id": i, "state": state, "predicate": "p",
                         "timing_slack": {"ws_ns": w}}
    status = "PASS" if state == "passed" else "FAIL"
    path.write_text(json.dumps([{"report": "qor", "qor": {
        "design": "counter", "workspace": f"/w/proj/{name}", "tclk_ns": tclk,
        "feasibility": {"status": status, "gates": [
            gate("GATE_SETUP_SLACK", ws), gate("GATE_HOLD_SLACK", 0.05)]},
        "scalar_summary": {"score": 98.5},
        "qor_record": {"power": {"value": None}, "timing": {"value": 100.0}},
        "diagnoses": []}}]))
    return path


def test_a_run_without_its_settings_is_refused(tmp_path):
    run = _run(tmp_path, "a")
    (run / "resolved.json").unlink()
    entry, errors = qor.record_librelane(run)
    assert entry is None and "teaches nothing" in errors[0]


def test_a_record_survives_the_run_directory(tmp_path):
    import shutil
    run = _run(tmp_path, "a")
    records = _records(tmp_path, run)
    shutil.rmtree(run)
    out = qor.feedback(records, "d", flow="librelane")
    assert out["best"]["run"] == "a" and out["accepted"] == 1


def test_the_same_run_is_recorded_once(tmp_path):
    run = _run(tmp_path, "a")
    assert len(_records(tmp_path, run, run)) == 1


def test_spare_setup_slack_moves_the_clock_halfway(tmp_path):
    out = qor.feedback(_records(tmp_path, _run(tmp_path, "a")), "d", flow="librelane")
    # 100 ns with 20 ns to spare: halfway to 80.
    assert (out["next"]["knob"], out["next"]["value"]) == ("clock_period_ns", 90.0)
    assert out["next"]["evidence"] == ["a"]


def test_a_period_that_failed_bounds_the_next_one(tmp_path):
    out = qor.feedback(_records(
        tmp_path, _run(tmp_path, "a"),
        _run(tmp_path, "b", {"timing__setup__ws": -1.0}, CLOCK_PERIOD=88.0)),
        "d", flow="librelane")
    assert out["next"]["value"] == 94.0
    assert out["failures"] == {"b": ["setup-slack"]}
    assert "already failed" in out["next"]["why"]


def test_a_step_too_small_to_matter_is_not_suggested(tmp_path):
    out = qor.feedback(_records(
        tmp_path, _run(tmp_path, "a", {"timing__setup__ws": 2.0})),
        "d", flow="librelane")
    assert out["next"] is None and any("Density" in n for n in out["notes"])


def test_the_better_accepted_run_is_the_one_built_on(tmp_path):
    out = qor.feedback(_records(
        tmp_path, _run(tmp_path, "a"),
        _run(tmp_path, "b", {"timing__setup__ws": 10.0}, CLOCK_PERIOD=80.0)),
        "d", flow="librelane")
    assert out["best"]["run"] == "b" and out["next"]["value"] == 75.0
    assert [e["setting"] for e in out["experiments"]] == ["CLOCK_PERIOD"]


def test_a_failed_setup_asks_for_a_period_that_would_have_met_it(tmp_path):
    out = qor.feedback(_records(
        tmp_path, _run(tmp_path, "a", {"timing__setup__ws": -10.0})),
        "d", flow="librelane")
    assert (out["next"]["knob"], out["next"]["value"]) == ("clock_period_ns", 115.5)


def test_a_slew_failure_asks_for_more_repair_margin(tmp_path):
    out = qor.feedback(_records(
        tmp_path, _run(tmp_path, "a", {"design__max_slew_violation__count": 9})),
        "d", flow="librelane")
    assert (out["next"]["knob"], out["next"]["value"]) == ("repair_margin_pct", 40)


def test_a_drc_failure_gets_no_knob(tmp_path):
    out = qor.feedback(_records(
        tmp_path, _run(tmp_path, "a", {HARD_CHECKS[0]: 3})), "d", flow="librelane")
    assert out["next"] is None and any("drc-triage" in n for n in out["notes"])


def test_pdks_are_not_mixed(tmp_path):
    records = _records(tmp_path, _run(tmp_path, "a"), _run(tmp_path, "b", PDK="q"))
    out = qor.feedback(records, "d", flow="librelane")
    assert out["best"] is None and "several PDKs" in out["notes"][0]
    assert qor.feedback(records, "d", flow="librelane", pdk="q")["best"]["run"] == "b"


def test_ecc_and_librelane_records_stay_apart(tmp_path):
    entry, errors = qor.record_ecc(_ecc(tmp_path / "q.json"))
    assert not errors
    out = qor.feedback([entry], "counter", flow="ecc")
    assert out["best"]["run"] == "proj/full"
    assert out["next"]["value"] == 16.6            # 20 ns, 6.893 to spare
    assert any("not measured: power" in n for n in out["notes"])
    assert qor.feedback([entry], "counter", flow="librelane")["runs"] == 0


def test_an_ecc_run_that_failed_a_gate_is_not_accepted(tmp_path):
    entry, _ = qor.record_ecc(_ecc(tmp_path / "q.json", state="failed"))
    assert entry["accepted"] is False


@pytest.mark.parametrize("text", ["", "[]", "{}", '{"qor": 3}', "not json"])
def test_a_file_that_is_no_ecc_report_is_refused(tmp_path, text):
    (tmp_path / "q.json").write_text(text)
    entry, errors = qor.record_ecc(tmp_path / "q.json")
    assert entry is None and "not an ECC QoR report" in errors[0]


def test_a_damaged_line_is_reported_and_the_rest_is_read(tmp_path):
    _records(tmp_path, _run(tmp_path, "a"))
    with (tmp_path / "d.jsonl").open("a") as fh:
        fh.write('{"schema": 1\n')
    records, notes = qor.load(tmp_path / "d.jsonl")
    assert len(records) == 1 and "d.jsonl:2 ignored" in notes[0]


def test_the_agent_tool_reads_the_journal_and_nothing_else(tmp_path):
    registry = AgentToolRegistry(tmp_path, allow_write=False, allow_execute=False)
    empty = registry.execute("qor_feedback", {"design": "d"})
    assert empty.ok and empty.details["runs"] == 0
    entry, _ = qor.record_librelane(_run(tmp_path, "a"))
    qor.append(qor.journal_path(tmp_path, "d"), entry)
    out = registry.execute("qor_feedback", {"design": "d"})
    assert out.details["next"]["value"] == 90.0
    with pytest.raises(ValueError):
        registry.execute("qor_feedback", {"design": "../../etc/x"})
