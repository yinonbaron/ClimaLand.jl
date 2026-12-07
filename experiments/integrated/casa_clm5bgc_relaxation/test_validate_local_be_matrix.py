#!/usr/bin/env python3

import copy
import math
import unittest

from validate_local_be_matrix import validate_report
from workflow import LOCAL_PHASE_CHANGE_POLICY


TIMESTEPS = (900.0, 450.0, 225.0)
FAMILIES = {
    "stock_kgC_m2": 12,
    "cumulative_flux_kgC_m2": 8,
    "temperature_K": 20,
    "augmented_liquid_fraction": 20,
    "ice_fraction": 20,
}


def norm_record(coarse, fine):
    difference = [left - right for left, right in zip(coarse, fine)]
    absolute = math.sqrt(sum(value * value for value in difference))
    fine_norm = math.sqrt(sum(value * value for value in fine))
    return {
        "absolute_l2": absolute,
        "relative_l2": absolute / max(fine_norm, math.ulp(1.0)),
        "maximum_absolute": max(abs(value) for value in difference),
    }


def representability_certificate():
    lower = 0.019434590358876052
    upper = math.nextafter(lower, math.inf)
    lower_residual = -3.899658373995862e-15
    upper_residual = 3.958638972179074e-15
    tolerance = 16 * math.ulp(1.0)
    return {
        "completed_step": 3,
        "bottom_up_layer": 20,
        "convergence_reason": "representability_limited",
        "final_bracket_lower": lower,
        "final_bracket_upper": upper,
        "final_bracket_width": upper - lower,
        "final_lower_residual": lower_residual,
        "final_upper_residual": upper_residual,
        "selected_bracket_endpoint": "lower",
        "phase_transfer_liquid_fraction": lower,
        "residual": lower_residual,
        "residual_tolerance": tolerance,
        "residual_to_tolerance_ratio": abs(lower_residual) / tolerance,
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
                    "accepted": True,
                    "checked_state_count": steps + 1,
                    "expected_state_count": steps + 1,
                    "all_finite": True,
                    "minimum_reconstructed_temperature_K": 260.0,
                    "maximum_reconstructed_temperature_K": 290.0,
                    "minimum_augmented_liquid_fraction": 0.01,
                    "minimum_ice_fraction": -math.ulp(1.0),
                },
                "local_phase_change": {
                    "schema": "climaland-casa-clm5bgc-local-phase-change-v1",
                    "policy": LOCAL_PHASE_CHANGE_POLICY,
                    "configured_timestep_seconds": timestep,
                    "expected_layer_count": 20,
                    "removed_explicit_phase_change_source_count": 1,
                    "completed_step_count": steps,
                    "layer_solve_count": 20 * steps,
                    "phase_active_count": steps,
                    "bound_active_count": 0,
                    "maximum_iterations": 50,
                    "maximum_absolute_residual": 1e-15,
                    "maximum_residual_tolerance": 2e-15,
                    "maximum_residual_to_tolerance_ratio": 0.5,
                    "representability_limited_count": 0,
                    "representability_certificate_checked_count": 0,
                    "representability_certificate_invalid_count": 0,
                    "residual_tolerance_exceeded_count": 0,
                    "certified_representability_residual_tolerance_exceeded_count": 0,
                    "uncertified_residual_tolerance_exceeded_count": 0,
                    "maximum_representability_residual_to_tolerance_ratio": 0.0,
                    "maximum_representability_certificate": None,
                    "maximum_absolute_phase_transfer_liquid_fraction": 0.01,
                    "maximum_absolute_water_equivalent_error": 1e-16,
                    "maximum_water_equivalent_tolerance": 4e-15,
                    "maximum_water_equivalent_error_to_tolerance_ratio": 0.025,
                    "maximum_absolute_internal_energy_error_J_m3": 0.0,
                    "internal_energy_tolerance_J_m3": 0.0,
                    "conservation_tolerance_policy": "16eps_scale_aware_water_and_bitwise_internal_energy",
                    "residual_acceptance_policy": "residual_tolerance_or_adjacent_sign_change_representability_certificate",
                    "last_callback_timestep_seconds": timestep,
                    "accepted": True,
                },
                "endpoint": endpoints,
            }
        )
    comparisons = []
    for coarse, fine in zip(levels, levels[1:]):
        comparisons.append(
            {
                "coarse_timestep_seconds": coarse[
                    "integration_timestep_seconds"
                ],
                "fine_timestep_seconds": fine["integration_timestep_seconds"],
                "norm": {
                    name: norm_record(
                        coarse["endpoint"][name], fine["endpoint"][name]
                    )
                    for name in FAMILIES
                },
            }
        )
    ratios = {
        name: comparisons[0]["norm"][name]["absolute_l2"]
        / comparisons[1]["norm"][name]["absolute_l2"]
        for name in FAMILIES
    }
    return {
        "schema": "climaland-casa-clm5bgc-local-be-matrix-v1",
        "accepted": True,
        "site": "temperate_freezethaw",
        "day_count": 34,
        "forcing_interval_seconds": 1800,
        "integration_timestep_seconds": list(TIMESTEPS),
        "event_alignment": {
            "initial_time_seconds": 0,
            "endpoint_seconds": 34 * 86400,
            "forcing_record_boundaries_aligned": True,
            "daily_boundaries_aligned": True,
            "rate_sampling": "start of every integration step before stepping",
        },
        "local_phase_change_policy": LOCAL_PHASE_CHANGE_POLICY,
        "level": levels,
        "comparison": comparisons,
        "coarse_to_fine_error_reduction_ratio": ratios,
        "all_family_l2_decrease": True,
        "production_timestep_selected": False,
    }


class LocalBackwardEulerMatrixValidationTest(unittest.TestCase):
    def test_accepts_complete_decreasing_matrix(self):
        validate_report(valid_report())

    def test_rejects_bound_activation(self):
        report = valid_report()
        report["level"][1]["local_phase_change"]["bound_active_count"] = 1
        with self.assertRaisesRegex(ValueError, "bound activation"):
            validate_report(report)

    def test_rejects_incomplete_local_solver_coverage(self):
        report = valid_report()
        report["level"][2]["local_phase_change"]["layer_solve_count"] -= 1
        with self.assertRaisesRegex(ValueError, "layer solve coverage"):
            validate_report(report)

    def test_rejects_non_decreasing_family(self):
        report = valid_report()
        report["coarse_to_fine_error_reduction_ratio"]["temperature_K"] = 0.5
        with self.assertRaisesRegex(ValueError, "temperature_K"):
            validate_report(report)

    def test_rejects_production_selection(self):
        report = valid_report()
        report["production_timestep_selected"] = True
        with self.assertRaisesRegex(ValueError, "production timestep"):
            validate_report(report)

    def test_rejects_water_conservation_ratio(self):
        report = valid_report()
        report["level"][0]["local_phase_change"][
            "maximum_water_equivalent_error_to_tolerance_ratio"
        ] = 1.01
        with self.assertRaisesRegex(ValueError, "water-equivalent"):
            validate_report(report)

    def test_rejects_internal_energy_mutation(self):
        report = valid_report()
        report["level"][0]["local_phase_change"][
            "maximum_absolute_internal_energy_error_J_m3"
        ] = math.ulp(1.0)
        with self.assertRaisesRegex(ValueError, "internal energy"):
            validate_report(report)

    def test_rejects_residual_ratio(self):
        report = valid_report()
        report["level"][0]["local_phase_change"][
            "maximum_residual_to_tolerance_ratio"
        ] = 1.01
        with self.assertRaisesRegex(ValueError, "residual"):
            validate_report(report)

    def test_accepts_certified_representability_residual(self):
        report = valid_report()
        phase = report["level"][0]["local_phase_change"]
        certificate = representability_certificate()
        ratio = certificate["residual_to_tolerance_ratio"]
        phase["maximum_absolute_residual"] = abs(certificate["residual"])
        phase["maximum_residual_tolerance"] = certificate["residual_tolerance"]
        phase["maximum_residual_to_tolerance_ratio"] = ratio
        phase["representability_limited_count"] = 1
        phase["representability_certificate_checked_count"] = 1
        phase["residual_tolerance_exceeded_count"] = 1
        phase[
            "certified_representability_residual_tolerance_exceeded_count"
        ] = 1
        phase["maximum_representability_residual_to_tolerance_ratio"] = ratio
        phase["maximum_representability_certificate"] = certificate
        validate_report(report)

    def test_rejects_uncertified_representability_residual(self):
        report = valid_report()
        phase = report["level"][0]["local_phase_change"]
        phase["maximum_residual_to_tolerance_ratio"] = 1.01
        phase["representability_limited_count"] = 1
        phase["representability_certificate_checked_count"] = 0
        with self.assertRaisesRegex(ValueError, "representability certificate"):
            validate_report(report)

    def test_rejects_smaller_uncertified_residual_hidden_by_certified_maximum(self):
        report = valid_report()
        phase = report["level"][0]["local_phase_change"]
        phase["maximum_residual_to_tolerance_ratio"] = 2.0
        phase["representability_limited_count"] = 1
        phase["representability_certificate_checked_count"] = 1
        phase["residual_tolerance_exceeded_count"] = 2
        phase[
            "certified_representability_residual_tolerance_exceeded_count"
        ] = 1
        phase["uncertified_residual_tolerance_exceeded_count"] = 1
        phase["maximum_representability_residual_to_tolerance_ratio"] = 2.0
        certificate = representability_certificate()
        certificate["residual_to_tolerance_ratio"] = 2.0
        phase["maximum_representability_certificate"] = certificate
        with self.assertRaisesRegex(ValueError, "uncertified residual"):
            validate_report(report)

    def test_rejects_tampered_representability_root_certificate(self):
        mutations = (
            lambda certificate: certificate.update(
                final_bracket_upper=math.nextafter(
                    certificate["final_bracket_upper"], math.inf
                )
            ),
            lambda certificate: certificate.update(
                final_upper_residual=-certificate["final_upper_residual"]
            ),
            lambda certificate: certificate.update(final_lower_residual=math.nan),
            lambda certificate: certificate.update(
                selected_bracket_endpoint="upper",
                phase_transfer_liquid_fraction=certificate["final_bracket_upper"],
                residual=certificate["final_upper_residual"],
            ),
            lambda certificate: certificate.update(
                residual_tolerance=abs(certificate["residual"])
            ),
        )
        for mutate in mutations:
            with self.subTest(mutation=mutate):
                report = valid_report()
                phase = report["level"][0]["local_phase_change"]
                phase["representability_limited_count"] = 1
                phase["representability_certificate_checked_count"] = 1
                phase["residual_tolerance_exceeded_count"] = 1
                phase[
                    "certified_representability_residual_tolerance_exceeded_count"
                ] = 1
                certificate = representability_certificate()
                phase["maximum_representability_residual_to_tolerance_ratio"] = (
                    certificate["residual_to_tolerance_ratio"]
                )
                phase["maximum_representability_certificate"] = certificate
                mutate(certificate)
                with self.assertRaisesRegex(
                    ValueError, "representability certificate"
                ):
                    validate_report(report)

    def test_rejects_invalid_representability_certificate(self):
        report = valid_report()
        phase = report["level"][0]["local_phase_change"]
        phase["representability_limited_count"] = 1
        phase["representability_certificate_checked_count"] = 1
        phase["representability_certificate_invalid_count"] = 1
        with self.assertRaisesRegex(ValueError, "representability certificate"):
            validate_report(report)

    def test_rejects_incomplete_invariant_count(self):
        report = valid_report()
        report["level"][1]["state_invariants"]["checked_state_count"] -= 1
        with self.assertRaisesRegex(ValueError, "invariant coverage"):
            validate_report(report)

    def test_rejects_negative_phase_minimum(self):
        report = valid_report()
        report["level"][2]["state_invariants"]["minimum_ice_fraction"] = -1e-8
        with self.assertRaisesRegex(ValueError, "ice fraction"):
            validate_report(report)


if __name__ == "__main__":
    unittest.main()
