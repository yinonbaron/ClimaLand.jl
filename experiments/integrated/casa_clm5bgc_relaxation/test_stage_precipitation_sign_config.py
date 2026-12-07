#!/usr/bin/env python3

import copy
import os
import tempfile
import unittest

from stage_precipitation_sign_config import (
    CACHE_BOUNDARY_FORMULA_POLICY,
    EXPECTED_CACHE_DIFFERENCE_PATHS,
    PRECIPITATION_SIGN_POLICY,
    SCOPE,
    build_config,
    stage_config,
)
from workflow import load_json, sha256, write_json


class PrecipitationSignConfigTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = self.temporary.name
        self.predecessor = os.path.join(self.root, "predecessor.json")
        self.forcing = os.path.join(self.root, "forcing-v2.json")
        self.restart = os.path.join(self.root, "restart-v2.json")
        self.predecessor_forcing = os.path.join(self.root, "forcing-v1.json")
        self.predecessor_restart = os.path.join(self.root, "restart-v1.json")
        self.predecessor_provider = os.path.join(self.root, "provider-v1.jl")
        self.provider = os.path.join(self.root, "provider-v2.jl")
        self.output = os.path.join(self.root, "precipitation-v2-held.json")
        with open(self.predecessor_provider, "w", encoding="utf-8") as stream:
            stream.write("module PredecessorProvider\nend\n")
        with open(self.provider, "w", encoding="utf-8") as stream:
            stream.write("module VersionedProvider\nend\n")
        self.predecessor_provider_record = {
            "path": os.path.abspath(self.predecessor_provider),
            "sha256": sha256(self.predecessor_provider),
        }
        self.recovered_provider = {
            "schema": "climaland-casa-clm5bgc-recovered-predecessor-source-v1",
            "recovery_method": "exact_inverse_of_preserved_post_receipt_source_patches",
            "expected_legacy_receipt": copy.deepcopy(
                self.predecessor_provider_record
            ),
            "archive": copy.deepcopy(self.predecessor_provider_record),
            "legacy_manifest_unmodified": True,
        }
        write_json(
            self.predecessor_forcing,
            {"site_provider": self.predecessor_provider_record},
        )
        write_json(self.predecessor_restart, {"schema": "restart-v1"})
        self.predecessor_forcing_record = {
            "path": os.path.abspath(self.predecessor_forcing),
            "sha256": sha256(self.predecessor_forcing),
        }
        self.predecessor_restart_record = {
            "path": os.path.abspath(self.predecessor_restart),
            "sha256": sha256(self.predecessor_restart),
        }
        write_json(
            self.predecessor,
            {
                "schema": "climaland-casa-clm5bgc-relaxation-config-v1",
                "production_timestep_selected": False,
                "scientific_sentinel": [1, 2, 3],
                "forcing_cycle_manifest": self.predecessor_forcing_record,
                "initial_restart_bundle": self.predecessor_restart_record,
            },
        )
        self.policy = copy.deepcopy(PRECIPITATION_SIGN_POLICY)
        write_json(
            self.forcing,
            {
                "schema": "climaland-casa-clm5bgc-native-forcing-cycle-v2",
                "precipitation_sign_conversion": {"policy": self.policy},
                "site_provider": {
                    "path": os.path.abspath(self.provider),
                    "sha256": sha256(self.provider),
                },
            },
        )
        write_json(
            self.restart,
            {
                "schema": "climaland-casa-clm5bgc-native-restart-bundle-v2",
                "forcing_manifest": {
                    "path": os.path.abspath(self.forcing),
                    "sha256": sha256(self.forcing),
                },
                "site_provider": {
                    "path": os.path.abspath(self.provider),
                    "sha256": sha256(self.provider),
                },
                "predecessor_restart_bundle": self.predecessor_restart_record,
                "predecessor_forcing_manifest": self.predecessor_forcing_record,
                "predecessor_site_provider_receipt": self.predecessor_provider_record,
                "recovered_exact_predecessor_source": self.recovered_provider,
                "precipitation_sign_conversion": {"policy": self.policy},
                "rebuilt_cache_comparison": [
                    self.cache_comparison(site, paths)
                    for site, paths in EXPECTED_CACHE_DIFFERENCE_PATHS.items()
                ],
            },
        )

    def tearDown(self):
        self.temporary.cleanup()

    def arguments(self):
        return (
            self.predecessor,
            sha256(self.predecessor),
            self.forcing,
            sha256(self.forcing),
            self.restart,
            sha256(self.restart),
            self.provider,
            sha256(self.provider),
        )

    def cache_comparison(self, site, paths):
        receipt = {
            "accepted": True,
            "certified_changed_leaf_paths": list(paths),
        }
        if paths:
            receipt["formula"] = copy.deepcopy(
                CACHE_BOUNDARY_FORMULA_POLICY["formula"]
            )
        else:
            receipt["status"] = "not_applicable_bitwise_equal_cache"
        return {
            "site": site,
            "different_leaf_paths": list(paths),
            "boundary_formula_receipt": receipt,
        }

    def test_build_pins_v2_chain_and_disables_all_launches(self):
        config = build_config(*self.arguments())
        self.assertEqual(config["scientific_sentinel"], [1, 2, 3])
        self.assertEqual(config["bounded_experiment_scope"], SCOPE)
        self.assertFalse(config["production_timestep_selected"])
        for name in ("annual_run_enabled", "multisite_run_enabled", "production_run_enabled", "production_timestep_selected"):
            self.assertFalse(config["bounded_experiment_scope"][name])
        self.assertEqual(config["forcing_cycle_manifest"]["sha256"], sha256(self.forcing))
        self.assertEqual(config["initial_restart_bundle"]["sha256"], sha256(self.restart))
        self.assertEqual(config["site_provider"]["sha256"], sha256(self.provider))
        self.assertEqual(
            config["predecessor_forcing_cycle_manifest"],
            self.predecessor_forcing_record,
        )
        self.assertEqual(
            config["predecessor_initial_restart_bundle"],
            self.predecessor_restart_record,
        )
        self.assertEqual(
            config["predecessor_site_provider_receipt"],
            self.predecessor_provider_record,
        )
        self.assertEqual(
            config["recovered_exact_predecessor_source"],
            self.recovered_provider,
        )
        self.assertEqual(config["precipitation_sign_conversion"], {"policy": self.policy})
        self.assertEqual(
            config["cache_boundary_formula_policy"],
            CACHE_BOUNDARY_FORMULA_POLICY,
        )
        self.assertEqual(
            config["rebuilt_cache_formula_receipt"],
            load_json(self.restart)["rebuilt_cache_comparison"],
        )

    def test_atomic_staging_and_hash_mutations_fail_closed(self):
        expected = stage_config(self.output, *self.arguments())
        self.assertEqual(load_json(self.output), expected)
        with self.assertRaisesRegex(ValueError, "reuse"):
            stage_config(self.output, *self.arguments())
        arguments = list(self.arguments())
        for index in (1, 3, 5, 7):
            mutation = copy.deepcopy(arguments)
            mutation[index] = "0" * 64
            with self.assertRaisesRegex(ValueError, "changed"):
                build_config(*mutation)

    def test_consistent_spoofed_schemas_and_policy_fail_closed(self):
        for path, key, value, message in (
            (self.forcing, "schema", "climaland-casa-clm5bgc-native-forcing-cycle-v1", "forcing schema"),
            (self.restart, "schema", "climaland-casa-clm5bgc-native-restart-bundle-v1", "restart schema"),
        ):
            record = load_json(path)
            record[key] = value
            write_json(path, record)
            arguments = list(self.arguments())
            with self.assertRaisesRegex(ValueError, message):
                build_config(*arguments)
            record[key] = value.replace("v1", "v2")
            write_json(path, record)
        forcing = load_json(self.forcing)
        forcing["precipitation_sign_conversion"]["policy"]["conversion_count"] = 2
        write_json(self.forcing, forcing)
        restart = load_json(self.restart)
        restart["forcing_manifest"]["sha256"] = sha256(self.forcing)
        restart["precipitation_sign_conversion"] = copy.deepcopy(
            forcing["precipitation_sign_conversion"]
        )
        write_json(self.restart, restart)
        arguments = list(self.arguments())
        with self.assertRaisesRegex(ValueError, "approved precipitation sign policy"):
            build_config(*arguments)

    def test_recovered_predecessor_provider_is_materialized_and_cross_linked(self):
        for mutation, message in (
            (
                lambda value: value["archive"].__setitem__("sha256", "0" * 64),
                "checksum",
            ),
            (
                lambda value: value.__setitem__(
                    "expected_legacy_receipt",
                    {"path": "wrong", "sha256": "0" * 64},
                ),
                "receipt",
            ),
            (
                lambda value: value.__setitem__(
                    "legacy_manifest_unmodified", False
                ),
                "modified",
            ),
        ):
            restart = load_json(self.restart)
            mutation(restart["recovered_exact_predecessor_source"])
            write_json(self.restart, restart)
            with self.assertRaisesRegex(ValueError, message):
                build_config(*self.arguments())
            restart["recovered_exact_predecessor_source"] = copy.deepcopy(
                self.recovered_provider
            )
            write_json(self.restart, restart)

    def test_cache_boundary_formula_receipts_fail_closed(self):
        mutations = (
            lambda value: value.reverse(),
            lambda value: value[0]["boundary_formula_receipt"].__setitem__(
                "accepted", False
            ),
            lambda value: value[0]["boundary_formula_receipt"]["formula"].__setitem__(
                "top_boundary_heat", "changed"
            ),
            lambda value: value[1]["boundary_formula_receipt"].__setitem__(
                "status", "changed"
            ),
            lambda value: value[2]["boundary_formula_receipt"][
                "certified_changed_leaf_paths"
            ].pop(),
            lambda value: value[3]["different_leaf_paths"].clear(),
        )
        original = load_json(self.restart)["rebuilt_cache_comparison"]
        for mutate in mutations:
            restart = load_json(self.restart)
            mutate(restart["rebuilt_cache_comparison"])
            write_json(self.restart, restart)
            with self.assertRaisesRegex(ValueError, "cache boundary formula"):
                build_config(*self.arguments())
            restart["rebuilt_cache_comparison"] = copy.deepcopy(original)
            write_json(self.restart, restart)


if __name__ == "__main__":
    unittest.main()
