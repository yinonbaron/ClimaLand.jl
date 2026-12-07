#!/usr/bin/env python3
"""Test-only deterministic implementation of the native year-runner contract."""

import argparse
import json
import math
import os
import sys

from workflow import (
    ACTIVE_LAYER_POLICY,
    BUDGETS,
    DECOMPOSITION_ENVIRONMENT,
    DEPTH_POOLS,
    DIAGNOSTIC_SCHEMA,
    FLUXES,
    HDF5_SIGNATURE,
    HYDROLOGY_INVARIANT_POLICY,
    HYDROLOGY_INVARIANT_SCHEMA,
    LOCAL_PHASE_CHANGE_POLICY,
    LOCAL_PHASE_CHANGE_SCHEMA,
    LITTER_INPUTS,
    MODEL_POLICY,
    MONTH_LENGTHS,
    PROVENANCE_SCHEMA,
    RESTART_SCHEMA,
    SCIENTIFIC_POLICY,
    SITES,
    STOCKS,
    YEAR_SCHEMA,
    YEAR_SECONDS,
    capture_git_source_state,
    load_json,
    sha256,
    validate_restart_bundle,
    write_json,
)


GEOMETRY = {
    "orientation": "surface_to_bedrock",
    "layer_count": 3,
    "face_count": 4,
    "face_depth_m": [0.0, 0.2, 0.6, 1.0],
    "layer_center_depth_m": [0.1, 0.4, 0.8],
    "layer_thickness_m": [0.2, 0.4, 0.4],
    "bedrock_depth_m": 0.6,
    "below_bedrock_layer": [False, False, True],
    "blocked_bedrock_face": [False, False, True, True],
}
ACTIVE_SOIL_DEPTH = 0.6


def monthly_ranges():
    first_days = []
    last_days = []
    day = 1
    for length in MONTH_LENGTHS:
        first_days.append(day)
        last_days.append(day + length - 1)
        day += length
    return first_days, last_days


def aggregate(values, first_days, last_days, reducer=sum):
    return [reducer(values[first - 1:last]) for first, last in zip(first_days, last_days)]


def sum_rows(rows):
    return [sum(values) for values in zip(*rows)]


def mean_rows(rows):
    return [sum(values) / len(rows) for values in zip(*rows)]


def aggregate_rows(values, first_days, last_days, reducer):
    return [
        reducer(values[first - 1:last])
        for first, last in zip(first_days, last_days)
    ]


def synthetic_diagnostics(
    site, phase, year, absolute_year, integration_timestep_seconds=1800
):
    site_offset = SITES.index(site) * 0.01
    decay = float(os.environ.get("CLIMALAND_SYNTHETIC_RELAXATION_DECAY", "0.1"))
    residual = decay ** absolute_year
    stock_end = {
        name: 1.0 + site_offset + index * 0.02 + residual
        for index, name in enumerate(STOCKS)
    }
    annual_flux = {
        name: 0.5 + site_offset + index * 0.01 + residual
        for index, name in enumerate(FLUXES)
    }
    daily_stock = {
        name: [value - residual * (365 - day) / 365 for day in range(1, 366)]
        for name, value in stock_end.items()
    }
    daily_flux = {
        name: [value / 365 for _ in range(365)] for name, value in annual_flux.items()
    }
    daily_budget = {name: [0.0] * 365 for name in BUDGETS}
    daily_depth_pool = {
        name: [
            [value / ACTIVE_SOIL_DEPTH, value / ACTIVE_SOIL_DEPTH, 0.0]
            for value in daily_stock[name]
        ]
        for name in DEPTH_POOLS
    }
    daily_surface_litter = {name: [] for name in LITTER_INPUTS}
    daily_mapped_litter = {name: [] for name in LITTER_INPUTS}
    for day in range(365):
        leaf = daily_flux["leaf_litter"][day]
        wood = daily_flux["wood_litter"][day]
        root = daily_flux["fine_root_litter"][day]
        surface = {
            "c_litter_metabolic": 0.4 * (leaf + root),
            "c_litter_cellulose": 0.35 * (leaf + root) + 0.2 * wood,
            "c_litter_lignin": 0.25 * (leaf + root) + 0.2 * wood,
            "c_cwd": 0.6 * wood,
        }
        for name in LITTER_INPUTS:
            daily_surface_litter[name].append(surface[name])
            concentration = surface[name] / ACTIVE_SOIL_DEPTH
            daily_mapped_litter[name].append([concentration, concentration, 0.0])
    daily_environment = {name: [] for name in DECOMPOSITION_ENVIRONMENT}
    daily_diffusivity = []
    for day in range(1, 366):
        seasonal = abs(183 - day) / 182
        environment = {
            "soil_temperature_K": [282.0 - 4.0 * seasonal, 279.0 - 3.0 * seasonal, 275.0],
            "soil_water_potential_MPa": [-0.2 - seasonal, -0.4 - seasonal, -2.0],
            "temperature_factor": [0.8 - 0.2 * seasonal, 0.7 - 0.2 * seasonal, 0.4],
            "water_factor": [0.9 - 0.3 * seasonal, 0.8 - 0.3 * seasonal, 0.4],
            "depth_factor": [1.0, 0.8, 0.5],
            "anoxia_factor": [0.9, 0.85, 0.7],
            "fpi": [0.95, 0.9, 0.8],
            "decomposition_rate_s_1": [1.0e-8, 6.0e-9, 0.0],
        }
        for name in DECOMPOSITION_ENVIRONMENT:
            daily_environment[name].append(environment[name])
        daily_diffusivity.append([1.0e-7, 8.0e-8, 0.0, 0.0])
    active = [0.5 + 0.25 * day / 365 for day in range(1, 366)]
    current_maximum = []
    running = 0.0
    for value in active:
        running = max(running, value)
        current_maximum.append(running)
    previous_maximum = [0.7 + 0.001 * max(0, absolute_year - 1)] * 365
    minimum_pool = [0.01] * 365
    first_days, last_days = monthly_ranges()
    monthly_stock = {
        name: [values[last - 1] for last in last_days]
        for name, values in daily_stock.items()
    }
    monthly_flux = {
        name: aggregate(values, first_days, last_days)
        for name, values in daily_flux.items()
    }
    monthly_budget = {
        name: aggregate(values, first_days, last_days)
        for name, values in daily_budget.items()
    }
    monthly_depth_pool = {
        name: [values[last - 1] for last in last_days]
        for name, values in daily_depth_pool.items()
    }
    monthly_surface_litter = {
        name: aggregate(values, first_days, last_days)
        for name, values in daily_surface_litter.items()
    }
    monthly_mapped_litter = {
        name: aggregate_rows(values, first_days, last_days, sum_rows)
        for name, values in daily_mapped_litter.items()
    }
    monthly_environment = {
        name: aggregate_rows(values, first_days, last_days, mean_rows)
        for name, values in daily_environment.items()
    }
    monthly_diffusivity = aggregate_rows(
        daily_diffusivity, first_days, last_days, mean_rows
    )
    monthly = {
        "month": list(range(1, 13)),
        "first_day": first_days,
        "last_day": last_days,
        "end_stock_kgC_m2": monthly_stock,
        "flux_kgC_m2": monthly_flux,
        "budget_residual_kgC_m2": monthly_budget,
        "active_layer_depth_m": aggregate(active, first_days, last_days, max),
        "current_year_maximum_active_layer_depth_m": aggregate(
            current_maximum, first_days, last_days, max
        ),
        "previous_year_maximum_active_layer_depth_m": aggregate(
            previous_maximum, first_days, last_days, max
        ),
        "minimum_pool_kgC_m3": aggregate(minimum_pool, first_days, last_days, min),
        "end_depth_pool_kgC_m3": monthly_depth_pool,
        "surface_litter_input_kgC_m2": monthly_surface_litter,
        "mapped_litter_input_kgC_m3": monthly_mapped_litter,
        "decomposition_environment": monthly_environment,
        "face_diffusivity_m2_s": monthly_diffusivity,
    }
    return {
        "schema": DIAGNOSTIC_SCHEMA,
        "site": site,
        "phase": phase,
        "year_index": year,
        "calendar": "365_day",
        "geometry": GEOMETRY,
        "per_step_hydrology_invariants": {
            "schema": HYDROLOGY_INVARIANT_SCHEMA,
            "policy": HYDROLOGY_INVARIANT_POLICY,
            "forcing_interval_seconds": 1800,
            "integration_timestep_seconds": integration_timestep_seconds,
            "checked_state_count": int(
                YEAR_SECONDS / integration_timestep_seconds
            )
            + 1,
            "expected_state_count": int(
                YEAR_SECONDS / integration_timestep_seconds
            )
            + 1,
            "all_finite": True,
            "minimum_reconstructed_temperature_K": 270.0,
            "maximum_reconstructed_temperature_K": 285.0,
            "minimum_augmented_liquid_fraction": 0.1,
            "minimum_ice_fraction": 0.0,
            "accepted": True,
        },
        "local_phase_change": {
            "schema": LOCAL_PHASE_CHANGE_SCHEMA,
            "policy": LOCAL_PHASE_CHANGE_POLICY,
            "configured_timestep_seconds": integration_timestep_seconds,
            "expected_layer_count": GEOMETRY["layer_count"],
            "removed_explicit_phase_change_source_count": 1,
            "completed_step_count": int(
                YEAR_SECONDS / integration_timestep_seconds
            ),
            "layer_solve_count": int(
                YEAR_SECONDS / integration_timestep_seconds
            )
            * GEOMETRY["layer_count"],
            "phase_active_count": 0,
            "bound_active_count": 0,
            "representability_limited_count": 0,
            "representability_certificate_checked_count": 0,
            "representability_certificate_invalid_count": 0,
            "residual_tolerance_exceeded_count": 0,
            "certified_representability_residual_tolerance_exceeded_count": 0,
            "uncertified_residual_tolerance_exceeded_count": 0,
            "maximum_iterations": 0,
            "maximum_absolute_residual": 0.0,
            "maximum_residual_tolerance": 16 * math.ulp(1.0),
            "maximum_residual_to_tolerance_ratio": 0.0,
            "maximum_representability_residual_to_tolerance_ratio": 0.0,
            "maximum_representability_certificate": None,
            "maximum_absolute_phase_transfer_liquid_fraction": 0.0,
            "maximum_absolute_water_equivalent_error": 0.0,
            "maximum_water_equivalent_tolerance": 16 * math.ulp(1.0),
            "maximum_water_equivalent_error_to_tolerance_ratio": 0.0,
            "maximum_absolute_internal_energy_error_J_m3": 0.0,
            "internal_energy_tolerance_J_m3": 0.0,
            "conservation_tolerance_policy": "16eps_scale_aware_water_and_bitwise_internal_energy",
            "residual_acceptance_policy": "residual_tolerance_or_adjacent_sign_change_representability_certificate",
            "last_callback_timestep_seconds": integration_timestep_seconds,
            "last_pre_phase_active_layer_depth_m": ACTIVE_SOIL_DEPTH,
            "last_post_phase_active_layer_depth_m": ACTIVE_SOIL_DEPTH,
            "accepted": True,
        },
        "daily": {
            "day": list(range(1, 366)),
            "end_stock_kgC_m2": daily_stock,
            "flux_kgC_m2": daily_flux,
            "budget_residual_kgC_m2": daily_budget,
            "active_layer_depth_m": active,
            "current_year_maximum_active_layer_depth_m": current_maximum,
            "previous_year_maximum_active_layer_depth_m": previous_maximum,
            "minimum_pool_kgC_m3": minimum_pool,
            "end_depth_pool_kgC_m3": daily_depth_pool,
            "surface_litter_input_kgC_m2": daily_surface_litter,
            "mapped_litter_input_kgC_m3": daily_mapped_litter,
            "decomposition_environment": daily_environment,
            "face_diffusivity_m2_s": daily_diffusivity,
        },
        "monthly": monthly,
        "annual": {
            "end_stock_kgC_m2": stock_end,
            "flux_kgC_m2": annual_flux,
            "budget_residual_kgC_m2": {name: 0.0 for name in BUDGETS},
            "maximum_active_layer_depth_m": max(active),
            "end_current_year_maximum_active_layer_depth_m": current_maximum[-1],
            "end_previous_year_maximum_active_layer_depth_m": previous_maximum[-1],
            "minimum_pool_kgC_m3": min(minimum_pool),
            "end_depth_pool_kgC_m3": {
                name: [values[-1]] for name, values in daily_depth_pool.items()
            },
            "surface_litter_input_kgC_m2": {
                name: [sum(values)] for name, values in daily_surface_litter.items()
            },
            "mapped_litter_input_kgC_m3": {
                name: [sum_rows(values)] for name, values in daily_mapped_litter.items()
            },
            "decomposition_environment": {
                name: [mean_rows(values)] for name, values in daily_environment.items()
            },
            "face_diffusivity_m2_s": [mean_rows(daily_diffusivity)],
        },
    }


def write_restart(output, time_seconds, phase, year, initialization_receipt):
    restart_directory = os.path.join(output, "restart")
    os.makedirs(restart_directory, exist_ok=True)
    entries = []
    for site in SITES:
        relative = os.path.join("restart", f"{site}.hdf5")
        path = os.path.join(output, relative)
        with open(path, "wb") as stream:
            stream.write(HDF5_SIGNATURE)
            stream.write(f"synthetic {phase} {year} {site} {time_seconds}\n".encode("ascii"))
        entries.append({"site": site, "path": relative, "sha256": sha256(path)})
    bundle_path = os.path.join(output, "restart_bundle.json")
    write_json(
        bundle_path,
        {
            "schema": RESTART_SCHEMA,
            "site_order": list(SITES),
            "time_seconds": time_seconds,
            "representation": "standard ClimaLand HDF5 prognostic FieldVector per site",
            "contains_active_layer_memory": True,
            "initialization_receipt": initialization_receipt,
            "site_restart": entries,
        },
    )
    return bundle_path


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--config", required=True)
    parser.add_argument("--phase", choices=("relaxation", "production"), required=True)
    parser.add_argument("--year", type=int, required=True)
    parser.add_argument("--input-restart", required=True)
    parser.add_argument("--input-restart-sha256", required=True)
    parser.add_argument("--start-time-seconds", type=int, required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()
    input_bundle = validate_restart_bundle(
        args.input_restart,
        args.input_restart_sha256,
        args.start_time_seconds,
    )
    config = load_json(args.config)
    time_stepping = config["time_stepping"]
    os.makedirs(args.output, exist_ok=True)
    source_state = capture_git_source_state(args.output)
    absolute_year = args.start_time_seconds // YEAR_SECONDS + 1
    diagnostics = []
    for site in SITES:
        relative = f"diagnostics_{site}.json"
        path = os.path.join(args.output, relative)
        write_json(
            path,
            synthetic_diagnostics(
                site,
                args.phase,
                args.year,
                absolute_year,
                time_stepping["integration_timestep_seconds"],
            ),
        )
        diagnostics.append({"site": site, "path": relative, "sha256": sha256(path)})
    restart = write_restart(
        args.output,
        args.start_time_seconds + YEAR_SECONDS,
        args.phase,
        args.year,
        input_bundle["initialization_receipt"],
    )
    annual = config["annual_hybrid_evidence"]
    forcing = config["forcing_cycle_manifest"]
    provenance_path = os.path.join(args.output, "runner_provenance.json")
    write_json(
        provenance_path,
        {
            "schema": PROVENANCE_SCHEMA,
            "runner_source": "synthetic_year_runner.py; test-only, no scientific claim",
            "runner_source_sha256": sha256(__file__),
            "site_provider": "synthetic_year_runner.py; test-only provider",
            "site_provider_sha256": sha256(__file__),
            "climaland_revision": source_state["head_revision"],
            "source_state": source_state,
            "julia_version": "not-run; synthetic Python contract test",
            "model_policy": MODEL_POLICY,
            "active_layer_policy": ACTIVE_LAYER_POLICY,
            "scientific_policy": SCIENTIFIC_POLICY,
            "time_stepping": time_stepping,
            "forcing_interval_seconds": time_stepping[
                "forcing_interval_seconds"
            ],
            "timestep_seconds_by_site": {
                site: time_stepping["integration_timestep_seconds"]
                for site in SITES
            },
            "initialization_policy": input_bundle["initialization_receipt"][
                "policy"
            ],
            "initialization_receipt": input_bundle["initialization_receipt"],
            "hydrology_invariant_policy": HYDROLOGY_INVARIANT_POLICY,
            "local_phase_change_policy": LOCAL_PHASE_CHANGE_POLICY,
            "production_timestep_selected": config[
                "production_timestep_selected"
            ],
        },
    )
    manifest = {
        "schema": YEAR_SCHEMA,
        "phase": args.phase,
        "year_index": args.year,
        "calendar": "365_day",
        "day_count": 365,
        "source_config_sha256": sha256(args.config),
        "annual_hybrid_report_sha256": annual["sha256"],
        "forcing_cycle_manifest_sha256": forcing["sha256"],
        "input_restart_bundle_sha256": args.input_restart_sha256,
        "start_time_seconds": args.start_time_seconds,
        "end_time_seconds": args.start_time_seconds + YEAR_SECONDS,
        "model_policy": MODEL_POLICY,
        "active_layer_policy": ACTIVE_LAYER_POLICY,
        "scientific_policy": SCIENTIFIC_POLICY,
        "time_stepping": time_stepping,
        "hydrology_invariant_policy": HYDROLOGY_INVARIANT_POLICY,
        "local_phase_change_policy": LOCAL_PHASE_CHANGE_POLICY,
        "production_timestep_selected": config["production_timestep_selected"],
        "runner_provenance": {
            "path": os.path.basename(provenance_path),
            "sha256": sha256(provenance_path),
        },
        "output_restart_bundle": {
            "path": os.path.basename(restart),
            "sha256": sha256(restart),
        },
        "site_diagnostics": diagnostics,
    }
    write_json(os.path.join(args.output, "year_manifest.json"), manifest)
    return 0


if __name__ == "__main__":
    sys.exit(main())
