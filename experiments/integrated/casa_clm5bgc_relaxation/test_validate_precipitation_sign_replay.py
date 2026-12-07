#!/usr/bin/env python3

import copy
import unittest

from test_validate_nonphase_water_budget_replay import valid_budget
from validate_precipitation_sign_replay import validate_rejected_report, validate_report
from workflow import LOCAL_PHASE_CHANGE_POLICY


def target(step):
    budget = valid_budget()
    budget["timing"]["pre_step_accepted_time_seconds"] = (step - 1) * 225.0
    budget["timing"]["callback_entry_post_nonphase_time_seconds"] = step * 225.0
    budget["instantaneous_context"]["liquid_precipitation_flux_m_s"] = -1e-7
    budget["instantaneous_context"]["snow_precipitation_flux_m_s"] = 0.0
    liquid, ice, ratio, residual, energy = 0.08, 0.001, 0.9167, 0.077, -1.2e7
    transfer = 5e-4
    endpoint_liquid = liquid - transfer
    endpoint_ice = ice + transfer / ratio
    digest = "a" * 64
    before = {
        "completed_step_count": step - 1,
        "layer_solve_count": (step - 1) * 20,
        "phase_active_count": step - 1,
        "bound_active_count": step - 1,
        "variational_inequality_bound_count": step - 1,
        "upper_bound_variational_inequality_count": step - 1,
        "lower_bound_variational_inequality_count": 0,
        "representability_limited_count": 0,
        "maximum_absolute_water_equivalent_error": 0.0,
        "maximum_water_equivalent_tolerance": 16 * 2.220446049250313e-16,
        "maximum_water_equivalent_error_to_tolerance_ratio": 0.0,
        "maximum_absolute_internal_energy_error_J_m3": 0.0,
        "failure": None,
    }
    after = copy.deepcopy(before)
    after.update({
        "completed_step_count": step,
        "layer_solve_count": step * 20,
        "phase_active_count": step,
        "bound_active_count": step,
        "variational_inequality_bound_count": step,
        "upper_bound_variational_inequality_count": step,
        "maximum_water_equivalent_tolerance": 16 * 2.220446049250313e-16,
    })
    return {
        "attempted_step": step,
        "attempted_time_seconds": step * 225.0,
        "nonphase_water_budget": budget,
        "top_layer_post_nonphase": {
            "augmented_liquid_fraction": liquid,
            "ice_fraction": ice,
            "density_ratio_ice_to_liquid": ratio,
            "residual_liquid_fraction": residual,
            "water_equivalent_fraction": liquid + ratio * ice,
            "physical_transfer_lower": -ratio * ice,
            "physical_transfer_upper": liquid - residual,
            "internal_energy_J_m3": energy,
        },
        "observer_nonmutation": {"state_before": digest, "state_after": digest, "cache_before": digest, "cache_after": digest},
        "phase_counters_before": before,
        "phase_counters_after": after,
        "phase_counter_delta": {
            "completed_step_count": 1,
            "layer_solve_count": 20,
            "phase_active_count": 1,
            "bound_active_count": 1,
            "variational_inequality_bound_count": 1,
            "upper_bound_variational_inequality_count": 1,
            "lower_bound_variational_inequality_count": 0,
            "representability_limited_count": 0,
            "failure_before": None,
            "failure_after": None,
        },
        "local_phase_succeeded": True,
        "top_layer_endpoint": {
            "augmented_liquid_fraction": endpoint_liquid,
            "ice_fraction": endpoint_ice,
            "density_ratio_ice_to_liquid": ratio,
            "residual_liquid_fraction": residual,
            "water_equivalent_fraction": endpoint_liquid + ratio * endpoint_ice,
            "physical_transfer_lower": -ratio * endpoint_ice,
            "physical_transfer_upper": endpoint_liquid - residual,
            "internal_energy_J_m3": energy,
        },
    }


def valid_report():
    report = {
        "schema": "climaland-casa-clm5bgc-precipitation-sign-replay-v1",
        "accepted": True,
        "diagnostic_only": True,
        "site": "temperate_freezethaw",
        "integration_timestep_seconds": 225.0,
        "completed_step_count": 12947,
        "completed_time_seconds": 2913075.0,
        "observer_call_count": 12947,
        "production_timestep_selected": False,
        "no_callback_after_target": True,
        "target": [target(12946), target(12947)],
        "state_invariants": {
            "schema": "climaland-casa-clm5bgc-per-step-hydrology-invariants-v1",
            "policy": {
                "checked_states": "initial state and every completed integration step",
                "finite_fields": ["soil.ρe_int", "soil.ϑ_l", "soil.θ_i", "reconstructed_soil_temperature"],
                "negative_roundoff_allowance_fraction": 64 * 2.220446049250313e-16,
                "temperature_acceptance": "finite successful reconstruction; extrema recorded without a policy range",
            },
            "forcing_interval_seconds": 1800,
            "integration_timestep_seconds": 225.0,
            "expected_state_count": 12948,
            "checked_state_count": 12948,
            "all_finite": True,
            "minimum_reconstructed_temperature_K": 260.0,
            "maximum_reconstructed_temperature_K": 300.0,
            "minimum_augmented_liquid_fraction": 0.077,
            "minimum_ice_fraction": 0.0,
            "accepted": True,
        },
        "local_phase_change": {
            "schema": "climaland-casa-clm5bgc-local-phase-change-v1",
            "policy": LOCAL_PHASE_CHANGE_POLICY,
            "accepted": True,
            "configured_timestep_seconds": 225.0,
            "expected_layer_count": 20,
            "removed_explicit_phase_change_source_count": 1,
            "completed_step_count": 12947,
            "layer_solve_count": 258940,
            "residual_tolerance_exceeded_count": 1,
            "certified_representability_residual_tolerance_exceeded_count": 0,
            "certified_variational_inequality_residual_tolerance_exceeded_count": 1,
            "uncertified_residual_tolerance_exceeded_count": 0,
            "maximum_water_equivalent_error_to_tolerance_ratio": 0.25,
            "maximum_absolute_internal_energy_error_J_m3": 0.0,
            "failure": None,
        },
        "failure": None,
    }
    report["local_phase_change"].update(copy.deepcopy(report["target"][-1]["phase_counters_after"]))
    return report


class PrecipitationSignReplayValidationTest(unittest.TestCase):
    def test_accepts_exact_replay(self):
        validate_report(valid_report())

    def assert_rejected(self, mutation, message):
        report = copy.deepcopy(valid_report())
        mutation(report)
        with self.assertRaisesRegex(ValueError, message):
            validate_report(report)

    def test_rejects_infeasible_target(self):
        self.assert_rejected(lambda r: r["target"][0]["top_layer_post_nonphase"].__setitem__("water_equivalent_fraction", 0.0), "water")

    def test_rejects_precipitation_sign(self):
        self.assert_rejected(lambda r: r["target"][0]["nonphase_water_budget"]["instantaneous_context"].__setitem__("liquid_precipitation_flux_m_s", 1e-7), "precipitation")

    def test_rejects_phase_failure_or_counter_mutation(self):
        self.assert_rejected(lambda r: r["target"][0]["phase_counter_delta"].__setitem__("completed_step_count", 0), "counter")

    def test_rejects_endpoint_or_solver_certificate_mutation(self):
        self.assert_rejected(lambda r: r["target"][0]["top_layer_endpoint"].__setitem__("ice_fraction", -1e-4), "endpoint")
        self.assert_rejected(lambda r: r["target"][0]["phase_counters_after"].__setitem__("completed_step_count", 0), "phase|coverage")
        self.assert_rejected(lambda r: r["target"][0]["top_layer_endpoint"].__setitem__("internal_energy_J_m3", -1.1e7), "energy")

    def test_rejects_observer_mutation(self):
        self.assert_rejected(lambda r: r["target"][1]["observer_nonmutation"].__setitem__("cache_after", "b" * 64), "mutated")

    def test_rejects_extra_callback(self):
        self.assert_rejected(lambda r: r.__setitem__("observer_call_count", 12948), "observer")

    def test_rejects_invariant_policy_or_extrema_mutation(self):
        self.assert_rejected(lambda r: r["state_invariants"].__setitem__("all_finite", False), "invariant")
        self.assert_rejected(lambda r: r["state_invariants"].__setitem__("minimum_ice_fraction", -1e-3), "invariant")
        self.assert_rejected(lambda r: r["state_invariants"].__setitem__("maximum_reconstructed_temperature_K", float("nan")), "invariant")

    def test_rejects_final_phase_record_mutation(self):
        self.assert_rejected(lambda r: r["local_phase_change"].__setitem__("accepted", False), "phase")
        self.assert_rejected(lambda r: r["local_phase_change"].__setitem__("uncertified_residual_tolerance_exceeded_count", 1), "phase")

    def test_rejects_missing_shifted_or_discontinuous_phase_lineage(self):
        self.assert_rejected(lambda r: r.pop("local_phase_change"), "phase")
        self.assert_rejected(lambda r: r["target"][0]["phase_counters_before"].__setitem__("completed_step_count", 0), "coverage")
        self.assert_rejected(lambda r: r["target"][1]["phase_counters_before"].__setitem__("phase_active_count", 0), "phase|continuity")
        self.assert_rejected(lambda r: r["local_phase_change"].__setitem__("phase_active_count", 0), "cross-link")

    def test_accepts_complete_rejected_evidence(self):
        validate_rejected_report({
            "schema": "climaland-casa-clm5bgc-precipitation-sign-replay-v1",
            "accepted": False,
            "production_timestep_selected": False,
            "failure": {
                "stage": "integration_step",
                "last_accepted_step": 7,
                "last_accepted_time_seconds": 1575.0,
                "attempted_step": 8,
                "attempted_time_seconds": 1800.0,
                "observer_call_count": 8,
                "exception_type": "DomainError",
                "exception_message": "failed",
                "phase_counters": {},
                "state_invariants": {},
            },
        })

    def test_accepts_post_loop_rejected_evidence(self):
        report = valid_report()
        report["accepted"] = False
        report["failure"] = {
            "stage": "post_loop_validation",
            "last_accepted_step": 12947,
            "last_accepted_time_seconds": 2913075.0,
            "attempted_step": 12947,
            "attempted_time_seconds": 2913075.0,
            "observer_call_count": 12947,
            "exception_type": "ErrorException",
            "exception_message": "injected post-loop failure",
            "phase_counters": {},
            "state_invariants": {},
        }
        validate_rejected_report(report)

    def test_rejects_incomplete_failure_evidence(self):
        report = {"schema": "climaland-casa-clm5bgc-precipitation-sign-replay-v1", "accepted": False, "production_timestep_selected": False, "failure": {}}
        with self.assertRaisesRegex(ValueError, "incomplete"):
            validate_rejected_report(report)


if __name__ == "__main__":
    unittest.main()
