#!/usr/bin/env python3

import copy
import hashlib
import math
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import validate_precipitation_sign_matrix as validator
from validate_precipitation_sign_matrix import BOUNDED_EXPERIMENT_SCOPE, validate_report
from validate_precipitation_sign_matrix import (
    INVARIANT_POLICY,
    INVARIANT_SCHEMA,
    validate_rejected_report,
)
from workflow import LOCAL_PHASE_CHANGE_POLICY, PRECIPITATION_SIGN_POLICY, SITES


TIMESTEPS = (900.0, 450.0, 225.0)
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
RESIDUAL_POLICY = (
    "residual_tolerance_or_adjacent_sign_change_or_"
    "finite_endpoint_variational_inequality_certificate"
)


def norm_record(coarse, fine):
    difference = [left - right for left, right in zip(coarse, fine)]
    absolute = math.sqrt(sum(value * value for value in difference))
    fine_norm = math.sqrt(sum(value * value for value in fine))
    return {
        "absolute_l2": absolute,
        "relative_l2": absolute / max(fine_norm, math.ulp(1.0)),
        "maximum_absolute": max(abs(value) for value in difference),
    }


def refinement_record(coarse_error, fine_error):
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


def precipitation_receipt():
    variable = {
        "raw_canonical_sha256": "a" * 64,
        "native_canonical_sha256": "b" * 64,
        "raw_min": 0.0,
        "raw_max": 0.002,
        "native_min": -0.000002,
        "native_max": 0.0,
        "maximum_relation_error": 0.0,
    }
    return {
        "policy": copy.deepcopy(PRECIPITATION_SIGN_POLICY),
        "site": [
            {
                "site": site,
                "conversion": {
                    "policy": copy.deepcopy(PRECIPITATION_SIGN_POLICY),
                    "variable": {
                        "RAIN": copy.deepcopy(variable),
                        "SNOW": copy.deepcopy(variable),
                    },
                },
            }
            for site in SITES
        ],
    }


def vi_certificates():
    lower = -0.00075
    upper = -0.0002
    lower_residual = -0.00075
    upper_residual = -0.00017
    tolerance = 16 * math.ulp(1.0)
    raw = {
        "completed_step": 3,
        "bottom_up_layer": 20,
        "bound": "upper",
        "convergence_reason": "upper_bound_variational_inequality",
        "initial_bracket_lower": lower,
        "initial_bracket_upper": upper,
        "zero_transfer_in_physical_bracket": False,
        "phase_transfer_liquid_fraction": upper,
        "absolute_bound_active_phase_transfer_liquid_fraction": abs(upper),
        "residual": upper_residual,
        "residual_tolerance": tolerance,
        "residual_to_tolerance_ratio": abs(upper_residual) / tolerance,
        "initial_lower_residual": lower_residual,
        "initial_upper_residual": upper_residual,
        "signed_complementarity_reaction": upper_residual,
        "absolute_complementarity_reaction": abs(upper_residual),
        "complementarity_multiplier": -upper_residual,
        "complementarity_slack": 0.0,
        "complementarity_violation": 0.0,
        "complementarity_product": 0.0,
    }
    weighted = copy.deepcopy(raw)
    density = 1000.0
    thickness = 0.02
    weighted.update(
        {
            "liquid_water_density_kg_m3": density,
            "layer_thickness_m": thickness,
            "signed_bound_active_phase_transfer_liquid_water_equivalent_kg_m2": (
                density * thickness * upper
            ),
            "absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2": (
                density * thickness * abs(upper)
            ),
            "signed_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2": (
                density * thickness * upper_residual
            ),
            "absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2": (
                density * thickness * abs(upper_residual)
            ),
        }
    )
    return raw, weighted


def phase_record(timestep, steps):
    raw, weighted = vi_certificates()
    return {
        "schema": "climaland-casa-clm5bgc-local-phase-change-v1",
        "policy": LOCAL_PHASE_CHANGE_POLICY,
        "configured_timestep_seconds": timestep,
        "expected_layer_count": 20,
        "removed_explicit_phase_change_source_count": 1,
        "completed_step_count": steps,
        "layer_solve_count": 20 * steps,
        "phase_active_count": steps,
        "bound_active_count": 1,
        "variational_inequality_bound_count": 1,
        "upper_bound_variational_inequality_count": 1,
        "lower_bound_variational_inequality_count": 0,
        "representability_limited_count": 0,
        "representability_certificate_checked_count": 0,
        "representability_certificate_invalid_count": 0,
        "residual_tolerance_exceeded_count": 1,
        "certified_representability_residual_tolerance_exceeded_count": 0,
        "certified_variational_inequality_residual_tolerance_exceeded_count": 1,
        "uncertified_residual_tolerance_exceeded_count": 0,
        "maximum_iterations": 50,
        "maximum_absolute_residual": abs(raw["residual"]),
        "maximum_residual_tolerance": raw["residual_tolerance"],
        "maximum_residual_to_tolerance_ratio": raw[
            "residual_to_tolerance_ratio"
        ],
        "maximum_representability_residual_to_tolerance_ratio": 0.0,
        "maximum_representability_certificate": None,
        "maximum_absolute_phase_transfer_liquid_fraction": 0.01,
        "cumulative_absolute_bound_active_phase_transfer_liquid_fraction": abs(
            raw["phase_transfer_liquid_fraction"]
        ),
        "maximum_absolute_bound_active_phase_transfer_liquid_fraction": abs(
            raw["phase_transfer_liquid_fraction"]
        ),
        "cumulative_signed_complementarity_reaction": raw["residual"],
        "cumulative_absolute_complementarity_reaction": abs(raw["residual"]),
        "maximum_absolute_complementarity_reaction": abs(raw["residual"]),
        "maximum_variational_inequality_certificate": raw,
        "cumulative_signed_bound_active_phase_transfer_liquid_water_equivalent_kg_m2": weighted[
            "signed_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"
        ],
        "cumulative_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2": weighted[
            "absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"
        ],
        "maximum_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2": weighted[
            "absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2"
        ],
        "cumulative_signed_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2": weighted[
            "signed_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"
        ],
        "cumulative_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2": weighted[
            "absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"
        ],
        "maximum_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2": weighted[
            "absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"
        ],
        "maximum_depth_weighted_variational_inequality_certificate": weighted,
        "maximum_absolute_water_equivalent_error": 1e-16,
        "maximum_water_equivalent_tolerance": 4e-15,
        "maximum_water_equivalent_error_to_tolerance_ratio": 0.025,
        "maximum_absolute_internal_energy_error_J_m3": 0.0,
        "internal_energy_tolerance_J_m3": 0.0,
        "conservation_tolerance_policy": (
            "16eps_scale_aware_water_and_bitwise_internal_energy"
        ),
        "residual_acceptance_policy": RESIDUAL_POLICY,
        "last_callback_timestep_seconds": timestep,
        "failure": None,
        "accepted": True,
    }


def initialized_phase_record(timestep):
    return {
        "schema": "climaland-casa-clm5bgc-local-phase-change-v1",
        "policy": copy.deepcopy(LOCAL_PHASE_CHANGE_POLICY),
        "configured_timestep_seconds": timestep,
        "expected_layer_count": 20,
        "removed_explicit_phase_change_source_count": 1,
        "completed_step_count": 0,
        "layer_solve_count": 0,
        "phase_active_count": 0,
        "bound_active_count": 0,
        "variational_inequality_bound_count": 0,
        "upper_bound_variational_inequality_count": 0,
        "lower_bound_variational_inequality_count": 0,
        "representability_limited_count": 0,
        "representability_certificate_checked_count": 0,
        "representability_certificate_invalid_count": 0,
        "residual_tolerance_exceeded_count": 0,
        "certified_representability_residual_tolerance_exceeded_count": 0,
        "certified_variational_inequality_residual_tolerance_exceeded_count": 0,
        "uncertified_residual_tolerance_exceeded_count": 0,
        "maximum_iterations": 0,
        "maximum_absolute_residual": 0.0,
        "maximum_residual_tolerance": 0.0,
        "maximum_residual_to_tolerance_ratio": 0.0,
        "maximum_representability_residual_to_tolerance_ratio": 0.0,
        "maximum_representability_certificate": None,
        "maximum_absolute_phase_transfer_liquid_fraction": 0.0,
        "cumulative_absolute_bound_active_phase_transfer_liquid_fraction": 0.0,
        "maximum_absolute_bound_active_phase_transfer_liquid_fraction": 0.0,
        "cumulative_signed_complementarity_reaction": 0.0,
        "cumulative_absolute_complementarity_reaction": 0.0,
        "maximum_absolute_complementarity_reaction": 0.0,
        "maximum_variational_inequality_certificate": None,
        "cumulative_signed_bound_active_phase_transfer_liquid_water_equivalent_kg_m2": 0.0,
        "cumulative_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2": 0.0,
        "maximum_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2": 0.0,
        "cumulative_signed_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2": 0.0,
        "cumulative_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2": 0.0,
        "maximum_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2": 0.0,
        "maximum_depth_weighted_variational_inequality_certificate": None,
        "maximum_absolute_water_equivalent_error": 0.0,
        "maximum_water_equivalent_tolerance": 0.0,
        "maximum_water_equivalent_error_to_tolerance_ratio": 0.0,
        "maximum_absolute_internal_energy_error_J_m3": 0.0,
        "internal_energy_tolerance_J_m3": 0.0,
        "conservation_tolerance_policy": "16eps_scale_aware_water_and_bitwise_internal_energy",
        "residual_acceptance_policy": RESIDUAL_POLICY,
        "last_callback_timestep_seconds": None,
        "last_pre_phase_active_layer_depth_m": None,
        "last_post_phase_active_layer_depth_m": None,
        "failure": None,
        "accepted": False,
    }


def valid_report():
    levels = []
    for timestep, value in zip(TIMESTEPS, (4.0, 1.0, 0.0)):
        steps = int(34 * 86400 / timestep)
        endpoints = {
            name: [value, 2 * value] + [0.0] * (length - 2)
            for name, length in FAMILIES.items()
        }
        levels.append(
            {
                "integration_timestep_seconds": timestep,
                "forcing_interval_seconds": 1800,
                "requested_days": 34,
                "requested_steps": steps,
                "completed_steps": steps,
                "completed_time_seconds": 34 * 86400,
                "accepted": True,
                "state_invariants": {
                    "schema": INVARIANT_SCHEMA,
                    "policy": copy.deepcopy(INVARIANT_POLICY),
                    "forcing_interval_seconds": 1800,
                    "integration_timestep_seconds": timestep,
                    "accepted": True,
                    "checked_state_count": steps + 1,
                    "expected_state_count": steps + 1,
                    "all_finite": True,
                    "minimum_reconstructed_temperature_K": 260.0,
                    "maximum_reconstructed_temperature_K": 290.0,
                    "minimum_augmented_liquid_fraction": 0.01,
                    "minimum_ice_fraction": -math.ulp(1.0),
                },
                "local_phase_change": phase_record(timestep, steps),
                "endpoint": endpoints,
            }
        )
    comparisons = [
        {
            "coarse_timestep_seconds": coarse["integration_timestep_seconds"],
            "fine_timestep_seconds": fine["integration_timestep_seconds"],
            "norm": {
                name: norm_record(coarse["endpoint"][name], fine["endpoint"][name])
                for name in FAMILIES
            }
            | {
                name: norm_record(
                    [coarse["local_phase_change"][name]],
                    [fine["local_phase_change"][name]],
                )
                for name in DEPTH_WEIGHTED_VI_FAMILIES
            },
        }
        for coarse, fine in zip(levels, levels[1:])
    ]
    reductions = {
        name: refinement_record(
            comparisons[0]["norm"][name]["absolute_l2"],
            comparisons[1]["norm"][name]["absolute_l2"],
        )
        for name in (*FAMILIES, *DEPTH_WEIGHTED_VI_FAMILIES)
    }
    return {
        "schema": "climaland-casa-clm5bgc-precipitation-sign-matrix-v1",
        "accepted": True,
        "site": "temperate_freezethaw",
        "day_count": 34,
        "forcing_interval_seconds": 1800,
        "integration_timestep_seconds": list(TIMESTEPS),
        "bounded_experiment_scope": copy.deepcopy(BOUNDED_EXPERIMENT_SCOPE),
        "serialized_execution": True,
        "all_levels_complete": True,
        "event_alignment": {
            "initial_time_seconds": 0,
            "endpoint_seconds": 34 * 86400,
            "forcing_record_boundaries_aligned": True,
            "daily_boundaries_aligned": True,
            "rate_sampling": "start of every integration step before stepping",
        },
        "local_phase_change_policy": LOCAL_PHASE_CHANGE_POLICY,
        "precipitation_sign_conversion": precipitation_receipt(),
        "level": levels,
        "comparison": comparisons,
        "coarse_to_fine_error_reduction_ratio": reductions,
        "all_family_l2_decrease": True,
        "production_timestep_selected": False,
    }


class ConstrainedLocalBackwardEulerMatrixValidationTest(unittest.TestCase):
    def test_accepts_complete_decreasing_matrix(self):
        validate_report(valid_report())

    def test_rejects_scope_or_selection_mutation(self):
        for path, value in (
            (("bounded_experiment_scope", "site"), "wet_tropical"),
            (("bounded_experiment_scope", "annual_run_enabled"), True),
            (("bounded_experiment_scope", "serialized"), False),
            (("production_timestep_selected",), True),
        ):
            report = valid_report()
            if len(path) == 1:
                report[path[0]] = value
            else:
                report[path[0]][path[1]] = value
            with self.subTest(path=path):
                with self.assertRaisesRegex(ValueError, "scope|production|serialized"):
                    validate_report(report)

    def test_rejects_precipitation_policy_or_formula_mutation(self):
        report = valid_report()
        report["precipitation_sign_conversion"]["policy"]["formula"] = "native=source"
        with self.assertRaisesRegex(ValueError, "precipitation"):
            validate_report(report)
        report = valid_report()
        report["precipitation_sign_conversion"]["site"][0]["conversion"]["variable"]["RAIN"]["native_min"] = -1e-9
        with self.assertRaisesRegex(ValueError, "relation"):
            validate_report(report)

    def test_rejects_incomplete_solver_or_invariant_coverage(self):
        report = valid_report()
        report["level"][2]["local_phase_change"]["layer_solve_count"] -= 1
        with self.assertRaisesRegex(ValueError, "layer solve"):
            validate_report(report)
        for key, value in (
            ("schema", "wrong"),
            ("forcing_interval_seconds", 900),
            ("integration_timestep_seconds", 1.0),
            ("policy", {}),
        ):
            report = valid_report()
            report["level"][0]["state_invariants"][key] = value
            with self.subTest(invariant=key):
                with self.assertRaisesRegex(ValueError, "invariant"):
                    validate_report(report)
        report = valid_report()
        report["level"][0]["local_phase_change"]["failure"] = {"error": "failed"}
        with self.assertRaisesRegex(ValueError, "failure"):
            validate_report(report)

    def test_accepts_structural_rejected_level_evidence(self):
        report = valid_report()
        report["accepted"] = False
        report["all_levels_complete"] = False
        report["all_family_l2_decrease"] = False
        report["level"][0] = {
            "integration_timestep_seconds": 900.0,
            "forcing_interval_seconds": 1800,
            "requested_days": 34,
            "requested_steps": 3264,
            "completed_steps": 0,
            "completed_time_seconds": 0.0,
            "accepted": False,
            "failure": "DomainError: injected",
        }
        report["comparison"] = []
        report["coarse_to_fine_error_reduction_ratio"] = {}
        validate_rejected_report(report)
        report["level"][0]["failure"] = ""
        with self.assertRaisesRegex(ValueError, "failure"):
            validate_rejected_report(report)

    def test_rejects_mutated_partial_level_contract(self):
        def rejected():
            report = valid_report()
            report["accepted"] = False
            report["all_levels_complete"] = False
            report["all_family_l2_decrease"] = False
            report["comparison"] = []
            report["coarse_to_fine_error_reduction_ratio"] = {}
            report["level"][0] = {
                "integration_timestep_seconds": 900.0,
                "forcing_interval_seconds": 1800,
                "requested_days": 34,
                "requested_steps": 3264,
                "completed_steps": 0,
                "completed_time_seconds": 0.0,
                "accepted": False,
                "failure": "injected",
            }
            return report

        for key, value in (
            ("forcing_interval_seconds", 999),
            ("requested_days", 999),
            ("requested_steps", 1),
        ):
            report = rejected()
            report["level"][0][key] = value
            with self.subTest(key=key):
                with self.assertRaisesRegex(ValueError, "request"):
                    validate_rejected_report(report)
        report = rejected()
        report["comparison"] = [{"corrupt": True}]
        with self.assertRaisesRegex(ValueError, "comparison"):
            validate_rejected_report(report)
        report = rejected()
        report["level"][0]["state_invariants"] = {"schema": "wrong"}
        report["level"][0]["local_phase_change"] = {"schema": "wrong"}
        with self.assertRaisesRegex(ValueError, "partial"):
            validate_rejected_report(report)

    def test_accepts_initialized_zero_step_partial_receipts(self):
        report = valid_report()
        report["accepted"] = False
        report["all_levels_complete"] = False
        report["all_family_l2_decrease"] = False
        report["comparison"] = []
        report["coarse_to_fine_error_reduction_ratio"] = {}
        level = report["level"][0]
        phase = initialized_phase_record(900.0)
        invariant = copy.deepcopy(level["state_invariants"])
        invariant["checked_state_count"] = 1
        invariant.pop("expected_state_count")
        invariant["accepted"] = False
        report["level"][0] = {
            "integration_timestep_seconds": 900.0,
            "forcing_interval_seconds": 1800,
            "requested_days": 34,
            "requested_steps": 3264,
            "completed_steps": 0,
            "completed_time_seconds": 0.0,
            "accepted": False,
            "failure": "injected pre-phase failure",
            "state_invariants": invariant,
            "local_phase_change": phase,
        }
        validate_rejected_report(report)
        for name, value in (
            ("maximum_water_equivalent_tolerance", 1.0),
            ("maximum_iterations", 1),
            (
                "cumulative_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2",
                1.0,
            ),
            ("maximum_variational_inequality_certificate", {"corrupt": True}),
        ):
            mutated = copy.deepcopy(report)
            mutated["level"][0]["local_phase_change"][name] = value
            with self.subTest(initialized=name):
                with self.assertRaisesRegex(ValueError, "initialized"):
                    validate_rejected_report(mutated)

    def test_accepts_structural_nonconvergent_complete_evidence(self):
        report = valid_report()
        report["accepted"] = False
        report["all_family_l2_decrease"] = False
        for name in FAMILIES:
            report["level"][0]["endpoint"][name] = copy.deepcopy(
                report["level"][1]["endpoint"][name]
            )
            report["comparison"][0]["norm"][name] = norm_record(
                report["level"][0]["endpoint"][name],
                report["level"][1]["endpoint"][name],
            )
            report["coarse_to_fine_error_reduction_ratio"][name] = refinement_record(
                report["comparison"][0]["norm"][name]["absolute_l2"],
                report["comparison"][1]["norm"][name]["absolute_l2"],
            )
        validate_rejected_report(report)

    def test_cli_returns_nonzero_for_valid_rejected_evidence(self):
        rejected = valid_report()
        rejected["accepted"] = False
        with mock.patch.object(validator, "validate_file", return_value=rejected):
            self.assertEqual(validator.main(["unused.json"]), 1)

    def test_rejects_archived_evidence_coverage_hash_or_source_mismatch(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            sources = {}
            archived = {}
            for index, name in enumerate(validator.ARCHIVED_SOURCES):
                source = root / f"source-{index}"
                destination = root / f"archive-{index}"
                contents = f"evidence-{index}".encode()
                source.write_bytes(contents)
                destination.write_bytes(contents)
                digest = hashlib.sha256(contents).hexdigest()
                sources[name] = source
                archived[name] = {"path": str(destination), "sha256": digest}
            report = {"archived_prior_evidence": archived}
            with mock.patch.object(validator, "ARCHIVED_SOURCES", sources):
                validator.validate_archived_prior_evidence(report)
                missing = copy.deepcopy(report)
                missing["archived_prior_evidence"].pop(next(iter(sources)))
                with self.assertRaisesRegex(ValueError, "coverage"):
                    validator.validate_archived_prior_evidence(missing)
                mutated = copy.deepcopy(report)
                name = next(iter(sources))
                Path(mutated["archived_prior_evidence"][name]["path"]).write_text("changed")
                with self.assertRaisesRegex(ValueError, "changed"):
                    validator.validate_archived_prior_evidence(mutated)
        report = valid_report()
        report["level"][1]["state_invariants"]["checked_state_count"] -= 1
        with self.assertRaisesRegex(ValueError, "invariant"):
            validate_report(report)

    def test_rejects_vi_count_and_residual_decomposition_mutation(self):
        report = valid_report()
        report["level"][0]["local_phase_change"]["bound_active_count"] = 2
        validate_report(report)

        report = valid_report()
        phase = report["level"][0]["local_phase_change"]
        phase["upper_bound_variational_inequality_count"] = 0
        with self.assertRaisesRegex(ValueError, "variational|bound"):
            validate_report(report)
        report = valid_report()
        phase = report["level"][0]["local_phase_change"]
        phase["uncertified_residual_tolerance_exceeded_count"] = 1
        with self.assertRaisesRegex(ValueError, "uncertified|residual"):
            validate_report(report)

        for value in (0, True):
            report = valid_report()
            report["level"][0]["local_phase_change"]["bound_active_count"] = value
            with self.subTest(bound_active_count=value):
                with self.assertRaisesRegex(ValueError, "variational|bound"):
                    validate_report(report)

    def test_rejects_kkt_and_weighted_certificate_mutations(self):
        mutations = (
            ("complementarity_multiplier", -0.00017),
            ("layer_thickness_m", 0.03),
            (
                "signed_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2",
                1.0,
            ),
        )
        for name, value in mutations:
            report = valid_report()
            phase = report["level"][0]["local_phase_change"]
            target = phase["maximum_depth_weighted_variational_inequality_certificate"]
            target[name] = value
            with self.subTest(name=name):
                with self.assertRaisesRegex(ValueError, "certificate|weighted|KKT"):
                    validate_report(report)

    def test_rejects_weighted_aggregate_mutation(self):
        report = valid_report()
        phase = report["level"][0]["local_phase_change"]
        phase[
            "maximum_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2"
        ] *= 2
        with self.assertRaisesRegex(ValueError, "weighted|reaction|certificate"):
            validate_report(report)

    def test_rejects_water_or_energy_mutation(self):
        report = valid_report()
        report["level"][0]["local_phase_change"][
            "maximum_water_equivalent_error_to_tolerance_ratio"
        ] = 1.01
        with self.assertRaisesRegex(ValueError, "water"):
            validate_report(report)
        report = valid_report()
        report["level"][0]["local_phase_change"][
            "maximum_absolute_internal_energy_error_J_m3"
        ] = math.ulp(1.0)
        with self.assertRaisesRegex(ValueError, "energy"):
            validate_report(report)

    def test_rejects_non_decreasing_family(self):
        report = valid_report()
        report["coarse_to_fine_error_reduction_ratio"]["temperature_K"][
            "passes"
        ] = False
        with self.assertRaisesRegex(ValueError, "temperature_K"):
            validate_report(report)

    def test_accepts_zero_aware_refinement_statuses_without_infinity(self):
        report = valid_report()
        for name in DEPTH_WEIGHTED_VI_FAMILIES:
            decision = report["coarse_to_fine_error_reduction_ratio"][name]
            self.assertEqual(decision["status"], "exact_agreement")
            self.assertIsNone(decision["ratio"])
        validate_report(report)

        report = valid_report()
        name = "temperature_K"
        report["level"][1]["endpoint"][name] = copy.deepcopy(
            report["level"][2]["endpoint"][name]
        )
        report["comparison"][0]["norm"][name] = norm_record(
            report["level"][0]["endpoint"][name],
            report["level"][1]["endpoint"][name],
        )
        report["comparison"][1]["norm"][name] = norm_record(
            report["level"][1]["endpoint"][name],
            report["level"][2]["endpoint"][name],
        )
        report["coarse_to_fine_error_reduction_ratio"][name] = refinement_record(
            report["comparison"][0]["norm"][name]["absolute_l2"], 0.0
        )
        validate_report(report)
        decision = report["coarse_to_fine_error_reduction_ratio"][name]
        self.assertEqual(decision["status"], "refined_to_exact")
        self.assertIsNone(decision["ratio"])

    def test_rejects_zero_status_and_weighted_convergence_mutations(self):
        for field, value in (
            ("status", "decreasing"),
            ("ratio", math.inf),
            ("coarse_absolute_error", math.ulp(1.0)),
        ):
            report = valid_report()
            decision = report["coarse_to_fine_error_reduction_ratio"][
                DEPTH_WEIGHTED_VI_FAMILIES[0]
            ]
            decision[field] = value
            with self.subTest(field=field):
                with self.assertRaisesRegex(ValueError, "weighted|refinement|transfer"):
                    validate_report(report)

        report = valid_report()
        name = DEPTH_WEIGHTED_VI_FAMILIES[1]
        report["level"][2]["local_phase_change"][name] *= 2
        with self.assertRaisesRegex(ValueError, "weighted|refinement|transfer"):
            validate_report(report)


if __name__ == "__main__":
    unittest.main()
