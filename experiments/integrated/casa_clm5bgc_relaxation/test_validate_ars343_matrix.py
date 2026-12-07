#!/usr/bin/env python3

import copy
import unittest

from validate_ars343_matrix import (
    expected_contract,
    validate_contract,
    validate_failure_state,
)


class ARS343MatrixContractTest(unittest.TestCase):
    def setUp(self):
        self.contract = expected_contract()

    def test_exact_reviewed_contract_is_accepted(self):
        validate_contract(self.contract)

    def test_integrator_and_scope_changes_fail_closed(self):
        changes = (
            ("site", "wet_tropical"),
            ("day_count", 35),
            ("integration_timestep_seconds", [900.0, 450.0]),
            ("production_timestep_selected", True),
        )
        for name, value in changes:
            with self.subTest(name=name):
                contract = copy.deepcopy(self.contract)
                contract[name] = value
                with self.assertRaises(ValueError):
                    validate_contract(contract)

        for name, value in (
            ("imex_algorithm", "ARS111"),
            ("newton_max_iterations", 1),
            ("jacobian_update_policy", "every_time_step"),
            ("nonlinear_checker", "enabled"),
            ("line_search", "enabled"),
        ):
            with self.subTest(name=name):
                contract = copy.deepcopy(self.contract)
                contract["integrator"][name] = value
                with self.assertRaises(ValueError):
                    validate_contract(contract)

    def test_corrected_input_hashes_are_immutable(self):
        for name in (
            "forcing_manifest_sha256",
            "restart_bundle_sha256",
            "provider_sha256",
        ):
            with self.subTest(name=name):
                contract = copy.deepcopy(self.contract)
                contract[name] = "0" * 64
                with self.assertRaises(ValueError):
                    validate_contract(contract)

    def test_failed_state_requires_value_layer_and_time(self):
        record = {
            "schema": "climaland-casa-clm5bgc-failed-hydrology-state-v1",
            "completed_step": 2,
            "time_seconds": 1800.0,
            "field": "soil.ϑ_l",
            "value": -0.1,
            "bottom_up_layer_index": 20,
            "top_down_layer_index": 1,
            "layer_count": 20,
            "roundoff_allowance_fraction": 64 * 2.220446049250313e-16,
        }
        validate_failure_state(record)
        for name in (
            "completed_step",
            "time_seconds",
            "field",
            "value",
            "bottom_up_layer_index",
            "top_down_layer_index",
            "layer_count",
        ):
            with self.subTest(name=name):
                changed = copy.deepcopy(record)
                del changed[name]
                with self.assertRaises(ValueError):
                    validate_failure_state(changed)


if __name__ == "__main__":
    unittest.main()
