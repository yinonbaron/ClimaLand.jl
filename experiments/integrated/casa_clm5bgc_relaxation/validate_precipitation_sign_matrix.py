#!/usr/bin/env python3
"""Fail-closed validator for the issue #93 corrected-sign refinement matrix."""

import argparse
import hashlib
import json
import math
import sys
from pathlib import Path

from workflow import (
    LOCAL_PHASE_CHANGE_POLICY,
    PRECIPITATION_SIGN_POLICY,
    validate_config,
    validate_precipitation_conversion_receipt,
)


SCHEMA = "climaland-casa-clm5bgc-precipitation-sign-matrix-v1"
PHASE_SCHEMA = "climaland-casa-clm5bgc-local-phase-change-v1"
SITE = "temperate_freezethaw"
DAYS = 34
ENDPOINT_SECONDS = DAYS * 86400
FORCING_INTERVAL_SECONDS = 1800
TIMESTEPS = [900.0, 450.0, 225.0]
BOUNDED_EXPERIMENT_SCOPE = {
    "experiment": "bounded_precipitation_sign_replay_and_matrix",
    "site": SITE,
    "day_count": DAYS,
    "integration_timestep_seconds": TIMESTEPS,
    "serialized": True,
    "production_timestep_selected": False,
    "annual_run_enabled": False,
    "multisite_run_enabled": False,
    "production_run_enabled": False,
}
FAMILIES = {
    "stock_kgC_m2": 12,
    "cumulative_flux_kgC_m2": 8,
    "temperature_K": 20,
    "augmented_liquid_fraction": 20,
    "ice_fraction": 20,
}
DEPTH_WEIGHTED_VI_FAMILIES = (
    "cumulative_signed_bound_active_phase_transfer_liquid_water_equivalent_kg_m2",
    "cumulative_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2",
    "cumulative_signed_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2",
    "cumulative_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2",
)
ROUNDOFF_ALLOWANCE = 64 * math.ulp(1.0)
INVARIANT_SCHEMA = "climaland-casa-clm5bgc-per-step-hydrology-invariants-v1"
INVARIANT_POLICY = {
    "checked_states": "initial state and every completed integration step",
    "finite_fields": [
        "soil.ρe_int",
        "soil.ϑ_l",
        "soil.θ_i",
        "reconstructed_soil_temperature",
    ],
    "negative_roundoff_allowance_fraction": ROUNDOFF_ALLOWANCE,
    "temperature_acceptance": "finite successful reconstruction; extrema recorded without a policy range",
}
CONSERVATION_POLICY = "16eps_scale_aware_water_and_bitwise_internal_energy"
RESIDUAL_POLICY = (
    "residual_tolerance_or_adjacent_sign_change_or_"
    "finite_endpoint_variational_inequality_certificate"
)
ARCHIVED_SOURCES = {
    "relaxation_config.held.json": Path("/work/yinonmb/climaland-casa-clm5bgc/issue93_native_inputs/relaxation_config.held.json"),
    "constrained_local_be_matrix.json": Path("/work/yinonmb/climaland-casa-clm5bgc/issue93_local_be_constrained_matrix/constrained_local_be_matrix.json"),
    "issue93-local-be-constrained-matrix.log": Path("/work/yinonmb/climaland-casa-clm5bgc/logs/issue93-local-be-constrained-matrix.log"),
    "precipitation_sign_replay.json": Path("/work/yinonmb/climaland-casa-clm5bgc/issue93_precipitation_sign_replay_corrected/precipitation_sign_replay.json"),
    "issue93-precipitation-sign-replay-corrected.wrapper.jsonl": Path("/work/yinonmb/climaland-casa-clm5bgc/logs/issue93-precipitation-sign-replay-corrected.wrapper.jsonl"),
    "issue93-precipitation-sign-replay-corrected.stdout.log": Path("/work/yinonmb/climaland-casa-clm5bgc/logs/issue93-precipitation-sign-replay-corrected.stdout.log"),
    "issue93-precipitation-sign-replay-corrected.stderr.log": Path("/work/yinonmb/climaland-casa-clm5bgc/logs/issue93-precipitation-sign-replay-corrected.stderr.log"),
    "archive_receipt.json": Path("/work/yinonmb/climaland-casa-clm5bgc/issue93_precipitation_sign_replay_failed_mixed_type/archive_receipt.json"),
    "nonphase_water_budget_replay.json": Path("/work/yinonmb/climaland-casa-clm5bgc/issue93_nonphase_water_budget_replay/nonphase_water_budget_replay.json"),
    "issue93-nonphase-water-budget-replay.log": Path("/work/yinonmb/climaland-casa-clm5bgc/logs/issue93-nonphase-water-budget-replay.log"),
}


def _finite_number(value, label):
    if (
        isinstance(value, bool)
        or not isinstance(value, (int, float))
        or not math.isfinite(value)
    ):
        raise ValueError(f"{label} is not finite")
    return float(value)


def _finite_vector(values, expected_length, label):
    if not isinstance(values, list) or len(values) != expected_length:
        raise ValueError(f"{label} width changed")
    return [_finite_number(value, label) for value in values]


def _close(left, right):
    return math.isclose(float(left), float(right), rel_tol=2e-12, abs_tol=1e-15)


def _norm_record(coarse, fine):
    difference = [left - right for left, right in zip(coarse, fine)]
    absolute = math.sqrt(sum(value * value for value in difference))
    fine_norm = math.sqrt(sum(value * value for value in fine))
    return {
        "absolute_l2": absolute,
        "relative_l2": absolute / max(fine_norm, math.ulp(1.0)),
        "maximum_absolute": max(abs(value) for value in difference),
    }


def _refinement_record(coarse_error, fine_error):
    if coarse_error == 0 and fine_error == 0:
        return {
            "coarse_absolute_error": 0.0,
            "fine_absolute_error": 0.0,
            "status": "exact_agreement",
            "passes": True,
            "ratio": None,
        }
    if coarse_error > 0 and fine_error == 0:
        return {
            "coarse_absolute_error": coarse_error,
            "fine_absolute_error": 0.0,
            "status": "refined_to_exact",
            "passes": True,
            "ratio": None,
        }
    passes = fine_error < coarse_error
    return {
        "coarse_absolute_error": coarse_error,
        "fine_absolute_error": fine_error,
        "status": "decreasing" if passes else "nondecreasing",
        "passes": passes,
        "ratio": coarse_error / fine_error,
    }


def _validate_representability_certificate(certificate, steps):
    if not isinstance(certificate, dict):
        raise ValueError("local phase representability certificate is missing")
    step = certificate.get("completed_step")
    layer = certificate.get("bottom_up_layer")
    if (
        isinstance(step, bool)
        or not isinstance(step, int)
        or not 1 <= step <= steps
        or isinstance(layer, bool)
        or not isinstance(layer, int)
        or not 1 <= layer <= 20
    ):
        raise ValueError("local phase representability certificate index is invalid")
    if certificate.get("convergence_reason") != "representability_limited":
        raise ValueError("local phase representability certificate reason changed")
    values = {
        name: _finite_number(
            certificate.get(name), f"local phase representability certificate {name}"
        )
        for name in (
            "final_bracket_lower",
            "final_bracket_upper",
            "final_bracket_width",
            "final_lower_residual",
            "final_upper_residual",
            "phase_transfer_liquid_fraction",
            "residual",
            "residual_tolerance",
            "residual_to_tolerance_ratio",
        )
    }
    lower = values["final_bracket_lower"]
    upper = values["final_bracket_upper"]
    lower_residual = values["final_lower_residual"]
    upper_residual = values["final_upper_residual"]
    if math.nextafter(lower, math.inf) != upper:
        raise ValueError("local phase representability certificate is not adjacent")
    if values["final_bracket_width"] != upper - lower:
        raise ValueError("local phase representability certificate width changed")
    if (
        lower_residual == 0
        or upper_residual == 0
        or math.copysign(1.0, lower_residual)
        == math.copysign(1.0, upper_residual)
    ):
        raise ValueError("local phase representability certificate lacks a sign change")
    select_lower = abs(lower_residual) <= abs(upper_residual)
    endpoint = "lower" if select_lower else "upper"
    transfer = lower if select_lower else upper
    residual = lower_residual if select_lower else upper_residual
    if (
        certificate.get("selected_bracket_endpoint") != endpoint
        or values["phase_transfer_liquid_fraction"] != transfer
        or values["residual"] != residual
    ):
        raise ValueError("local phase representability certificate endpoint changed")
    expected_tolerance = 16 * math.ulp(1.0) * max(
        1.0, abs(transfer), abs(transfer - residual)
    )
    if values["residual_tolerance"] != expected_tolerance:
        raise ValueError("local phase representability certificate tolerance changed")
    if values["residual_to_tolerance_ratio"] != abs(residual) / expected_tolerance:
        raise ValueError("local phase representability certificate ratio changed")
    return values


def _validate_variational_inequality_certificate(certificate, steps, weighted):
    if not isinstance(certificate, dict):
        raise ValueError("local phase variational certificate is missing")
    step = certificate.get("completed_step")
    layer = certificate.get("bottom_up_layer")
    if (
        isinstance(step, bool)
        or not isinstance(step, int)
        or not 1 <= step <= steps
        or isinstance(layer, bool)
        or not isinstance(layer, int)
        or not 1 <= layer <= 20
    ):
        raise ValueError("local phase variational certificate index is invalid")
    bound = certificate.get("bound")
    if bound not in ("lower", "upper"):
        raise ValueError("local phase variational certificate bound changed")
    values = {
        name: _finite_number(
            certificate.get(name), f"local phase variational certificate {name}"
        )
        for name in (
            "initial_bracket_lower",
            "initial_bracket_upper",
            "phase_transfer_liquid_fraction",
            "absolute_bound_active_phase_transfer_liquid_fraction",
            "residual",
            "residual_tolerance",
            "residual_to_tolerance_ratio",
            "initial_lower_residual",
            "initial_upper_residual",
            "signed_complementarity_reaction",
            "absolute_complementarity_reaction",
            "complementarity_multiplier",
            "complementarity_slack",
            "complementarity_violation",
            "complementarity_product",
        )
    }
    lower = values["initial_bracket_lower"]
    upper = values["initial_bracket_upper"]
    transfer = values["phase_transfer_liquid_fraction"]
    residual = values["residual"]
    selected_transfer = lower if bound == "lower" else upper
    selected_residual = (
        values["initial_lower_residual"]
        if bound == "lower"
        else values["initial_upper_residual"]
    )
    multiplier = residual if bound == "lower" else -residual
    if lower > upper:
        raise ValueError("local phase variational certificate bracket changed")
    if certificate.get("zero_transfer_in_physical_bracket") is not (
        lower <= 0 <= upper
    ):
        raise ValueError("local phase variational certificate zero bracket changed")
    if (
        certificate.get("convergence_reason")
        != f"{bound}_bound_variational_inequality"
        or not _close(transfer, selected_transfer)
        or not _close(residual, selected_residual)
        or not _close(
            values["absolute_bound_active_phase_transfer_liquid_fraction"],
            abs(transfer),
        )
        or not _close(values["signed_complementarity_reaction"], residual)
        or not _close(values["absolute_complementarity_reaction"], abs(residual))
        or multiplier < 0
        or not _close(values["complementarity_multiplier"], multiplier)
    ):
        raise ValueError("local phase variational KKT certificate changed")
    tolerance = 16 * math.ulp(1.0) * max(
        1.0, abs(transfer), abs(transfer - residual)
    )
    if (
        values["residual_tolerance"] != tolerance
        or not _close(
            values["residual_to_tolerance_ratio"], abs(residual) / tolerance
        )
        or any(
            values[name] != 0
            for name in (
                "complementarity_slack",
                "complementarity_violation",
                "complementarity_product",
            )
        )
    ):
        raise ValueError("local phase variational certificate tolerance changed")
    if weighted:
        density = _finite_number(
            certificate.get("liquid_water_density_kg_m3"),
            "local phase weighted certificate density",
        )
        thickness = _finite_number(
            certificate.get("layer_thickness_m"),
            "local phase weighted certificate thickness",
        )
        if density <= 0 or thickness <= 0:
            raise ValueError("local phase weighted certificate scale changed")
        scale = density * thickness
        weighted_values = {
            name: _finite_number(
                certificate.get(name), f"local phase weighted certificate {name}"
            )
            for name in (
                "signed_bound_active_phase_transfer_liquid_water_equivalent_kg_m2",
                "absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2",
                "signed_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2",
                "absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2",
            )
        }
        if (
            not _close(
                weighted_values[
                    "signed_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"
                ],
                scale * transfer,
            )
            or not _close(
                weighted_values[
                    "absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"
                ],
                abs(scale * transfer),
            )
            or not _close(
                weighted_values[
                    "signed_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"
                ],
                scale * residual,
            )
            or not _close(
                weighted_values[
                    "absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"
                ],
                abs(scale * residual),
            )
        ):
            raise ValueError("local phase weighted certificate formula changed")
        values.update(weighted_values)
    return values


def _validate_phase_record(record, timestep, steps):
    if record.get("schema") != PHASE_SCHEMA:
        raise ValueError("local phase schema changed")
    if record.get("policy") != LOCAL_PHASE_CHANGE_POLICY:
        raise ValueError("local phase policy changed")
    if record.get("configured_timestep_seconds") != timestep:
        raise ValueError("local phase configured timestep changed")
    if record.get("expected_layer_count") != 20:
        raise ValueError("local phase layer count changed")
    if record.get("removed_explicit_phase_change_source_count") != 1:
        raise ValueError("explicit phase source removal count changed")
    if record.get("completed_step_count") != steps:
        raise ValueError("local phase step coverage changed")
    if record.get("layer_solve_count") != 20 * steps:
        raise ValueError("local phase layer solve coverage changed")
    if record.get("failure") is not None:
        raise ValueError("local phase record contains a failure")
    bound_count = record.get("variational_inequality_bound_count")
    bound_active_count = record.get("bound_active_count")
    upper_bound_count = record.get("upper_bound_variational_inequality_count")
    lower_bound_count = record.get("lower_bound_variational_inequality_count")
    if (
        isinstance(bound_count, bool)
        or not isinstance(bound_count, int)
        or not 0 <= bound_count <= 20 * steps
        or isinstance(upper_bound_count, bool)
        or not isinstance(upper_bound_count, int)
        or isinstance(lower_bound_count, bool)
        or not isinstance(lower_bound_count, int)
        or isinstance(bound_active_count, bool)
        or not isinstance(bound_active_count, int)
        or not bound_count <= bound_active_count <= 20 * steps
        or upper_bound_count + lower_bound_count != bound_count
        or min(upper_bound_count, lower_bound_count) < 0
    ):
        raise ValueError("local phase variational bound count changed")
    if record.get("conservation_tolerance_policy") != CONSERVATION_POLICY:
        raise ValueError("local phase conservation tolerance policy changed")
    if record.get("residual_acceptance_policy") != RESIDUAL_POLICY:
        raise ValueError("local phase residual acceptance policy changed")
    active_count = record.get("phase_active_count")
    if (
        isinstance(active_count, bool)
        or not isinstance(active_count, int)
        or not 0 <= active_count <= 20 * steps
    ):
        raise ValueError("local phase active count is invalid")
    representability_count = record.get("representability_limited_count")
    certificate_count = record.get("representability_certificate_checked_count")
    invalid_certificate_count = record.get(
        "representability_certificate_invalid_count"
    )
    if (
        isinstance(representability_count, bool)
        or not isinstance(representability_count, int)
        or not 0 <= representability_count <= 20 * steps
        or certificate_count != representability_count
        or invalid_certificate_count != 0
    ):
        raise ValueError("local phase representability certificate is invalid")
    exceeded_count = record.get("residual_tolerance_exceeded_count")
    certified_exceeded_count = record.get(
        "certified_representability_residual_tolerance_exceeded_count"
    )
    certified_variational_exceeded_count = record.get(
        "certified_variational_inequality_residual_tolerance_exceeded_count"
    )
    uncertified_exceeded_count = record.get(
        "uncertified_residual_tolerance_exceeded_count"
    )
    if (
        isinstance(exceeded_count, bool)
        or not isinstance(exceeded_count, int)
        or not 0 <= exceeded_count <= 20 * steps
        or isinstance(certified_exceeded_count, bool)
        or not isinstance(certified_exceeded_count, int)
        or isinstance(certified_variational_exceeded_count, bool)
        or not isinstance(certified_variational_exceeded_count, int)
        or certified_variational_exceeded_count < 0
        or exceeded_count
        != certified_exceeded_count
        + certified_variational_exceeded_count
        + uncertified_exceeded_count
        or certified_exceeded_count > representability_count
        or certified_variational_exceeded_count > bound_count
        or uncertified_exceeded_count != 0
    ):
        raise ValueError("local phase uncertified residual tolerance exceedance")
    iterations = record.get("maximum_iterations")
    if (
        isinstance(iterations, bool)
        or not isinstance(iterations, int)
        or not 0 <= iterations <= 106
    ):
        raise ValueError("local phase iteration count is invalid")
    diagnostics = {}
    for name in (
        "maximum_absolute_residual",
        "maximum_residual_tolerance",
        "maximum_residual_to_tolerance_ratio",
        "maximum_representability_residual_to_tolerance_ratio",
        "maximum_absolute_phase_transfer_liquid_fraction",
        "maximum_absolute_water_equivalent_error",
        "maximum_water_equivalent_tolerance",
        "maximum_water_equivalent_error_to_tolerance_ratio",
        "maximum_absolute_internal_energy_error_J_m3",
        "internal_energy_tolerance_J_m3",
        "cumulative_absolute_bound_active_phase_transfer_liquid_fraction",
        "maximum_absolute_bound_active_phase_transfer_liquid_fraction",
        "cumulative_absolute_complementarity_reaction",
        "maximum_absolute_complementarity_reaction",
        "cumulative_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2",
        "maximum_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2",
        "cumulative_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2",
        "maximum_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2",
    ):
        diagnostics[name] = _finite_number(record.get(name), f"local phase {name}")
        if diagnostics[name] < 0:
            raise ValueError(f"local phase {name} is negative")
    if diagnostics["maximum_residual_tolerance"] <= 0:
        raise ValueError("local phase residual tolerance is invalid")
    residual_ratio = diagnostics["maximum_residual_to_tolerance_ratio"]
    representability_ratio = diagnostics[
        "maximum_representability_residual_to_tolerance_ratio"
    ]
    if residual_ratio > 1 and exceeded_count == 0:
        raise ValueError("local phase residual exceeds tolerance without a certificate")
    if representability_count == 0 and representability_ratio != 0:
        raise ValueError("local phase representability certificate ratio is invalid")
    certificate = record.get("maximum_representability_certificate")
    if representability_count == 0:
        if certificate is not None:
            raise ValueError("local phase representability certificate is unexpected")
    else:
        certificate_values = _validate_representability_certificate(certificate, steps)
        if (
            certificate_values["residual_to_tolerance_ratio"]
            != representability_ratio
            or (certificate_values["residual_to_tolerance_ratio"] > 1)
            != (certified_exceeded_count > 0)
            or abs(certificate_values["residual"])
            > diagnostics["maximum_absolute_residual"]
            or certificate_values["residual_tolerance"]
            > diagnostics["maximum_residual_tolerance"]
        ):
            raise ValueError("local phase representability certificate maximum changed")
    raw_certificate = record.get("maximum_variational_inequality_certificate")
    weighted_certificate = record.get(
        "maximum_depth_weighted_variational_inequality_certificate"
    )
    if bound_count == 0:
        if raw_certificate is not None or weighted_certificate is not None:
            raise ValueError("local phase variational certificate is unexpected")
    else:
        raw_values = _validate_variational_inequality_certificate(
            raw_certificate, steps, False
        )
        weighted_values = _validate_variational_inequality_certificate(
            weighted_certificate, steps, True
        )
        if not _close(
            raw_values["absolute_complementarity_reaction"],
            diagnostics["maximum_absolute_complementarity_reaction"],
        ):
            raise ValueError("local phase raw variational certificate maximum changed")
        if not _close(
            weighted_values[
                "absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"
            ],
            diagnostics[
                "maximum_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"
            ],
        ):
            raise ValueError("local phase weighted certificate maximum changed")
    signed_transfer = _finite_number(
        record.get(
            "cumulative_signed_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"
        ),
        "local phase signed weighted transfer",
    )
    signed_reaction = _finite_number(
        record.get("cumulative_signed_complementarity_reaction"),
        "local phase signed reaction",
    )
    signed_weighted_reaction = _finite_number(
        record.get(
            "cumulative_signed_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"
        ),
        "local phase signed weighted reaction",
    )
    if (
        abs(signed_transfer)
        > diagnostics[
            "cumulative_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"
        ]
        or diagnostics[
            "maximum_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"
        ]
        > diagnostics[
            "cumulative_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"
        ]
        or abs(signed_reaction)
        > diagnostics["cumulative_absolute_complementarity_reaction"]
        or diagnostics["maximum_absolute_complementarity_reaction"]
        > diagnostics["cumulative_absolute_complementarity_reaction"]
        or abs(signed_weighted_reaction)
        > diagnostics[
            "cumulative_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"
        ]
        or diagnostics[
            "maximum_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"
        ]
        > diagnostics[
            "cumulative_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"
        ]
    ):
        raise ValueError("local phase weighted aggregate changed")
    if (
        diagnostics["maximum_water_equivalent_tolerance"] <= 0
        or diagnostics["maximum_absolute_water_equivalent_error"]
        > diagnostics["maximum_water_equivalent_tolerance"]
        or diagnostics["maximum_water_equivalent_error_to_tolerance_ratio"] > 1
    ):
        raise ValueError("local phase water-equivalent conservation failed")
    if (
        diagnostics["internal_energy_tolerance_J_m3"] != 0
        or diagnostics["maximum_absolute_internal_energy_error_J_m3"] != 0
    ):
        raise ValueError("local phase internal energy is not bitwise unchanged")
    if record.get("last_callback_timestep_seconds") != timestep:
        raise ValueError("local phase callback timestep changed")
    if record.get("accepted") is not True:
        raise ValueError("local phase record is not accepted")


def _validate_invariants(invariants, timestep, steps):
    if invariants.get("schema") != INVARIANT_SCHEMA or invariants.get("policy") != INVARIANT_POLICY:
        raise ValueError("corrected-sign invariant schema or policy changed")
    if invariants.get("forcing_interval_seconds") != FORCING_INTERVAL_SECONDS or invariants.get("integration_timestep_seconds") != timestep:
        raise ValueError("corrected-sign invariant timestep changed")
    if invariants.get("accepted") is not True or invariants.get("all_finite") is not True or invariants.get("checked_state_count") != steps + 1 or invariants.get("expected_state_count") != steps + 1:
        raise ValueError("corrected-sign invariant coverage failed")
    minimum_temperature = _finite_number(invariants.get("minimum_reconstructed_temperature_K"), "minimum reconstructed temperature")
    maximum_temperature = _finite_number(invariants.get("maximum_reconstructed_temperature_K"), "maximum reconstructed temperature")
    minimum_liquid = _finite_number(invariants.get("minimum_augmented_liquid_fraction"), "minimum liquid fraction")
    minimum_ice = _finite_number(invariants.get("minimum_ice_fraction"), "minimum ice fraction")
    if minimum_temperature > maximum_temperature or minimum_liquid < -ROUNDOFF_ALLOWANCE or minimum_ice < -ROUNDOFF_ALLOWANCE:
        raise ValueError("corrected-sign invariant extrema changed")
    return invariants


def _validate_partial_invariants(invariants, timestep, completed):
    if invariants.get("schema") != INVARIANT_SCHEMA or invariants.get("policy") != INVARIANT_POLICY:
        raise ValueError("corrected-sign partial invariant schema or policy changed")
    if invariants.get("forcing_interval_seconds") != FORCING_INTERVAL_SECONDS or invariants.get("integration_timestep_seconds") != timestep:
        raise ValueError("corrected-sign partial invariant timestep changed")
    if invariants.get("checked_state_count") != completed + 1 or invariants.get("accepted") is not False or invariants.get("all_finite") is not True:
        raise ValueError("corrected-sign partial invariant coverage changed")
    minimum_temperature = _finite_number(invariants.get("minimum_reconstructed_temperature_K"), "partial minimum temperature")
    maximum_temperature = _finite_number(invariants.get("maximum_reconstructed_temperature_K"), "partial maximum temperature")
    minimum_liquid = _finite_number(invariants.get("minimum_augmented_liquid_fraction"), "partial minimum liquid")
    minimum_ice = _finite_number(invariants.get("minimum_ice_fraction"), "partial minimum ice")
    if minimum_temperature > maximum_temperature or minimum_liquid < -ROUNDOFF_ALLOWANCE or minimum_ice < -ROUNDOFF_ALLOWANCE:
        raise ValueError("corrected-sign partial invariant extrema changed")


def _validate_partial_phase(record, timestep, completed):
    if record.get("schema") != PHASE_SCHEMA or record.get("policy") != LOCAL_PHASE_CHANGE_POLICY:
        raise ValueError("corrected-sign partial phase schema or policy changed")
    if record.get("configured_timestep_seconds") != timestep or record.get("expected_layer_count") != 20 or record.get("removed_explicit_phase_change_source_count") != 1:
        raise ValueError("corrected-sign partial phase policy changed")
    if record.get("conservation_tolerance_policy") != CONSERVATION_POLICY or record.get("residual_acceptance_policy") != RESIDUAL_POLICY:
        raise ValueError("corrected-sign partial phase acceptance policy changed")
    if record.get("completed_step_count") != completed or record.get("layer_solve_count") != 20 * completed or record.get("accepted") is not False:
        raise ValueError("corrected-sign partial phase coverage changed")
    callback = record.get("last_callback_timestep_seconds")
    if (completed == 0 and callback is not None) or (completed > 0 and callback != timestep):
        raise ValueError("corrected-sign partial phase callback changed")
    if record.get("uncertified_residual_tolerance_exceeded_count") != 0:
        raise ValueError("corrected-sign partial phase uncertified residual changed")
    water_error = _finite_number(record.get("maximum_absolute_water_equivalent_error"), "partial phase water error")
    water_tolerance = _finite_number(record.get("maximum_water_equivalent_tolerance"), "partial phase water tolerance")
    water_ratio = _finite_number(record.get("maximum_water_equivalent_error_to_tolerance_ratio"), "partial phase water ratio")
    if completed == 0:
        zero_count_names = (
            "phase_active_count",
            "bound_active_count",
            "variational_inequality_bound_count",
            "upper_bound_variational_inequality_count",
            "lower_bound_variational_inequality_count",
            "representability_limited_count",
            "residual_tolerance_exceeded_count",
            "certified_representability_residual_tolerance_exceeded_count",
            "certified_variational_inequality_residual_tolerance_exceeded_count",
            "representability_certificate_checked_count",
            "representability_certificate_invalid_count",
            "uncertified_residual_tolerance_exceeded_count",
            "maximum_iterations",
        )
        zero_diagnostic_names = (
            "maximum_absolute_residual",
            "maximum_residual_tolerance",
            "maximum_residual_to_tolerance_ratio",
            "maximum_representability_residual_to_tolerance_ratio",
            "maximum_absolute_phase_transfer_liquid_fraction",
            "cumulative_absolute_bound_active_phase_transfer_liquid_fraction",
            "maximum_absolute_bound_active_phase_transfer_liquid_fraction",
            "cumulative_signed_complementarity_reaction",
            "cumulative_absolute_complementarity_reaction",
            "maximum_absolute_complementarity_reaction",
            "cumulative_signed_bound_active_phase_transfer_liquid_water_equivalent_kg_m2",
            "cumulative_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2",
            "maximum_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2",
            "cumulative_signed_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2",
            "cumulative_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2",
            "maximum_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2",
            "maximum_absolute_internal_energy_error_J_m3",
            "internal_energy_tolerance_J_m3",
        )
        none_names = (
            "maximum_representability_certificate",
            "maximum_variational_inequality_certificate",
            "maximum_depth_weighted_variational_inequality_certificate",
            "last_pre_phase_active_layer_depth_m",
            "last_post_phase_active_layer_depth_m",
        )
        if (
            any(record.get(name) != 0 for name in zero_count_names)
            or any(record.get(name) != 0.0 for name in zero_diagnostic_names)
            or any(record.get(name) is not None for name in none_names)
            or any(value != 0.0 for value in (water_error, water_tolerance, water_ratio))
        ):
            raise ValueError("corrected-sign initialized phase record changed")
    elif water_tolerance <= 0:
        raise ValueError("corrected-sign partial phase water tolerance changed")
    if water_error > water_tolerance or water_ratio > 1 or record.get("maximum_absolute_internal_energy_error_J_m3") != 0.0:
        raise ValueError("corrected-sign partial phase conservation changed")
    failure = record.get("failure")
    if failure is not None and (not isinstance(failure, dict) or not failure):
        raise ValueError("corrected-sign partial phase failure changed")


def _validate_complete_report(report, require_accepted):
    expected_identity = {
        "schema": SCHEMA,
        "site": SITE,
        "day_count": DAYS,
        "forcing_interval_seconds": FORCING_INTERVAL_SECONDS,
        "integration_timestep_seconds": TIMESTEPS,
        "bounded_experiment_scope": BOUNDED_EXPERIMENT_SCOPE,
        "serialized_execution": True,
        "local_phase_change_policy": LOCAL_PHASE_CHANGE_POLICY,
        "production_timestep_selected": False,
    }
    for name, value in expected_identity.items():
        if report.get(name) != value:
            if name == "production_timestep_selected":
                raise ValueError("production timestep must remain unselected")
            if name in ("bounded_experiment_scope", "serialized_execution"):
                raise ValueError("constrained matrix scope or serialized execution changed")
            raise ValueError(f"corrected-sign matrix contract changed: {name}")
    receipt = report.get("precipitation_sign_conversion", {})
    if receipt.get("policy") != PRECIPITATION_SIGN_POLICY:
        raise ValueError("corrected-sign precipitation policy changed")
    validate_precipitation_conversion_receipt(receipt)

    expected_event = {
        "initial_time_seconds": 0,
        "endpoint_seconds": ENDPOINT_SECONDS,
        "forcing_record_boundaries_aligned": True,
        "daily_boundaries_aligned": True,
        "rate_sampling": "start of every integration step before stepping",
    }
    if report.get("event_alignment") != expected_event:
        raise ValueError("corrected-sign matrix event alignment changed")

    levels = report.get("level")
    if not isinstance(levels, list) or [
        level.get("integration_timestep_seconds") for level in levels
    ] != TIMESTEPS:
        raise ValueError("corrected-sign matrix levels changed")
    endpoint_vectors = []
    weighted_vi_values = []
    for level, timestep in zip(levels, TIMESTEPS):
        steps = round(ENDPOINT_SECONDS / timestep)
        if (
            level.get("forcing_interval_seconds") != FORCING_INTERVAL_SECONDS
            or level.get("requested_days") != DAYS
            or level.get("requested_steps") != steps
            or level.get("completed_steps") != steps
            or not _close(level.get("completed_time_seconds", math.nan), ENDPOINT_SECONDS)
            or level.get("accepted") is not True
        ):
            raise ValueError(f"corrected-sign {timestep:g}s level did not complete")
        _validate_invariants(level.get("state_invariants", {}), timestep, steps)
        phase_record = level.get("local_phase_change", {})
        _validate_phase_record(phase_record, timestep, steps)
        weighted_vi_values.append(
            {
                name: _finite_number(phase_record.get(name), f"{timestep:g}s {name}")
                for name in DEPTH_WEIGHTED_VI_FAMILIES
            }
        )
        endpoints = level.get("endpoint", {})
        endpoint_vectors.append(
            {
                name: _finite_vector(endpoints.get(name), length, f"{timestep:g}s {name}")
                for name, length in FAMILIES.items()
            }
        )

    comparisons = report.get("comparison")
    if not isinstance(comparisons, list) or len(comparisons) != 2:
        raise ValueError("corrected-sign matrix comparisons changed")
    absolute_errors = []
    for index, comparison in enumerate(comparisons):
        if (
            comparison.get("coarse_timestep_seconds") != TIMESTEPS[index]
            or comparison.get("fine_timestep_seconds") != TIMESTEPS[index + 1]
        ):
            raise ValueError("corrected-sign comparison identity changed")
        errors = {}
        for name in FAMILIES:
            calculated = _norm_record(
                endpoint_vectors[index][name], endpoint_vectors[index + 1][name]
            )
            recorded = comparison.get("norm", {}).get(name, {})
            for metric, value in calculated.items():
                if not _close(recorded.get(metric, math.nan), value):
                    raise ValueError(f"corrected-sign {name} {metric} changed")
            errors[name] = calculated["absolute_l2"]
        for name in DEPTH_WEIGHTED_VI_FAMILIES:
            calculated = _norm_record(
                [weighted_vi_values[index][name]],
                [weighted_vi_values[index + 1][name]],
            )
            recorded = comparison.get("norm", {}).get(name, {})
            for metric, value in calculated.items():
                if not _close(recorded.get(metric, math.nan), value):
                    raise ValueError(f"corrected-sign weighted {name} {metric} changed")
            errors[name] = calculated["absolute_l2"]
        absolute_errors.append(errors)

    reductions = report.get("coarse_to_fine_error_reduction_ratio", {})
    all_pass = True
    for name in (*FAMILIES, *DEPTH_WEIGHTED_VI_FAMILIES):
        calculated = _refinement_record(
            absolute_errors[0][name], absolute_errors[1][name]
        )
        recorded = reductions.get(name)
        if not isinstance(recorded, dict):
            raise ValueError(f"corrected-sign {name} refinement decision is missing")
        for field in ("coarse_absolute_error", "fine_absolute_error"):
            recorded_error = recorded.get(field, math.nan)
            error_matches = (
                recorded_error == 0
                if calculated[field] == 0
                else _close(recorded_error, calculated[field])
            )
            if not error_matches:
                raise ValueError(f"corrected-sign weighted refinement {name} {field} changed")
        recorded_ratio = recorded.get("ratio")
        ratio_matches = (
            recorded_ratio is None
            if calculated["ratio"] is None
            else _close(recorded_ratio, calculated["ratio"])
        )
        if (
            recorded.get("status") != calculated["status"]
            or recorded.get("passes") is not calculated["passes"]
            or not ratio_matches
        ):
            raise ValueError(f"corrected-sign {name} refinement decision changed")
        all_pass &= calculated["passes"]
        if require_accepted and not calculated["passes"]:
            raise ValueError(f"corrected-sign {name} does not decrease under refinement")
    if report.get("all_family_l2_decrease") is not all_pass:
        raise ValueError("corrected-sign all-family convergence decision changed")
    if report.get("all_levels_complete") is not True:
        raise ValueError("corrected-sign matrix level completion changed")
    if report.get("accepted") is not (require_accepted and all_pass):
        raise ValueError("corrected-sign matrix is not accepted")
    if require_accepted and not all_pass:
        raise ValueError("corrected-sign matrix does not converge")
    return report


def validate_report(report):
    return _validate_complete_report(report, True)


def validate_file(path):
    report_path = Path(path).resolve()
    with report_path.open(encoding="utf-8") as stream:
        report = json.load(stream)
    (validate_report if report.get("accepted") is True else validate_rejected_report)(report)
    artifacts = report.get("artifact")
    if not isinstance(artifacts, dict) or not artifacts:
        raise ValueError("corrected-sign artifact chain is absent")
    for name, record in artifacts.items():
        artifact_path = Path(record.get("path", "")).resolve()
        if not artifact_path.is_file():
            raise ValueError(f"corrected-sign artifact is absent: {name}")
        digest = hashlib.sha256(artifact_path.read_bytes()).hexdigest()
        if record.get("sha256") != digest:
            raise ValueError(f"corrected-sign artifact hash changed: {name}")
    config_record = artifacts.get("held_config", {})
    validate_config(config_record.get("path"))
    with Path(config_record["path"]).open(encoding="utf-8") as stream:
        config = json.load(stream)
    if config.get("bounded_experiment_scope") != BOUNDED_EXPERIMENT_SCOPE:
        raise ValueError("corrected-sign config scope changed")
    if report.get("precipitation_sign_conversion") != config.get(
        "precipitation_sign_conversion"
    ):
        raise ValueError("corrected-sign precipitation receipt changed")
    validate_archived_prior_evidence(report)
    return report


def validate_archived_prior_evidence(report):
    archived = report.get("archived_prior_evidence")
    if not isinstance(archived, dict) or set(archived) != set(ARCHIVED_SOURCES):
        raise ValueError("corrected-sign archived evidence coverage changed")
    for name, source in ARCHIVED_SOURCES.items():
        record = archived[name]
        archived_path = Path(record.get("path", "")).resolve()
        source_path = Path(source).resolve()
        if not archived_path.is_file() or not source_path.is_file():
            raise ValueError(f"corrected-sign archived evidence is absent: {name}")
        archived_sha = hashlib.sha256(archived_path.read_bytes()).hexdigest()
        source_sha = hashlib.sha256(source_path.read_bytes()).hexdigest()
        if record.get("sha256") != archived_sha or archived_sha != source_sha:
            raise ValueError(f"corrected-sign archived evidence changed: {name}")
    return archived


def validate_rejected_report(report):
    if report.get("schema") != SCHEMA or report.get("accepted") is not False or report.get("production_timestep_selected") is not False:
        raise ValueError("corrected-sign rejected report identity changed")
    if report.get("bounded_experiment_scope") != BOUNDED_EXPERIMENT_SCOPE or report.get("serialized_execution") is not True:
        raise ValueError("corrected-sign rejected report scope changed")
    levels = report.get("level")
    if not isinstance(levels, list) or [level.get("integration_timestep_seconds") for level in levels] != TIMESTEPS:
        raise ValueError("corrected-sign rejected level coverage changed")
    rejected = 0
    for level, timestep in zip(levels, TIMESTEPS):
        steps = round(ENDPOINT_SECONDS / timestep)
        if level.get("forcing_interval_seconds") != FORCING_INTERVAL_SECONDS or level.get("requested_days") != DAYS or level.get("requested_steps") != steps:
            raise ValueError("corrected-sign rejected level request changed")
        if level.get("accepted") is True:
            if level.get("completed_steps") != steps or not _close(level.get("completed_time_seconds", math.nan), ENDPOINT_SECONDS):
                raise ValueError("corrected-sign rejected report accepted level is incomplete")
            _validate_invariants(level.get("state_invariants", {}), timestep, steps)
            _validate_phase_record(level.get("local_phase_change", {}), timestep, steps)
        else:
            rejected += 1
            completed = level.get("completed_steps")
            if isinstance(completed, bool) or not isinstance(completed, int) or not 0 <= completed <= steps:
                raise ValueError("corrected-sign rejected level step count changed")
            completed_time = _finite_number(level.get("completed_time_seconds"), "rejected level time")
            if completed_time != completed * timestep:
                raise ValueError("corrected-sign rejected level timing changed")
            failure = level.get("failure")
            if not isinstance(failure, str) or not failure:
                raise ValueError("corrected-sign rejected level failure is missing")
            invariants = level.get("state_invariants")
            phase = level.get("local_phase_change")
            if completed == 0 and invariants is None and phase is None:
                pass
            elif isinstance(invariants, dict) and isinstance(phase, dict):
                _validate_partial_invariants(invariants, timestep, completed)
                _validate_partial_phase(phase, timestep, completed)
            else:
                raise ValueError("corrected-sign partial level receipts are incomplete")
    if rejected == 0 and report.get("all_levels_complete") is not True:
        raise ValueError("corrected-sign rejection lacks a failed level")
    if report.get("all_family_l2_decrease") is not False or report.get("all_levels_complete") is (rejected > 0):
        raise ValueError("corrected-sign rejected decision changed")
    if rejected > 0 and (report.get("comparison") != [] or report.get("coarse_to_fine_error_reduction_ratio") != {}):
        raise ValueError("corrected-sign incomplete matrix comparison must be empty")
    if rejected == 0:
        _validate_complete_report(report, False)
    return report


def main(arguments=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("report")
    args = parser.parse_args(arguments)
    try:
        report = validate_file(args.report)
    except (KeyError, OSError, TypeError, ValueError, json.JSONDecodeError) as error:
        print(f"corrected-sign matrix validation failed closed: {error}", file=sys.stderr)
        return 1
    print(
        "corrected-sign bounded matrix accepted"
        if report["accepted"]
        else "corrected-sign bounded matrix rejected evidence accepted structurally"
    )
    return 0 if report["accepted"] else 1


if __name__ == "__main__":
    sys.exit(main())
