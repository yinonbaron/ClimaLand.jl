#!/usr/bin/env python3

import copy
import unittest

from validate_local_be_failure_diagnostic import validate_report


def valid_context():
    liquid = 0.077
    ice = 0.1
    density_ratio = 0.9167
    residual = 0.0772
    lower = -density_ratio * ice
    upper = liquid - residual
    return {
        "schema": "climaland-casa-clm5bgc-local-phase-change-failure-v1",
        "attempted_step": 3656,
        "attempted_time_seconds": 822600.0,
        "bottom_up_layer": 20,
        "top_down_layer": 1,
        "layer_count": 20,
        "error_type": "DomainError",
        "error_message": "initial liquid storage is below residual",
        "residual_liquid_fraction": residual,
        "augmented_liquid_fraction": liquid,
        "ice_fraction": ice,
        "internal_energy_J_m3": -6.0e7,
        "density_ratio_ice_to_liquid": density_ratio,
        "water_equivalent_fraction": liquid + density_ratio * ice,
        "water_equivalent_feasible": True,
        "liquid_storage_feasible": False,
        "physical_transfer_lower": lower,
        "physical_transfer_upper": upper,
        "zero_transfer_in_physical_bracket": False,
        "state_unchanged_on_failure": True,
        "endpoint_residuals": {
            "lower": {
                "evaluated": True,
                "finite": True,
                "value": -0.01,
                "error_type": None,
                "error_message": None,
            },
            "upper": {
                "evaluated": True,
                "finite": True,
                "value": 0.02,
                "error_type": None,
                "error_message": None,
            },
            "strict_opposite_signs": True,
        },
    }


def valid_report():
    return {
        "schema": "climaland-casa-clm5bgc-local-be-failure-diagnostic-v1",
        "accepted": True,
        "diagnostic_only": True,
        "site": "temperate_freezethaw",
        "integration_timestep_seconds": 225.0,
        "forcing_interval_seconds": 1800,
        "expected_failure_attempted_step": 3656,
        "expected_failure_attempted_time_seconds": 822600.0,
        "completed_step_count": 3655,
        "completed_time_seconds": 822375.0,
        "failure": valid_context(),
        "production_timestep_selected": False,
    }


class LocalBEFailureDiagnosticValidationTest(unittest.TestCase):
    def test_accepts_exact_fail_only_context(self):
        validate_report(valid_report())

    def test_rejects_wrong_failure_time(self):
        report = valid_report()
        report["failure"]["attempted_time_seconds"] -= 225
        with self.assertRaisesRegex(ValueError, "attempt"):
            validate_report(report)

    def test_rejects_orientation_mutation(self):
        report = valid_report()
        report["failure"]["top_down_layer"] = 20
        with self.assertRaisesRegex(ValueError, "layer"):
            validate_report(report)

    def test_rejects_water_identity_mutation(self):
        report = valid_report()
        report["failure"]["water_equivalent_fraction"] += 0.01
        with self.assertRaisesRegex(ValueError, "water"):
            validate_report(report)

    def test_rejects_transfer_bound_mutation(self):
        report = valid_report()
        report["failure"]["physical_transfer_upper"] = 0.0
        with self.assertRaisesRegex(ValueError, "transfer"):
            validate_report(report)

    def test_rejects_mutated_state(self):
        report = valid_report()
        report["failure"]["state_unchanged_on_failure"] = False
        with self.assertRaisesRegex(ValueError, "state"):
            validate_report(report)

    def test_rejects_endpoint_sign_metadata_mutation(self):
        report = valid_report()
        report["failure"]["endpoint_residuals"]["strict_opposite_signs"] = False
        with self.assertRaisesRegex(ValueError, "endpoint"):
            validate_report(report)

    def test_rejects_production_selection(self):
        report = valid_report()
        report["production_timestep_selected"] = True
        with self.assertRaisesRegex(ValueError, "production"):
            validate_report(report)


if __name__ == "__main__":
    unittest.main()
