"""What past runs say to try next: quality of results (QoR) as agent feedback.

WHY THIS EXISTS. An agent that hardens a design reads one run at a time and
forgets it. `ppa` judges a run and `ledger` pairs runs, but both need the run
directories, which are 4 GB each and live on the machine that made them. The
runs published in this repository kept only `final/metrics.json`: their
settings are gone, so nothing can be learned from any pair of them.

TWO HALVES.
  * RECORD: one line of JSON per run, with its verdict, objectives and every
    setting. Made on the machine that ran it, small enough to copy or commit.
  * FEEDBACK: for one design, which run is best, what each single-setting
    experiment showed, and one next value to try per open question.

FEEDBACK IS ARITHMETIC, NOT A MODEL. Every suggestion names its rule and the
runs behind it, and moves one knob, so the run that follows is an experiment.
It launches nothing: a hardening run still needs `physical-intent optimize` and
a person's approval.

TWO FLOWS, NEVER MIXED. LibreLane records are judged by harness.physical.ppa.
ECC records carry ECC's own verdict, from `ecc report qor --json`. The gates
are different, so a record from one flow is never compared with the other.

ECC'S COMPOSITE SCORE IS RECORDED AND NOT OPTIMISED. An 8-bit counter scores
98.5 of 100 with its power dimension UNKNOWN: a high score can mean that little
was measured. The gates and the slack are used instead.
"""
from __future__ import annotations

import json
import math
from dataclasses import asdict, fields
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

from harness.physical.ppa import PPA, Gate, compare, evaluate, experiments

SCHEMA = 1

#: A clock step smaller than this is not worth a run of hours.
MIN_CLOCK_STEP = 0.03

#: LibreLane setting -> the optimizer knob that owns it.
_MARGIN_KEY = "GRT_DESIGN_REPAIR_MAX_SLEW_PCT"


# ── records ──────────────────────────────────────────────────────────

def record_librelane(run_dir: Path, *, repo_root: Optional[Path] = None
                     ) -> Tuple[Optional[Dict[str, Any]], List[str]]:
    """One finished LibreLane run as a record, or why it cannot be one."""

    ppa, errors = evaluate(Path(run_dir), repo_root=repo_root)
    if ppa is None:
        return None, errors
    if ppa.knobs is None or not ppa.design:
        return None, [f"{run_dir} has no resolved.json with a DESIGN_NAME: "
                      "without its settings a run teaches nothing. Record it "
                      "before the run directory is cleaned up"]
    entry = asdict(ppa)
    entry["run"] = Path(run_dir).resolve().name
    return {"schema": SCHEMA, "flow": "librelane", **entry,
            "accepted": ppa.accepted}, []


def record_ecc(report: Path) -> Tuple[Optional[Dict[str, Any]], List[str]]:
    """The output of `ecc report qor --json` as a record."""

    try:
        data = json.loads(Path(report).read_text())
        if isinstance(data, list):
            data = data[0]
        qor = data.get("qor", data)
        gates = [{"name": g["id"], "passed": g["state"] == "passed",
                  "detail": g["predicate"]} for g in qor["feasibility"]["gates"]]
        slack = {g["id"]: (g.get("timing_slack") or {}).get("ws_ns")
                 for g in qor["feasibility"]["gates"]}
        workspace = Path(qor["workspace"])
        entry = {
            "schema": SCHEMA, "flow": "ecc", "design": qor["design"],
            "run": f"{workspace.parent.name}/{workspace.name}",
            # An empty gate list is not a pass.
            "accepted": (bool(gates) and all(g["passed"] for g in gates)
                         and qor["feasibility"]["status"] == "PASS"),
            "gates": gates,
            "clock_period_ns": qor["tclk_ns"],
            "setup_ws_ns": slack.get("GATE_SETUP_SLACK"),
            "hold_ws_ns": slack.get("GATE_HOLD_SLACK"),
            "ecc_score": qor["scalar_summary"]["score"],
            "unmeasured": sorted(k for k, v in qor["qor_record"].items()
                                 if v["value"] is None),
            "diagnoses": [{"id": d["diagnosis_id"], "state": d["state"],
                           "severity": d["severity"],
                           "text": d["interpretation"]}
                          for d in qor.get("diagnoses", [])],
        }
    except (OSError, ValueError, KeyError, IndexError, TypeError,
            AttributeError) as exc:
        return None, [f"{report} is not an ECC QoR report "
                      f"(schema 3, ECC 0.1.0-alpha.12): {exc!r}"]
    return entry, []


def append(journal: Path, entry: Dict[str, Any]) -> bool:
    """Add a record. False when the identical record is already there."""

    if any(r == json.loads(json.dumps(entry)) for r in load(journal)[0]):
        return False
    journal.parent.mkdir(parents=True, exist_ok=True)
    with journal.open("a") as fh:
        fh.write(json.dumps(entry, sort_keys=True) + "\n")
    return True


def load(journal: Path) -> Tuple[List[Dict[str, Any]], List[str]]:
    """Every readable record, and a note for each line that is not one."""

    if not journal.is_file():
        return [], []
    records, notes = [], []
    for n, line in enumerate(journal.read_text().splitlines(), 1):
        if not line.strip():
            continue
        try:
            entry = json.loads(line)
            if entry["schema"] != SCHEMA or entry["flow"] not in ("librelane", "ecc"):
                raise ValueError("unknown schema or flow")
            records.append(entry)
        except (ValueError, KeyError, TypeError) as exc:
            notes.append(f"{journal.name}:{n} ignored: {exc!r}")
    return records, notes


def _ppa(entry: Dict[str, Any]) -> PPA:
    known = {f.name for f in fields(PPA)}
    data = {k: v for k, v in entry.items() if k in known}
    data["gates"] = tuple(Gate(**g) for g in entry["gates"])
    data["caveats"] = tuple(entry.get("caveats", ()))
    return PPA(**data)


# ── feedback ─────────────────────────────────────────────────────────

def _failing(entry: Dict[str, Any]) -> List[str]:
    return [g["name"] for g in entry["gates"] if not g["passed"]]


def _round_up(value: float) -> float:
    return math.ceil(value * 10 - 1e-9) / 10


def _next_clock(best: Dict[str, Any], records: List[Dict[str, Any]]
                ) -> Optional[Dict[str, Any]]:
    """Halfway from the best run's period to the fastest one still open."""

    period, slack = best.get("clock_period_ns"), best.get("setup_ws_ns")
    if not period or slack is None or slack <= 0:
        return None
    setup_gates = {"setup-slack", "GATE_SETUP_SLACK", "GATE_SETUP_NVP"}
    failed = [r for r in records if setup_gates & set(_failing(r))
              and (r.get("clock_period_ns") or period) < period]
    limit = max([period - slack] + [r["clock_period_ns"] for r in failed])
    value = _round_up((period + limit) / 2)
    if (period - value) / period < MIN_CLOCK_STEP:
        return None
    return {
        "knob": "clock_period_ns", "from": period, "value": value,
        "why": (f"{best['run']} closes {period:g} ns with {slack:.2f} ns to "
                f"spare; halfway to {limit:.1f} ns, "
                + ("the slowest period that already failed setup"
                   if failed and limit > period - slack else
                   "where that slack would be used up")),
        "evidence": [best["run"]] + [r["run"] for r in failed]}


def _repair(entry: Dict[str, Any], records: List[Dict[str, Any]]
            ) -> Optional[Dict[str, Any]]:
    """One knob for a run that failed, when a knob addresses the failure."""

    failing = set(_failing(entry))
    period, slack = entry.get("clock_period_ns"), entry.get("setup_ws_ns")
    if ({"setup-slack", "GATE_SETUP_SLACK"} & failing and period
            and slack is not None and slack < 0):
        return {"knob": "clock_period_ns", "from": period,
                "value": _round_up((period - slack) * 1.05),
                "why": (f"{entry['run']} misses setup by {-slack:.2f} ns; the "
                        "period that would have met it, plus 5%"),
                "evidence": [entry["run"]]}
    margin = (entry.get("knobs") or {}).get(_MARGIN_KEY)
    if {"max-slew", "max-cap"} & failing and margin is not None:
        clean = sorted({m for r in records if r["accepted"]
                        and (m := (r.get("knobs") or {}).get(_MARGIN_KEY))
                        is not None and m > margin})
        value = int(clean[0]) if clean else int(min(margin + 10, 90))
        if value <= margin:
            return None
        return {"knob": "repair_margin_pct", "from": margin, "value": value,
                "why": (f"{entry['run']} fails {sorted(failing & {'max-slew', 'max-cap'})}; "
                        + ("the smallest larger margin that has passed"
                           if clean else "ten points more repair margin")),
                "evidence": [entry["run"]]}
    return None


def _best(records: List[Dict[str, Any]]) -> Tuple[Dict[str, Any], List[str]]:
    """The accepted record to build on, and what could not be compared."""

    best, notes = records[0], []
    for r in records[1:]:
        if r["flow"] == "ecc":
            # ECC gives no die, cell area and energy to compare here; the
            # faster clock is the one claim its record supports.
            if (r["clock_period_ns"] or math.inf) < (best["clock_period_ns"] or math.inf):
                best = r
            continue
        result, refusals = compare(_ppa(r), _ppa(best))
        if result is None:
            notes.append(f"{r['run']} not compared with {best['run']}: "
                         + "; ".join(refusals))
        elif result["score"] > 0:
            best = r
    return best, notes


def feedback(records: List[Dict[str, Any]], design: str, *, flow: str,
             pdk: Optional[str] = None) -> Dict[str, Any]:
    """What the records of one design in one flow support, and one next step."""

    mine = [r for r in records if r["design"] == design and r["flow"] == flow
            and (pdk is None or r.get("pdk") == pdk)]
    out: Dict[str, Any] = {
        "design": design, "flow": flow, "runs": len(mine),
        "accepted": sum(r["accepted"] for r in mine), "best": None,
        "failures": {r["run"]: _failing(r) for r in mine if not r["accepted"]},
        "experiments": [], "next": None, "notes": []}
    pdks = sorted({str(r.get("pdk")) for r in mine})
    if len(pdks) > 1:
        out["notes"].append(f"records on several PDKs ({', '.join(pdks)}): "
                            "name one; runs are never compared across PDKs")
        return out
    if not mine:
        out["notes"].append("no records: record finished runs first "
                            "(physical-intent qor --record <run>)")
        return out

    if flow == "librelane":
        out["experiments"] = experiments([_ppa(r) for r in mine])
    accepted = [r for r in mine if r["accepted"]]
    if accepted:
        best, notes = _best(accepted)
        out["notes"] += notes
        out["best"] = {k: best.get(k) for k in (
            "run", "clock_period_ns", "setup_ws_ns", "hold_ws_ns", "die_mm2",
            "logic_um2", "energy_nj", "fmax_mhz", "power_basis", "ecc_score")
            if best.get(k) is not None}
        out["next"] = _next_clock(best, mine)
        if out["next"] is None:
            out["notes"].append(
                "no clock step is supported by the records. Density is the other "
                "knob: physical-intent floorplan gives the highest target known "
                "to route")
        if flow == "ecc":
            out["diagnoses"] = best["diagnoses"]
            out["notes"].append(
                "ECC's antenna and power-integrity steps are advisory and are "
                "not among its gates"
                + (f"; not measured: {', '.join(best['unmeasured'])}"
                   if best["unmeasured"] else ""))
        elif best.get("power_basis") != "workload":
            out["notes"].append("energy is from default switching activity, "
                                "not a workload")
    else:
        # The run that is closest to passing is the one to repair.
        nearest = min(mine, key=lambda r: len(_failing(r)))
        out["next"] = _repair(nearest, mine)
        if out["next"] is None:
            out["notes"].append(
                f"{nearest['run']} fails {_failing(nearest)}, which no knob "
                "here addresses: read its reports (drc-triage) before another run")
    return out


def journal_path(repo_root: Path, design: str) -> Path:
    if not design.replace("_", "a").replace("-", "a").isalnum():
        raise ValueError(f"{design!r} is not a design name")
    return Path(repo_root) / "build" / "qor" / f"{design}.jsonl"


def summary(result: Dict[str, Any]) -> str:
    text = (f"{result['design']} ({result['flow']}): {result['runs']} run(s), "
            f"{result['accepted']} accepted")
    if result["best"]:
        text += f"; best {result['best']['run']}"
    step = result["next"]
    return text + (f"; next: {step['knob']} {step['from']:g} -> {step['value']:g}"
                   if step else "; no next step from the records")
