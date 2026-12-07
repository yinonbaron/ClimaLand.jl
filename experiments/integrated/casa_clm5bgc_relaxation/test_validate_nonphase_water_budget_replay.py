#!/usr/bin/env python3

import copy
import unittest

from validate_nonphase_water_budget_replay import validate_report


def valid_budget():
    ratio = 0.9167
    density = 1000.0
    thickness = 0.02
    post_liquid = 0.07612600452816429
    post_ice = 0.0009195687309034097
    pre_liquid = post_liquid + 0.0004
    pre_ice = post_ice + 0.0001
    explicit_liquid = 0.0
    explicit_ice = -0.0001
    implicit_liquid = post_liquid - pre_liquid
    implicit_ice = 0.0
    liquid_increment = post_liquid - pre_liquid
    ice_increment = post_ice - pre_ice
    ice_water_increment = ratio * ice_increment
    water_increment = liquid_increment + ice_water_increment
    reconstructed = explicit_liquid + implicit_liquid + ratio * (explicit_ice + implicit_ice)
    liquid_error = liquid_increment - explicit_liquid - implicit_liquid
    ice_error = ice_increment - explicit_ice - implicit_ice
    water_error = water_increment - reconstructed
    tolerance = 16 * 2.220446049250313e-16
    scale = density * thickness
    return {
        "schema": "climaland-casa-clm5bgc-nonphase-water-budget-v1",
        "site_layer": {
            "bottom_up_layer": 20,
            "top_down_layer": 1,
            "layer_thickness_m": thickness,
            "liquid_water_density_kg_m3": density,
            "ice_to_liquid_density_ratio": ratio,
        },
        "timing": {
            "pre_step_accepted_time_seconds": 2912625.0,
            "callback_entry_post_nonphase_time_seconds": 2912850.0,
            "integration_timestep_seconds": 225.0,
            "observer_order": "first_statement_before_local_phase_and_active_layer_read",
        },
        "state_fraction": {
            "pre_step_augmented_liquid": pre_liquid,
            "post_nonphase_augmented_liquid": post_liquid,
            "pre_step_ice": pre_ice,
            "post_nonphase_ice": post_ice,
            "pre_step_water_equivalent": pre_liquid + ratio * pre_ice,
            "post_nonphase_water_equivalent": post_liquid + ratio * post_ice,
            "liquid_increment": liquid_increment,
            "ice_increment": ice_increment,
            "ice_water_equivalent_increment": ice_water_increment,
            "water_equivalent_increment": water_increment,
        },
        "actual_ars111_increment_fraction": {
            "explicit_liquid": explicit_liquid,
            "explicit_ice": explicit_ice,
            "explicit_ice_water_equivalent": ratio * explicit_ice,
            "implicit_liquid_aggregate_richards_and_subsurface_runoff": implicit_liquid,
            "implicit_ice": implicit_ice,
            "implicit_ice_water_equivalent": ratio * implicit_ice,
            "reconstructed_water_equivalent": reconstructed,
        },
        "mass_per_area_kg_m2": {
            "scale_kg_m2_per_fraction": scale,
            "liquid_increment": scale * liquid_increment,
            "ice_water_equivalent_increment": scale * ice_water_increment,
            "water_equivalent_increment": scale * water_increment,
            "explicit_liquid_increment": scale * explicit_liquid,
            "explicit_sublimation_ice_water_equivalent_increment": scale * ratio * explicit_ice,
            "implicit_liquid_aggregate_richards_and_subsurface_runoff": scale * implicit_liquid,
        },
        "closure": {
            "policy": "16eps_scale_aware_exact_ars111_stored_stage_increments",
            "liquid_error": liquid_error,
            "liquid_tolerance": tolerance,
            "ice_error": ice_error,
            "ice_tolerance": tolerance,
            "water_equivalent_error": water_error,
            "water_equivalent_tolerance": tolerance,
            "maximum_error_to_tolerance_ratio": max(abs(liquid_error), abs(ice_error), abs(water_error)) / tolerance,
            "accepted": True,
        },
        "instantaneous_context": {
            "interpretation": "instantaneous endpoint cache context; not time integrated and not a causal budget attribution",
            "flux_sign_convention": "negative surface water flux is downward into soil; positive is upward/outward",
            "flux_units": "m_s-1",
            "vertical_richards_divergence": "not separately evaluated; included in aggregate implicit liquid increment",
            "other_nonphase_water_sources": "explicit ice increment is SoilSublimation; implicit liquid increment combines Richards transport and TOPMODEL subsurface runoff",
            "retained_nonphase_soil_sources": [
                {"type": "TOPMODELSubsurfaceRunoff", "explicit": False},
                {"type": "SoilSublimation", "explicit": True},
            ],
            "liquid_precipitation_flux_m_s": 0.0,
            "infiltration_flux_m_s": 0.0,
            "liquid_vapor_flux_m_s": 0.0,
            "ice_vapor_flux_liquid_equivalent_m_s": 0.0,
            "top_boundary_water_flux_m_s": 0.0,
            "bottom_boundary_water_flux_m_s": 0.0,
            "surface_runoff_flux_m_s": 0.0,
            "subsurface_runoff_flux_m_s": 0.0,
            "saturated_height_m": 0.0,
        },
    }


def valid_report():
    budget = valid_budget()
    state = budget["state_fraction"]
    digest = "a" * 64
    return {
        "schema": "climaland-casa-clm5bgc-nonphase-water-budget-replay-v1",
        "accepted": True,
        "diagnostic_only": True,
        "site": "temperate_freezethaw",
        "integration_timestep_seconds": 225.0,
        "forcing_interval_seconds": 1800,
        "expected_failure_attempted_step": 12946,
        "expected_failure_attempted_time_seconds": 2912850.0,
        "completed_step_count": 12945,
        "completed_time_seconds": 2912625.0,
        "observer_call_count": 12946,
        "ars111_tableau": {
            "explicit_weights": [1.0, 0.0],
            "implicit_weights": [0.0, 1.0],
            "increment_source": "stored CTS ARS111 T_exp/T_imp stages used by the accepted nonphase step",
        },
        "observer_nonmutation": {
            "checked_call_count": 12946,
            "all_state_unchanged": True,
            "all_cache_unchanged": True,
            "last_state_hash_before": digest,
            "last_state_hash_after": digest,
            "last_cache_hash_before": digest,
            "last_cache_hash_after": digest,
        },
        "last_nonphase_water_budget": budget,
        "failure": {
            "schema": "climaland-casa-clm5bgc-local-phase-change-failure-v1",
            "attempted_step": 12946,
            "attempted_time_seconds": 2912850.0,
            "bottom_up_layer": 20,
            "top_down_layer": 1,
            "augmented_liquid_fraction": 0.07612600452816429,
            "ice_fraction": 0.0009195687309034097,
            "internal_energy_J_m3": -210954.95379587886,
            "density_ratio_ice_to_liquid": 0.9167000000000001,
            "water_equivalent_fraction": 0.07696897318378344,
            "residual_liquid_fraction": 0.07724496722221375,
            "physical_transfer_lower": -0.0008429686556191557,
            "physical_transfer_upper": -0.001118962694049458,
            "water_equivalent_feasible": False,
            "liquid_storage_feasible": False,
            "zero_transfer_in_physical_bracket": False,
            "endpoint_residuals": {
                "lower": {"evaluated": True, "finite": True, "value": -0.0008429686556191557, "error_type": None, "error_message": None},
                "upper": {"evaluated": True, "finite": True, "value": -0.001118962694049458, "error_type": None, "error_message": None},
                "strict_opposite_signs": False,
            },
            "state_unchanged_on_failure": True,
        },
        "production_timestep_selected": False,
    }


class NonphaseWaterBudgetReplayValidationTest(unittest.TestCase):
    def test_accepts_exact_replay(self):
        validate_report(valid_report())

    def assert_mutation_rejected(self, mutate, message):
        report = copy.deepcopy(valid_report())
        mutate(report)
        with self.assertRaisesRegex(ValueError, message):
            validate_report(report)

    def test_rejects_timing_mutation(self):
        self.assert_mutation_rejected(lambda r: r["last_nonphase_water_budget"]["timing"].__setitem__("pre_step_accepted_time_seconds", 0), "timing")

    def test_rejects_tableau_mutation(self):
        self.assert_mutation_rejected(lambda r: r["ars111_tableau"].__setitem__("explicit_weights", [0.0, 1.0]), "tableau")

    def test_rejects_state_mutation_evidence(self):
        self.assert_mutation_rejected(lambda r: r["observer_nonmutation"].__setitem__("last_state_hash_after", "b" * 64), "mutated")

    def test_rejects_mass_scale_mutation(self):
        self.assert_mutation_rejected(lambda r: r["last_nonphase_water_budget"]["mass_per_area_kg_m2"].__setitem__("water_equivalent_increment", 1.0), "mass")

    def test_rejects_stage_closure_mutation(self):
        self.assert_mutation_rejected(lambda r: r["last_nonphase_water_budget"]["actual_ars111_increment_fraction"].__setitem__("implicit_liquid_aggregate_richards_and_subsurface_runoff", 0.0), "reconstructed|liquid_error")

    def test_rejects_inflated_tolerance_and_ratio(self):
        def mutate(report):
            closure = report["last_nonphase_water_budget"]["closure"]
            closure["liquid_tolerance"] *= 2
            closure["maximum_error_to_tolerance_ratio"] /= 2
        self.assert_mutation_rejected(mutate, "tolerance")

    def test_rejects_context_as_causal(self):
        self.assert_mutation_rejected(lambda r: r["last_nonphase_water_budget"]["instantaneous_context"].__setitem__("interpretation", "causal integrated budget"), "interpretation")

    def test_rejects_flux_sign_mutation(self):
        self.assert_mutation_rejected(lambda r: r["last_nonphase_water_budget"]["instantaneous_context"].__setitem__("flux_sign_convention", "positive downward"), "units/sign")

    def test_rejects_other_source_mutation(self):
        self.assert_mutation_rejected(lambda r: r["last_nonphase_water_budget"]["instantaneous_context"].__setitem__("other_nonphase_water_sources", "causal attribution"), "other nonphase")

    def test_rejects_source_identity_mutation(self):
        self.assert_mutation_rejected(lambda r: r["last_nonphase_water_budget"]["instantaneous_context"].__setitem__("retained_nonphase_soil_sources", []), "source")

    def test_rejects_failure_cross_link_mutation(self):
        self.assert_mutation_rejected(lambda r: r["failure"].__setitem__("water_equivalent_fraction", 0.0), "cross-link")

    def test_rejects_failure_energy_mutation(self):
        self.assert_mutation_rejected(lambda r: r["failure"].__setitem__("internal_energy_J_m3", 0.0), "cross-link")

    def test_rejects_failure_transfer_mutation(self):
        self.assert_mutation_rejected(lambda r: r["failure"].__setitem__("physical_transfer_upper", 0.0), "cross-link")

    def test_rejects_observer_count_mutation(self):
        self.assert_mutation_rejected(lambda r: r.__setitem__("observer_call_count", 12945), "observer")

    def test_rejects_production_selection(self):
        self.assert_mutation_rejected(lambda r: r.__setitem__("production_timestep_selected", True), "production")


if __name__ == "__main__":
    unittest.main()
