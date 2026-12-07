#!/usr/bin/env python3
"""Fail-closed validator for the bounded issue #93 ARS343 extension."""

import argparse
import hashlib
import json
import math
import sys

from validate_ars343_matrix import FIELDS, close, finite_vector, l2_difference


SCHEMA = "climaland-casa-clm5bgc-ars343-bounded-refinement-extension-v1"
SOURCE_REPORT = (
    "/work/yinonmb/climaland-casa-clm5bgc/issue93_ars343_matrix/ars343_matrix.json"
)
SOURCE_REPORT_SHA = "04d6dd4bc4afd5de9d36b974d0c11b93abe275138a9129f4464caebb749d9351"
TIMESTEPS = [450.0, 225.0, 112.5]
ROUNDOFF_ALLOWANCE = 64 * math.ulp(1.0)


def sha256sum(path):
    digest = hashlib.sha256()
    with open(path, "rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def validate_report(report):
    if report.get("schema") != SCHEMA:
        raise ValueError("ARS343 extension schema changed")
    expected = {
        "site": "temperate_freezethaw",
        "day_count": 34,
        "forcing_interval_seconds": 1800,
        "integration_timestep_seconds": TIMESTEPS,
        "new_integration_timestep_seconds": 112.5,
        "source_matrix_report_sha256": SOURCE_REPORT_SHA,
        "production_timestep_selected": False,
    }
    for name, value in expected.items():
        if report.get(name) != value:
            raise ValueError(f"ARS343 extension contract changed: {name}")
    if sha256sum(SOURCE_REPORT) != SOURCE_REPORT_SHA:
        raise ValueError("source ARS343 matrix report changed")
    with open(SOURCE_REPORT, encoding="utf-8") as stream:
        source = json.load(stream)
    if report.get("integrator") != source.get("integrator"):
        raise ValueError("ARS343 extension integrator changed")
    event = report.get("event_alignment", {})
    if event != {
        "initial_time_seconds": 0,
        "forcing_record_boundaries_aligned": True,
        "daily_boundaries_aligned": True,
        "rate_sampling": "start of every integration step before stepping",
        "endpoint_seconds": 34 * 86400,
    }:
        raise ValueError("ARS343 extension event alignment changed")

    levels = report.get("level", [])
    if [level.get("integration_timestep_seconds") for level in levels] != TIMESTEPS:
        raise ValueError("ARS343 extension levels changed")
    source_levels = {
        level["integration_timestep_seconds"]: level for level in source["level"]
    }
    if levels[:2] != [source_levels[450.0], source_levels[225.0]]:
        raise ValueError("ARS343 extension did not reuse source levels exactly")
    fine = levels[2]
    steps = round(34 * 86400 / 112.5)
    if (
        fine.get("accepted") is not True
        or fine.get("requested_steps") != steps
        or fine.get("completed_steps") != steps
        or fine.get("completed_time_seconds") != 34 * 86400
    ):
        raise ValueError("ARS343 112.5s level did not complete")
    if not math.isfinite(fine.get("minimum_temperature_K", math.nan)) or not math.isfinite(
        fine.get("maximum_temperature_K", math.nan)
    ):
        raise ValueError("ARS343 extension temperature reconstruction is nonfinite")
    if fine["minimum_temperature_K"] > fine["maximum_temperature_K"]:
        raise ValueError("ARS343 extension temperature extrema are reversed")
    if fine.get("minimum_augmented_liquid_fraction", -math.inf) < -ROUNDOFF_ALLOWANCE:
        raise ValueError("ARS343 extension liquid fraction is negative beyond roundoff")
    if fine.get("minimum_ice_fraction", -math.inf) < -ROUNDOFF_ALLOWANCE:
        raise ValueError("ARS343 extension ice fraction is negative beyond roundoff")
    invariants = fine.get("per_step_hydrology_invariants", {})
    if (
        invariants.get("accepted") is not True
        or invariants.get("checked_state_count") != steps + 1
        or invariants.get("expected_state_count") != steps + 1
        or invariants.get("all_finite") is not True
    ):
        raise ValueError("ARS343 extension per-step invariant coverage changed")
    for key in FIELDS.values():
        finite_vector(fine.get(key), f"ARS343 112.5s {key}")

    comparisons = report.get("comparison", [])
    if len(comparisons) != 2:
        raise ValueError("ARS343 extension comparisons changed")
    absolute_errors = []
    for index, comparison in enumerate(comparisons):
        coarse = levels[index]
        refined = levels[index + 1]
        if (
            comparison.get("coarse_timestep_seconds")
            != coarse["integration_timestep_seconds"]
            or comparison.get("fine_timestep_seconds")
            != refined["integration_timestep_seconds"]
        ):
            raise ValueError("ARS343 extension comparison identity changed")
        errors = {}
        for name, key in FIELDS.items():
            coarse_values = finite_vector(coarse[key], f"coarse {name}")
            fine_values = finite_vector(refined[key], f"fine {name}")
            if len(coarse_values) != len(fine_values):
                raise ValueError(f"ARS343 extension {name} vector width changed")
            absolute = l2_difference(coarse_values, fine_values)
            recorded = comparison.get("norm", {}).get(name, {})
            if not close(recorded.get("absolute_l2", math.nan), absolute):
                raise ValueError(f"ARS343 extension {name} L2 norm changed")
            errors[name] = absolute
        absolute_errors.append(errors)
    ratios = report.get("coarse_to_fine_error_reduction_ratio", {})
    calculated = {
        name: absolute_errors[0][name] / max(absolute_errors[1][name], math.ulp(1.0))
        for name in FIELDS
    }
    for name, value in calculated.items():
        if not close(ratios.get(name, math.nan), value):
            raise ValueError(f"ARS343 extension {name} refinement ratio changed")
    decision = all(value > 1 for value in calculated.values())
    if report.get("all_family_l2_decrease") is not decision:
        raise ValueError("ARS343 extension convergence decision changed")
    return report


def main(arguments=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("report")
    args = parser.parse_args(arguments)
    try:
        with open(args.report, encoding="utf-8") as stream:
            validate_report(json.load(stream))
    except (KeyError, OSError, TypeError, ValueError, json.JSONDecodeError) as error:
        print(f"ARS343 extension validation failed closed: {error}", file=sys.stderr)
        return 1
    print("ARS343 bounded 112.5s extension accepted structurally")
    return 0


if __name__ == "__main__":
    sys.exit(main())
