#!/usr/bin/env python3
"""Fail-closed validator for the bounded corrected-precipitation replay."""

import argparse
import hashlib
import json
import math
import sys
from pathlib import Path

from validate_nonphase_water_budget_replay import validate_budget
from workflow import LOCAL_PHASE_CHANGE_POLICY


SCHEMA = "climaland-casa-clm5bgc-precipitation-sign-replay-v1"
SITE = "temperate_freezethaw"
DT = 225.0
TARGET_STEPS = (12946, 12947)
TARGET_TIMES = (2912850.0, 2913075.0)
ROUND_EPS = 2.220446049250313e-16
PHASE_ALLOWANCE = 64 * ROUND_EPS
INVARIANT_SCHEMA = "climaland-casa-clm5bgc-per-step-hydrology-invariants-v1"
INVARIANT_POLICY = {
    "checked_states": "initial state and every completed integration step",
    "finite_fields": ["soil.ρe_int", "soil.ϑ_l", "soil.θ_i", "reconstructed_soil_temperature"],
    "negative_roundoff_allowance_fraction": PHASE_ALLOWANCE,
    "temperature_acceptance": "finite successful reconstruction; extrema recorded without a policy range",
}
COUNTER_NAMES = (
    "completed_step_count",
    "layer_solve_count",
    "phase_active_count",
    "bound_active_count",
    "variational_inequality_bound_count",
    "upper_bound_variational_inequality_count",
    "lower_bound_variational_inequality_count",
    "representability_limited_count",
)
SNAPSHOT_NAMES = COUNTER_NAMES + (
    "maximum_absolute_water_equivalent_error",
    "maximum_water_equivalent_tolerance",
    "maximum_water_equivalent_error_to_tolerance_ratio",
    "maximum_absolute_internal_energy_error_J_m3",
)


def finite(value, label):
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
        raise ValueError(f"{label} is not finite")
    return float(value)


def valid_sha(value):
    return isinstance(value, str) and len(value) == 64 and all(c in "0123456789abcdef" for c in value)


def validate_target(record, step, time):
    if record.get("attempted_step") != step or record.get("attempted_time_seconds") != time:
        raise ValueError("corrected replay target timing changed")
    budget = validate_budget(
        record.get("nonphase_water_budget", {}),
        pre_step_time=(step - 1) * DT,
        callback_time=time,
    )
    state = record.get("top_layer_post_nonphase", {})
    liquid = finite(state.get("augmented_liquid_fraction"), "target liquid")
    ice = finite(state.get("ice_fraction"), "target ice")
    ratio = finite(state.get("density_ratio_ice_to_liquid"), "target density ratio")
    residual = finite(state.get("residual_liquid_fraction"), "target residual liquid")
    water = liquid + ratio * ice
    if state.get("water_equivalent_fraction") != water or water < residual:
        raise ValueError("corrected replay target water feasibility changed")
    lower = -ratio * ice
    upper = liquid - residual
    if state.get("physical_transfer_lower") != lower or state.get("physical_transfer_upper") != upper or lower > upper:
        raise ValueError("corrected replay target phase bracket changed")
    context = budget["instantaneous_context"]
    liquid_precip = finite(context.get("liquid_precipitation_flux_m_s"), "target rain")
    snow = finite(context.get("snow_precipitation_flux_m_s"), "target snow")
    if liquid_precip >= 0 or snow > 0 or (snow == 0 and math.copysign(1.0, snow) != 1.0):
        raise ValueError("corrected replay native precipitation sign changed")
    nonmutation = record.get("observer_nonmutation", {})
    for name in ("state_before", "state_after", "cache_before", "cache_after"):
        if not valid_sha(nonmutation.get(name)):
            raise ValueError("corrected replay observer digest changed")
    if nonmutation["state_before"] != nonmutation["state_after"] or nonmutation["cache_before"] != nonmutation["cache_after"]:
        raise ValueError("corrected replay observer mutated state or cache")
    counters = record.get("phase_counter_delta", {})
    if counters.get("completed_step_count") != 1 or counters.get("layer_solve_count") != 20 or counters.get("failure_before") is not None or counters.get("failure_after") is not None:
        raise ValueError("corrected replay phase counter delta changed")
    if record.get("local_phase_succeeded") is not True:
        raise ValueError("corrected replay local phase did not succeed")
    endpoint = record.get("top_layer_endpoint", {})
    endpoint_liquid = finite(endpoint.get("augmented_liquid_fraction"), "endpoint liquid")
    endpoint_ice = finite(endpoint.get("ice_fraction"), "endpoint ice")
    endpoint_energy = finite(endpoint.get("internal_energy_J_m3"), "endpoint energy")
    initial_energy = finite(state.get("internal_energy_J_m3"), "target energy")
    if endpoint.get("density_ratio_ice_to_liquid") != ratio or endpoint.get("residual_liquid_fraction") != residual:
        raise ValueError("corrected replay endpoint parameter identity changed")
    endpoint_water = endpoint_liquid + ratio * endpoint_ice
    endpoint_lower = -ratio * endpoint_ice
    endpoint_upper = endpoint_liquid - residual
    if endpoint.get("water_equivalent_fraction") != endpoint_water or endpoint.get("physical_transfer_lower") != endpoint_lower or endpoint.get("physical_transfer_upper") != endpoint_upper:
        raise ValueError("corrected replay endpoint identities changed")
    if endpoint_liquid < residual or endpoint_ice < -PHASE_ALLOWANCE or endpoint_water < residual or endpoint_lower > endpoint_upper:
        raise ValueError("corrected replay endpoint is physically inadmissible")
    transfer = liquid - endpoint_liquid
    transfer_tolerance = 16 * ROUND_EPS * max(1.0, abs(ice), abs(endpoint_ice), abs(transfer / ratio))
    if not lower <= transfer <= upper or abs(endpoint_ice - (ice + transfer / ratio)) > transfer_tolerance:
        raise ValueError("corrected replay endpoint phase transfer changed")
    water_error = abs(endpoint_water - water)
    water_tolerance = 16 * ROUND_EPS * max(1.0, abs(water), abs(endpoint_water))
    if water_error > water_tolerance:
        raise ValueError("corrected replay endpoint water conservation changed")
    if endpoint_energy != initial_energy:
        raise ValueError("corrected replay endpoint energy changed")
    before = record.get("phase_counters_before", {})
    after = record.get("phase_counters_after", {})
    delta = record.get("phase_counter_delta", {})
    if before.get("failure") is not None or after.get("failure") is not None:
        raise ValueError("corrected replay phase counter failure changed")
    if set(before) != set(SNAPSHOT_NAMES) | {"failure"} or set(after) != set(SNAPSHOT_NAMES) | {"failure"}:
        raise ValueError("corrected replay phase counter schema changed")
    if before.get("completed_step_count") != step - 1 or before.get("layer_solve_count") != 20 * (step - 1) or after.get("completed_step_count") != step or after.get("layer_solve_count") != 20 * step:
        raise ValueError("corrected replay cumulative phase coverage changed")
    for name in COUNTER_NAMES:
        if isinstance(before.get(name), bool) or not isinstance(before.get(name), int) or isinstance(after.get(name), bool) or not isinstance(after.get(name), int):
            raise ValueError("corrected replay phase counter schema changed")
        if delta.get(name) != after[name] - before[name]:
            raise ValueError("corrected replay phase counter delta changed")
    if set(delta) != set(COUNTER_NAMES) | {"failure_before", "failure_after"}:
        raise ValueError("corrected replay phase counter delta changed")
    certificate_error = finite(after.get("maximum_absolute_water_equivalent_error"), "phase water error")
    certificate_tolerance = finite(after.get("maximum_water_equivalent_tolerance"), "phase water tolerance")
    certificate_ratio = finite(after.get("maximum_water_equivalent_error_to_tolerance_ratio"), "phase water ratio")
    if certificate_error < water_error or certificate_error > certificate_tolerance or certificate_ratio > 1:
        raise ValueError("corrected replay phase conservation certificate changed")
    if after.get("maximum_absolute_internal_energy_error_J_m3") != 0.0:
        raise ValueError("corrected replay phase energy certificate changed")
    return record


def validate_invariants(invariant):
    if invariant.get("schema") != INVARIANT_SCHEMA or invariant.get("policy") != INVARIANT_POLICY:
        raise ValueError("corrected replay invariant policy changed")
    if invariant.get("forcing_interval_seconds") != 1800 or invariant.get("integration_timestep_seconds") != DT:
        raise ValueError("corrected replay invariant timing changed")
    expected = TARGET_STEPS[-1] + 1
    if invariant.get("expected_state_count") != expected or invariant.get("checked_state_count") != expected:
        raise ValueError("corrected replay invariant coverage changed")
    if invariant.get("all_finite") is not True or invariant.get("accepted") is not True:
        raise ValueError("corrected replay invariant acceptance changed")
    minimum_temperature = finite(invariant.get("minimum_reconstructed_temperature_K"), "minimum invariant temperature")
    maximum_temperature = finite(invariant.get("maximum_reconstructed_temperature_K"), "maximum invariant temperature")
    minimum_liquid = finite(invariant.get("minimum_augmented_liquid_fraction"), "minimum invariant liquid")
    minimum_ice = finite(invariant.get("minimum_ice_fraction"), "minimum invariant ice")
    if minimum_temperature > maximum_temperature or minimum_liquid < -PHASE_ALLOWANCE or minimum_ice < -PHASE_ALLOWANCE:
        raise ValueError("corrected replay invariant extrema changed")
    return invariant


def validate_phase_record(record):
    if record.get("schema") != "climaland-casa-clm5bgc-local-phase-change-v1" or record.get("policy") != LOCAL_PHASE_CHANGE_POLICY or record.get("accepted") is not True:
        raise ValueError("corrected replay final phase record changed")
    if record.get("configured_timestep_seconds") != DT or record.get("expected_layer_count") != 20 or record.get("removed_explicit_phase_change_source_count") != 1:
        raise ValueError("corrected replay final phase policy changed")
    if record.get("completed_step_count") != TARGET_STEPS[-1] or record.get("layer_solve_count") != 20 * TARGET_STEPS[-1] or record.get("failure") is not None:
        raise ValueError("corrected replay final phase coverage changed")
    total_exceeded = record.get("residual_tolerance_exceeded_count")
    represented = record.get("certified_representability_residual_tolerance_exceeded_count")
    constrained = record.get("certified_variational_inequality_residual_tolerance_exceeded_count")
    uncertified = record.get("uncertified_residual_tolerance_exceeded_count")
    if any(isinstance(value, bool) or not isinstance(value, int) or value < 0 for value in (total_exceeded, represented, constrained, uncertified)) or total_exceeded != represented + constrained + uncertified or uncertified != 0:
        raise ValueError("corrected replay final phase residual certificate changed")
    water_ratio = finite(record.get("maximum_water_equivalent_error_to_tolerance_ratio"), "final phase water ratio")
    if water_ratio > 1 or record.get("maximum_absolute_internal_energy_error_J_m3") != 0.0:
        raise ValueError("corrected replay final phase conservation changed")
    return record


def validate_report(report):
    expected = {
        "schema": SCHEMA,
        "accepted": True,
        "diagnostic_only": True,
        "site": SITE,
        "integration_timestep_seconds": DT,
        "completed_step_count": TARGET_STEPS[-1],
        "completed_time_seconds": TARGET_TIMES[-1],
        "observer_call_count": TARGET_STEPS[-1],
        "production_timestep_selected": False,
        "no_callback_after_target": True,
    }
    for name, value in expected.items():
        if report.get(name) != value:
            raise ValueError(f"corrected replay contract changed: {name}")
    targets = report.get("target", ())
    if len(targets) != 2:
        raise ValueError("corrected replay target coverage changed")
    for record, step, time in zip(targets, TARGET_STEPS, TARGET_TIMES):
        validate_target(record, step, time)
    if targets[0]["phase_counters_after"] != targets[1]["phase_counters_before"]:
        raise ValueError("corrected replay phase counter continuity changed")
    validate_invariants(report.get("state_invariants", {}))
    phase_record = validate_phase_record(report.get("local_phase_change", {}))
    final_snapshot = targets[-1]["phase_counters_after"]
    for name in SNAPSHOT_NAMES:
        if phase_record.get(name) != final_snapshot[name]:
            raise ValueError("corrected replay final phase cross-link changed")
    if phase_record.get("failure") != final_snapshot["failure"]:
        raise ValueError("corrected replay final phase failure cross-link changed")
    if report.get("failure") is not None:
        raise ValueError("accepted corrected replay contains a failure")
    return report


def validate_rejected_report(report):
    if report.get("schema") != SCHEMA or report.get("accepted") is not False or report.get("production_timestep_selected") is not False:
        raise ValueError("corrected replay rejected evidence contract changed")
    failure = report.get("failure", {})
    required = ("stage", "last_accepted_step", "last_accepted_time_seconds", "attempted_step", "attempted_time_seconds", "observer_call_count", "exception_type", "exception_message", "phase_counters", "state_invariants")
    if any(name not in failure for name in required):
        raise ValueError("corrected replay rejected evidence is incomplete")
    stage = failure["stage"]
    if stage == "integration_step":
        valid_timing = failure["attempted_step"] == failure["last_accepted_step"] + 1 and failure["attempted_time_seconds"] == failure["attempted_step"] * DT
    elif stage in ("setup", "initial_invariant"):
        valid_timing = failure["last_accepted_step"] == 0 and failure["last_accepted_time_seconds"] == 0.0
    elif stage == "post_loop_validation":
        valid_timing = failure["attempted_step"] == failure["last_accepted_step"] and failure["attempted_time_seconds"] == failure["last_accepted_time_seconds"]
    else:
        valid_timing = False
    if not valid_timing:
        raise ValueError("corrected replay rejected timing changed")
    return report


def validate_file(path):
    report_path = Path(path).resolve()
    report = json.loads(report_path.read_text(encoding="utf-8"))
    (validate_report if report.get("accepted") is True else validate_rejected_report)(report)
    for name, record in report.get("artifact", {}).items():
        artifact = Path(record.get("path", "")).resolve()
        if not artifact.is_file() or hashlib.sha256(artifact.read_bytes()).hexdigest() != record.get("sha256"):
            raise ValueError(f"corrected replay artifact changed: {name}")
    return report


def main(arguments=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("report")
    args = parser.parse_args(arguments)
    try:
        report = validate_file(args.report)
    except (OSError, TypeError, ValueError, json.JSONDecodeError) as error:
        print(f"corrected precipitation-sign replay validation failed: {error}", file=sys.stderr)
        return 1
    print("corrected precipitation-sign replay evidence accepted")
    return 0 if report["accepted"] else 1


if __name__ == "__main__":
    sys.exit(main())
