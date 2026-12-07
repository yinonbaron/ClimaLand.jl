#!/usr/bin/env python3
"""Stage the versioned, fail-closed issue #93 bounded-matrix config."""

import argparse
import copy
import os
import sys

from workflow import LOCAL_PHASE_CHANGE_POLICY, load_json, sha256, write_json


LEGACY_LOCAL_PHASE_CHANGE_POLICY = {
    "enabled": True,
    "method": "local_conservative_backward_euler",
    "splitting": "first_order_lie_after_accepted_nonphase_ars111_step",
    "execution": "cpu_only_scalar_bisection",
    "phase_source": "ClimaLand.Soil.phase_change_source",
    "water_policy": "fixed_water_equivalent_storage",
    "energy_policy": "fixed_internal_energy",
    "root_solver": "deterministic_bisection",
    "tolerance_policy": "16eps_scale_aware_transfer_and_residual",
    "iteration_limit_policy": "twice_floating_point_precision_bits",
    "representability_policy": (
        "adjacent_finite_opposite_sign_bracket_minimum_residual_endpoint"
    ),
}
BOUNDED_EXPERIMENT_SCOPE = {
    "experiment": "bounded_local_be_matrix",
    "site": "temperate_freezethaw",
    "day_count": 34,
    "integration_timestep_seconds": [900.0, 450.0, 225.0],
    "serialized": True,
    "production_timestep_selected": False,
    "annual_run_enabled": False,
    "multisite_run_enabled": False,
    "production_run_enabled": False,
}


def build_constrained_config(predecessor_path, expected_predecessor_sha256):
    predecessor = os.path.abspath(predecessor_path)
    if not os.path.isfile(predecessor):
        raise ValueError("predecessor held config is absent")
    actual_sha = sha256(predecessor)
    if actual_sha != expected_predecessor_sha256:
        raise ValueError("predecessor held config SHA-256 changed")
    config = load_json(predecessor)
    if config.get("schema") != "climaland-casa-clm5bgc-relaxation-config-v1":
        raise ValueError("predecessor held config schema changed")
    if config.get("issue") != 93:
        raise ValueError("predecessor held config issue changed")
    if config.get("production_timestep_selected") is not False:
        raise ValueError("predecessor production timestep must remain unselected")
    if config.get("local_phase_change_policy") != LEGACY_LOCAL_PHASE_CHANGE_POLICY:
        raise ValueError("predecessor legacy local phase policy changed")

    constrained = copy.deepcopy(config)
    constrained["local_phase_change_policy"] = copy.deepcopy(
        LOCAL_PHASE_CHANGE_POLICY
    )
    constrained["predecessor_held_config"] = {
        "path": predecessor,
        "sha256": actual_sha,
    }
    constrained["bounded_experiment_scope"] = copy.deepcopy(
        BOUNDED_EXPERIMENT_SCOPE
    )
    return constrained


def validate_constrained_config(
    config, predecessor_path, expected_predecessor_sha256
):
    expected = build_constrained_config(
        predecessor_path, expected_predecessor_sha256
    )
    if config != expected:
        raise ValueError("constrained matrix config changed")
    return config


def stage_constrained_config(
    predecessor_path, output_path, expected_predecessor_sha256
):
    output = os.path.abspath(output_path)
    if os.path.exists(output) or os.path.exists(output + ".tmp"):
        raise ValueError("refusing to reuse constrained matrix config output")
    config = build_constrained_config(
        predecessor_path, expected_predecessor_sha256
    )
    write_json(output, config)
    validate_constrained_config(
        load_json(output), predecessor_path, expected_predecessor_sha256
    )
    return config


def main(arguments=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("predecessor")
    parser.add_argument("output")
    parser.add_argument("expected_predecessor_sha256")
    args = parser.parse_args(arguments)
    try:
        stage_constrained_config(
            args.predecessor,
            args.output,
            args.expected_predecessor_sha256,
        )
    except (OSError, TypeError, ValueError) as error:
        print(f"constrained matrix config staging failed: {error}", file=sys.stderr)
        return 1
    print(f"{args.output} {sha256(args.output)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
