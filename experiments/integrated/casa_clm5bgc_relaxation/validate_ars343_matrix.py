#!/usr/bin/env python3
"""Fail-closed validator for the bounded issue #93 ARS343 matrix."""

import argparse
import json
import math
import sys


SCHEMA = "climaland-casa-clm5bgc-ars343-bounded-refinement-v1"
TIMESTEPS = [900.0, 450.0, 225.0]
FORCING_SHA = "2b59a8dd877839dbcd4191a0bc24c6ad36fa186698f7c7c6f21540d1292553ee"
RESTART_BUNDLE_SHA = "ff2846ffaecee6dde3bce42a59a9a8450704113354036aa3dbe45dbd8de1a09a"
SITE_RESTART_SHA = "1a2a548d32081656f8caeaedbf9d0a2fb8adac486c52b1755f1484c9b639e46e"
PROVIDER_SHA = "2ea75e127caf2396ba3010b35fff8d7ad116d2e4fa0e4d1a63bd06d5dfe208f1"
RUNNER_SHA = "fafb7cf935a7b6855322d3a015bfae71ade81e92db7f1abd86c30d587398e27f"
CONFIG_SHA = "59b425de04b4f067023678ada4bcd271771426944593a22718be4381cc1a57a5"
ROUNDOFF_ALLOWANCE = 64 * math.ulp(1.0)
FAILURE_STATE_SCHEMA = "climaland-casa-clm5bgc-failed-hydrology-state-v1"
HYDROLOGY_FIELDS = {"soil.ϑ_l", "soil.θ_i"}
FIELDS = {
    "stock_kgC_m2": "endpoint_stock_kgC_m2",
    "cumulative_flux_kgC_m2": "cumulative_flux_kgC_m2",
    "temperature_K": "endpoint_temperature_K_bottom_up",
    "augmented_liquid_fraction": "endpoint_augmented_liquid_fraction_bottom_up",
    "ice_fraction": "endpoint_ice_fraction_bottom_up",
}


def expected_contract():
    return {
        "schema": SCHEMA,
        "site": "temperate_freezethaw",
        "day_count": 34,
        "forcing_interval_seconds": 1800,
        "integration_timestep_seconds": TIMESTEPS,
        "forcing_manifest_sha256": FORCING_SHA,
        "restart_bundle_sha256": RESTART_BUNDLE_SHA,
        "site_restart_sha256": SITE_RESTART_SHA,
        "provider_sha256": PROVIDER_SHA,
        "runner_sha256": RUNNER_SHA,
        "source_config_sha256": CONFIG_SHA,
        "integrator": {
            "family": "IMEX ARK",
            "imex_algorithm": "ARS343",
            "formal_order": 3,
            "explicit_stages": 4,
            "implicit_stages": 3,
            "fsal": False,
            "newton_max_iterations": 3,
            "jacobian_update_policy": "every_newton_iteration",
            "nonlinear_tolerance": None,
            "nonlinear_checker": "none",
            "line_search": "none",
            "linear_solver": "direct ldiv!",
            "tableau_cast_to_state_eltype": False,
        },
        "production_timestep_selected": False,
    }


def validate_contract(report):
    for name, value in expected_contract().items():
        if report.get(name) != value:
            raise ValueError(f"ARS343 matrix contract changed: {name}")
    return report


def finite_vector(values, label):
    if not isinstance(values, list) or not values:
        raise ValueError(f"{label} is absent")
    if any(
        isinstance(value, bool)
        or not isinstance(value, (int, float))
        or not math.isfinite(value)
        for value in values
    ):
        raise ValueError(f"{label} contains nonfinite values")
    return [float(value) for value in values]


def l2_difference(coarse, fine):
    return math.sqrt(sum((left - right) ** 2 for left, right in zip(coarse, fine)))


def close(left, right):
    return math.isclose(float(left), float(right), rel_tol=2e-12, abs_tol=1e-15)


def validate_failure_state(record):
    if not isinstance(record, dict) or record.get("schema") != FAILURE_STATE_SCHEMA:
        raise ValueError("failed hydrology state schema changed")
    completed_step = record.get("completed_step")
    layer_count = record.get("layer_count")
    bottom_up = record.get("bottom_up_layer_index")
    top_down = record.get("top_down_layer_index")
    if (
        isinstance(completed_step, bool)
        or not isinstance(completed_step, int)
        or completed_step < 0
    ):
        raise ValueError("failed hydrology state step is invalid")
    if (
        isinstance(layer_count, bool)
        or not isinstance(layer_count, int)
        or layer_count < 1
        or isinstance(bottom_up, bool)
        or not isinstance(bottom_up, int)
        or isinstance(top_down, bool)
        or not isinstance(top_down, int)
        or not 1 <= bottom_up <= layer_count
        or top_down != layer_count + 1 - bottom_up
    ):
        raise ValueError("failed hydrology state layer identity is invalid")
    time_seconds = record.get("time_seconds")
    value = record.get("value")
    if (
        isinstance(time_seconds, bool)
        or not isinstance(time_seconds, (int, float))
        or not math.isfinite(time_seconds)
        or time_seconds < 0
    ):
        raise ValueError("failed hydrology state time is invalid")
    if (
        record.get("field") not in HYDROLOGY_FIELDS
        or isinstance(value, bool)
        or not isinstance(value, (int, float))
        or not math.isfinite(value)
    ):
        raise ValueError("failed hydrology state value is invalid")
    allowance = record.get("roundoff_allowance_fraction")
    if not isinstance(allowance, (int, float)) or not close(
        allowance, ROUNDOFF_ALLOWANCE
    ):
        raise ValueError("failed hydrology state roundoff allowance changed")
    if value >= -ROUNDOFF_ALLOWANCE:
        raise ValueError("failed hydrology state is within roundoff allowance")
    return record


def validate_report(report):
    validate_contract(report)
    event = report.get("event_alignment", {})
    expected_event = {
        "initial_time_seconds": 0,
        "forcing_record_boundaries_aligned": True,
        "daily_boundaries_aligned": True,
        "rate_sampling": "start of every integration step before stepping",
        "endpoint_seconds": 34 * 86400,
    }
    if event != expected_event:
        raise ValueError("ARS343 matrix event alignment changed")

    levels = report.get("level", [])
    if [level.get("integration_timestep_seconds") for level in levels] != TIMESTEPS:
        raise ValueError("ARS343 matrix levels changed")
    for level, timestep in zip(levels, TIMESTEPS):
        steps = round(34 * 86400 / timestep)
        if (
            level.get("accepted") is not True
            or level.get("requested_steps") != steps
            or level.get("completed_steps") != steps
            or float(level.get("completed_time_seconds", math.nan)) != 34 * 86400
        ):
            raise ValueError(f"ARS343 {timestep:g}s level did not complete")
        if not math.isfinite(level.get("minimum_temperature_K", math.nan)) or not math.isfinite(
            level.get("maximum_temperature_K", math.nan)
        ):
            raise ValueError("ARS343 matrix temperature reconstruction is nonfinite")
        if level["minimum_temperature_K"] > level["maximum_temperature_K"]:
            raise ValueError("ARS343 matrix temperature extrema are reversed")
        if level.get("minimum_augmented_liquid_fraction", -math.inf) < -ROUNDOFF_ALLOWANCE:
            raise ValueError("ARS343 matrix liquid fraction is negative beyond roundoff")
        if level.get("minimum_ice_fraction", -math.inf) < -ROUNDOFF_ALLOWANCE:
            raise ValueError("ARS343 matrix ice fraction is negative beyond roundoff")
        invariants = level.get("per_step_hydrology_invariants", {})
        if (
            invariants.get("accepted") is not True
            or invariants.get("checked_state_count") != steps + 1
            or invariants.get("expected_state_count") != steps + 1
            or invariants.get("all_finite") is not True
        ):
            raise ValueError("ARS343 matrix per-step invariant coverage changed")
        for key in FIELDS.values():
            finite_vector(level.get(key), f"ARS343 {timestep:g}s {key}")

    comparisons = report.get("comparison", [])
    if len(comparisons) != 2:
        raise ValueError("ARS343 matrix comparisons changed")
    absolute_errors = []
    for index, comparison in enumerate(comparisons):
        coarse = levels[index]
        fine = levels[index + 1]
        if (
            comparison.get("coarse_timestep_seconds")
            != coarse["integration_timestep_seconds"]
            or comparison.get("fine_timestep_seconds")
            != fine["integration_timestep_seconds"]
        ):
            raise ValueError("ARS343 comparison identity changed")
        errors = {}
        for name, key in FIELDS.items():
            coarse_values = finite_vector(coarse[key], f"coarse {name}")
            fine_values = finite_vector(fine[key], f"fine {name}")
            if len(coarse_values) != len(fine_values):
                raise ValueError(f"ARS343 {name} vector width changed")
            absolute = l2_difference(coarse_values, fine_values)
            recorded = comparison.get("norm", {}).get(name, {})
            if not close(recorded.get("absolute_l2", math.nan), absolute):
                raise ValueError(f"ARS343 {name} L2 norm changed")
            errors[name] = absolute
        absolute_errors.append(errors)

    ratios = report.get("coarse_to_fine_error_reduction_ratio", {})
    calculated = {
        name: absolute_errors[0][name] / max(absolute_errors[1][name], math.ulp(1.0))
        for name in FIELDS
    }
    for name, value in calculated.items():
        if not close(ratios.get(name, math.nan), value):
            raise ValueError(f"ARS343 {name} refinement ratio changed")
    if report.get("all_family_l2_decrease") is not all(value > 1 for value in calculated.values()):
        raise ValueError("ARS343 all-family convergence decision changed")
    return report


def main(arguments=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("report")
    args = parser.parse_args(arguments)
    try:
        with open(args.report, encoding="utf-8") as stream:
            validate_report(json.load(stream))
    except (KeyError, OSError, TypeError, ValueError, json.JSONDecodeError) as error:
        print(f"ARS343 matrix validation failed closed: {error}", file=sys.stderr)
        return 1
    print("ARS343 bounded matrix accepted structurally")
    return 0


if __name__ == "__main__":
    sys.exit(main())
