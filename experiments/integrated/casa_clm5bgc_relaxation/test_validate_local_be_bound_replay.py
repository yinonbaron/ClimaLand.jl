#!/usr/bin/env python3

import copy
import unittest

from validate_local_be_bound_replay import validate_report


def valid_certificate():
    lower = -0.0007483243138926426
    upper = -0.00020052939738156306
    residual = -0.0001735015064185531
    return {
        "completed_step": 1,
        "bottom_up_layer": 20,
        "bound": "upper",
        "convergence_reason": "upper_bound_variational_inequality",
        "initial_bracket_lower": lower,
        "initial_bracket_upper": upper,
        "zero_transfer_in_physical_bracket": False,
        "phase_transfer_liquid_fraction": upper,
        "absolute_bound_active_phase_transfer_liquid_fraction": abs(upper),
        "residual": residual,
        "residual_tolerance": 3.552713678800501e-15,
        "residual_to_tolerance_ratio": abs(residual) / 3.552713678800501e-15,
        "initial_lower_residual": lower,
        "initial_upper_residual": residual,
        "signed_complementarity_reaction": residual,
        "absolute_complementarity_reaction": abs(residual),
        "complementarity_multiplier": -residual,
        "complementarity_slack": 0.0,
        "complementarity_violation": 0.0,
        "complementarity_product": 0.0,
    }


def valid_report():
    liquid = 0.07704443782483218
    ice = 0.0008163241124606116
    density_ratio = 0.9167000000000001
    residual_liquid = 0.07724496722221375
    water = liquid + density_ratio * ice
    transfer = liquid - residual_liquid
    final_ice = (water - residual_liquid) / density_ratio
    certificate = valid_certificate()
    policy = {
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
    return {
        "schema": "climaland-casa-clm5bgc-local-be-bound-replay-v1",
        "accepted": True,
        "diagnostic_only": True,
        "site": "temperate_freezethaw",
        "integration_timestep_seconds": 225.0,
        "forcing_interval_seconds": 1800,
        "operator_call_count": 1,
        "captured_bottom_up_layer": 20,
        "captured_top_down_layer": 1,
        "initial_state": {
            "augmented_liquid_fraction": liquid,
            "ice_fraction": ice,
            "internal_energy_J_m3": 2107194.7126961597,
            "residual_liquid_fraction": residual_liquid,
            "density_ratio_ice_to_liquid": density_ratio,
            "water_equivalent_fraction": water,
        },
        "final_state": {
            "augmented_liquid_fraction": residual_liquid,
            "ice_fraction": final_ice,
            "internal_energy_J_m3": 2107194.7126961597,
            "water_equivalent_fraction": water,
        },
        "result": {
            "solver": "bound_constrained_backward_euler",
            "converged": True,
            "bound_active": True,
            "variational_inequality_limited": True,
            "variational_inequality_satisfied": True,
            "variational_inequality_bound": "upper",
            "phase_transfer_liquid_fraction": transfer,
            "residual": certificate["residual"],
            "residual_tolerance": certificate["residual_tolerance"],
            "signed_complementarity_reaction": certificate[
                "signed_complementarity_reaction"
            ],
            "absolute_complementarity_reaction": certificate[
                "absolute_complementarity_reaction"
            ],
            "complementarity_multiplier": certificate[
                "complementarity_multiplier"
            ],
            "complementarity_slack": 0.0,
            "complementarity_violation": 0.0,
            "complementarity_product": 0.0,
        },
        "certificate": certificate,
        "water_equivalent_error": 0.0,
        "internal_energy_bitwise_unchanged": True,
        "local_phase_change": {
            "accepted": True,
            "policy": policy,
            "residual_acceptance_policy": "residual_tolerance_or_adjacent_sign_change_or_finite_endpoint_variational_inequality_certificate",
            "completed_step_count": 1,
            "layer_solve_count": 20,
            "variational_inequality_bound_count": 1,
            "upper_bound_variational_inequality_count": 1,
            "lower_bound_variational_inequality_count": 0,
            "cumulative_absolute_bound_active_phase_transfer_liquid_fraction": abs(
                transfer
            ),
            "maximum_absolute_bound_active_phase_transfer_liquid_fraction": abs(
                transfer
            ),
            "cumulative_signed_complementarity_reaction": certificate["residual"],
            "cumulative_absolute_complementarity_reaction": abs(
                certificate["residual"]
            ),
            "maximum_absolute_complementarity_reaction": abs(
                certificate["residual"]
            ),
            "maximum_variational_inequality_certificate": certificate,
            "residual_tolerance_exceeded_count": 1,
            "certified_representability_residual_tolerance_exceeded_count": 0,
            "certified_variational_inequality_residual_tolerance_exceeded_count": 1,
            "uncertified_residual_tolerance_exceeded_count": 0,
            "maximum_water_equivalent_error_to_tolerance_ratio": 0.0,
            "maximum_absolute_internal_energy_error_J_m3": 0.0,
            "internal_energy_tolerance_J_m3": 0.0,
        },
        "production_timestep_selected": False,
    }


class LocalBEBoundReplayValidationTest(unittest.TestCase):
    def test_accepts_bound_replay(self):
        validate_report(valid_report())

    def test_rejects_operator_count(self):
        report = valid_report()
        report["operator_call_count"] = 2
        with self.assertRaisesRegex(ValueError, "operator"):
            validate_report(report)

    def test_rejects_layer_orientation(self):
        report = valid_report()
        report["captured_top_down_layer"] = 20
        with self.assertRaisesRegex(ValueError, "layer"):
            validate_report(report)

    def test_rejects_water_mutation(self):
        report = valid_report()
        report["final_state"]["water_equivalent_fraction"] += 1e-3
        with self.assertRaisesRegex(ValueError, "water"):
            validate_report(report)

    def test_rejects_captured_state_mutation(self):
        report = valid_report()
        report["initial_state"]["internal_energy_J_m3"] += 1
        report["final_state"]["internal_energy_J_m3"] += 1
        with self.assertRaisesRegex(ValueError, "captured"):
            validate_report(report)

    def test_rejects_energy_mutation(self):
        report = valid_report()
        report["internal_energy_bitwise_unchanged"] = False
        with self.assertRaisesRegex(ValueError, "energy"):
            validate_report(report)

    def test_rejects_bound_sign_mutation(self):
        report = valid_report()
        report["certificate"]["residual"] *= -1
        with self.assertRaisesRegex(ValueError, "bound|residual"):
            validate_report(report)

    def test_rejects_multiplier_mutation(self):
        report = valid_report()
        report["certificate"]["complementarity_multiplier"] *= -1
        with self.assertRaisesRegex(ValueError, "multiplier"):
            validate_report(report)

    def test_rejects_record_count_mutation(self):
        report = valid_report()
        report["local_phase_change"]["variational_inequality_bound_count"] = 0
        with self.assertRaisesRegex(ValueError, "count"):
            validate_report(report)

    def test_rejects_record_reaction_mutation(self):
        report = valid_report()
        report["local_phase_change"][
            "cumulative_signed_complementarity_reaction"
        ] = float("inf")
        with self.assertRaisesRegex(ValueError, "reaction"):
            validate_report(report)

    def test_rejects_record_aggregate_mutation(self):
        report = valid_report()
        report["local_phase_change"][
            "maximum_absolute_bound_active_phase_transfer_liquid_fraction"
        ] *= 2
        with self.assertRaisesRegex(ValueError, "aggregate|transfer"):
            validate_report(report)

    def test_rejects_record_certificate_mutation(self):
        report = valid_report()
        report["local_phase_change"]["maximum_variational_inequality_certificate"] = (
            copy.deepcopy(report["certificate"])
        )
        report["local_phase_change"]["maximum_variational_inequality_certificate"][
            "bound"
        ] = "lower"
        with self.assertRaisesRegex(ValueError, "certificate"):
            validate_report(report)

    def test_rejects_record_certificate_step_mutation(self):
        report = valid_report()
        report["local_phase_change"]["maximum_variational_inequality_certificate"][
            "completed_step"
        ] = 2
        with self.assertRaisesRegex(ValueError, "certificate"):
            validate_report(report)

    def test_rejects_record_certificate_layer_mutation(self):
        report = valid_report()
        report["local_phase_change"]["maximum_variational_inequality_certificate"][
            "bottom_up_layer"
        ] = 19
        with self.assertRaisesRegex(ValueError, "certificate|layer"):
            validate_report(report)

    def test_rejects_uncertified_residual(self):
        report = valid_report()
        report["local_phase_change"][
            "uncertified_residual_tolerance_exceeded_count"
        ] = 1
        with self.assertRaisesRegex(ValueError, "residual"):
            validate_report(report)

    def test_rejects_water_ratio(self):
        report = valid_report()
        report["local_phase_change"][
            "maximum_water_equivalent_error_to_tolerance_ratio"
        ] = 1.01
        with self.assertRaisesRegex(ValueError, "water"):
            validate_report(report)

    def test_rejects_energy_error(self):
        report = valid_report()
        report["local_phase_change"][
            "maximum_absolute_internal_energy_error_J_m3"
        ] = 1.0
        with self.assertRaisesRegex(ValueError, "energy"):
            validate_report(report)

    def test_rejects_production_selection(self):
        report = valid_report()
        report["production_timestep_selected"] = True
        with self.assertRaisesRegex(ValueError, "production"):
            validate_report(report)


if __name__ == "__main__":
    unittest.main()
