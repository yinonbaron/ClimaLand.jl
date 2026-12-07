#!/usr/bin/env python3

import copy
import json
import os
import tempfile
import unittest

from stage_constrained_matrix_config import (
    BOUNDED_EXPERIMENT_SCOPE,
    LEGACY_LOCAL_PHASE_CHANGE_POLICY,
    build_constrained_config,
    stage_constrained_config,
    validate_constrained_config,
)
from workflow import LOCAL_PHASE_CHANGE_POLICY, load_json, sha256, write_json


class ConstrainedMatrixConfigStagingTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = self.temporary.name
        self.predecessor = os.path.join(self.root, "relaxation_config.held.json")
        self.output = os.path.join(
            self.root, "relaxation_config.constrained-held.json"
        )
        write_json(
            self.predecessor,
            {
                "schema": "climaland-casa-clm5bgc-relaxation-config-v1",
                "issue": 93,
                "production_timestep_selected": False,
                "local_phase_change_policy": LEGACY_LOCAL_PHASE_CHANGE_POLICY,
                "sentinel_scientific_input": {"unchanged": [1, 2, 3]},
            },
        )
        self.predecessor_sha = sha256(self.predecessor)

    def tearDown(self):
        self.temporary.cleanup()

    def test_build_changes_only_reviewed_policy_and_receipts(self):
        config = build_constrained_config(
            self.predecessor, self.predecessor_sha
        )
        self.assertEqual(config["local_phase_change_policy"], LOCAL_PHASE_CHANGE_POLICY)
        self.assertFalse(config["production_timestep_selected"])
        self.assertEqual(
            config["bounded_experiment_scope"], BOUNDED_EXPERIMENT_SCOPE
        )
        self.assertEqual(
            config["predecessor_held_config"],
            {
                "path": os.path.abspath(self.predecessor),
                "sha256": self.predecessor_sha,
            },
        )
        self.assertEqual(
            config["sentinel_scientific_input"], {"unchanged": [1, 2, 3]}
        )
        validate_constrained_config(
            config, self.predecessor, self.predecessor_sha
        )

    def test_staging_is_atomic_deterministic_and_refuses_reuse(self):
        staged = stage_constrained_config(
            self.predecessor, self.output, self.predecessor_sha
        )
        self.assertEqual(staged, load_json(self.output))
        with open(self.output, encoding="utf-8") as stream:
            serialized = json.load(stream)
        self.assertEqual(serialized, staged)
        with self.assertRaisesRegex(ValueError, "reuse"):
            stage_constrained_config(
                self.predecessor, self.output, self.predecessor_sha
            )

    def test_predecessor_and_scope_mutations_fail_closed(self):
        with self.assertRaisesRegex(ValueError, "predecessor.*SHA"):
            build_constrained_config(self.predecessor, "0" * 64)

        predecessor = load_json(self.predecessor)
        predecessor["local_phase_change_policy"] = LOCAL_PHASE_CHANGE_POLICY
        write_json(self.predecessor, predecessor)
        with self.assertRaisesRegex(ValueError, "legacy.*policy"):
            build_constrained_config(self.predecessor, sha256(self.predecessor))

        predecessor["local_phase_change_policy"] = LEGACY_LOCAL_PHASE_CHANGE_POLICY
        write_json(self.predecessor, predecessor)
        predecessor_sha = sha256(self.predecessor)
        config = build_constrained_config(self.predecessor, predecessor_sha)
        mutations = []
        for path, value in (
            (("bounded_experiment_scope", "site"), "wet_tropical"),
            (("bounded_experiment_scope", "serialized"), False),
            (("bounded_experiment_scope", "annual_run_enabled"), True),
            (("bounded_experiment_scope", "multisite_run_enabled"), True),
            (("bounded_experiment_scope", "production_run_enabled"), True),
            (("bounded_experiment_scope", "production_timestep_selected"), True),
            (("predecessor_held_config", "sha256"), "f" * 64),
            (("local_phase_change_policy", "root_solver"), "unreviewed"),
        ):
            mutation = copy.deepcopy(config)
            mutation[path[0]][path[1]] = value
            mutations.append(mutation)
        unexpected = copy.deepcopy(config)
        unexpected["unreviewed"] = True
        mutations.append(unexpected)
        for mutation in mutations:
            with self.subTest(mutation=mutation):
                with self.assertRaisesRegex(ValueError, "constrained.*config"):
                    validate_constrained_config(
                        mutation, self.predecessor, predecessor_sha
                    )


if __name__ == "__main__":
    unittest.main()
