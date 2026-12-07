#!/usr/bin/env python3
"""Fail-closed validator for the issue #93 captured bound replay."""

import argparse
import hashlib
import json
import math
import sys
from pathlib import Path


REPORT_SCHEMA = "climaland-casa-clm5bgc-local-be-bound-replay-v1"
SITE = "temperate_freezethaw"
TIMESTEP = 225.0
FORCING_INTERVAL = 1800
LAYER_COUNT = 20
CAPTURED_LAYER = 20
CAPTURED_LIQUID = 0.07704443782483218
CAPTURED_ICE = 0.0008163241124606116
CAPTURED_ENERGY = 2107194.7126961597
CAPTURED_RESIDUAL_LIQUID = 0.07724496722221375
CAPTURED_DENSITY_RATIO = 0.9167000000000001
CAPTURED_LOWER = -0.0007483243138926426
CAPTURED_UPPER = -0.00020052939738156306
CAPTURED_LOWER_RESIDUAL = -0.0007483243138926426
CAPTURED_UPPER_RESIDUAL = -0.0001735015064185531
LOCAL_PHASE_POLICY = {
    "enabled": True,
    "method": "local_conservative_backward_euler",
    "splitting": "first_order_lie_after_accepted_nonphase_ars111_step",
    "execution": "cpu_only_scalar_bound_constrained_bisection",
    "phase_source": "ClimaLand.Soil.phase_change_source",
    "water_policy": "fixed_water_equivalent_storage",
    "energy_policy": "fixed_internal_energy",
    "root_solver": "deterministic_bisection_for_interior_roots",
    "tolerance_policy": "16eps_scale_aware_transfer_and_residual",
    "iteration_limit_policy": "twice_floating_point_precision_bits",
    "representability_policy": "adjacent_finite_opposite_sign_bracket_minimum_residual_endpoint",
    "bound_constraint_policy": "finite_endpoint_variational_inequality",
    "complementarity_policy": "exact_bound_equality_and_oriented_nonnegative_multiplier",
}
RESIDUAL_ACCEPTANCE_POLICY = (
    "residual_tolerance_or_adjacent_sign_change_or_"
    "finite_endpoint_variational_inequality_certificate"
)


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


def validate_certificate(certificate):
    if certificate.get("completed_step") != 1:
        raise ValueError("bound certificate step changed")
    if certificate.get("bottom_up_layer") != CAPTURED_LAYER:
        raise ValueError("bound certificate layer changed")
    bound = certificate.get("bound")
    if bound not in ("lower", "upper"):
        raise ValueError("bound certificate orientation changed")
    lower = _finite(certificate.get("initial_bracket_lower"), "bracket lower")
    upper = _finite(certificate.get("initial_bracket_upper"), "bracket upper")
    if lower > upper:
        raise ValueError("bound certificate bracket is reversed")
    transfer = _finite(
        certificate.get("phase_transfer_liquid_fraction"), "phase transfer"
    )
    residual = _finite(certificate.get("residual"), "bound residual")
    lower_residual = _finite(
        certificate.get("initial_lower_residual"), "lower residual"
    )
    upper_residual = _finite(
        certificate.get("initial_upper_residual"), "upper residual"
    )
    tolerance = _finite(
        certificate.get("residual_tolerance"), "residual tolerance"
    )
    if tolerance <= 0:
        raise ValueError("bound residual tolerance is not positive")
    expected_transfer = upper if bound == "upper" else lower
    expected_residual = upper_residual if bound == "upper" else lower_residual
    expected_reason = f"{bound}_bound_variational_inequality"
    expected_multiplier = -expected_residual if bound == "upper" else expected_residual
    if (
        certificate.get("convergence_reason") != expected_reason
        or not _close(transfer, expected_transfer)
        or not _close(residual, expected_residual)
    ):
        raise ValueError("bound certificate selected endpoint changed")
    if expected_multiplier < 0:
        raise ValueError("bound residual has the wrong orientation")
    if not _close(
        certificate.get("absolute_bound_active_phase_transfer_liquid_fraction"),
        abs(transfer),
    ):
        raise ValueError("bound phase-transfer magnitude changed")
    if certificate.get("zero_transfer_in_physical_bracket") is not (
        lower <= 0 <= upper
    ):
        raise ValueError("bound zero-transfer bracket identity changed")
    if not _close(
        certificate.get("residual_to_tolerance_ratio"), abs(residual) / tolerance
    ):
        raise ValueError("bound residual ratio changed")
    if not _close(certificate.get("signed_complementarity_reaction"), residual):
        raise ValueError("bound signed reaction changed")
    if not _close(
        certificate.get("absolute_complementarity_reaction"), abs(residual)
    ):
        raise ValueError("bound absolute reaction changed")
    if not _close(certificate.get("complementarity_multiplier"), expected_multiplier):
        raise ValueError("bound complementarity multiplier changed")
    for name in (
        "complementarity_slack",
        "complementarity_violation",
        "complementarity_product",
    ):
        if _finite(certificate.get(name), name) != 0:
            raise ValueError(f"bound {name} is nonzero")
    return certificate


def validate_report(report):
    expected = {
        "schema": REPORT_SCHEMA,
        "accepted": True,
        "diagnostic_only": True,
        "site": SITE,
        "integration_timestep_seconds": TIMESTEP,
        "forcing_interval_seconds": FORCING_INTERVAL,
        "operator_call_count": 1,
        "captured_bottom_up_layer": CAPTURED_LAYER,
        "captured_top_down_layer": LAYER_COUNT - CAPTURED_LAYER + 1,
        "production_timestep_selected": False,
    }
    for name, value in expected.items():
        if report.get(name) != value:
            if name == "operator_call_count":
                raise ValueError("bound replay operator count changed")
            if "layer" in name:
                raise ValueError("bound replay layer identity changed")
            if name == "production_timestep_selected":
                raise ValueError("production timestep must remain unselected")
            raise ValueError(f"bound replay contract changed: {name}")

    initial = report.get("initial_state", {})
    final = report.get("final_state", {})
    liquid = _finite(
        initial.get("augmented_liquid_fraction"), "initial liquid fraction"
    )
    ice = _finite(initial.get("ice_fraction"), "initial ice fraction")
    energy = _finite(initial.get("internal_energy_J_m3"), "initial energy")
    residual_liquid = _finite(
        initial.get("residual_liquid_fraction"), "residual liquid fraction"
    )
    density_ratio = _finite(
        initial.get("density_ratio_ice_to_liquid"), "density ratio"
    )
    initial_water = _finite(
        initial.get("water_equivalent_fraction"), "initial water equivalent"
    )
    captured_values = (
        (liquid, CAPTURED_LIQUID),
        (ice, CAPTURED_ICE),
        (energy, CAPTURED_ENERGY),
        (residual_liquid, CAPTURED_RESIDUAL_LIQUID),
        (density_ratio, CAPTURED_DENSITY_RATIO),
    )
    if not all(_close(actual, expected) for actual, expected in captured_values):
        raise ValueError("captured scalar state changed")
    if not _close(initial_water, liquid + density_ratio * ice):
        raise ValueError("initial water identity changed")

    final_liquid = _finite(
        final.get("augmented_liquid_fraction"), "final liquid fraction"
    )
    final_ice = _finite(final.get("ice_fraction"), "final ice fraction")
    final_energy = _finite(final.get("internal_energy_J_m3"), "final energy")
    final_water = _finite(
        final.get("water_equivalent_fraction"), "final water equivalent"
    )
    certificate = validate_certificate(report.get("certificate", {}))
    captured_certificate_values = (
        (certificate["initial_bracket_lower"], CAPTURED_LOWER),
        (certificate["initial_bracket_upper"], CAPTURED_UPPER),
        (certificate["initial_lower_residual"], CAPTURED_LOWER_RESIDUAL),
        (certificate["initial_upper_residual"], CAPTURED_UPPER_RESIDUAL),
    )
    if not all(
        _close(actual, expected) for actual, expected in captured_certificate_values
    ):
        raise ValueError("captured bound residual evidence changed")
    transfer = certificate["phase_transfer_liquid_fraction"]
    if (
        not _close(final_liquid, liquid - transfer)
        or not _close(final_ice, ice + transfer / density_ratio)
        or not _close(final_water, final_liquid + density_ratio * final_ice)
        or not _close(initial_water, final_water)
    ):
        raise ValueError("bound replay water identity changed")
    if final_energy != energy or report.get("internal_energy_bitwise_unchanged") is not True:
        raise ValueError("bound replay internal energy changed")
    water_error = _finite(report.get("water_equivalent_error"), "water error")
    water_tolerance = 16 * sys.float_info.epsilon * max(
        1.0, abs(initial_water), abs(final_water)
    )
    if water_error > water_tolerance or not _close(
        water_error, abs(final_water - initial_water)
    ):
        raise ValueError("bound replay water error changed")

    result = report.get("result", {})
    result_expected = {
        "solver": "bound_constrained_backward_euler",
        "converged": True,
        "bound_active": True,
        "variational_inequality_limited": True,
        "variational_inequality_satisfied": True,
        "variational_inequality_bound": certificate["bound"],
    }
    for name, value in result_expected.items():
        if result.get(name) != value:
            raise ValueError(f"bound replay result changed: {name}")
    for name in (
        "phase_transfer_liquid_fraction",
        "residual",
        "residual_tolerance",
        "signed_complementarity_reaction",
        "absolute_complementarity_reaction",
        "complementarity_multiplier",
        "complementarity_slack",
        "complementarity_violation",
        "complementarity_product",
    ):
        if not _close(result.get(name), certificate.get(name)):
            raise ValueError(f"bound replay result/certificate mismatch: {name}")

    record = report.get("local_phase_change", {})
    if record.get("accepted") is not True:
        raise ValueError("bound replay phase record is not accepted")
    if record.get("policy") != LOCAL_PHASE_POLICY:
        raise ValueError("bound replay phase policy changed")
    if record.get("residual_acceptance_policy") != RESIDUAL_ACCEPTANCE_POLICY:
        raise ValueError("bound replay residual acceptance policy changed")
    if record.get("completed_step_count") != 1 or record.get("layer_solve_count") != 20:
        raise ValueError("bound replay record operator count changed")
    count = record.get("variational_inequality_bound_count")
    upper_count = record.get("upper_bound_variational_inequality_count")
    lower_count = record.get("lower_bound_variational_inequality_count")
    if (
        isinstance(count, bool)
        or not isinstance(count, int)
        or not isinstance(upper_count, int)
        or not isinstance(lower_count, int)
        or count != 1
        or upper_count != 1
        or lower_count != 0
    ):
        raise ValueError("bound replay variational-inequality count changed")
    cumulative_transfer = _finite(
        record.get("cumulative_absolute_bound_active_phase_transfer_liquid_fraction"),
        "cumulative bound transfer",
    )
    maximum_transfer = _finite(
        record.get("maximum_absolute_bound_active_phase_transfer_liquid_fraction"),
        "maximum bound transfer",
    )
    if not _close(cumulative_transfer, abs(transfer)) or not _close(
        maximum_transfer, abs(transfer)
    ):
        raise ValueError("bound replay transfer aggregate changed")
    cumulative_reaction = _finite(
        record.get("cumulative_absolute_complementarity_reaction"),
        "cumulative reaction",
    )
    if not _close(cumulative_reaction, abs(certificate["residual"])):
        raise ValueError("bound replay cumulative reaction aggregate changed")
    signed_reaction = _finite(
        record.get("cumulative_signed_complementarity_reaction"),
        "cumulative signed reaction",
    )
    if not _close(signed_reaction, certificate["residual"]):
        raise ValueError("bound replay signed reaction aggregate changed")
    maximum_reaction = _finite(
        record.get("maximum_absolute_complementarity_reaction"),
        "maximum reaction",
    )
    if not _close(maximum_reaction, abs(certificate["residual"])):
        raise ValueError("bound replay maximum reaction aggregate changed")
    maximum_certificate = record.get(
        "maximum_variational_inequality_certificate", {}
    )
    validate_certificate(maximum_certificate)
    if maximum_certificate != certificate:
        raise ValueError("bound replay maximum certificate identity changed")

    total_exceeded = record.get("residual_tolerance_exceeded_count")
    representability_exceeded = record.get(
        "certified_representability_residual_tolerance_exceeded_count"
    )
    variational_exceeded = record.get(
        "certified_variational_inequality_residual_tolerance_exceeded_count"
    )
    uncertified_exceeded = record.get(
        "uncertified_residual_tolerance_exceeded_count"
    )
    residual_counts = (
        total_exceeded,
        representability_exceeded,
        variational_exceeded,
        uncertified_exceeded,
    )
    if any(isinstance(value, bool) or not isinstance(value, int) for value in residual_counts):
        raise ValueError("bound replay residual counts changed")
    if (
        uncertified_exceeded != 0
        or total_exceeded
        != representability_exceeded + variational_exceeded + uncertified_exceeded
        or variational_exceeded != 1
    ):
        raise ValueError("bound replay residual decomposition changed")
    water_ratio = _finite(
        record.get("maximum_water_equivalent_error_to_tolerance_ratio"),
        "phase water ratio",
    )
    if water_ratio > 1:
        raise ValueError("bound replay phase water ratio exceeds tolerance")
    if (
        _finite(
            record.get("maximum_absolute_internal_energy_error_J_m3"),
            "phase energy error",
        )
        != 0
        or _finite(
            record.get("internal_energy_tolerance_J_m3"),
            "phase energy tolerance",
        )
        != 0
    ):
        raise ValueError("bound replay phase energy changed")
    return report


def validate_file(path):
    report_path = Path(path).resolve()
    with report_path.open(encoding="utf-8") as stream:
        report = json.load(stream)
    validate_report(report)
    artifacts = report.get("artifact")
    if not isinstance(artifacts, dict) or not artifacts:
        raise ValueError("bound replay artifact chain is absent")
    for name, record in artifacts.items():
        artifact_path = Path(record.get("path", "")).resolve()
        if not artifact_path.is_file():
            raise ValueError(f"bound replay artifact is absent: {name}")
        digest = hashlib.sha256(artifact_path.read_bytes()).hexdigest()
        if record.get("sha256") != digest:
            raise ValueError(f"bound replay artifact hash changed: {name}")
    return report


def main(arguments=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("report")
    args = parser.parse_args(arguments)
    try:
        validate_file(args.report)
    except (KeyError, OSError, TypeError, ValueError, json.JSONDecodeError) as error:
        print(f"local-BE bound replay validation failed: {error}", file=sys.stderr)
        return 1
    print("local-BE captured bound replay accepted")
    return 0


if __name__ == "__main__":
    sys.exit(main())
