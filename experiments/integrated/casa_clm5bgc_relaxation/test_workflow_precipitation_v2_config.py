#!/usr/bin/env python3
"""Executable lineage tests for the held issue #93 precipitation-sign config."""

import copy
import os
import unittest
from unittest import mock

import workflow


STAGED_CONFIG = (
    "/work/yinonmb/climaland-casa-clm5bgc/"
    "issue93_native_inputs_precipitation_v2_retry2/"
    "relaxation_config.precipitation-sign-held.json"
)
FORCING_SCHEMA_V2 = "climaland-casa-clm5bgc-native-forcing-cycle-v2"
RESTART_SCHEMA_V2 = "climaland-casa-clm5bgc-native-restart-bundle-v2"


def mutate_path(value, path, replacement):
    target = value
    for name in path[:-1]:
        target = target[name]
    target[path[-1]] = replacement


class PrecipitationV2ConfigTest(unittest.TestCase):
    def setUp(self):
        if not os.path.isfile(STAGED_CONFIG):
            self.fail(f"missing pinned v2 config: {STAGED_CONFIG}")
        self.config = workflow.load_json(STAGED_CONFIG)
        self.forcing_path = self.config["forcing_cycle_manifest"]["path"]
        self.restart_path = self.config["initial_restart_bundle"]["path"]

    def patched_validation(self, target_path, mutation):
        self.patched_validations({target_path: mutation})

    def patched_validations(self, mutations):
        mutations = {
            os.path.abspath(path): mutation for path, mutation in mutations.items()
        }
        original_load_json = workflow.load_json

        def load_mutated(path):
            value = original_load_json(path)
            mutation = mutations.get(os.path.abspath(path))
            if mutation is not None:
                value = copy.deepcopy(value)
                mutation(value)
            return value

        with mock.patch.object(workflow, "load_json", side_effect=load_mutated):
            workflow.validate_config(STAGED_CONFIG)

    def assert_consistent_receipt_mutation_rejected(self, section, mutation):
        def mutate_config(value):
            mutation(value[section])

        def mutate_artifact(value):
            mutation(value[section])

        with self.assertRaises(ValueError):
            self.patched_validations(
                {
                    STAGED_CONFIG: mutate_config,
                    self.forcing_path: mutate_artifact,
                    self.restart_path: mutate_artifact,
                }
            )

    def assert_mutation_rejected(self, target_path, path, replacement):
        def mutation(value):
            mutate_path(value, path, replacement)

        with self.assertRaises(ValueError):
            self.patched_validation(target_path, mutation)

    def test_exact_staged_v2_config_is_accepted(self):
        config, _, _, restart, forcing = workflow.validate_config(STAGED_CONFIG)
        self.assertEqual(config, self.config)
        self.assertEqual(workflow.load_json(forcing)["schema"], FORCING_SCHEMA_V2)
        self.assertEqual(workflow.load_json(restart)["schema"], RESTART_SCHEMA_V2)
        self.assertFalse(config["production_timestep_selected"])

    def test_config_lineage_and_policy_mutations_are_rejected(self):
        workflow.validate_config(STAGED_CONFIG)
        mutations = (
            (("predecessor_precipitation_config", "sha256"), "0" * 64),
            (("predecessor_forcing_cycle_manifest", "sha256"), "0" * 64),
            (("predecessor_initial_restart_bundle", "sha256"), "0" * 64),
            (("predecessor_site_provider_receipt", "sha256"), "0" * 64),
            (("recovered_exact_predecessor_source", "archive", "sha256"), "0" * 64),
            (("recovered_exact_predecessor_source", "legacy_manifest_unmodified"), False),
            (("forcing_cycle_manifest", "sha256"), "0" * 64),
            (("initial_restart_bundle", "sha256"), "0" * 64),
            (("site_provider", "sha256"), "0" * 64),
            (("precipitation_sign_conversion", "policy", "formula"), "native=source"),
            (("cache_boundary_formula_policy", "formula", "top_boundary_water"), "changed"),
            (("rebuilt_cache_formula_receipt", 0, "boundary_formula_receipt", "accepted"), False),
            (("bounded_experiment_scope", "experiment"), "unbounded"),
            (("bounded_experiment_scope", "site"), "wet_tropical"),
            (("bounded_experiment_scope", "day_count"), 35),
            (("bounded_experiment_scope", "integration_timestep_seconds"), [225.0]),
            (("bounded_experiment_scope", "serialized"), False),
            (("bounded_experiment_scope", "production_timestep_selected"), True),
            (("bounded_experiment_scope", "annual_run_enabled"), True),
            (("bounded_experiment_scope", "multisite_run_enabled"), True),
            (("bounded_experiment_scope", "production_run_enabled"), True),
            (("production_timestep_selected",), True),
        )
        for path, replacement in mutations:
            with self.subTest(path=path):
                self.assert_mutation_rejected(STAGED_CONFIG, path, replacement)

    def test_forcing_receipt_mutations_are_rejected(self):
        workflow.validate_config(STAGED_CONFIG)
        mutations = (
            (("schema",), workflow.FORCING_SCHEMA),
            (("site_provider", "sha256"), "0" * 64),
            (("precipitation_sign_conversion", "policy", "formula"), "native=source"),
            (("precipitation_sign_conversion", "site", 0, "conversion", "variable", "RAIN", "native_canonical_sha256"), "0" * 64),
        )
        for path, replacement in mutations:
            with self.subTest(path=path):
                self.assert_mutation_rejected(self.forcing_path, path, replacement)

    def test_restart_receipt_mutations_are_rejected(self):
        workflow.validate_config(STAGED_CONFIG)
        mutations = (
            (("schema",), workflow.RESTART_SCHEMA),
            (("forcing_manifest", "sha256"), "0" * 64),
            (("predecessor_restart_bundle", "sha256"), "0" * 64),
            (("predecessor_forcing_manifest", "sha256"), "0" * 64),
            (("predecessor_site_provider_receipt", "sha256"), "0" * 64),
            (("site_provider", "sha256"), "0" * 64),
            (("recovered_exact_predecessor_source", "archive", "sha256"), "0" * 64),
            (("recovered_exact_predecessor_source", "legacy_manifest_unmodified"), False),
            (("initialization_receipt_predecessor_equal",), False),
            (("precipitation_sign_conversion", "policy", "formula"), "native=source"),
            (("rebuilt_cache_comparison", 0, "boundary_formula_receipt", "accepted"), False),
            (("rebuilt_cache_comparison", 0, "different_leaf_paths"), ["unapproved"]),
        )
        for path, replacement in mutations:
            with self.subTest(path=path):
                self.assert_mutation_rejected(self.restart_path, path, replacement)

    def test_consistently_malformed_precipitation_receipts_are_rejected(self):
        workflow.validate_config(STAGED_CONFIG)
        mutations = (
            ("RAIN", "raw_canonical_sha256", "0" * 64),
            ("RAIN", "raw_min", -1.0),
            ("RAIN", "native_max", 1e-6),
            ("RAIN", "maximum_relation_error", 1e-12),
            ("SNOW", "native_canonical_sha256", "not-a-sha"),
            ("SNOW", "maximum_relation_error", float("nan")),
        )
        for variable, name, replacement in mutations:
            with self.subTest(variable=variable, name=name):

                def mutation(
                    receipt,
                    variable=variable,
                    name=name,
                    replacement=replacement,
                ):
                    receipt["site"][0]["conversion"]["variable"][variable][
                        name
                    ] = replacement

                self.assert_consistent_receipt_mutation_rejected(
                    "precipitation_sign_conversion", mutation
                )

        def mutate_relation(receipt):
            variable = receipt["site"][0]["conversion"]["variable"]["RAIN"]
            variable["native_min"] = -0.5 * variable["raw_max"] * 1e-3

        self.assert_consistent_receipt_mutation_rejected(
            "precipitation_sign_conversion", mutate_relation
        )

        for name, mutation in (
            (
                "missing SNOW",
                lambda receipt: receipt["site"][0]["conversion"][
                    "variable"
                ].pop("SNOW"),
            ),
            (
                "extra variable key",
                lambda receipt: receipt["site"][0]["conversion"]["variable"][
                    "RAIN"
                ].__setitem__("extra", 0.0),
            ),
        ):
            with self.subTest(name=name):
                self.assert_consistent_receipt_mutation_rejected(
                    "precipitation_sign_conversion", mutation
                )

    def assert_cache_formula_cases_rejected(self, cases):
        workflow.validate_config(STAGED_CONFIG)
        for name, mutation in cases:
            with self.subTest(name=name):

                def mutate_config(value):
                    mutation(
                        value["rebuilt_cache_formula_receipt"][2][
                            "boundary_formula_receipt"
                        ]
                    )

                def mutate_restart(value):
                    mutation(
                        value["rebuilt_cache_comparison"][2][
                            "boundary_formula_receipt"
                        ]
                    )

                with self.assertRaises(ValueError):
                    self.patched_validations(
                        {
                            STAGED_CONFIG: mutate_config,
                            self.restart_path: mutate_restart,
                        }
                    )

    def test_consistently_malformed_cache_formula_states_are_rejected(self):
        self.assert_cache_formula_cases_rejected(
            (
            (
                "wet versioned water",
                lambda receipt: receipt["versioned"][
                    "top_boundary_water_m_s"
                ].__setitem__(0, 1.0),
            ),
            (
                "wet versioned infiltration",
                lambda receipt: receipt["versioned"][
                    "infiltration_m_s"
                ].__setitem__(0, -2e-7),
            ),
            (
                "wet versioned runoff",
                lambda receipt: receipt["versioned"][
                    "surface_runoff_m_s"
                ].__setitem__(0, 1.0),
            ),
            (
                "wet versioned heat",
                lambda receipt: receipt["versioned"][
                    "top_boundary_heat_W_m2"
                ].__setitem__(0, 1.0),
            ),
            )
        )

    def test_consistently_malformed_cache_formula_deltas_are_rejected(self):
        self.assert_cache_formula_cases_rejected(
            (
            (
                "wet water delta",
                lambda receipt: receipt["delta"]["water"].__setitem__(0, 1.0),
            ),
            (
                "wet heat delta",
                lambda receipt: receipt["delta"]["heat"].__setitem__(0, 1.0),
            ),
            (
                "wet precipitation delta",
                lambda receipt: receipt["delta"]["P_liq"].__setitem__(0, 1.0),
            ),
            (
                "wet common-term delta",
                lambda receipt: receipt["delta"]["radiation"].__setitem__(
                    0, 1.0
                ),
            ),
            )
        )

    def test_consistently_malformed_cache_formula_shape_is_rejected(self):
        self.assert_cache_formula_cases_rejected(
            (
            (
                "wet non-singleton term",
                lambda receipt: receipt["versioned"]["P_liq_m_s"].append(0.0),
            ),
            (
                "wet extra term",
                lambda receipt: receipt["versioned"].__setitem__("extra", [0.0]),
            ),
            )
        )

    def test_consistently_malformed_equal_cache_digest_is_rejected(self):
        workflow.validate_config(STAGED_CONFIG)
        def mutate_equal_config(value):
            value["rebuilt_cache_formula_receipt"][1][
                "predecessor_cache_sha256"
            ] = "0" * 64

        def mutate_equal_restart(value):
            value["rebuilt_cache_comparison"][1][
                "predecessor_cache_sha256"
            ] = "0" * 64

        with self.assertRaises(ValueError):
            self.patched_validations(
                {
                    STAGED_CONFIG: mutate_equal_config,
                    self.restart_path: mutate_equal_restart,
                }
            )

        def mutate_both_config(value):
            receipt = value["rebuilt_cache_formula_receipt"][1]
            receipt["predecessor_cache_sha256"] = "0" * 64
            receipt["versioned_cache_sha256"] = "0" * 64

        def mutate_both_restart(value):
            receipt = value["rebuilt_cache_comparison"][1]
            receipt["predecessor_cache_sha256"] = "0" * 64
            receipt["versioned_cache_sha256"] = "0" * 64

        with self.assertRaises(ValueError):
            self.patched_validations(
                {
                    STAGED_CONFIG: mutate_both_config,
                    self.restart_path: mutate_both_restart,
                }
            )

    def test_reversed_cache_precipitation_sign_is_rejected(self):
        workflow.validate_config(STAGED_CONFIG)

        def mutate(receipt):
            old = receipt["predecessor"]["P_snow_m_s"][0]
            receipt["predecessor"]["P_snow_m_s"][0] = -old
            receipt["versioned"]["P_snow_m_s"][0] = old
            receipt["delta"]["P_snow"][0] = 2 * old

        def mutate_config(value):
            mutate(
                value["rebuilt_cache_formula_receipt"][0][
                    "boundary_formula_receipt"
                ]
            )

        def mutate_restart(value):
            mutate(
                value["rebuilt_cache_comparison"][0]["boundary_formula_receipt"]
            )

        with self.assertRaises(ValueError):
            self.patched_validations(
                {STAGED_CONFIG: mutate_config, self.restart_path: mutate_restart}
            )


if __name__ == "__main__":
    unittest.main()
