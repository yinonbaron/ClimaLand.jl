#!/usr/bin/env python3
"""Fail-closed validator for the issue #93 dt225 failure diagnostic."""

import argparse
import hashlib
import json
import math
import sys
from pathlib import Path


REPORT_SCHEMA = "climaland-casa-clm5bgc-local-be-failure-diagnostic-v1"
FAILURE_SCHEMA = "climaland-casa-clm5bgc-local-phase-change-failure-v1"
SITE = "temperate_freezethaw"
TIMESTEP = 225.0
FORCING_INTERVAL = 1800
ATTEMPTED_STEP = 3656
ATTEMPTED_TIME = ATTEMPTED_STEP * TIMESTEP
COMPLETED_STEP = ATTEMPTED_STEP - 1
COMPLETED_TIME = COMPLETED_STEP * TIMESTEP


def _finite(value, label):
    if (
        isinstance(value, bool)
        or not isinstance(value, (int, float))
        or not math.isfinite(value)
    ):
        raise ValueError(f"{label} is not finite")
    return float(value)


def _close(left, right):
    return math.isclose(float(left), float(right), rel_tol=2e-12, abs_tol=1e-15)


def validate_failure_context(context):
    if context.get("schema") != FAILURE_SCHEMA:
        raise ValueError("failure context schema changed")
    if (
        context.get("attempted_step") != ATTEMPTED_STEP
        or not _close(context.get("attempted_time_seconds", math.nan), ATTEMPTED_TIME)
    ):
        raise ValueError("failure attempt identity changed")
    layer_count = context.get("layer_count")
    bottom_up = context.get("bottom_up_layer")
    top_down = context.get("top_down_layer")
    if (
        layer_count != 20
        or isinstance(bottom_up, bool)
        or not isinstance(bottom_up, int)
        or not 1 <= bottom_up <= layer_count
        or top_down != layer_count - bottom_up + 1
    ):
        raise ValueError("failure layer identity changed")
    if context.get("error_type") != "DomainError" or (
        "initial liquid storage is below residual"
        not in context.get("error_message", "")
    ):
        raise ValueError("failure exception identity changed")

    residual = _finite(
        context.get("residual_liquid_fraction"), "residual liquid fraction"
    )
    liquid = _finite(
        context.get("augmented_liquid_fraction"), "augmented liquid fraction"
    )
    ice = _finite(context.get("ice_fraction"), "ice fraction")
    _finite(context.get("internal_energy_J_m3"), "internal energy")
    density_ratio = _finite(
        context.get("density_ratio_ice_to_liquid"), "density ratio"
    )
    water = _finite(context.get("water_equivalent_fraction"), "water equivalent")
    expected_water = liquid + density_ratio * ice
    if not _close(water, expected_water):
        raise ValueError("failure water identity changed")
    if context.get("water_equivalent_feasible") is not (water >= residual):
        raise ValueError("failure water feasibility changed")
    if context.get("liquid_storage_feasible") is not (liquid >= residual):
        raise ValueError("failure liquid feasibility changed")

    lower = _finite(context.get("physical_transfer_lower"), "transfer lower")
    upper = _finite(context.get("physical_transfer_upper"), "transfer upper")
    if not _close(lower, -density_ratio * ice) or not _close(
        upper, liquid - residual
    ):
        raise ValueError("failure physical transfer bracket changed")
    zero_in_bracket = lower <= 0 <= upper
    if context.get("zero_transfer_in_physical_bracket") is not zero_in_bracket:
        raise ValueError("failure zero-transfer bracket identity changed")
    if context.get("state_unchanged_on_failure") is not True:
        raise ValueError("failure mutated native state")

    endpoints = context.get("endpoint_residuals", {})
    values = []
    for name in ("lower", "upper"):
        endpoint = endpoints.get(name, {})
        if (
            endpoint.get("evaluated") is not True
            or endpoint.get("finite") is not True
            or endpoint.get("error_type") is not None
            or endpoint.get("error_message") is not None
        ):
            raise ValueError(f"failure endpoint {name} was not evaluated")
        values.append(_finite(endpoint.get("value"), f"endpoint {name} residual"))
    opposite_signs = (
        values[0] != 0
        and values[1] != 0
        and math.copysign(1.0, values[0]) != math.copysign(1.0, values[1])
    )
    if endpoints.get("strict_opposite_signs") is not opposite_signs:
        raise ValueError("failure endpoint sign metadata changed")
    return context


def validate_report(report):
    expected = {
        "schema": REPORT_SCHEMA,
        "accepted": True,
        "diagnostic_only": True,
        "site": SITE,
        "integration_timestep_seconds": TIMESTEP,
        "forcing_interval_seconds": FORCING_INTERVAL,
        "expected_failure_attempted_step": ATTEMPTED_STEP,
        "expected_failure_attempted_time_seconds": ATTEMPTED_TIME,
        "completed_step_count": COMPLETED_STEP,
        "completed_time_seconds": COMPLETED_TIME,
        "production_timestep_selected": False,
    }
    for name, value in expected.items():
        if report.get(name) != value:
            if name == "production_timestep_selected":
                raise ValueError("production timestep must remain unselected")
            raise ValueError(f"failure diagnostic contract changed: {name}")
    validate_failure_context(report.get("failure", {}))
    return report


def validate_file(path):
    report_path = Path(path).resolve()
    with report_path.open(encoding="utf-8") as stream:
        report = json.load(stream)
    validate_report(report)
    artifacts = report.get("artifact")
    if not isinstance(artifacts, dict) or not artifacts:
        raise ValueError("failure diagnostic artifact chain is absent")
    for name, record in artifacts.items():
        artifact_path = Path(record.get("path", "")).resolve()
        if not artifact_path.is_file():
            raise ValueError(f"failure diagnostic artifact is absent: {name}")
        digest = hashlib.sha256(artifact_path.read_bytes()).hexdigest()
        if record.get("sha256") != digest:
            raise ValueError(f"failure diagnostic artifact hash changed: {name}")
    return report


def main(arguments=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("report")
    args = parser.parse_args(arguments)
    try:
        validate_file(args.report)
    except (KeyError, OSError, TypeError, ValueError, json.JSONDecodeError) as error:
        print(f"local-BE failure diagnostic validation failed: {error}", file=sys.stderr)
        return 1
    print("local-BE dt225 failure diagnostic accepted")
    return 0


if __name__ == "__main__":
    sys.exit(main())
