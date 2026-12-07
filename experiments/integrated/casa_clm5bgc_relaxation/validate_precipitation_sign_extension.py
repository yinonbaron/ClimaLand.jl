#!/usr/bin/env python3
"""Validate the bounded 112.5 s corrected-precipitation extension evidence."""

import math
import hashlib
import json
from pathlib import Path

import validate_precipitation_sign_matrix as matrix_validator


GCI_SAFETY_FACTOR = 1.25
SCHEMA = "climaland-casa-clm5bgc-precipitation-sign-extension-v1"
MATRIX_SHA256 = "3ca3f7771654a222f33e5b5382a323ab7f5eb3a2a18c127bdd4ab25cd58de9fa"
MATRIX_PATH = "/work/yinonmb/climaland-casa-clm5bgc/issue93_precipitation_sign_matrix/precipitation_sign_matrix.json"
TIMESTEPS = [450.0, 225.0, 112.5]
NEW_TIMESTEP = 112.5
DAYS = 34
ENDPOINT_SECONDS = DAYS * 86400
NEW_STEPS = 26112
FAMILIES = matrix_validator.FAMILIES
DEPTH_WEIGHTED_VI_FAMILIES = matrix_validator.DEPTH_WEIGHTED_VI_FAMILIES
ALL_FAMILIES = (*FAMILIES, *DEPTH_WEIGHTED_VI_FAMILIES)
ASYMPTOTIC_POLICY_SCHEMA = "climaland-casa-clm5bgc-extension-asymptotic-policy-v1"
ACCURACY_BUDGET_SCHEMA = "climaland-casa-clm5bgc-extension-accuracy-budget-v1"
FAMILY_UNITS = {
    "stock_kgC_m2": "kg C m-2",
    "cumulative_flux_kgC_m2": "kg C m-2",
    "temperature_K": "K",
    "augmented_liquid_fraction": "1",
    "ice_fraction": "1",
    **{name: "kg m-2" for name in DEPTH_WEIGHTED_VI_FAMILIES},
}


def _finite_vector(values, label):
    if not isinstance(values, list) or not values:
        raise ValueError(f"{label} must be a nonempty vector")
    if any(
        isinstance(value, bool)
        or not isinstance(value, (int, float))
        or not math.isfinite(value)
        for value in values
    ):
        raise ValueError(f"{label} must contain finite numbers")
    return [float(value) for value in values]


def _l2(values):
    return math.sqrt(sum(value * value for value in values))


def _norm_record(coarse, fine):
    difference = [left - right for left, right in zip(coarse, fine)]
    absolute = _l2(difference)
    fine_norm = _l2(fine)
    return {
        "absolute_l2": absolute,
        "relative_l2": absolute / max(fine_norm, math.ulp(1.0)),
        "maximum_absolute": max(abs(value) for value in difference),
    }


def _positive_number(value, label):
    if (
        isinstance(value, bool)
        or not isinstance(value, (int, float))
        or not math.isfinite(value)
        or value <= 0
    ):
        raise ValueError(f"{label} threshold must be finite and positive")
    return float(value)


def _read_artifact(record, label):
    if not isinstance(record, dict) or set(record) != {"path", "sha256"}:
        raise ValueError(f"{label} artifact receipt changed")
    path = Path(record["path"]).resolve()
    if not path.is_file():
        raise ValueError(f"{label} artifact is absent")
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    if record["sha256"] != digest:
        raise ValueError(f"{label} artifact hash changed")
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, TypeError, ValueError, json.JSONDecodeError) as error:
        raise ValueError(f"{label} artifact is invalid JSON") from error


def _validate_artifact_identity(payload, schema, label):
    expected = {
        "schema": schema,
        "created_before_extension_run": True,
        "accepted_matrix_sha256": MATRIX_SHA256,
        "integration_timestep_seconds": TIMESTEPS,
        "day_count": DAYS,
    }
    for name, value in expected.items():
        if payload.get(name) != value:
            raise ValueError(f"{label} policy identity changed: {name}")


def _validate_asymptotic_policy(payload):
    expected_keys = {
        "schema",
        "created_before_extension_run",
        "accepted_matrix_sha256",
        "integration_timestep_seconds",
        "day_count",
        "family",
    }
    if not isinstance(payload, dict) or set(payload) != expected_keys:
        raise ValueError("asymptotic policy schema keys changed")
    _validate_artifact_identity(payload, ASYMPTOTIC_POLICY_SCHEMA, "asymptotic")
    families = payload.get("family")
    if not isinstance(families, dict) or set(families) != set(ALL_FAMILIES):
        raise ValueError("asymptotic policy family coverage changed")
    expected_family_keys = {
        "component_absolute_floor",
        "minimum_observed_order",
        "maximum_fixed_order_one_defect_normalized_l2",
    }
    for name, policy in families.items():
        if not isinstance(policy, dict) or set(policy) != expected_family_keys:
            raise ValueError(f"asymptotic policy family keys changed: {name}")
        for field in expected_family_keys:
            _positive_number(policy[field], f"asymptotic {name} {field}")
    return payload


def _validate_accuracy_budget(payload):
    expected_keys = {
        "schema",
        "created_before_extension_run",
        "accepted_matrix_sha256",
        "integration_timestep_seconds",
        "day_count",
        "gci_accuracy_gate",
        "observed_order_gci_role",
        "family",
    }
    if not isinstance(payload, dict) or set(payload) != expected_keys:
        raise ValueError("accuracy budget schema keys changed")
    _validate_artifact_identity(payload, ACCURACY_BUDGET_SCHEMA, "accuracy budget")
    if payload["gci_accuracy_gate"] != "fixed_order_one_gci":
        raise ValueError("accuracy budget GCI gate changed")
    if payload["observed_order_gci_role"] != "diagnostic_only":
        raise ValueError("accuracy budget observed GCI role changed")
    families = payload.get("family")
    if not isinstance(families, dict) or set(families) != set(ALL_FAMILIES):
        raise ValueError("accuracy budget family coverage changed")
    expected_family_keys = {
        "units",
        "maximum_fixed_order_one_gci_absolute_l2",
        "maximum_fixed_order_one_gci_component_absolute",
    }
    for name, budget in families.items():
        if not isinstance(budget, dict) or set(budget) != expected_family_keys:
            raise ValueError(f"accuracy budget family keys changed: {name}")
        if budget["units"] != FAMILY_UNITS[name]:
            raise ValueError(f"accuracy budget family units changed: {name}")
        for field in expected_family_keys - {"units"}:
            _positive_number(budget[field], f"accuracy budget {name} {field}")
    return payload


def refinement_decision(coarse_error, fine_error):
    """Return the zero-aware refinement decision for one nonnegative error pair."""
    values = (coarse_error, fine_error)
    if any(
        isinstance(value, bool)
        or not isinstance(value, (int, float))
        or not math.isfinite(value)
        or value < 0
        for value in values
    ):
        raise ValueError("refinement errors must be finite and nonnegative")
    coarse_error, fine_error = map(float, values)
    if coarse_error == 0 and fine_error == 0:
        status = "exact_agreement"
        passes = True
        ratio = None
    elif coarse_error > 0 and fine_error == 0:
        status = "refined_to_exact"
        passes = True
        ratio = None
    else:
        passes = fine_error < coarse_error
        status = "decreasing" if passes else "nondecreasing"
        ratio = coarse_error / fine_error
    return {
        "coarse_absolute_error": coarse_error,
        "fine_absolute_error": fine_error,
        "status": status,
        "passes": passes,
        "ratio": ratio,
    }


def _defect_record(signed_component, denominator=None, *, status="evaluated"):
    absolute_l2 = _l2(signed_component)
    return {
        "status": status,
        "signed_component": signed_component,
        "absolute_l2": absolute_l2,
        "normalized_l2": None if denominator is None else absolute_l2 / denominator,
        "maximum_absolute": max(abs(value) for value in signed_component),
    }


def family_diagnostics(coarse, middle, fine, *, component_absolute_floor=None):
    """Compute three-level signed refinement diagnostics for one vector family."""
    coarse = _finite_vector(coarse, "coarse family")
    middle = _finite_vector(middle, "middle family")
    fine = _finite_vector(fine, "fine family")
    if len(coarse) != len(middle) or len(middle) != len(fine):
        raise ValueError("family widths differ")

    coarse_delta = [middle_value - coarse_value for coarse_value, middle_value in zip(coarse, middle)]
    fine_delta = [fine_value - middle_value for middle_value, fine_value in zip(middle, fine)]
    coarse_error = _l2(coarse_delta)
    fine_error = _l2(fine_delta)
    refinement = refinement_decision(coarse_error, fine_error)

    if component_absolute_floor is None:
        componentwise_status = {
            "status": "not_evaluated",
            "passes": False,
            "reason": "component_absolute_floor_not_declared",
        }
    else:
        if (
            isinstance(component_absolute_floor, bool)
            or not isinstance(component_absolute_floor, (int, float))
            or not math.isfinite(component_absolute_floor)
            or component_absolute_floor <= 0
        ):
            raise ValueError("component absolute floor must be finite and positive")
        counts = {
            "exact_component_count": 0,
            "negligible_component_count": 0,
            "refined_to_exact_component_count": 0,
            "refined_below_physical_floor_component_count": 0,
            "consistent_component_count": 0,
            "inconsistent_component_count": 0,
        }
        inconsistent_indices = []
        for index, (coarse_component, fine_component) in enumerate(
            zip(coarse_delta, fine_delta)
        ):
            coarse_significant = abs(coarse_component) > component_absolute_floor
            fine_significant = abs(fine_component) > component_absolute_floor
            if coarse_component == 0 and fine_component == 0:
                counts["exact_component_count"] += 1
            elif not coarse_significant and not fine_significant:
                counts["negligible_component_count"] += 1
            elif coarse_significant and fine_component == 0:
                counts["refined_to_exact_component_count"] += 1
            elif coarse_significant and not fine_significant:
                counts["refined_below_physical_floor_component_count"] += 1
            elif (
                coarse_significant
                and fine_significant
                and coarse_component * fine_component > 0
                and abs(fine_component) < abs(coarse_component)
            ):
                counts["consistent_component_count"] += 1
            else:
                counts["inconsistent_component_count"] += 1
                inconsistent_indices.append(index)
        if counts["inconsistent_component_count"]:
            componentwise_label = "componentwise_inconsistent"
            componentwise_passes = False
        elif counts["exact_component_count"] == len(coarse):
            componentwise_label = "exact_agreement"
            componentwise_passes = True
        elif (
            counts["exact_component_count"] + counts["negligible_component_count"]
            == len(coarse)
        ):
            componentwise_label = "below_declared_physical_floor"
            componentwise_passes = True
        elif (
            counts["exact_component_count"]
            + counts["refined_to_exact_component_count"]
            == len(coarse)
        ):
            componentwise_label = "refined_to_exact"
            componentwise_passes = True
        elif (
            counts["exact_component_count"]
            + counts["negligible_component_count"]
            + counts["refined_to_exact_component_count"]
            + counts["refined_below_physical_floor_component_count"]
            == len(coarse)
        ):
            componentwise_label = "refined_below_declared_physical_floor"
            componentwise_passes = True
        else:
            componentwise_label = "componentwise_consistent"
            componentwise_passes = True
        componentwise_status = {
            "status": componentwise_label,
            "passes": componentwise_passes,
            **counts,
        }
        if inconsistent_indices:
            componentwise_status["inconsistent_component_indices"] = inconsistent_indices

    observed_order = None
    richardson_correction = None
    richardson_extrapolated = None
    estimated_fine_error = None
    fixed_order_one_defect = None
    directional_defect = None
    observed_gci = None
    fixed_order_one_gci = None
    if coarse_error > 0 or fine_error > 0:
        fixed_denominator = max(coarse_error, 2.0 * fine_error)
        fixed_order_one_defect = _defect_record(
            [
                coarse_component - 2.0 * fine_component
                for coarse_component, fine_component in zip(coarse_delta, fine_delta)
            ],
            fixed_denominator,
        )
        fixed_gci_components = [GCI_SAFETY_FACTOR * abs(value) for value in fine_delta]
        fixed_gci_l2 = _l2(fixed_gci_components)
        fine_norm = _l2(fine)
        fixed_order_one_gci = {
            "assumed_order": 1.0,
            "safety_factor": GCI_SAFETY_FACTOR,
            "relative_denominator": "fine_endpoint_absolute_l2",
            "absolute_l2": fixed_gci_l2,
            "relative_l2": None if fine_norm == 0 else fixed_gci_l2 / fine_norm,
            "maximum_absolute": max(fixed_gci_components),
        }
    else:
        fixed_order_one_defect = _defect_record(
            [0.0] * len(fine), status="exact_agreement"
        )
        fixed_order_one_gci = {
            "assumed_order": 1.0,
            "safety_factor": GCI_SAFETY_FACTOR,
            "relative_denominator": "fine_endpoint_absolute_l2",
            "absolute_l2": 0.0,
            "relative_l2": None if _l2(fine) == 0 else 0.0,
            "maximum_absolute": 0.0,
        }
    if coarse_error == 0 and fine_error == 0:
        richardson_correction = [0.0] * len(fine)
        richardson_extrapolated = list(fine)
        estimated_fine_error = [0.0] * len(fine)
        directional_defect = _defect_record(
            [0.0] * len(fine), status="exact_agreement"
        )
        observed_gci = {
            "safety_factor": GCI_SAFETY_FACTOR,
            "relative_denominator": "fine_endpoint_absolute_l2",
            "absolute_l2": 0.0,
            "relative_l2": None if _l2(fine) == 0 else 0.0,
            "maximum_absolute": 0.0,
        }
    elif coarse_error > 0 and fine_error == 0:
        richardson_correction = [0.0] * len(fine)
        richardson_extrapolated = list(fine)
        estimated_fine_error = [0.0] * len(fine)
        observed_gci = {
            "safety_factor": GCI_SAFETY_FACTOR,
            "relative_denominator": "fine_endpoint_absolute_l2",
            "absolute_l2": 0.0,
            "relative_l2": None if _l2(fine) == 0 else 0.0,
            "maximum_absolute": 0.0,
        }
    elif coarse_error > 0:
        observed_order = math.log2(coarse_error / fine_error)
        if observed_order > 0:
            scale = 2.0**observed_order
            directional_defect = _defect_record(
                [
                    coarse_component - scale * fine_component
                    for coarse_component, fine_component in zip(coarse_delta, fine_delta)
                ],
                max(coarse_error, scale * fine_error),
            )
            denominator = scale - 1.0
            richardson_correction = [value / denominator for value in fine_delta]
            richardson_extrapolated = [
                value + correction
                for value, correction in zip(fine, richardson_correction)
            ]
            estimated_fine_error = [-value for value in richardson_correction]
            absolute_gci = [
                GCI_SAFETY_FACTOR * abs(value) for value in richardson_correction
            ]
            fine_norm = _l2(fine)
            gci_l2 = _l2(absolute_gci)
            observed_gci = {
                "safety_factor": GCI_SAFETY_FACTOR,
                "relative_denominator": "fine_endpoint_absolute_l2",
                "absolute_l2": gci_l2,
                "relative_l2": None if fine_norm == 0 else gci_l2 / fine_norm,
                "maximum_absolute": max(absolute_gci),
            }
        else:
            richardson_correction = None
            richardson_extrapolated = None
            estimated_fine_error = None

    return {
        "signed_component_delta": {
            "450_to_225": coarse_delta,
            "225_to_112_5": fine_delta,
        },
        "refinement_status": refinement,
        "componentwise_status": componentwise_status,
        "observed_order": observed_order,
        "richardson_correction": richardson_correction,
        "richardson_extrapolated": richardson_extrapolated,
        "estimated_fine_error": estimated_fine_error,
        "gci_fine_grid": observed_gci,
        "fixed_order_one_gci": fixed_order_one_gci,
        "fixed_order_one_defect": fixed_order_one_defect,
        "observed_order_directional_defect": directional_defect,
    }


def _family_values(reused_levels, new_level):
    values = {
        name: (
            reused_levels[0]["endpoint"][name],
            reused_levels[1]["endpoint"][name],
            new_level["endpoint"][name],
        )
        for name in FAMILIES
    }
    values.update(
        {
            name: tuple(
                [level["local_phase_change"][name]]
                for level in (*reused_levels, new_level)
            )
            for name in DEPTH_WEIGHTED_VI_FAMILIES
        }
    )
    return values


def validate_report(report, accepted_matrix):
    """Validate an extension report against the immutable accepted matrix."""
    matrix_validator.validate_report(accepted_matrix)
    expected_identity = {
        "schema": SCHEMA,
        "site": matrix_validator.SITE,
        "day_count": DAYS,
        "forcing_interval_seconds": matrix_validator.FORCING_INTERVAL_SECONDS,
        "integration_timestep_seconds": TIMESTEPS,
        "serialized_execution": True,
        "production_timestep_selected": False,
        "annual_run_enabled": False,
        "multisite_run_enabled": False,
        "production_run_enabled": False,
    }
    for name, expected in expected_identity.items():
        if report.get(name) != expected:
            if name == "production_timestep_selected":
                raise ValueError("production timestep must remain unselected")
            raise ValueError(f"extension identity changed: {name}")
    if report.get("accepted_matrix") != {
        "path": MATRIX_PATH,
        "sha256": MATRIX_SHA256,
    }:
        raise ValueError("accepted matrix artifact identity changed")

    matrix_levels = accepted_matrix["level"]
    reused_levels = report.get("reused_level")
    if reused_levels != matrix_levels[1:]:
        raise ValueError("reused accepted matrix levels changed")
    if report.get("comparison_450_to_225") != accepted_matrix["comparison"][1]:
        raise ValueError("reused accepted matrix comparison changed")

    new_level = report.get("new_level")
    if not isinstance(new_level, dict):
        raise ValueError("112.5 s extension level is missing")
    if (
        new_level.get("integration_timestep_seconds") != NEW_TIMESTEP
        or new_level.get("forcing_interval_seconds")
        != matrix_validator.FORCING_INTERVAL_SECONDS
        or new_level.get("requested_days") != DAYS
        or new_level.get("requested_steps") != NEW_STEPS
        or new_level.get("completed_steps") != NEW_STEPS
        or new_level.get("completed_time_seconds") != ENDPOINT_SECONDS
        or new_level.get("accepted") is not True
    ):
        raise ValueError("112.5 s extension coverage is incomplete")
    matrix_validator._validate_invariants(
        new_level.get("state_invariants", {}), NEW_TIMESTEP, NEW_STEPS
    )
    matrix_validator._validate_phase_record(
        new_level.get("local_phase_change", {}), NEW_TIMESTEP, NEW_STEPS
    )
    endpoints = new_level.get("endpoint", {})
    for name, length in FAMILIES.items():
        _finite_vector(endpoints.get(name), f"112.5 s {name}")
        if len(endpoints[name]) != length:
            raise ValueError(f"112.5 s {name} width changed")

    asymptotic_record = report.get("asymptotic_policy_artifact")
    accuracy_record = report.get("accuracy_budget_artifact")
    if (asymptotic_record is None) != (accuracy_record is None):
        raise ValueError("asymptotic policy and accuracy budget must be paired")
    if asymptotic_record is None:
        asymptotic_policy = None
        accuracy_budget = None
    else:
        asymptotic_policy = _validate_asymptotic_policy(
            _read_artifact(asymptotic_record, "asymptotic policy")
        )
        accuracy_budget = _validate_accuracy_budget(
            _read_artifact(accuracy_record, "accuracy budget")
        )

    family_values = _family_values(reused_levels, new_level)
    expected_comparison = {
        "coarse_timestep_seconds": 225.0,
        "fine_timestep_seconds": 112.5,
        "norm": {
            name: _norm_record(values[1], values[2])
            for name, values in family_values.items()
        },
    }
    if report.get("comparison_225_to_112_5") != expected_comparison:
        raise ValueError("225 to 112.5 s comparison changed")
    expected_diagnostics = {
        name: family_diagnostics(
            *values,
            component_absolute_floor=(
                None
                if asymptotic_policy is None
                else asymptotic_policy["family"][name]["component_absolute_floor"]
            ),
        )
        for name, values in family_values.items()
    }
    if report.get("family_diagnostic") != expected_diagnostics:
        raise ValueError("extension family diagnostics changed")

    expected_execution = {
        "status": "complete",
        "passes": True,
        "completed_steps": NEW_STEPS,
        "completed_time_seconds": float(ENDPOINT_SECONDS),
    }
    if report.get("execution_status") != expected_execution:
        raise ValueError("extension execution status changed")
    refinement_passes = all(
        diagnostic["refinement_status"]["passes"]
        for diagnostic in expected_diagnostics.values()
    )
    expected_refinement = {
        "status": (
            "all_families_decreasing_or_exact"
            if refinement_passes
            else "family_regression"
        ),
        "passes": refinement_passes,
    }
    if report.get("refinement_status") != expected_refinement:
        raise ValueError("extension refinement status changed")

    if asymptotic_policy is None:
        expected_componentwise = {
            "status": "not_evaluated",
            "passes": False,
            "reason": "component_absolute_floor_not_declared",
        }
        expected_asymptotic = {
            "status": "not_evaluated",
            "passes": False,
            "reason": "pre_run_asymptotic_policy_absent",
        }
        expected_accuracy = {
            "status": "not_evaluated",
            "passes": False,
            "reason": "pre_run_accuracy_budget_absent",
        }
    else:
        family_componentwise = {
            name: diagnostic["componentwise_status"]
            for name, diagnostic in expected_diagnostics.items()
        }
        family_asymptotic = {}
        family_accuracy = {}
        for name, diagnostic in expected_diagnostics.items():
            policy = asymptotic_policy["family"][name]
            exact = diagnostic["refinement_status"]["status"] in (
                "exact_agreement",
                "refined_to_exact",
            )
            observed_order = diagnostic["observed_order"]
            normalized_defect = diagnostic["fixed_order_one_defect"][
                "normalized_l2"
            ]
            asymptotic_passes = diagnostic["componentwise_status"]["passes"] and (
                exact
                or (
                    observed_order is not None
                    and normalized_defect is not None
                    and observed_order >= policy["minimum_observed_order"]
                    and normalized_defect
                    <= policy["maximum_fixed_order_one_defect_normalized_l2"]
                )
            )
            budget = accuracy_budget["family"][name]
            gci = diagnostic["fixed_order_one_gci"]
            accuracy_passes = (
                gci["absolute_l2"]
                <= budget["maximum_fixed_order_one_gci_absolute_l2"]
                and gci["maximum_absolute"]
                <= budget["maximum_fixed_order_one_gci_component_absolute"]
            )
            family_asymptotic[name] = {
                "status": "passes" if asymptotic_passes else "fails",
                "passes": asymptotic_passes,
            }
            family_accuracy[name] = {
                "status": "within_budget" if accuracy_passes else "exceeds_budget",
                "passes": accuracy_passes,
                "gate": "fixed_order_one_gci",
            }
        expected_componentwise = {
            "status": "evaluated",
            "passes": all(value["passes"] for value in family_componentwise.values()),
            "family": family_componentwise,
        }
        expected_asymptotic = {
            "status": "evaluated",
            "passes": all(value["passes"] for value in family_asymptotic.values()),
            "family": family_asymptotic,
        }
        expected_accuracy = {
            "status": "evaluated",
            "passes": all(value["passes"] for value in family_accuracy.values()),
            "gate": "fixed_order_one_gci",
            "family": family_accuracy,
        }
    if report.get("componentwise_status") != expected_componentwise:
        raise ValueError("extension componentwise status changed")
    if report.get("asymptotic_status") != expected_asymptotic:
        raise ValueError("extension asymptotic status changed")
    if report.get("accuracy_status") != expected_accuracy:
        raise ValueError("extension accuracy status changed")
    expected_accepted = all(
        status["passes"]
        for status in (
            expected_execution,
            expected_refinement,
            expected_componentwise,
            expected_asymptotic,
            expected_accuracy,
        )
    )
    if report.get("accepted") is not expected_accepted:
        raise ValueError("extension accepted status changed")
    return report
