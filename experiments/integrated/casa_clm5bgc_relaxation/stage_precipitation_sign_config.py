#!/usr/bin/env python3
"""Stage the held issue #93 precipitation-sign diagnostic config."""

import copy
import os

from workflow import load_json, sha256, write_json


SCOPE = {
    "experiment": "bounded_precipitation_sign_replay_and_matrix",
    "site": "temperate_freezethaw",
    "day_count": 34,
    "integration_timestep_seconds": [900.0, 450.0, 225.0],
    "serialized": True,
    "production_timestep_selected": False,
    "annual_run_enabled": False,
    "multisite_run_enabled": False,
    "production_run_enabled": False,
}
FORCING_SCHEMA = "climaland-casa-clm5bgc-native-forcing-cycle-v2"
RESTART_SCHEMA = "climaland-casa-clm5bgc-native-restart-bundle-v2"
PRECIPITATION_SIGN_POLICY = {
    "schema": "climaland-casa-clm5bgc-precipitation-sign-v1",
    "conversion_location": "stage_native_forcing.write_site",
    "conversion_count": 1,
    "source_variables": ["RAIN", "SNOW"],
    "source_units": "mm s-1",
    "source_sign_convention": "nonnegative_downward",
    "native_variables": [
        "liquid_precipitation_m_s",
        "snow_precipitation_m_s",
    ],
    "native_units": "m s-1",
    "native_sign_convention": "negative_downward_into_soil",
    "formula": "native=-source*1e-3",
    "zero_normalization": "positive_zero",
}
EXPECTED_CACHE_DIFFERENCE_PATHS = {
    "temperate_freezethaw": ["p.drivers.P_snow"],
    "semiarid_drydown": [],
    "wet_tropical": [
        "p.drivers.P_liq",
        "p.soil.infiltration",
        "p.soil.top_bc.heat",
        "p.soil.top_bc.water",
    ],
    "boreal_permafrost": ["p.drivers.P_snow"],
}
CACHE_BOUNDARY_FORMULA_POLICY = {
    "schema": "climaland-casa-clm5bgc-cache-boundary-formula-policy-v1",
    "acceptance": "observed changed leaf paths require exact per-site formula certification",
    "formula": {
        "native_precipitation": "source_zero ? +0.0 : -source",
        "surface_runoff": "R_s = abs(P_liq - infiltration)",
        "top_boundary_water": "water = infiltration + vapor_flux_liq",
        "top_boundary_heat": "heat = R_n + lhf + shf + infiltration * liquid_internal_energy",
    },
    "expected_changed_leaf_paths": EXPECTED_CACHE_DIFFERENCE_PATHS,
}


def artifact(path, expected_sha, label):
    resolved = os.path.abspath(path)
    if not os.path.isfile(resolved) or sha256(resolved) != expected_sha:
        raise ValueError(f"{label} changed")
    return {"path": resolved, "sha256": expected_sha}


def validate_cache_boundary_formula_receipts(restart_bundle):
    comparisons = restart_bundle.get("rebuilt_cache_comparison", ())
    expected_sites = list(EXPECTED_CACHE_DIFFERENCE_PATHS)
    if [record.get("site") for record in comparisons] != expected_sites:
        raise ValueError("cache boundary formula site coverage changed")
    for comparison in comparisons:
        site = comparison["site"]
        expected_paths = EXPECTED_CACHE_DIFFERENCE_PATHS[site]
        observed = comparison.get("different_leaf_paths")
        receipt = comparison.get("boundary_formula_receipt", {})
        if observed != expected_paths:
            raise ValueError(f"cache boundary formula paths changed for {site}")
        if receipt.get("accepted") is not True:
            raise ValueError(f"cache boundary formula acceptance changed for {site}")
        if receipt.get("certified_changed_leaf_paths") != observed:
            raise ValueError(f"cache boundary formula certification changed for {site}")
        if observed:
            if receipt.get("formula") != CACHE_BOUNDARY_FORMULA_POLICY["formula"]:
                raise ValueError(f"cache boundary formula equations changed for {site}")
        elif receipt.get("status") != "not_applicable_bitwise_equal_cache":
            raise ValueError(f"cache boundary formula no-change status changed for {site}")
    return comparisons


def build_config(
    predecessor,
    predecessor_sha,
    forcing,
    forcing_sha,
    restart,
    restart_sha,
    provider,
    provider_sha,
):
    predecessor_record = artifact(predecessor, predecessor_sha, "predecessor config")
    forcing_record = artifact(forcing, forcing_sha, "v2 forcing manifest")
    restart_record = artifact(restart, restart_sha, "v2 restart bundle")
    provider_record = artifact(provider, provider_sha, "v2 site provider")
    config = copy.deepcopy(load_json(predecessor_record["path"]))
    if config.get("production_timestep_selected") is not False:
        raise ValueError("predecessor production timestep is selected")
    predecessor_forcing = config["forcing_cycle_manifest"]
    predecessor_restart = config["initial_restart_bundle"]
    artifact(
        predecessor_forcing["path"],
        predecessor_forcing["sha256"],
        "predecessor forcing manifest",
    )
    artifact(
        predecessor_restart["path"],
        predecessor_restart["sha256"],
        "predecessor restart bundle",
    )
    forcing_manifest = load_json(forcing_record["path"])
    restart_bundle = load_json(restart_record["path"])
    if forcing_manifest.get("schema") != FORCING_SCHEMA:
        raise ValueError("v2 forcing schema changed")
    if restart_bundle.get("schema") != RESTART_SCHEMA:
        raise ValueError("v2 restart schema changed")
    conversion = forcing_manifest.get("precipitation_sign_conversion", {})
    if conversion.get("policy") != PRECIPITATION_SIGN_POLICY:
        raise ValueError("approved precipitation sign policy changed")
    if forcing_manifest["site_provider"] != provider_record:
        raise ValueError("v2 forcing provider receipt changed")
    if restart_bundle["site_provider"] != provider_record:
        raise ValueError("v2 restart provider receipt changed")
    if restart_bundle["forcing_manifest"] != forcing_record:
        raise ValueError("v2 restart forcing receipt changed")
    if restart_bundle["predecessor_restart_bundle"] != predecessor_restart:
        raise ValueError("predecessor restart receipt changed")
    if restart_bundle["predecessor_forcing_manifest"] != predecessor_forcing:
        raise ValueError("predecessor forcing receipt changed")
    predecessor_provider = load_json(predecessor_forcing["path"])["site_provider"]
    if restart_bundle["predecessor_site_provider_receipt"] != predecessor_provider:
        raise ValueError("predecessor provider receipt changed")
    recovered_provider = restart_bundle.get("recovered_exact_predecessor_source", {})
    if recovered_provider.get("expected_legacy_receipt") != predecessor_provider:
        raise ValueError("recovered predecessor provider receipt changed")
    if recovered_provider.get("legacy_manifest_unmodified") is not True:
        raise ValueError("legacy predecessor evidence was modified")
    archived_provider = recovered_provider.get("archive", {})
    if archived_provider.get("sha256") != predecessor_provider["sha256"]:
        raise ValueError("recovered predecessor provider checksum changed")
    artifact(
        archived_provider.get("path", ""),
        archived_provider.get("sha256", ""),
        "recovered predecessor provider",
    )
    if (
        restart_bundle["precipitation_sign_conversion"]
        != forcing_manifest["precipitation_sign_conversion"]
    ):
        raise ValueError("precipitation sign receipt changed")
    cache_formula_receipts = validate_cache_boundary_formula_receipts(restart_bundle)
    config["predecessor_precipitation_config"] = predecessor_record
    config["predecessor_forcing_cycle_manifest"] = copy.deepcopy(
        predecessor_forcing
    )
    config["predecessor_initial_restart_bundle"] = copy.deepcopy(
        predecessor_restart
    )
    config["predecessor_site_provider_receipt"] = copy.deepcopy(
        predecessor_provider
    )
    config["recovered_exact_predecessor_source"] = copy.deepcopy(
        recovered_provider
    )
    config["forcing_cycle_manifest"] = forcing_record
    config["initial_restart_bundle"] = restart_record
    config["site_provider"] = provider_record
    config["precipitation_sign_conversion"] = conversion
    config["cache_boundary_formula_policy"] = copy.deepcopy(
        CACHE_BOUNDARY_FORMULA_POLICY
    )
    config["rebuilt_cache_formula_receipt"] = copy.deepcopy(cache_formula_receipts)
    config["bounded_experiment_scope"] = copy.deepcopy(SCOPE)
    config["production_timestep_selected"] = False
    return config


def stage_config(output, *arguments):
    output = os.path.abspath(output)
    if os.path.exists(output) or os.path.exists(output + ".tmp"):
        raise ValueError("refusing to reuse precipitation-sign config output")
    config = build_config(*arguments)
    write_json(output, config)
    if load_json(output) != config:
        raise ValueError("precipitation-sign config round trip changed")
    return config
