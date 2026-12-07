#!/usr/bin/env python3

import copy
import hashlib
import json
import math
import tempfile
import unittest
from pathlib import Path

from test_validate_precipitation_sign_matrix import (
    DEPTH_WEIGHTED_VI_FAMILIES,
    FAMILIES,
    phase_record,
    valid_report as accepted_matrix_report,
)
from validate_precipitation_sign_extension import (
    family_diagnostics,
    refinement_decision,
    validate_report,
)


MATRIX_SHA = "3ca3f7771654a222f33e5b5382a323ab7f5eb3a2a18c127bdd4ab25cd58de9fa"


def norm_record(coarse, fine):
    difference = [left - right for left, right in zip(coarse, fine)]
    absolute = math.sqrt(sum(value * value for value in difference))
    fine_norm = math.sqrt(sum(value * value for value in fine))
    return {
        "absolute_l2": absolute,
        "relative_l2": absolute / max(fine_norm, math.ulp(1.0)),
        "maximum_absolute": max(abs(value) for value in difference),
    }


def accepted_extension_matrix_report():
    matrix = accepted_matrix_report()
    for level in matrix["level"]:
        phase = level["local_phase_change"]
        for name in (
            "bound_active_count",
            "variational_inequality_bound_count",
            "upper_bound_variational_inequality_count",
            "lower_bound_variational_inequality_count",
            "residual_tolerance_exceeded_count",
            "certified_variational_inequality_residual_tolerance_exceeded_count",
        ):
            phase[name] = 0
        for name in (
            "cumulative_absolute_bound_active_phase_transfer_liquid_fraction",
            "maximum_absolute_bound_active_phase_transfer_liquid_fraction",
            "cumulative_signed_complementarity_reaction",
            "cumulative_absolute_complementarity_reaction",
            "maximum_absolute_complementarity_reaction",
            *DEPTH_WEIGHTED_VI_FAMILIES,
            "maximum_absolute_bound_active_phase_transfer_liquid_water_equivalent_kg_m2",
            "maximum_absolute_discrete_complementarity_reaction_liquid_water_equivalent_kg_m2",
        ):
            phase[name] = 0.0
        phase["maximum_variational_inequality_certificate"] = None
        phase["maximum_depth_weighted_variational_inequality_certificate"] = None
        phase["maximum_absolute_residual"] = phase["maximum_residual_tolerance"]
        phase["maximum_residual_to_tolerance_ratio"] = 1.0
    for comparison in matrix["comparison"]:
        for name in DEPTH_WEIGHTED_VI_FAMILIES:
            comparison["norm"][name] = norm_record([0.0], [0.0])
    for name in DEPTH_WEIGHTED_VI_FAMILIES:
        matrix["coarse_to_fine_error_reduction_ratio"][name] = {
            "coarse_absolute_error": 0.0,
            "fine_absolute_error": 0.0,
            "status": "exact_agreement",
            "passes": True,
            "ratio": None,
        }
    return matrix


def _family_values(report):
    values = {
        name: (
            report["reused_level"][0]["endpoint"][name],
            report["reused_level"][1]["endpoint"][name],
            report["new_level"]["endpoint"][name],
        )
        for name in FAMILIES
    }
    values.update(
        {
            name: tuple(
                [level["local_phase_change"][name]]
                for level in (*report["reused_level"], report["new_level"])
            )
            for name in DEPTH_WEIGHTED_VI_FAMILIES
        }
    )
    return values


def extension_report():
    matrix = accepted_extension_matrix_report()
    reused = copy.deepcopy(matrix["level"][1:])
    steps = 26112
    new_level = copy.deepcopy(reused[1])
    new_level["integration_timestep_seconds"] = 112.5
    new_level["requested_steps"] = steps
    new_level["completed_steps"] = steps
    new_level["state_invariants"]["integration_timestep_seconds"] = 112.5
    new_level["state_invariants"]["checked_state_count"] = steps + 1
    new_level["state_invariants"]["expected_state_count"] = steps + 1
    new_level["local_phase_change"]["configured_timestep_seconds"] = 112.5
    new_level["local_phase_change"]["completed_step_count"] = steps
    new_level["local_phase_change"]["layer_solve_count"] = 20 * steps
    new_level["local_phase_change"]["last_callback_timestep_seconds"] = 112.5
    for name, length in FAMILIES.items():
        new_level["endpoint"][name] = [
            -0.25 if index < 2 else 0.0 for index in range(length)
        ]
    report = {
        "schema": "climaland-casa-clm5bgc-precipitation-sign-extension-v1",
        "accepted": False,
        "site": "temperate_freezethaw",
        "day_count": 34,
        "forcing_interval_seconds": 1800,
        "integration_timestep_seconds": [450.0, 225.0, 112.5],
        "serialized_execution": True,
        "production_timestep_selected": False,
        "annual_run_enabled": False,
        "multisite_run_enabled": False,
        "production_run_enabled": False,
        "accepted_matrix": {
            "path": "/work/yinonmb/climaland-casa-clm5bgc/issue93_precipitation_sign_matrix/precipitation_sign_matrix.json",
            "sha256": MATRIX_SHA,
        },
        "reused_level": reused,
        "new_level": new_level,
        "comparison_450_to_225": copy.deepcopy(matrix["comparison"][1]),
        "asymptotic_policy_artifact": None,
        "accuracy_budget_artifact": None,
        "execution_status": {
            "status": "complete",
            "passes": True,
            "completed_steps": steps,
            "completed_time_seconds": 34 * 86400.0,
        },
        "refinement_status": {
            "status": "all_families_decreasing_or_exact",
            "passes": True,
        },
        "componentwise_status": {
            "status": "not_evaluated",
            "passes": False,
            "reason": "component_absolute_floor_not_declared",
        },
        "asymptotic_status": {
            "status": "not_evaluated",
            "passes": False,
            "reason": "pre_run_asymptotic_policy_absent",
        },
        "accuracy_status": {
            "status": "not_evaluated",
            "passes": False,
            "reason": "pre_run_accuracy_budget_absent",
        },
    }
    values = _family_values(report)
    report["comparison_225_to_112_5"] = {
        "coarse_timestep_seconds": 225.0,
        "fine_timestep_seconds": 112.5,
        "norm": {
            name: norm_record(family[1], family[2])
            for name, family in values.items()
        },
    }
    report["family_diagnostic"] = {
        name: family_diagnostics(*family) for name, family in values.items()
    }
    return matrix, report


def synthetic_asymptotic_policy():
    return {
        "schema": "climaland-casa-clm5bgc-extension-asymptotic-policy-v1",
        "created_before_extension_run": True,
        "accepted_matrix_sha256": MATRIX_SHA,
        "integration_timestep_seconds": [450.0, 225.0, 112.5],
        "day_count": 34,
        "family": {
            name: {
                "component_absolute_floor": 1e-12,
                "minimum_observed_order": 0.1,
                "maximum_fixed_order_one_defect_normalized_l2": 1.0,
            }
            for name in (*FAMILIES, *DEPTH_WEIGHTED_VI_FAMILIES)
        },
    }


def synthetic_accuracy_budget():
    units = {
        "stock_kgC_m2": "kg C m-2",
        "cumulative_flux_kgC_m2": "kg C m-2",
        "temperature_K": "K",
        "augmented_liquid_fraction": "1",
        "ice_fraction": "1",
        **{name: "kg m-2" for name in DEPTH_WEIGHTED_VI_FAMILIES},
    }
    return {
        "schema": "climaland-casa-clm5bgc-extension-accuracy-budget-v1",
        "created_before_extension_run": True,
        "accepted_matrix_sha256": MATRIX_SHA,
        "integration_timestep_seconds": [450.0, 225.0, 112.5],
        "day_count": 34,
        "gci_accuracy_gate": "fixed_order_one_gci",
        "observed_order_gci_role": "diagnostic_only",
        "family": {
            name: {
                "units": units[name],
                "maximum_fixed_order_one_gci_absolute_l2": 10.0,
                "maximum_fixed_order_one_gci_component_absolute": 10.0,
            }
            for name in (*FAMILIES, *DEPTH_WEIGHTED_VI_FAMILIES)
        },
    }


def _write_json_artifact(directory, filename, value):
    path = Path(directory) / filename
    path.write_text(json.dumps(value, sort_keys=True) + "\n", encoding="utf-8")
    return {
        "path": str(path.resolve()),
        "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
    }


def budgeted_extension_report(directory):
    matrix, report = extension_report()
    asymptotic_policy = synthetic_asymptotic_policy()
    budget = synthetic_accuracy_budget()
    values = _family_values(report)
    report["family_diagnostic"] = {
        name: family_diagnostics(
            *family,
            component_absolute_floor=asymptotic_policy["family"][name][
                "component_absolute_floor"
            ],
        )
        for name, family in values.items()
    }
    family_componentwise = {}
    family_asymptotic = {}
    family_accuracy = {}
    for name, diagnostic in report["family_diagnostic"].items():
        policy = asymptotic_policy["family"][name]
        exact = diagnostic["refinement_status"]["status"] in (
            "exact_agreement",
            "refined_to_exact",
        )
        asymptotic_passes = diagnostic["componentwise_status"]["passes"] and (
            exact
            or (
                diagnostic["observed_order"] >= policy["minimum_observed_order"]
                and diagnostic["fixed_order_one_defect"]["normalized_l2"]
                <= policy["maximum_fixed_order_one_defect_normalized_l2"]
            )
        )
        accuracy_policy = budget["family"][name]
        accuracy_passes = (
            diagnostic["fixed_order_one_gci"]["absolute_l2"]
            <= accuracy_policy["maximum_fixed_order_one_gci_absolute_l2"]
            and diagnostic["fixed_order_one_gci"]["maximum_absolute"]
            <= accuracy_policy["maximum_fixed_order_one_gci_component_absolute"]
        )
        family_componentwise[name] = diagnostic["componentwise_status"]
        family_asymptotic[name] = {
            "status": "passes" if asymptotic_passes else "fails",
            "passes": asymptotic_passes,
        }
        family_accuracy[name] = {
            "status": "within_budget" if accuracy_passes else "exceeds_budget",
            "passes": accuracy_passes,
            "gate": "fixed_order_one_gci",
        }
    report["asymptotic_policy_artifact"] = _write_json_artifact(
        directory, "asymptotic-policy.json", asymptotic_policy
    )
    report["accuracy_budget_artifact"] = _write_json_artifact(
        directory, "accuracy-budget.json", budget
    )
    report["componentwise_status"] = {
        "status": "evaluated",
        "passes": all(value["passes"] for value in family_componentwise.values()),
        "family": family_componentwise,
    }
    report["asymptotic_status"] = {
        "status": "evaluated",
        "passes": all(value["passes"] for value in family_asymptotic.values()),
        "family": family_asymptotic,
    }
    report["accuracy_status"] = {
        "status": "evaluated",
        "passes": all(value["passes"] for value in family_accuracy.values()),
        "gate": "fixed_order_one_gci",
        "family": family_accuracy,
    }
    report["accepted"] = all(
        report[name]["passes"]
        for name in (
            "execution_status",
            "refinement_status",
            "componentwise_status",
            "asymptotic_status",
            "accuracy_status",
        )
    )
    return matrix, asymptotic_policy, budget, report


class PrecipitationSignExtensionValidationTest(unittest.TestCase):
    def test_zero_aware_refinement_decision(self):
        self.assertEqual(
            refinement_decision(0.0, 0.0),
            {
                "coarse_absolute_error": 0.0,
                "fine_absolute_error": 0.0,
                "status": "exact_agreement",
                "passes": True,
                "ratio": None,
            },
        )
        self.assertEqual(
            refinement_decision(2.0, 0.0),
            {
                "coarse_absolute_error": 2.0,
                "fine_absolute_error": 0.0,
                "status": "refined_to_exact",
                "passes": True,
                "ratio": None,
            },
        )
        self.assertEqual(refinement_decision(2.0, 1.0)["ratio"], 2.0)
        self.assertTrue(refinement_decision(2.0, 1.0)["passes"])
        self.assertFalse(refinement_decision(1.0, 1.0)["passes"])

    def test_second_order_family_diagnostics_preserve_signed_components(self):
        record = family_diagnostics(
            [4.0, 8.0],
            [1.0, 2.0],
            [0.25, 0.5],
            component_absolute_floor=1e-12,
        )
        self.assertEqual(record["signed_component_delta"]["450_to_225"], [-3.0, -6.0])
        self.assertEqual(record["signed_component_delta"]["225_to_112_5"], [-0.75, -1.5])
        self.assertEqual(record["observed_order"], 2.0)
        self.assertEqual(record["richardson_correction"], [-0.25, -0.5])
        self.assertEqual(record["richardson_extrapolated"], [0.0, 0.0])
        self.assertEqual(record["estimated_fine_error"], [0.25, 0.5])
        self.assertEqual(
            record["fixed_order_one_defect"]["signed_component"],
            [-1.5, -3.0],
        )
        self.assertEqual(record["fixed_order_one_defect"]["normalized_l2"], 0.5)
        self.assertEqual(
            record["observed_order_directional_defect"]["signed_component"],
            [0.0, 0.0],
        )
        self.assertEqual(
            record["observed_order_directional_defect"]["normalized_l2"], 0.0
        )
        self.assertEqual(
            record["componentwise_status"],
            {
                "status": "componentwise_consistent",
                "passes": True,
                "exact_component_count": 0,
                "negligible_component_count": 0,
                "refined_to_exact_component_count": 0,
                "refined_below_physical_floor_component_count": 0,
                "consistent_component_count": 2,
                "inconsistent_component_count": 0,
            },
        )
        self.assertTrue(
            math.isclose(
                record["gci_fine_grid"]["absolute_l2"],
                1.25 * math.sqrt(0.25**2 + 0.5**2),
            )
        )
        self.assertEqual(record["gci_fine_grid"]["maximum_absolute"], 0.625)
        self.assertEqual(record["fixed_order_one_gci"]["maximum_absolute"], 1.875)

    def test_asymptotic_status_rejects_component_reversal(self):
        record = family_diagnostics(
            [4.0, 1.0],
            [2.0, 2.0],
            [1.0, 1.5],
            component_absolute_floor=1e-12,
        )
        self.assertFalse(record["componentwise_status"]["passes"])
        self.assertEqual(record["componentwise_status"]["inconsistent_component_count"], 1)

    def test_asymptotic_status_is_not_evaluated_without_physical_floor(self):
        record = family_diagnostics([4.0], [2.0], [1.0])
        self.assertEqual(
            record["componentwise_status"],
            {
                "status": "not_evaluated",
                "passes": False,
                "reason": "component_absolute_floor_not_declared",
            },
        )

    def test_regression_from_exact_has_structured_undefined_diagnostics(self):
        record = family_diagnostics(
            [1.0], [1.0], [2.0], component_absolute_floor=1e-12
        )
        self.assertEqual(record["refinement_status"]["status"], "nondecreasing")
        self.assertFalse(record["refinement_status"]["passes"])
        self.assertEqual(record["componentwise_status"]["status"], "componentwise_inconsistent")
        self.assertEqual(record["componentwise_status"]["inconsistent_component_indices"], [0])
        for name in (
            "observed_order",
            "richardson_correction",
            "richardson_extrapolated",
            "estimated_fine_error",
            "gci_fine_grid",
            "observed_order_directional_defect",
        ):
            self.assertIsNone(record[name])

    def test_exact_refined_and_below_floor_components_are_distinct(self):
        exact = family_diagnostics(
            [1.0], [1.0], [1.0], component_absolute_floor=1e-6
        )
        self.assertEqual(exact["componentwise_status"]["status"], "exact_agreement")
        self.assertEqual(exact["componentwise_status"]["exact_component_count"], 1)
        self.assertIsNone(exact["fixed_order_one_defect"]["normalized_l2"])
        self.assertEqual(exact["fixed_order_one_defect"]["status"], "exact_agreement")

        refined = family_diagnostics(
            [2.0], [1.0], [1.0], component_absolute_floor=1e-6
        )
        self.assertEqual(refined["componentwise_status"]["status"], "refined_to_exact")
        self.assertEqual(
            refined["componentwise_status"]["refined_to_exact_component_count"], 1
        )

        negligible = family_diagnostics(
            [1.0], [1.0 + 2e-7], [1.0 + 5e-7], component_absolute_floor=1e-6
        )
        self.assertEqual(
            negligible["componentwise_status"]["status"],
            "below_declared_physical_floor",
        )
        self.assertEqual(
            negligible["componentwise_status"]["negligible_component_count"], 1
        )
        self.assertEqual(negligible["componentwise_status"]["exact_component_count"], 0)

    def test_nonpositive_observed_order_is_structured_undefined(self):
        for values in (([3.0], [2.0], [1.0]), ([2.5], [2.0], [1.0])):
            record = family_diagnostics(
                *values, component_absolute_floor=1e-12
            )
            self.assertLessEqual(record["observed_order"], 0.0)
            for name in (
                "richardson_correction",
                "richardson_extrapolated",
                "estimated_fine_error",
                "gci_fine_grid",
                "observed_order_directional_defect",
            ):
                self.assertIsNone(record[name])

    def test_zero_fine_endpoint_has_no_relative_gci(self):
        record = family_diagnostics(
            [4.0], [1.0], [0.0], component_absolute_floor=1e-12
        )
        self.assertIsNone(record["gci_fine_grid"]["relative_l2"])
        self.assertIsNone(record["fixed_order_one_gci"]["relative_l2"])

    def test_accepts_unbudgeted_extension_as_structural_not_evaluated_evidence(self):
        matrix, report = extension_report()
        validate_report(report, matrix)
        self.assertTrue(report["execution_status"]["passes"])
        self.assertTrue(report["refinement_status"]["passes"])
        self.assertFalse(report["componentwise_status"]["passes"])
        self.assertFalse(report["asymptotic_status"]["passes"])
        self.assertFalse(report["accuracy_status"]["passes"])
        self.assertFalse(report["accepted"])
        for name in DEPTH_WEIGHTED_VI_FAMILIES:
            self.assertEqual(
                [
                    level["local_phase_change"][name]
                    for level in (*report["reused_level"], report["new_level"])
                ],
                [0.0, 0.0, 0.0],
            )
            diagnostic = report["family_diagnostic"][name]
            self.assertEqual(
                diagnostic["refinement_status"]["status"], "exact_agreement"
            )
            self.assertEqual(
                diagnostic["signed_component_delta"],
                {"450_to_225": [0.0], "225_to_112_5": [0.0]},
            )

    def test_rejects_reused_matrix_or_extension_coverage_mutation(self):
        matrix, report = extension_report()
        report["reused_level"][0]["endpoint"]["temperature_K"][0] += 1.0
        with self.assertRaisesRegex(ValueError, "reused|matrix"):
            validate_report(report, matrix)

        matrix, report = extension_report()
        report["new_level"]["completed_steps"] -= 1
        with self.assertRaisesRegex(ValueError, "112.5|coverage|complete"):
            validate_report(report, matrix)

    def test_rejects_unbudgeted_acceptance_or_selection(self):
        matrix, report = extension_report()
        report["accepted"] = True
        with self.assertRaisesRegex(ValueError, "accepted|budget|accuracy"):
            validate_report(report, matrix)

        matrix, report = extension_report()
        report["production_timestep_selected"] = True
        with self.assertRaisesRegex(ValueError, "production"):
            validate_report(report, matrix)

    def test_accepts_synthetic_budget_contract_without_selecting_production(self):
        with tempfile.TemporaryDirectory() as directory:
            matrix, _, _, report = budgeted_extension_report(directory)
            validate_report(report, matrix)
            self.assertTrue(report["accepted"])
            self.assertFalse(report["production_timestep_selected"])
            self.assertEqual(report["accuracy_status"]["gate"], "fixed_order_one_gci")

    def test_rejects_budget_policy_or_decision_mutation(self):
        with tempfile.TemporaryDirectory() as directory:
            matrix, _, _, report = budgeted_extension_report(directory)
            budget_path = Path(report["accuracy_budget_artifact"]["path"])
            budget = json.loads(budget_path.read_text())
            budget["gci_accuracy_gate"] = "gci_fine_grid"
            budget_path.write_text(json.dumps(budget))
            report["accuracy_budget_artifact"]["sha256"] = hashlib.sha256(
                budget_path.read_bytes()
            ).hexdigest()
            with self.assertRaisesRegex(ValueError, "budget|GCI|gate"):
                validate_report(report, matrix)

        with tempfile.TemporaryDirectory() as directory:
            matrix, _, _, report = budgeted_extension_report(directory)
            budget_path = Path(report["accuracy_budget_artifact"]["path"])
            budget = json.loads(budget_path.read_text())
            budget["family"].pop("temperature_K")
            budget_path.write_text(json.dumps(budget))
            report["accuracy_budget_artifact"]["sha256"] = hashlib.sha256(
                budget_path.read_bytes()
            ).hexdigest()
            with self.assertRaisesRegex(ValueError, "budget|family"):
                validate_report(report, matrix)

        with tempfile.TemporaryDirectory() as directory:
            matrix, _, _, report = budgeted_extension_report(directory)
            report["accuracy_status"]["family"]["temperature_K"]["passes"] = False
            with self.assertRaisesRegex(ValueError, "accuracy|budget"):
                validate_report(report, matrix)

    def test_rejects_policy_artifact_receipt_or_file_mutation(self):
        for artifact in ("asymptotic_policy_artifact", "accuracy_budget_artifact"):
            with tempfile.TemporaryDirectory() as directory:
                matrix, _, _, report = budgeted_extension_report(directory)
                report[artifact]["path"] = str(Path(directory) / "missing.json")
                with self.subTest(artifact=artifact, mutation="path"):
                    with self.assertRaisesRegex(ValueError, "artifact|policy|budget"):
                        validate_report(report, matrix)
            with tempfile.TemporaryDirectory() as directory:
                matrix, _, _, report = budgeted_extension_report(directory)
                report[artifact]["sha256"] = "0" * 64
                with self.subTest(artifact=artifact, mutation="receipt_sha"):
                    with self.assertRaisesRegex(ValueError, "hash|artifact|policy|budget"):
                        validate_report(report, matrix)
            with tempfile.TemporaryDirectory() as directory:
                matrix, _, _, report = budgeted_extension_report(directory)
                Path(report[artifact]["path"]).write_text("{}")
                with self.subTest(artifact=artifact, mutation="file_bytes"):
                    with self.assertRaisesRegex(ValueError, "hash|artifact|policy|budget"):
                        validate_report(report, matrix)

    def test_rejects_policy_identity_family_shape_or_threshold_mutation(self):
        mutations = (
            ("asymptotic", "schema", "wrong"),
            ("asymptotic", "created_before_extension_run", False),
            ("asymptotic", "accepted_matrix_sha256", "0" * 64),
            ("asymptotic", "day_count", 33),
            ("asymptotic", "integration_timestep_seconds", [450.0, 225.0]),
            ("asymptotic_family", "component_absolute_floor", 0.0),
            ("asymptotic_family", "component_absolute_floor", True),
            ("asymptotic_family", "component_absolute_floor", math.nan),
            ("asymptotic_family", "minimum_observed_order", 0.0),
            ("asymptotic_family", "minimum_observed_order", True),
            ("asymptotic_family", "minimum_observed_order", math.inf),
            (
                "asymptotic_family",
                "maximum_fixed_order_one_defect_normalized_l2",
                -1.0,
            ),
            (
                "asymptotic_family",
                "maximum_fixed_order_one_defect_normalized_l2",
                True,
            ),
            (
                "asymptotic_family",
                "maximum_fixed_order_one_defect_normalized_l2",
                math.nan,
            ),
            ("accuracy", "schema", "wrong"),
            ("accuracy", "created_before_extension_run", False),
            ("accuracy", "accepted_matrix_sha256", "0" * 64),
            ("accuracy", "day_count", 33),
            ("accuracy", "integration_timestep_seconds", [450.0, 225.0]),
            ("accuracy", "gci_accuracy_gate", "gci_fine_grid"),
            ("accuracy", "observed_order_gci_role", "gate"),
            ("accuracy_family", "units", "wrong"),
            ("accuracy_family", "maximum_fixed_order_one_gci_absolute_l2", 0.0),
            (
                "accuracy_family",
                "maximum_fixed_order_one_gci_absolute_l2",
                -1.0,
            ),
            (
                "accuracy_family",
                "maximum_fixed_order_one_gci_absolute_l2",
                math.nan,
            ),
            (
                "accuracy_family",
                "maximum_fixed_order_one_gci_component_absolute",
                True,
            ),
            (
                "accuracy_family",
                "maximum_fixed_order_one_gci_component_absolute",
                -1.0,
            ),
            (
                "accuracy_family",
                "maximum_fixed_order_one_gci_component_absolute",
                math.nan,
            ),
        )
        for target, key, value in mutations:
            with tempfile.TemporaryDirectory() as directory:
                matrix, _, _, report = budgeted_extension_report(directory)
                artifact = (
                    "asymptotic_policy_artifact"
                    if target.startswith("asymptotic")
                    else "accuracy_budget_artifact"
                )
                path = Path(report[artifact]["path"])
                payload = json.loads(path.read_text())
                if target.endswith("_family"):
                    payload["family"]["temperature_K"][key] = value
                else:
                    payload[key] = value
                path.write_text(json.dumps(payload))
                report[artifact]["sha256"] = hashlib.sha256(path.read_bytes()).hexdigest()
                with self.subTest(target=target, key=key, value=value):
                    with self.assertRaisesRegex(
                        ValueError, "policy|budget|family|threshold|units|GCI"
                    ):
                        validate_report(report, matrix)

        for artifact in ("asymptotic_policy_artifact", "accuracy_budget_artifact"):
            with tempfile.TemporaryDirectory() as directory:
                matrix, _, _, report = budgeted_extension_report(directory)
                path = Path(report[artifact]["path"])
                payload = json.loads(path.read_text())
                payload["family"].pop("temperature_K")
                path.write_text(json.dumps(payload))
                report[artifact]["sha256"] = hashlib.sha256(path.read_bytes()).hexdigest()
                with self.subTest(artifact=artifact, mutation="family_coverage"):
                    with self.assertRaisesRegex(ValueError, "family|policy|budget"):
                        validate_report(report, matrix)

        for artifact in ("asymptotic_policy_artifact", "accuracy_budget_artifact"):
            for target in ("top_level", "family"):
                with tempfile.TemporaryDirectory() as directory:
                    matrix, _, _, report = budgeted_extension_report(directory)
                    path = Path(report[artifact]["path"])
                    payload = json.loads(path.read_text())
                    if target == "top_level":
                        payload["unexpected"] = True
                    else:
                        payload["family"]["temperature_K"]["unexpected"] = True
                    path.write_text(json.dumps(payload))
                    report[artifact]["sha256"] = hashlib.sha256(
                        path.read_bytes()
                    ).hexdigest()
                    with self.subTest(artifact=artifact, unexpected=target):
                        with self.assertRaisesRegex(
                            ValueError, "schema|key|policy|budget|family"
                        ):
                            validate_report(report, matrix)

    def test_rejects_matrix_identity_scope_or_source_acceptance_mutation(self):
        for target, key, value in (
            ("report", "path", "/wrong/matrix.json"),
            ("report", "sha256", "0" * 64),
            ("matrix", "accepted", False),
            ("report_root", "serialized_execution", False),
            ("report_root", "annual_run_enabled", True),
            ("report_root", "multisite_run_enabled", True),
            ("report_root", "production_run_enabled", True),
        ):
            matrix, report = extension_report()
            if target == "report":
                report["accepted_matrix"][key] = value
            elif target == "matrix":
                matrix[key] = value
            else:
                report[key] = value
            with self.subTest(target=target, key=key):
                with self.assertRaisesRegex(ValueError, "matrix|identity|serialized|run"):
                    validate_report(report, matrix)

    def test_rejects_every_reused_family_comparison_or_diagnostic_mutation(self):
        matrix, report = extension_report()
        report["reused_level"].reverse()
        with self.assertRaisesRegex(ValueError, "reused|matrix"):
            validate_report(report, matrix)

        matrix, report = extension_report()
        report["comparison_450_to_225"]["norm"]["temperature_K"]["absolute_l2"] += 1
        with self.assertRaisesRegex(ValueError, "reused|comparison"):
            validate_report(report, matrix)

        for name in (*FAMILIES, *DEPTH_WEIGHTED_VI_FAMILIES):
            matrix, report = extension_report()
            report["comparison_225_to_112_5"]["norm"][name]["maximum_absolute"] += 1
            with self.subTest(comparison=name):
                with self.assertRaisesRegex(ValueError, "comparison"):
                    validate_report(report, matrix)
            matrix, report = extension_report()
            report["family_diagnostic"][name]["signed_component_delta"][
                "225_to_112_5"
            ][0] += 1
            with self.subTest(diagnostic=name):
                with self.assertRaisesRegex(ValueError, "diagnostic"):
                    validate_report(report, matrix)

    def test_rejects_new_level_identity_science_or_vi_exactness_mutation(self):
        for key, value in (
            ("integration_timestep_seconds", 225.0),
            ("forcing_interval_seconds", 900),
            ("requested_days", 33),
            ("requested_steps", 1),
            ("completed_steps", 26111),
            ("completed_time_seconds", 0.0),
            ("accepted", False),
        ):
            matrix, report = extension_report()
            report["new_level"][key] = value
            with self.subTest(level=key):
                with self.assertRaisesRegex(ValueError, "112.5|coverage|complete"):
                    validate_report(report, matrix)
        matrix, report = extension_report()
        report["new_level"]["state_invariants"]["all_finite"] = False
        with self.assertRaisesRegex(ValueError, "invariant"):
            validate_report(report, matrix)
        matrix, report = extension_report()
        report["new_level"]["local_phase_change"]["layer_solve_count"] -= 1
        with self.assertRaisesRegex(ValueError, "phase|layer solve"):
            validate_report(report, matrix)
        for level_index in range(2):
            matrix, report = extension_report()
            report["reused_level"][level_index]["local_phase_change"][
                DEPTH_WEIGHTED_VI_FAMILIES[0]
            ] = math.ulp(1.0)
            with self.subTest(vi_level=level_index):
                with self.assertRaisesRegex(ValueError, "reused|matrix|VI|exact"):
                    validate_report(report, matrix)
        matrix, report = extension_report()
        report["new_level"]["local_phase_change"][DEPTH_WEIGHTED_VI_FAMILIES[0]] = (
            math.ulp(1.0)
        )
        with self.assertRaisesRegex(
            ValueError, "VI|exact|comparison|diagnostic|weighted"
        ):
            validate_report(report, matrix)

    def test_rejects_each_aggregate_status_or_acceptance_mutation(self):
        for status in (
            "execution_status",
            "refinement_status",
            "componentwise_status",
            "asymptotic_status",
            "accuracy_status",
        ):
            matrix, report = extension_report()
            report[status]["passes"] = not report[status]["passes"]
            with self.subTest(status=status):
                with self.assertRaisesRegex(ValueError, "status|accepted|accuracy|asymptotic"):
                    validate_report(report, matrix)


if __name__ == "__main__":
    unittest.main()
