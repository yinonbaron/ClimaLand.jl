#!/usr/bin/env python3
"""Executable synthetic tests for the issue #93 relaxation workflow."""

import json
import math
import os
import sys
import tempfile
import unittest

from workflow import (
    ACTIVE_LAYER_POLICY,
    CLAIMS,
    CONFIG_SCHEMA,
    FORCING_SCHEMA,
    HDF5_SIGNATURE,
    HYDROLOGY_INVARIANT_POLICY,
    LOCAL_PHASE_CHANGE_POLICY,
    MODEL_POLICY,
    REPORT_SCHEMA,
    RESTART_SCHEMA,
    SCIENTIFIC_POLICY,
    SITES,
    YEAR_SECONDS,
    load_json,
    run_workflow,
    sha256,
    validate_config,
    validate_output,
    validate_diagnostics,
    write_json,
)


def representability_certificate():
    lower = 0.019434590358876052
    upper = math.nextafter(lower, math.inf)
    lower_residual = -3.899658373995862e-15
    upper_residual = 3.958638972179074e-15
    tolerance = 16 * math.ulp(1.0)
    return {
        "completed_step": 3,
        "bottom_up_layer": 3,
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


from synthetic_year_runner import synthetic_diagnostics


class RelaxationWorkflowTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = self.temporary.name
        self.evidence = os.path.join(self.root, "annual_evidence")
        os.makedirs(self.evidence)
        self.annual_report = self._write_annual_evidence()
        self.forcing = os.path.join(self.root, "forcing_cycle_manifest.json")
        write_json(
            self.forcing,
            {
                "schema": FORCING_SCHEMA,
                "calendar": "365_day",
                "day_count": 365,
                "interval_seconds": 1800,
                "record_count": 365 * 48,
                "site_order": list(SITES),
                "source_annual_manifest": {
                    "path": os.path.relpath(self.annual_manifest, self.root),
                    "sha256": sha256(self.annual_manifest),
                },
                "casa_litter_manifest": {
                    "path": os.path.relpath(self.litter_manifest, self.root),
                    "sha256": sha256(self.litter_manifest),
                },
                "source_clm_restart": {
                    "path": os.path.relpath(self.clm_restart, self.root),
                    "sha256": sha256(self.clm_restart),
                },
            },
        )
        self.initial_restart = self._write_initial_restart()
        self.config = self._write_config(maximum_years=12, threshold=2e-10)
        self.runner = [
            sys.executable,
            os.path.join(os.path.dirname(__file__), "synthetic_year_runner.py"),
        ]

    def tearDown(self):
        self.temporary.cleanup()

    def _write_annual_evidence(self):
        artifacts = {}
        for name in (
            "annual_manifest.json",
            "casa_litter_tape_manifest.toml",
            "casa_clm5bgc_ten_day_acceptance_report.json",
            "validated_annual_input_receipt.toml",
            "forcing_provenance.json",
            "reference_run_provenance.json",
        ):
            path = os.path.join(self.evidence, name)
            with open(path, "w", encoding="ascii", newline="\n") as stream:
                stream.write(f"synthetic issue #89 artifact: {name}\n")
            artifacts[name] = sha256(path)
        self.annual_manifest = os.path.join(self.evidence, "annual_manifest.json")
        self.litter_manifest = os.path.join(
            self.evidence, "casa_litter_tape_manifest.toml"
        )
        self.clm_restart = os.path.join(self.evidence, "accepted_clm_restart.nc")
        with open(self.clm_restart, "w", encoding="ascii", newline="\n") as stream:
            stream.write("synthetic accepted CLM restart\n")
        report_path = os.path.join(
            self.evidence, "casa_clm5bgc_hybrid_annual_report.toml"
        )
        with open(report_path, "w", encoding="ascii", newline="\n") as stream:
            stream.write('schema = "climaland-casa-clm5bgc-hybrid-annual-v1"\n')
            stream.write("accepted = true\n")
            stream.write("issue = 89\n")
            stream.write(f'accepted_restart_sha256 = "{sha256(self.clm_restart)}"\n')
            stream.write("site_order = [")
            stream.write(", ".join(json.dumps(site) for site in SITES))
            stream.write("]\n")
            pairs = (
                ("annual_manifest", "annual_manifest.json"),
                ("litter_manifest", "casa_litter_tape_manifest.toml"),
                ("ten_day_gate_report", "casa_clm5bgc_ten_day_acceptance_report.json"),
                ("input_receipt", "validated_annual_input_receipt.toml"),
                ("forcing_provenance_source", "forcing_provenance.json"),
                ("reference_run_provenance_source", "reference_run_provenance.json"),
            )
            for key, name in pairs:
                stream.write(f'{key} = "{name}"\n')
                stream.write(f'{key.replace("_source", "")}_sha256 = "{artifacts[name]}"\n')
            for site in SITES:
                stream.write("\n[[site]]\n")
                stream.write(f'site = "{site}"\n')
                stream.write("accepted = true\n")
        return report_path

    def _write_initial_restart(self):
        directory = os.path.join(self.root, "initial_restart")
        os.makedirs(directory)
        entries = []
        for site in SITES:
            name = f"{site}.hdf5"
            path = os.path.join(directory, name)
            with open(path, "wb") as stream:
                stream.write(HDF5_SIGNATURE)
                stream.write(f"synthetic initial state {site}\n".encode("ascii"))
            entries.append({"site": site, "path": name, "sha256": sha256(path)})
        bundle = os.path.join(directory, "restart_bundle.json")
        write_json(
            bundle,
            {
                "schema": RESTART_SCHEMA,
                "site_order": list(SITES),
                "time_seconds": 0,
                "representation": "standard ClimaLand HDF5 prognostic FieldVector per site",
                "contains_active_layer_memory": True,
                "initialization_receipt": {
                    "schema": "climaland-casa-clm5bgc-native-initialization-receipt-v1",
                    "policy": "exact-clm-phase-mass-native-parameter-relaxation-v1",
                    "forcing_manifest_sha256": sha256(self.forcing),
                    "liquid_mapping": "H2OSOI_LIQ / (liquid density * layer thickness) -> soil.ϑ_l",
                    "ice_mapping": "H2OSOI_ICE / (ice density * layer thickness) -> soil.θ_i",
                    "energy_mapping": "source temperature with runtime physical liquid phase partition",
                    "pressure_mapping": "not preserved; pressure relaxes under pinned native soil parameters",
                    "site": [
                        {
                            "schema": "climaland-casa-clm5bgc-native-initialization-site-v1",
                            "policy": "exact-clm-phase-mass-native-parameter-relaxation-v1",
                            "site": site,
                            "source_liquid_water_kg_m2": 1.0,
                            "native_augmented_liquid_water_kg_m2": 1.0,
                            "source_ice_water_kg_m2": 0.0,
                            "native_ice_water_kg_m2": 0.0,
                            "source_temperature_max_abs_error_K": 0.0,
                            "native_internal_energy_J_m2": 1.0,
                        }
                        for site in SITES
                    ],
                },
                "site_restart": entries,
            },
        )
        return bundle

    def _write_config(self, maximum_years, threshold):
        path = os.path.join(self.root, f"config-{maximum_years}-{threshold}.json")
        write_json(
            path,
            {
                "schema": CONFIG_SCHEMA,
                "issue": 93,
                "calendar": "365_day",
                "initial_time_seconds": 0,
                "site_order": list(SITES),
                "annual_hybrid_evidence": {
                    "path": os.path.relpath(self.annual_report, self.root),
                    "sha256": sha256(self.annual_report),
                },
                "initial_restart_bundle": {
                    "path": os.path.relpath(self.initial_restart, self.root),
                    "sha256": sha256(self.initial_restart),
                },
                "forcing_cycle_manifest": {
                    "path": os.path.relpath(self.forcing, self.root),
                    "sha256": sha256(self.forcing),
                },
                "time_stepping": {
                    "forcing_interval_seconds": 1800,
                    "integration_timestep_seconds": 1800,
                    "imex_algorithm": "ARS111",
                    "newton_max_iterations": 3,
                    "jacobian_update_policy": "every_newton_iteration",
                },
                "local_phase_change_policy": LOCAL_PHASE_CHANGE_POLICY,
                "production_timestep_selected": True,
                "relaxation_policy": {
                    "initial_years": 10,
                    "maximum_years": maximum_years,
                    "consecutive_converged_years": 2,
                    "stock_relative_drift_threshold": threshold,
                    "flux_relative_drift_threshold": threshold,
                    "relative_scale_floor": 1e-12,
                },
                "quality_criteria": {
                    "minimum_pool_tolerance_kgC_m3": -5e-11,
                    "daily_budget_absolute_tolerance_kgC_m2": 1e-10,
                    "annual_budget_absolute_tolerance_kgC_m2": 1e-9,
                },
                "model_policy": MODEL_POLICY,
                "active_layer_policy": ACTIVE_LAYER_POLICY,
                "scientific_policy": SCIENTIFIC_POLICY,
            },
        )
        return path

    def test_initial_decade_continues_and_production_is_separate(self):
        output = os.path.join(self.root, "accepted")
        report = run_workflow(self.config, output, self.runner)
        self.assertTrue(report["accepted"])
        self.assertEqual(report["schema"], REPORT_SCHEMA)
        self.assertEqual(report["convergence_year"], 12)
        self.assertEqual(len(report["relaxation_years"]), 12)
        self.assertTrue(report["production_year"]["excluded_from_convergence"])
        self.assertEqual(report["claims"], CLAIMS)
        self.assertEqual(
            report["initialization_receipt"]["policy"],
            "exact-clm-phase-mass-native-parameter-relaxation-v1",
        )
        self.assertEqual(
            report["hydrology_invariant_policy"], HYDROLOGY_INVARIANT_POLICY
        )
        accepted_restart = os.path.join(
            output, report["accepted_relaxation_restart"]
        )
        self.assertEqual(sha256(accepted_restart), report["accepted_relaxation_restart_sha256"])
        production_manifest = load_json(
            os.path.join(output, report["production_year"]["year_manifest"])
        )
        self.assertEqual(
            production_manifest["input_restart_bundle_sha256"],
            report["accepted_relaxation_restart_sha256"],
        )
        self.assertEqual(production_manifest["start_time_seconds"], 12 * YEAR_SECONDS)
        self.assertEqual(validate_output(self.config, output), report)

    def test_nonconvergence_fails_without_production(self):
        config = self._write_config(maximum_years=10, threshold=1e-30)
        output = os.path.join(self.root, "not_converged")
        with self.assertRaisesRegex(ValueError, "maximum relaxation years"):
            run_workflow(config, output, self.runner)
        report = load_json(os.path.join(output, "relaxation_workflow_report.json"))
        self.assertFalse(report["accepted"])
        self.assertEqual(len(report["relaxation_years"]), 10)
        self.assertIsNone(report["production_year"])
        self.assertFalse(os.path.exists(os.path.join(output, "production")))

    def test_forcing_must_match_annual_evidence(self):
        forcing = load_json(self.forcing)
        forcing["source_annual_manifest"] = {
            "path": os.path.relpath(self.litter_manifest, self.root),
            "sha256": sha256(self.litter_manifest),
        }
        write_json(self.forcing, forcing)
        config = self._write_config(maximum_years=12, threshold=2e-10)
        with self.assertRaisesRegex(ValueError, "annual manifest"):
            validate_config(config)

    def test_casa_litter_must_match_annual_evidence(self):
        forcing = load_json(self.forcing)
        forcing["casa_litter_manifest"] = {
            "path": os.path.relpath(self.annual_manifest, self.root),
            "sha256": sha256(self.annual_manifest),
        }
        write_json(self.forcing, forcing)
        config = self._write_config(maximum_years=12, threshold=2e-10)
        with self.assertRaisesRegex(ValueError, "CASA litter manifest"):
            validate_config(config)

    def test_clm_restart_must_match_annual_evidence(self):
        forcing = load_json(self.forcing)
        forcing["source_clm_restart"] = {
            "path": os.path.relpath(self.annual_manifest, self.root),
            "sha256": sha256(self.annual_manifest),
        }
        write_json(self.forcing, forcing)
        config = self._write_config(maximum_years=12, threshold=2e-10)
        with self.assertRaisesRegex(ValueError, "CLM restart"):
            validate_config(config)

    def test_restart_tampering_fails_closed(self):
        output = os.path.join(self.root, "tampered")
        report = run_workflow(self.config, output, self.runner)
        bundle_path = os.path.join(output, report["accepted_relaxation_restart"])
        bundle = load_json(bundle_path)
        restart = os.path.join(os.path.dirname(bundle_path), bundle["site_restart"][0]["path"])
        with open(restart, "ab") as stream:
            stream.write(b"changed")
        with self.assertRaisesRegex(ValueError, "checksum mismatch"):
            validate_output(self.config, output)

    def test_initialization_receipt_tampering_fails_closed(self):
        bundle = load_json(self.initial_restart)
        bundle["initialization_receipt"]["pressure_mapping"] = "pressure preserved"
        write_json(self.initial_restart, bundle)
        config = self._write_config(maximum_years=12, threshold=2e-10)
        config_data = load_json(config)
        config_data["initial_restart_bundle"]["sha256"] = sha256(
            self.initial_restart
        )
        write_json(config, config_data)
        with self.assertRaisesRegex(ValueError, "pressure mapping"):
            validate_config(config)

    def test_forcing_and_integration_timesteps_are_separate(self):
        config = load_json(self.config)
        config["time_stepping"]["forcing_interval_seconds"] = 900
        write_json(self.config, config)
        with self.assertRaisesRegex(ValueError, "forcing interval"):
            validate_config(self.config)

        config["time_stepping"]["forcing_interval_seconds"] = 1800
        config["time_stepping"]["integration_timestep_seconds"] = 700
        write_json(self.config, config)
        with self.assertRaisesRegex(ValueError, "integration timestep"):
            validate_config(self.config)

    def test_local_phase_policy_and_production_selection_fail_closed(self):
        expected_policy = {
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
            "representability_policy": (
                "adjacent_finite_opposite_sign_bracket_minimum_residual_endpoint"
            ),
            "bound_constraint_policy": "finite_endpoint_variational_inequality",
            "complementarity_policy": (
                "exact_bound_equality_and_oriented_nonnegative_multiplier"
            ),
            "depth_weighted_variational_inequality_diagnostics": {
                "scope": "accepted_variational_inequality_events_only",
                "layer_orientation": "bottom_up",
                "mass_scale": "rho_l_kg_m3_times_layer_thickness_m",
                "phase_transfer_quantity": "phase_transfer_liquid_fraction_q",
                "complementarity_reaction_quantity": (
                    "discrete_residual_F_equals_q_minus_dt_times_phase_source"
                ),
                "sign_convention": "positive_q_and_F_are_freezing",
                "units": "kg_liquid_water_equivalent_m-2",
                "commit_order": (
                    "after_result_certificate_water_and_energy_validation"
                ),
            },
        }
        self.assertEqual(LOCAL_PHASE_CHANGE_POLICY, expected_policy)
        template = load_json(
            os.path.join(
                os.path.dirname(__file__), "relaxation_config.template.json"
            )
        )
        self.assertEqual(template["local_phase_change_policy"], expected_policy)

        config = load_json(self.config)
        config["local_phase_change_policy"]["root_solver"] = "unreviewed"
        write_json(self.config, config)
        with self.assertRaisesRegex(ValueError, "local phase-change policy"):
            validate_config(self.config)

        config["local_phase_change_policy"] = LOCAL_PHASE_CHANGE_POLICY
        config["production_timestep_selected"] = "false"
        write_json(self.config, config)
        with self.assertRaisesRegex(ValueError, "production timestep selection"):
            validate_config(self.config)

        config["production_timestep_selected"] = False
        write_json(self.config, config)
        validate_config(self.config)
        with self.assertRaisesRegex(ValueError, "production timestep is not selected"):
            run_workflow(
                self.config,
                os.path.join(self.root, "held"),
                self.runner,
            )

    def test_hydrology_invariant_evidence_fails_closed(self):
        diagnostic = synthetic_diagnostics(
            SITES[0], "production", 1, absolute_year=13
        )
        diagnostic_path = os.path.join(self.root, "diagnostic.json")
        invariant = diagnostic["per_step_hydrology_invariants"]
        invariant["minimum_ice_fraction"] = -1e-6
        write_json(diagnostic_path, diagnostic)
        with self.assertRaisesRegex(ValueError, "ice fraction"):
            validate_diagnostics(
                diagnostic_path,
                SITES[0],
                "production",
                1,
                load_json(self.config),
            )

        diagnostic = synthetic_diagnostics(
            SITES[0], "production", 1, absolute_year=13
        )
        diagnostic["per_step_hydrology_invariants"][
            "minimum_reconstructed_temperature_K"
        ] = 100.0
        diagnostic["per_step_hydrology_invariants"][
            "maximum_reconstructed_temperature_K"
        ] = 400.0
        write_json(diagnostic_path, diagnostic)
        validate_diagnostics(
            diagnostic_path,
            SITES[0],
            "production",
            1,
            load_json(self.config),
        )

    def test_legacy_config_does_not_admit_forcing_v2_schema_alone(self):
        forcing = load_json(self.forcing)
        forcing["schema"] = "climaland-casa-clm5bgc-native-forcing-cycle-v2"
        write_json(self.forcing, forcing)
        config = load_json(self.config)
        config["forcing_cycle_manifest"]["sha256"] = sha256(self.forcing)
        write_json(self.config, config)
        with self.assertRaisesRegex(ValueError, "forcing manifest has invalid schema"):
            validate_config(self.config)

    def test_legacy_config_does_not_admit_restart_v2_schema_alone(self):
        restart = load_json(self.initial_restart)
        restart["schema"] = "climaland-casa-clm5bgc-native-restart-bundle-v2"
        write_json(self.initial_restart, restart)
        config = load_json(self.config)
        config["initial_restart_bundle"]["sha256"] = sha256(self.initial_restart)
        write_json(self.config, config)
        with self.assertRaisesRegex(ValueError, "unexpected restart bundle schema"):
            validate_config(self.config)

    def test_local_phase_evidence_fails_closed(self):
        diagnostic = synthetic_diagnostics(
            SITES[0], "production", 1, absolute_year=13
        )
        diagnostic_path = os.path.join(self.root, "diagnostic.json")
        diagnostic["local_phase_change"]["layer_solve_count"] -= 1
        write_json(diagnostic_path, diagnostic)
        with self.assertRaisesRegex(ValueError, "layer coverage"):
            validate_diagnostics(
                diagnostic_path,
                SITES[0],
                "production",
                1,
                load_json(self.config),
            )

        diagnostic = synthetic_diagnostics(
            SITES[0], "production", 1, absolute_year=13
        )
        diagnostic["local_phase_change"][
            "maximum_absolute_water_equivalent_error"
        ] = float("nan")
        write_json(diagnostic_path, diagnostic)
        with self.assertRaisesRegex(ValueError, "water_equivalent_error"):
            validate_diagnostics(
                diagnostic_path,
                SITES[0],
                "production",
                1,
                load_json(self.config),
            )

        diagnostic = synthetic_diagnostics(
            SITES[0], "production", 1, absolute_year=13
        )
        phase = diagnostic["local_phase_change"]
        phase["maximum_residual_to_tolerance_ratio"] = 1.01
        write_json(diagnostic_path, diagnostic)
        with self.assertRaisesRegex(ValueError, "representability certificate"):
            validate_diagnostics(
                diagnostic_path,
                SITES[0],
                "production",
                1,
                load_json(self.config),
            )

        phase["representability_limited_count"] = 1
        phase["representability_certificate_checked_count"] = 1
        phase["residual_tolerance_exceeded_count"] = 1
        phase[
            "certified_representability_residual_tolerance_exceeded_count"
        ] = 1
        certificate = representability_certificate()
        phase["maximum_residual_to_tolerance_ratio"] = certificate[
            "residual_to_tolerance_ratio"
        ]
        phase["maximum_absolute_residual"] = abs(certificate["residual"])
        phase["maximum_residual_tolerance"] = certificate["residual_tolerance"]
        phase["maximum_representability_residual_to_tolerance_ratio"] = certificate[
            "residual_to_tolerance_ratio"
        ]
        phase["maximum_representability_certificate"] = certificate
        write_json(diagnostic_path, diagnostic)
        validate_diagnostics(
            diagnostic_path,
            SITES[0],
            "production",
            1,
            load_json(self.config),
        )

        phase["representability_certificate_invalid_count"] = 1
        write_json(diagnostic_path, diagnostic)
        with self.assertRaisesRegex(ValueError, "representability certificate"):
            validate_diagnostics(
                diagnostic_path,
                SITES[0],
                "production",
                1,
                load_json(self.config),
            )

        phase["representability_certificate_invalid_count"] = 0
        phase["residual_tolerance_exceeded_count"] = 2
        phase[
            "certified_representability_residual_tolerance_exceeded_count"
        ] = 1
        phase["uncertified_residual_tolerance_exceeded_count"] = 1
        write_json(diagnostic_path, diagnostic)
        with self.assertRaisesRegex(ValueError, "uncertified residual"):
            validate_diagnostics(
                diagnostic_path,
                SITES[0],
                "production",
                1,
                load_json(self.config),
            )

    def test_depth_diagnostic_contract_fails_closed(self):
        diagnostic = synthetic_diagnostics(
            SITES[0], "production", 1, absolute_year=13
        )
        diagnostic_path = os.path.join(self.root, "diagnostic.json")
        del diagnostic["daily"]["decomposition_environment"]["fpi"]
        write_json(diagnostic_path, diagnostic)
        with self.assertRaisesRegex(ValueError, "fields changed"):
            validate_diagnostics(
                diagnostic_path,
                SITES[0],
                "production",
                1,
                load_json(self.config),
            )

        diagnostic = synthetic_diagnostics(
            SITES[0], "production", 1, absolute_year=13
        )
        diagnostic["daily"]["mapped_litter_input_kgC_m3"][
            "c_litter_metabolic"
        ][0][-1] = 1.0
        write_json(diagnostic_path, diagnostic)
        with self.assertRaisesRegex(ValueError, "nonzero below bedrock"):
            validate_diagnostics(
                diagnostic_path,
                SITES[0],
                "production",
                1,
                load_json(self.config),
            )

        diagnostic = synthetic_diagnostics(
            SITES[0], "production", 1, absolute_year=13
        )
        diagnostic["daily"]["surface_litter_input_kgC_m2"][
            "c_litter_metabolic"
        ][0] *= 2
        write_json(diagnostic_path, diagnostic)
        with self.assertRaisesRegex(ValueError, "does not close"):
            validate_diagnostics(
                diagnostic_path,
                SITES[0],
                "production",
                1,
                load_json(self.config),
            )

    def test_runner_source_state_is_pinned_and_tamper_evident(self):
        output = os.path.join(self.root, "source-state")
        report = run_workflow(self.config, output, self.runner)
        year_path = os.path.join(
            output, report["relaxation_years"][0]["year_manifest"]
        )
        year_manifest = load_json(year_path)
        year_directory = os.path.dirname(year_path)
        provenance = load_json(
            os.path.join(year_directory, year_manifest["runner_provenance"]["path"])
        )
        source_state = provenance["source_state"]
        self.assertEqual(
            provenance["schema"],
            "climaland-casa-clm5bgc-native-runner-provenance-v2",
        )
        self.assertIsInstance(source_state["dirty"], bool)
        self.assertEqual(provenance["time_stepping"], load_json(self.config)["time_stepping"])
        self.assertEqual(
            provenance["initialization_receipt"]["policy"],
            "exact-clm-phase-mass-native-parameter-relaxation-v1",
        )
        self.assertEqual(
            source_state["untracked_scientific_sources"],
            sorted(
                source_state["untracked_scientific_sources"],
                key=lambda record: record["path"],
            ),
        )
        diff_path = os.path.join(
            year_directory, source_state["tracked_diff"]["path"]
        )
        with open(diff_path, "ab") as stream:
            stream.write(b"tampered\n")
        with self.assertRaisesRegex(
            ValueError, "tracked source diff checksum mismatch"
        ):
            validate_output(self.config, output)


if __name__ == "__main__":
    unittest.main()
