#!/usr/bin/env python3
"""Fail-closed validator for the issue #93 dt225 nonphase water-budget replay."""

import argparse
import hashlib
import json
import math
import sys
from pathlib import Path


REPORT_SCHEMA = "climaland-casa-clm5bgc-nonphase-water-budget-replay-v1"
BUDGET_SCHEMA = "climaland-casa-clm5bgc-nonphase-water-budget-v1"
FAILURE_SCHEMA = "climaland-casa-clm5bgc-local-phase-change-failure-v1"
SITE = "temperate_freezethaw"
TIMESTEP = 225.0
FORCING_INTERVAL = 1800
ATTEMPTED_STEP = 12946
ATTEMPTED_TIME = ATTEMPTED_STEP * TIMESTEP
COMPLETED_STEP = ATTEMPTED_STEP - 1
COMPLETED_TIME = COMPLETED_STEP * TIMESTEP
MACHINE_EPSILON = sys.float_info.epsilon
EXPECTED_FAILURE = {
    "augmented_liquid_fraction": 0.07612600452816429,
    "ice_fraction": 0.0009195687309034097,
    "internal_energy_J_m3": -210954.95379587886,
    "density_ratio_ice_to_liquid": 0.9167000000000001,
    "water_equivalent_fraction": 0.07696897318378344,
    "residual_liquid_fraction": 0.07724496722221375,
    "physical_transfer_lower": -0.0008429686556191557,
    "physical_transfer_upper": -0.001118962694049458,
    "lower_endpoint_residual": -0.0008429686556191557,
    "upper_endpoint_residual": -0.001118962694049458,
}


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


def _require_close(left, right, label):
    if not _close(left, right):
        raise ValueError(f"{label} changed")


def validate_budget(
    budget,
    pre_step_time=COMPLETED_TIME,
    callback_time=ATTEMPTED_TIME,
):
    if budget.get("schema") != BUDGET_SCHEMA:
        raise ValueError("nonphase water-budget schema changed")
    timing = budget.get("timing", {})
    expected_timing = {
        "pre_step_accepted_time_seconds": pre_step_time,
        "callback_entry_post_nonphase_time_seconds": callback_time,
        "integration_timestep_seconds": TIMESTEP,
        "observer_order": "first_statement_before_local_phase_and_active_layer_read",
    }
    if timing != expected_timing:
        raise ValueError("nonphase water-budget timing changed")

    layer = budget.get("site_layer", {})
    if layer.get("bottom_up_layer") != 20 or layer.get("top_down_layer") != 1:
        raise ValueError("nonphase water-budget layer changed")
    density = _finite(layer.get("liquid_water_density_kg_m3"), "liquid density")
    thickness = _finite(layer.get("layer_thickness_m"), "layer thickness")
    ratio = _finite(layer.get("ice_to_liquid_density_ratio"), "density ratio")
    if density <= 0 or thickness <= 0 or ratio <= 0:
        raise ValueError("nonphase water-budget scale changed")

    state = budget.get("state_fraction", {})
    pre_liquid = _finite(state.get("pre_step_augmented_liquid"), "pre liquid")
    post_liquid = _finite(state.get("post_nonphase_augmented_liquid"), "post liquid")
    pre_ice = _finite(state.get("pre_step_ice"), "pre ice")
    post_ice = _finite(state.get("post_nonphase_ice"), "post ice")
    liquid_increment = post_liquid - pre_liquid
    ice_increment = post_ice - pre_ice
    ice_water_increment = ratio * ice_increment
    water_increment = liquid_increment + ice_water_increment
    _require_close(state.get("pre_step_water_equivalent"), pre_liquid + ratio * pre_ice, "pre water identity")
    _require_close(state.get("post_nonphase_water_equivalent"), post_liquid + ratio * post_ice, "post water identity")
    _require_close(state.get("liquid_increment"), liquid_increment, "liquid increment")
    _require_close(state.get("ice_increment"), ice_increment, "ice increment")
    _require_close(state.get("ice_water_equivalent_increment"), ice_water_increment, "ice water increment")
    _require_close(state.get("water_equivalent_increment"), water_increment, "water increment")

    increments = budget.get("actual_ars111_increment_fraction", {})
    explicit_liquid = _finite(increments.get("explicit_liquid"), "explicit liquid")
    explicit_ice = _finite(increments.get("explicit_ice"), "explicit ice")
    implicit_liquid = _finite(
        increments.get("implicit_liquid_aggregate_richards_and_subsurface_runoff"),
        "implicit liquid",
    )
    implicit_ice = _finite(increments.get("implicit_ice"), "implicit ice")
    _require_close(increments.get("explicit_ice_water_equivalent"), ratio * explicit_ice, "explicit ice water")
    _require_close(increments.get("implicit_ice_water_equivalent"), ratio * implicit_ice, "implicit ice water")
    reconstructed_water = explicit_liquid + implicit_liquid + ratio * (explicit_ice + implicit_ice)
    _require_close(increments.get("reconstructed_water_equivalent"), reconstructed_water, "reconstructed water")

    closure = budget.get("closure", {})
    if closure.get("accepted") is not True or closure.get("policy") != "16eps_scale_aware_exact_ars111_stored_stage_increments":
        raise ValueError("nonphase water-budget closure policy changed")
    reconstructed_liquid = explicit_liquid + implicit_liquid
    reconstructed_ice = explicit_ice + implicit_ice
    expected_errors = {
        "liquid_error": liquid_increment - reconstructed_liquid,
        "ice_error": ice_increment - reconstructed_ice,
        "water_equivalent_error": water_increment - reconstructed_water,
    }
    reconstructed = {
        "liquid_error": (liquid_increment, reconstructed_liquid),
        "ice_error": (ice_increment, reconstructed_ice),
        "water_equivalent_error": (water_increment, reconstructed_water),
    }
    ratios = []
    for name, error in expected_errors.items():
        _require_close(closure.get(name), error, name)
        tolerance_name = name.replace("error", "tolerance")
        tolerance = _finite(closure.get(tolerance_name), tolerance_name)
        actual, rebuilt = reconstructed[name]
        expected_tolerance = 16 * MACHINE_EPSILON * max(
            1.0, abs(actual), abs(rebuilt)
        )
        if tolerance != expected_tolerance:
            raise ValueError(f"{tolerance_name} formula changed")
        if abs(error) > tolerance:
            raise ValueError(f"{name} exceeds tolerance")
        ratios.append(abs(error) / tolerance)
    maximum_ratio = max(ratios)
    _require_close(closure.get("maximum_error_to_tolerance_ratio"), maximum_ratio, "closure ratio")
    if maximum_ratio > 1:
        raise ValueError("nonphase water-budget closure failed")

    mass = budget.get("mass_per_area_kg_m2", {})
    scale = density * thickness
    expected_mass = {
        "scale_kg_m2_per_fraction": scale,
        "liquid_increment": scale * liquid_increment,
        "ice_water_equivalent_increment": scale * ice_water_increment,
        "water_equivalent_increment": scale * water_increment,
        "explicit_liquid_increment": scale * explicit_liquid,
        "explicit_sublimation_ice_water_equivalent_increment": scale * ratio * explicit_ice,
        "implicit_liquid_aggregate_richards_and_subsurface_runoff": scale * implicit_liquid,
    }
    if set(mass) != set(expected_mass):
        raise ValueError("nonphase water-budget mass fields changed")
    for name, expected in expected_mass.items():
        _require_close(mass.get(name), expected, f"mass {name}")

    context = budget.get("instantaneous_context", {})
    if "not time integrated" not in context.get("interpretation", "") or "not a causal budget attribution" not in context.get("interpretation", ""):
        raise ValueError("instantaneous context interpretation changed")
    if context.get("vertical_richards_divergence") != "not separately evaluated; included in aggregate implicit liquid increment":
        raise ValueError("Richards context changed")
    if context.get("flux_units") != "m_s-1" or context.get("flux_sign_convention") != "negative surface water flux is downward into soil; positive is upward/outward":
        raise ValueError("instantaneous flux units/sign changed")
    if context.get("other_nonphase_water_sources") != "explicit ice increment is SoilSublimation; implicit liquid increment combines Richards transport and TOPMODEL subsurface runoff":
        raise ValueError("other nonphase source interpretation changed")
    expected_sources = [
        {"type": "TOPMODELSubsurfaceRunoff", "explicit": False},
        {"type": "SoilSublimation", "explicit": True},
    ]
    if context.get("retained_nonphase_soil_sources") != expected_sources:
        raise ValueError("retained nonphase source identity changed")
    for name in (
        "liquid_precipitation_flux_m_s",
        "infiltration_flux_m_s",
        "liquid_vapor_flux_m_s",
        "ice_vapor_flux_liquid_equivalent_m_s",
        "top_boundary_water_flux_m_s",
        "bottom_boundary_water_flux_m_s",
        "surface_runoff_flux_m_s",
        "subsurface_runoff_flux_m_s",
        "saturated_height_m",
    ):
        _finite(context.get(name), f"context {name}")
    return budget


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
        "observer_call_count": ATTEMPTED_STEP,
        "production_timestep_selected": False,
    }
    for name, value in expected.items():
        if report.get(name) != value:
            raise ValueError(f"nonphase replay contract changed: {name}")
    tableau = report.get("ars111_tableau", {})
    if tableau != {
        "explicit_weights": [1.0, 0.0],
        "implicit_weights": [0.0, 1.0],
        "increment_source": "stored CTS ARS111 T_exp/T_imp stages used by the accepted nonphase step",
    }:
        raise ValueError("ARS111 tableau evidence changed")
    mutation = report.get("observer_nonmutation", {})
    if mutation.get("checked_call_count") != ATTEMPTED_STEP or mutation.get("all_state_unchanged") is not True or mutation.get("all_cache_unchanged") is not True:
        raise ValueError("observer mutation evidence changed")
    for name in ("last_state_hash_before", "last_state_hash_after", "last_cache_hash_before", "last_cache_hash_after"):
        value = mutation.get(name, "")
        if not isinstance(value, str) or len(value) != 64:
            raise ValueError("observer mutation hash changed")
    if mutation["last_state_hash_before"] != mutation["last_state_hash_after"] or mutation["last_cache_hash_before"] != mutation["last_cache_hash_after"]:
        raise ValueError("observer mutated state or cache")

    budget = validate_budget(report.get("last_nonphase_water_budget", {}))
    failure = report.get("failure", {})
    if failure.get("schema") != FAILURE_SCHEMA or failure.get("attempted_step") != ATTEMPTED_STEP or not _close(failure.get("attempted_time_seconds", math.nan), ATTEMPTED_TIME):
        raise ValueError("phase failure identity changed")
    if failure.get("bottom_up_layer") != 20 or failure.get("top_down_layer") != 1 or failure.get("state_unchanged_on_failure") is not True:
        raise ValueError("phase failure layer/state changed")
    if failure.get("water_equivalent_feasible") is not False or failure.get("liquid_storage_feasible") is not False or failure.get("zero_transfer_in_physical_bracket") is not False:
        raise ValueError("phase failure feasibility changed")
    for name in (
        "augmented_liquid_fraction",
        "ice_fraction",
        "internal_energy_J_m3",
        "density_ratio_ice_to_liquid",
        "water_equivalent_fraction",
        "residual_liquid_fraction",
        "physical_transfer_lower",
        "physical_transfer_upper",
    ):
        if failure.get(name) != EXPECTED_FAILURE[name]:
            raise ValueError(f"phase failure matrix cross-link changed: {name}")
    endpoints = failure.get("endpoint_residuals", {})
    if endpoints.get("strict_opposite_signs") is not False:
        raise ValueError("phase failure endpoint sign changed")
    for name in ("lower", "upper"):
        endpoint = endpoints.get(name, {})
        expected_value = EXPECTED_FAILURE[f"{name}_endpoint_residual"]
        if endpoint != {
            "evaluated": True,
            "finite": True,
            "value": expected_value,
            "error_type": None,
            "error_message": None,
        }:
            raise ValueError(f"phase failure {name} endpoint changed")
    state = budget["state_fraction"]
    _require_close(state["post_nonphase_augmented_liquid"], failure.get("augmented_liquid_fraction"), "failure liquid cross-link")
    _require_close(state["post_nonphase_ice"], failure.get("ice_fraction"), "failure ice cross-link")
    _require_close(state["post_nonphase_water_equivalent"], failure.get("water_equivalent_fraction"), "failure water cross-link")
    return report


def validate_file(path):
    report_path = Path(path).resolve()
    with report_path.open(encoding="utf-8") as stream:
        report = json.load(stream)
    validate_report(report)
    artifacts = report.get("artifact")
    if not isinstance(artifacts, dict) or not artifacts:
        raise ValueError("nonphase replay artifact chain is absent")
    for name, record in artifacts.items():
        artifact_path = Path(record.get("path", "")).resolve()
        if not artifact_path.is_file():
            raise ValueError(f"nonphase replay artifact is absent: {name}")
        digest = hashlib.sha256(artifact_path.read_bytes()).hexdigest()
        if record.get("sha256") != digest:
            raise ValueError(f"nonphase replay artifact hash changed: {name}")
    return report


def main(arguments=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("report")
    args = parser.parse_args(arguments)
    try:
        validate_file(args.report)
    except (KeyError, OSError, TypeError, ValueError, json.JSONDecodeError) as error:
        print(f"nonphase water-budget replay validation failed: {error}", file=sys.stderr)
        return 1
    print("nonphase water-budget dt225 replay accepted")
    return 0


if __name__ == "__main__":
    sys.exit(main())
